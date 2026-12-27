"""Tests for tools/make_release.py: semver validation, required signing,
manifest compatibility metadata, MD5/SHA-256 correctness, pubkey verification,
tamper rejection, and secret-leak check. Run from the repo root:

    .venv/Scripts/python.exe tools/test_make_release.py
"""

import hashlib
import json
import os
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOL = os.path.join(REPO, "tools", "make_release.py")
PASS = 0


def check(name, cond, detail=""):
    global PASS
    if not cond:
        raise SystemExit(f"FAIL: {name} {detail}")
    PASS += 1
    print(f"PASS  {name}")


def run_tool(args):
    return subprocess.run(
        [sys.executable, TOOL] + args, capture_output=True, text=True, cwd=REPO
    )


def digest_of(path, algo):
    h = hashlib.new(algo)
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


with tempfile.TemporaryDirectory() as tmp:
    art = os.path.join(tmp, "ryvo-test.ota.bin")
    with open(art, "wb") as f:
        f.write(os.urandom(4096))

    # 1. Default refuses unsigned builds loudly.
    out_refuse = os.path.join(tmp, "dist", "refuse")
    proc = run_tool(["--artifact", art, "--version", "1.1.0", "--name", "Ryvo Test", "--out", out_refuse])
    check("refuses unsigned build by default", proc.returncode != 0 and "unsigned" in (proc.stderr + proc.stdout).lower())

    # 2. Invalid semver rejected loudly.
    for bad in ("1.2", "1.2.3-beta", "v1.2.3", "abc"):
        proc = run_tool(["--artifact", art, "--version", bad, "--name", "Ryvo Test", "--out", out_refuse, "--allow-unsigned"])
        check(f"rejects invalid semver {bad}", proc.returncode != 0)

    # 3. Explicit --allow-unsigned produces valid ESPHome 2026.6.5 manifest marked signed: false.
    out = os.path.join(tmp, "dist", "9.9.9")
    proc = run_tool([
        "--artifact", art, "--version", "9.9.9", "--name", "Ryvo Test",
        "--out", out, "--summary", "s", "--release-url", "https://example.com/r",
        "--allow-unsigned",
    ])
    check("tool exits 0 (--allow-unsigned)", proc.returncode == 0, proc.stderr)
    with open(os.path.join(out, "manifest.json"), encoding="utf-8") as f:
        m = json.load(f)
    check("manifest name/version/compat",
          m["name"] == "Ryvo Test" and m["version"] == "9.9.9"
          and m["proto_ver"] == 1 and m["min_app_ver"] == "1.1.0"
          and m["project_name"] == "ryvo.room1" and m["signed"] is False)
    ota = m["builds"][0]["ota"]
    dest = os.path.join(out, "ryvo-test.ota.bin")
    check("chipFamily default ESP32", m["builds"][0]["chipFamily"] == "ESP32")
    check("ota path is bare filename", ota["path"] == "ryvo-test.ota.bin")
    check("summary and release_url carried", ota.get("summary") == "s" and ota.get("release_url") == "https://example.com/r")
    check("md5 and sha256 match unsigned bytes",
          ota["md5"] == digest_of(dest, "md5") and ota["sha256"] == digest_of(dest, "sha256"))

    # 4. Signed release with a throwaway RSA-3072 key + extracted public key.
    key = os.path.join(tmp, "key.pem")
    pub = os.path.join(tmp, "pub.pem")
    wrong_key = os.path.join(tmp, "wrong.pem")
    subprocess.run([sys.executable, "-m", "espsecure", "generate-signing-key",
                    "--version", "2", "--scheme", "rsa3072", key], check=True, capture_output=True)
    subprocess.run([sys.executable, "-m", "espsecure", "extract-public-key",
                    "--version", "2", "--keyfile", key, pub], check=True, capture_output=True)
    subprocess.run([sys.executable, "-m", "espsecure", "generate-signing-key",
                    "--version", "2", "--scheme", "rsa3072", wrong_key], check=True, capture_output=True)

    out2 = os.path.join(tmp, "dist", "9.9.9-signed")
    proc = run_tool([
        "--artifact", art, "--version", "9.9.9", "--name", "Ryvo Test",
        "--out", out2, "--key", key, "--pub-key", pub,
    ])
    check("tool exits 0 (signed + pub-key verified)", proc.returncode == 0, proc.stderr)
    with open(os.path.join(out2, "manifest.json"), encoding="utf-8") as f:
        m2 = json.load(f)
    signed = os.path.join(out2, "ryvo-test.ota.bin")
    check("signed flag true and sector-aligned",
          m2["signed"] is True and os.path.getsize(signed) % 4096 == 0 and os.path.getsize(signed) > 4096)
    check("md5 and sha256 match SIGNED artifact",
          m2["builds"][0]["ota"]["md5"] == digest_of(signed, "md5")
          and m2["builds"][0]["ota"]["sha256"] == digest_of(signed, "sha256"))

    # 5. Mismatched --pub-key fails loudly.
    out_mismatch = os.path.join(tmp, "dist", "mismatch")
    proc = run_tool([
        "--artifact", art, "--version", "9.9.9", "--name", "Ryvo Test",
        "--out", out_mismatch, "--key", key, "--pub-key", wrong_key,
    ])
    check("mismatched pub-key rejected", proc.returncode != 0)

    # 6. Tamper detection through the tool's own output.
    with open(signed, "r+b") as f:
        f.seek(512)
        b = f.read(1)
        f.seek(512)
        f.write(bytes([b[0] ^ 1]))
    verify = subprocess.run([sys.executable, "-m", "espsecure", "verify-signature",
                             "--version", "2", "--keyfile", pub, signed],
                            capture_output=True, text=True)
    check("tampered artifact rejected", verify.returncode != 0)

    # 7. --out-name rename stays in sync with manifest.
    out3 = os.path.join(tmp, "dist", "9.9.9-renamed")
    proc = run_tool([
        "--artifact", art, "--version", "9.9.9", "--name", "Ryvo Test",
        "--out", out3, "--out-name", "ryvo-test-board.ota.bin", "--allow-unsigned",
    ])
    check("tool exits 0 (renamed)", proc.returncode == 0, proc.stderr)
    with open(os.path.join(out3, "manifest.json"), encoding="utf-8") as f:
        m3 = json.load(f)
    renamed = os.path.join(out3, "ryvo-test-board.ota.bin")
    check("artifact renamed and manifest synced",
          os.path.isfile(renamed) and m3["builds"][0]["ota"]["path"] == "ryvo-test-board.ota.bin"
          and m3["builds"][0]["ota"]["md5"] == digest_of(renamed, "md5"))

    # 8. Secret-leak check rejects leaked value without printing it.
    secret_val = "SuperSecretValue12345"
    secrets_file = os.path.join(tmp, "secrets.yaml")
    with open(secrets_file, "w", encoding="utf-8") as f:
        f.write(f'wifi_password: "{secret_val}"\n')
    leaked_art = os.path.join(tmp, "leaked.bin")
    with open(leaked_art, "wb") as f:
        f.write(b"abc" + secret_val.encode("utf-8") + b"xyz")
    proc = run_tool([
        "--artifact", leaked_art, "--version", "9.9.9", "--name", "Ryvo Test",
        "--out", os.path.join(tmp, "dist", "leaked"), "--allow-unsigned",
        "--check-no-secrets-from", secrets_file,
    ])
    combined = proc.stdout + proc.stderr
    check("secret-leak guard fails loudly without printing value",
          proc.returncode != 0 and "wifi_password" in combined and secret_val not in combined)

print(f"All {PASS} make_release checks passed.")
