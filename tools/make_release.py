"""Build a Ryvo release folder: signed artifact + ESPHome update manifest.

Usage (from the repo root, ESPHome build already done):

    .venv/Scripts/python.exe tools/make_release.py \
        --artifact firmware/nodes/.esphome/build/ryvo-room1/.pioenvs/ryvo-room1/firmware.ota.bin \
        --out-name ryvo-room1.ota.bin \
        --version 1.1.0 --name "Ryvo Room 1" \
        --key D:/Development/Ryvo-signing/ryvo-release-key.pem \
        --pub-key firmware/keys/ryvo-release-pub.pem \
        [--summary "What changed"] \
        [--release-url https://github.com/iamaritrasaha/ryvo/releases/tag/v1.1.0]

Output (default dist/<version>/):
    ryvo-room1.ota.bin   signed artifact (unsigned only with --allow-unsigned)
    manifest.json        ESPHome 2026.6.5 manifest + Ryvo compat metadata

The manifest keeps ESPHome's exact OTA fields:
    {"name", "version", "builds": [{"chipFamily", "ota": {"path", "md5",
     "summary"?, "release_url"?}}]}
and adds Ryvo metadata (`project_name`, `proto_ver`, `min_app_ver`, `signed`,
and `sha256` on the build's `ota` object). `md5` and `sha256` are computed over
the FINAL artifact bytes (post-signing).

Signing is REQUIRED by default so unsigned builds cannot accidentally ship.
Pass --allow-unsigned only for negative bench testing (e.g. verifying that the
board rejects unsigned firmware).

The private signing key NEVER goes in the repo.
"""

import argparse
import hashlib
import json
import os
import re
import shutil
import struct
import subprocess
import sys

# Secure Boot signing scheme -> espsecure --version (V1 is ECDSA-only).
SCHEME_VERSION = {"rsa3072": 2, "ecdsa256": 2, "ecdsa_v1": 1}
SEMVER_RE = re.compile(r"^\d{1,6}\.\d{1,6}\.\d{1,6}$")
MAX_OTA_APP_SIZE = 0x1C0000
ESP_APP_DESC_MAGIC = 0xABCD5432
RYVO_META_OFFSET = 288
RYVO_META_MAGIC = 0x52594D54
RYVO_META_VER = 1


def validate_artifact_metadata(artifact, expected_project, expected_version):
    """Verify OTA partition size cap and embedded RYMT/esp_app_desc_t metadata when magic matches."""
    size = os.path.getsize(artifact)
    if size > MAX_OTA_APP_SIZE:
        raise SystemExit(
            f"artifact too large: {size} bytes exceeds OTA slot cap {MAX_OTA_APP_SIZE} bytes"
        )
    with open(artifact, "rb") as f:
        head = f.read(RYVO_META_OFFSET + 72)
    if len(head) < 32 + 256 or head[0] != 0xE9:
        return
    (app_magic,) = struct.unpack_from("<I", head, 32)
    if app_magic != ESP_APP_DESC_MAGIC:
        return
    app_ver = head[32 + 16 : 32 + 48].split(b"\x00", 1)[0].decode("utf-8", errors="replace").strip()
    app_proj = head[32 + 48 : 32 + 80].split(b"\x00", 1)[0].decode("utf-8", errors="replace").strip()
    if len(head) >= RYVO_META_OFFSET + 72:
        m_magic, m_ver, _m_proto = struct.unpack_from("<IHH", head, RYVO_META_OFFSET)
        if m_magic == RYVO_META_MAGIC and m_ver == RYVO_META_VER:
            m_proj = head[RYVO_META_OFFSET + 8 : RYVO_META_OFFSET + 40].split(b"\x00", 1)[0].decode("utf-8", errors="replace").strip()
            m_ver_str = head[RYVO_META_OFFSET + 40 : RYVO_META_OFFSET + 72].split(b"\x00", 1)[0].decode("utf-8", errors="replace").strip()
            if m_proj != expected_project:
                raise SystemExit(
                    f"artifact RYMT project_name '{m_proj}' does not match --project-name '{expected_project}'"
                )
            if m_ver_str != expected_version:
                raise SystemExit(
                    f"artifact RYMT version '{m_ver_str}' does not match --version '{expected_version}'"
                )
            if m_ver_str != app_ver:
                raise SystemExit(
                    f"artifact RYMT version '{m_ver_str}' does not match esp_app_desc_t version '{app_ver}'"
                )
            return
    if app_proj != expected_project:
        raise SystemExit(
            f"artifact esp_app_desc_t project_name '{app_proj}' does not match --project-name '{expected_project}'"
        )
    if app_ver != expected_version:
        raise SystemExit(
            f"artifact esp_app_desc_t version '{app_ver}' does not match --version '{expected_version}'"
        )


def digest_of(path, algo):
    h = hashlib.new(algo)
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def sign(artifact, key, scheme, workdir):
    """Sign the artifact with espsecure; returns the signed path."""
    if scheme not in SCHEME_VERSION:
        raise SystemExit(f"unknown signing scheme: {scheme}")
    signed = os.path.join(workdir, os.path.basename(artifact) + ".signed")
    cmd = [
        sys.executable,
        "-m",
        "espsecure",
        "sign-data",
        "--version",
        str(SCHEME_VERSION[scheme]),
        "--keyfile",
        key,
        "--output",
        signed,
        artifact,
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        raise SystemExit(f"espsecure signing failed:\n{proc.stdout}\n{proc.stderr}")
    final = os.path.join(workdir, os.path.basename(artifact))
    shutil.move(signed, final)
    return final


def verify_signature(artifact, pub_or_key, scheme):
    """Verify the signed artifact against the public key (or signing key)."""
    cmd = [
        sys.executable,
        "-m",
        "espsecure",
        "verify-signature",
        "--version",
        str(SCHEME_VERSION[scheme]),
        "--keyfile",
        pub_or_key,
        artifact,
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0 or "successful" not in proc.stdout.lower():
        raise SystemExit(
            f"espsecure signature verification FAILED:\n{proc.stdout}\n{proc.stderr}"
        )


def check_no_secrets(artifact, secrets_yaml):
    """Fail if any non-trivial scalar value from secrets_yaml appears in artifact.

    Never prints any secret value; only reports the offending key name.
    """
    with open(artifact, "rb") as f:
        blob = f.read()
    leaked_keys = []
    with open(secrets_yaml, encoding="utf-8") as f:
        for line in f:
            stripped = line.strip()
            if not stripped or stripped.startswith("#") or ":" not in stripped:
                continue
            k, v = stripped.split(":", 1)
            key_name = k.strip()
            val = v.strip().strip('"').strip("'")
            if len(val) < 6:
                continue
            if val.encode("utf-8") in blob:
                leaked_keys.append(key_name)
    if leaked_keys:
        raise SystemExit(
            "secret leak check FAILED; binary contains value(s) for key(s): "
            + ", ".join(sorted(leaked_keys))
        )


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--artifact", required=True, help="built firmware .ota.bin (or app .bin)")
    p.add_argument("--version", required=True, help="strict semver release version, e.g. 1.1.0")
    p.add_argument("--name", required=True, help="board/firmware display name, e.g. 'Ryvo Room 1'")
    p.add_argument("--chip", default="ESP32", help="chipFamily the manifest lists (must equal ESPHome variant)")
    p.add_argument("--out", default=None, help="output directory (default dist/<version>)")
    p.add_argument("--out-name", default=None, help="artifact filename in the release (default: keep input name)")
    p.add_argument("--key", default=None, help="private signing key PEM (required unless --allow-unsigned)")
    p.add_argument("--pub-key", default=None, help="public key PEM to verify the signed output against")
    p.add_argument("--allow-unsigned", action="store_true", help="allow unsigned output (negative bench tests only)")
    p.add_argument("--scheme", default="rsa3072", choices=sorted(SCHEME_VERSION), help="signing scheme")
    p.add_argument("--project-name", default="ryvo.room1", help="ESPHome project name")
    p.add_argument("--proto-ver", type=int, default=1, help="Ryvo pairing protocol version")
    p.add_argument("--min-app-ver", default="1.1.0", help="minimum compatible Ryvo Android app version (semver)")
    p.add_argument("--check-no-secrets-from", default=None, help="optional secrets.yaml path to scan binary against")
    p.add_argument("--summary", default="", help="release notes / changelog shown in the app")
    p.add_argument("--release-url", default="", help="link to the GitHub release shown in the app")
    args = p.parse_args()

    if not SEMVER_RE.match(args.version):
        raise SystemExit(f"invalid --version '{args.version}': expected strict semver X.Y.Z")
    if not SEMVER_RE.match(args.min_app_ver):
        raise SystemExit(f"invalid --min-app-ver '{args.min_app_ver}': expected strict semver X.Y.Z")
    if not args.key and not args.allow_unsigned:
        raise SystemExit("refusing to build unsigned release: pass --key <pem> (or --allow-unsigned for bench tests only)")
    if args.key and args.allow_unsigned:
        raise SystemExit("pass either --key or --allow-unsigned, not both")

    artifact = os.path.abspath(args.artifact)
    if not os.path.isfile(artifact):
        raise SystemExit(f"artifact not found: {artifact}")
    validate_artifact_metadata(artifact, args.project_name, args.version)
    if args.check_no_secrets_from:
        check_no_secrets(artifact, os.path.abspath(args.check_no_secrets_from))

    out_dir = os.path.abspath(args.out or os.path.join("dist", args.version))
    os.makedirs(out_dir, exist_ok=True)

    out_name = os.path.basename(args.out_name) if args.out_name else os.path.basename(artifact)
    dest = os.path.join(out_dir, out_name)
    shutil.copyfile(artifact, dest)

    is_signed = False
    if args.key:
        key_path = os.path.abspath(args.key)
        dest = sign(dest, key_path, args.scheme, out_dir)
        verify_key = os.path.abspath(args.pub_key) if args.pub_key else key_path
        verify_signature(dest, verify_key, args.scheme)
        is_signed = True
        print(f"signed and verified artifact ({args.scheme})")
    else:
        print("WARNING: unsigned artifact created (--allow-unsigned; do NOT publish)")

    md5_hex = digest_of(dest, "md5")
    sha256_hex = digest_of(dest, "sha256")

    ota_entry = {
        "path": os.path.basename(dest),
        "md5": md5_hex,
        "sha256": sha256_hex,
    }
    if args.summary:
        ota_entry["summary"] = args.summary
    if args.release_url:
        ota_entry["release_url"] = args.release_url

    manifest = {
        "name": args.name,
        "version": args.version,
        "project_name": args.project_name,
        "proto_ver": args.proto_ver,
        "min_app_ver": args.min_app_ver,
        "signed": is_signed,
        "builds": [
            {
                "chipFamily": args.chip,
                "ota": ota_entry,
            }
        ],
    }

    manifest_path = os.path.join(out_dir, "manifest.json")
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2, ensure_ascii=False)
        f.write("\n")

    size = os.path.getsize(dest)
    if size > MAX_OTA_APP_SIZE:
        raise SystemExit(
            f"final artifact too large: {size} bytes exceeds OTA slot cap {MAX_OTA_APP_SIZE} bytes"
        )
    print(f"release folder: {out_dir}")
    print(f"artifact: {os.path.basename(dest)} ({size} bytes, md5 {md5_hex}, sha256 {sha256_hex})")
    print(f"manifest: {manifest_path}")


if __name__ == "__main__":
    main()
