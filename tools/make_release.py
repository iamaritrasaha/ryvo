"""Build a Ryvo release folder: signed artifact + ESPHome update manifest.

Usage (from the repo root, ESPHome build already done):

    .venv/Scripts/python.exe tools/make_release.py \
        --artifact firmware/nodes/.esphome/build/ryvo-room1-full/.pioenvs/ryvo-room1-full/firmware.ota.bin \
        --version 1.0.1 --name "Ryvo Room 1" \
        --key D:/Development/Ryvo-signing/ryvo-release-key.pem \
        [--summary "What changed"] [--release-url https://github.com/.../releases/tag/v1.0.1]

Output (default dist/<version>/):
    ryvo-room1-full.ota.bin   the artifact, signed when --key is given
    manifest.json              what the Settings "Check for updates" fetches

The manifest matches what ESPHome 2026.6.5 expects
(components/http_request/update/http_request_update.cpp:135-170):
    {"name", "version", "builds": [{"chipFamily", "ota": {"path", "md5",
     "summary"?, "release_url"?}}]}
`path` is the artifact FILE NAME: the device resolves it against the
manifest URL's directory, so both files must sit in the same GitHub
release. The MD5 is computed over the FINAL artifact (post-signing).

Signing is optional: only builds compiled with signed_ota_verification
need (and accept) signatures; the private Room 1 build verifies the
manifest MD5 only, exactly like native OTA does today.

The signing key NEVER goes in the repo. Keep the private key offline
(encrypted copy + printed copy in a safe - see docs/setup-update-plan.md).
"""

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys

# secure boot signing scheme -> espsecure --version (V1 is ECDSA-only).
SCHEME_VERSION = {"rsa3072": 2, "ecdsa256": 2, "ecdsa_v1": 1}


def md5_of(path):
    h = hashlib.md5()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def sign(artifact, key, scheme, workdir):
    """Sign the artifact in place with espsecure; returns the signed path."""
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


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--artifact", required=True, help="built firmware .ota.bin (or app .bin)")
    p.add_argument("--version", required=True, help="release version, e.g. 1.0.1")
    p.add_argument("--name", required=True, help="board/firmware display name, e.g. 'Ryvo Room 1'")
    p.add_argument("--chip", default="ESP32", help="chipFamily the manifest lists (must equal ESPHome variant)")
    p.add_argument("--out", default=None, help="output directory (default dist/<version>)")
    p.add_argument("--out-name", default=None, help="artifact filename in the release (default: keep the input name); use ryvo-<board>.ota.bin so multi-board releases never collide")
    p.add_argument("--key", default=None, help="private signing key PEM (only for signed builds)")
    p.add_argument("--scheme", default="rsa3072", choices=sorted(SCHEME_VERSION), help="signing scheme")
    p.add_argument("--summary", default="", help="one-line changelog shown in the UI")
    p.add_argument("--release-url", default="", help="link to the GitHub release shown in the UI")
    args = p.parse_args()

    artifact = os.path.abspath(args.artifact)
    if not os.path.isfile(artifact):
        raise SystemExit(f"artifact not found: {artifact}")

    out_dir = os.path.abspath(args.out or os.path.join("dist", args.version))
    os.makedirs(out_dir, exist_ok=True)

    out_name = os.path.basename(args.out_name) if args.out_name else os.path.basename(artifact)
    dest = os.path.join(out_dir, out_name)
    shutil.copyfile(artifact, dest)

    if args.key:
        dest = sign(dest, os.path.abspath(args.key), args.scheme, out_dir)
        print(f"signed artifact ({args.scheme})")

    manifest = {
        "name": args.name,
        "version": args.version,
        "builds": [
            {
                "chipFamily": args.chip,
                "ota": {
                    "path": os.path.basename(dest),
                    "md5": md5_of(dest),
                },
            }
        ],
    }
    if args.summary:
        manifest["builds"][0]["ota"]["summary"] = args.summary
    if args.release_url:
        manifest["builds"][0]["ota"]["release_url"] = args.release_url

    manifest_path = os.path.join(out_dir, "manifest.json")
    with open(manifest_path, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2, ensure_ascii=False)
        f.write("\n")

    size = os.path.getsize(dest)
    print(f"release folder: {out_dir}")
    print(f"artifact: {os.path.basename(dest)} ({size} bytes, md5 {manifest['builds'][0]['ota']['md5']})")
    print(f"manifest: {manifest_path}")
    print("next: attach BOTH files to the GitHub release (gh release create <tag> dist/{}/*)".format(args.version))


if __name__ == "__main__":
    main()
