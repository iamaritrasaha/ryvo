"""Tests for tools/make_release.py: manifest shape, MD5 correctness, and
the signing round-trip with a throwaway key. Run from the repo root:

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


def md5_of(path):
    h = hashlib.md5()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


with tempfile.TemporaryDirectory() as tmp:
    # A fake artifact big enough to look like firmware but cheap to hash.
    art = os.path.join(tmp, "ryvo-test.ota.bin")
    with open(art, "wb") as f:
        f.write(os.urandom(4096))

    out = os.path.join(tmp, "dist", "9.9.9")

    # 1. Unsigned release: manifest shape per the 2026.6.5 parser.
    proc = run_tool(["--artifact", art, "--version", "9.9.9", "--name",
                     "Ryvo Test", "--out", out, "--summary", "s",
                     "--release-url", "https://example.com/r"])
    check("tool exits 0 (unsigned)", proc.returncode == 0, proc.stderr)
    with open(os.path.join(out, "manifest.json"), encoding="utf-8") as f:
        m = json.load(f)
    check("manifest name/version", m["name"] == "Ryvo Test" and m["version"] == "9.9.9")
    build = m["builds"][0]
    check("chipFamily default ESP32", build["chipFamily"] == "ESP32")
    ota = build["ota"]
    check("ota path is the bare filename", ota["path"] == "ryvo-test.ota.bin")
    check("summary and release_url carried", ota.get("summary") == "s" and ota.get("release_url") == "https://example.com/r")
    dest = os.path.join(out, "ryvo-test.ota.bin")
    check("md5 matches the artifact bytes", ota["md5"] == md5_of(dest))
    check("artifact copied unchanged when unsigned", os.path.getsize(dest) == 4096)

    # 2. Signed release with a throwaway key: the manifest MD5 must
    #    follow the SIGNATURE (what the device actually downloads).
    key = os.path.join(tmp, "key.pem")
    subprocess.run([sys.executable, "-m", "espsecure", "generate-signing-key",
                    "--version", "2", "--scheme", "rsa3072", key], check=True,
                   capture_output=True)
    out2 = os.path.join(tmp, "dist", "9.9.9-signed")
    proc = run_tool(["--artifact", art, "--version", "9.9.9", "--name",
                     "Ryvo Test", "--out", out2, "--key", key])
    check("tool exits 0 (signed)", proc.returncode == 0, proc.stderr)
    with open(os.path.join(out2, "manifest.json"), encoding="utf-8") as f:
        m2 = json.load(f)
    signed = os.path.join(out2, "ryvo-test.ota.bin")
    check("signature appended (sector-aligned)", os.path.getsize(signed) % 4096 == 0 and os.path.getsize(signed) > 4096)
    check("md5 matches the SIGNED artifact", m2["builds"][0]["ota"]["md5"] == md5_of(signed))
    verify = subprocess.run([sys.executable, "-m", "espsecure", "verify-signature",
                              "--version", "2", "--keyfile", key, signed],
                             capture_output=True, text=True)
    check("espsecure verifies the signature", verify.returncode == 0 and "successful" in verify.stdout)

    # 3. Tamper detection through the tool's own output.
    with open(signed, "r+b") as f:
        f.seek(512)
        b = f.read(1)
        f.seek(512)
        f.write(bytes([b[0] ^ 1]))
    verify = subprocess.run([sys.executable, "-m", "espsecure", "verify-signature",
                             "--version", "2", "--keyfile", key, signed],
                            capture_output=True, text=True)
    check("tampered artifact rejected", verify.returncode != 0)

    # 4. --out-name renames the artifact AND keeps the manifest in sync
    #    (multi-board releases must never ship colliding filenames).
    out3 = os.path.join(tmp, "dist", "9.9.9-renamed")
    proc = run_tool(["--artifact", art, "--version", "9.9.9", "--name",
                     "Ryvo Test", "--out", out3, "--out-name", "ryvo-test-board.ota.bin"])
    check("tool exits 0 (renamed)", proc.returncode == 0, proc.stderr)
    with open(os.path.join(out3, "manifest.json"), encoding="utf-8") as f:
        m3 = json.load(f)
    renamed = os.path.join(out3, "ryvo-test-board.ota.bin")
    check("artifact renamed on disk", os.path.isfile(renamed) and not os.path.exists(os.path.join(out3, "ryvo-test.ota.bin")))
    check("manifest path follows the rename", m3["builds"][0]["ota"]["path"] == "ryvo-test-board.ota.bin")
    check("md5 matches renamed bytes", m3["builds"][0]["ota"]["md5"] == md5_of(renamed))

print(f"All {PASS} make_release checks passed.")
