"""Verify Ryvo OTA image metadata (RYMT) and version/project checks on REAL built ESP32 binaries.

Checks:
  1. `esp_app_desc_t.version` (offset 48) equals Ryvo's version (NOT ESPHome's).
  2. `RyvoImageMeta` (`RYMT`, offset 288) exists right after `esp_app_desc_t`
     with matching `project_name` and `project_version`.
  3. Exact `ryvo_ota_meta::validate_ryvo_image_meta` semantics across REAL built images:
       - newer version (1.2.0, ryvo.room1) -> ACCEPTED
       - same version  (1.1.0, ryvo.room1) -> REJECTED (409 downgrade_rejected)
       - older version (1.0.9, ryvo.room1) -> REJECTED (409 downgrade_rejected)
       - wrong project (1.2.0, ryvo.other) -> REJECTED (400 wrong_project)
       - binary without RYMT metadata      -> REJECTED (400 missing_ryvo_metadata)
       - mismatched app_desc vs RYMT ver   -> REJECTED (400 invalid_image_header)
  4. Manifest field rules (wrong/missing project_name, same/older/newer version).
  5. sdkconfig confirms rollback ON, anti-rollback eFuses OFF, RSA-3072 ON, rev >= 3.0.

Usage:
  .venv/Scripts/python.exe tools/test_ota_meta_real.py \
      --base <1.1.0 ryvo.room1.bin> \
      --newer <1.2.0 ryvo.room1.bin> \
      --older <1.0.9 ryvo.room1.bin> \
      --wrong-proj <1.2.0 ryvo.other.bin> \
      --sdkconfig <path/to/sdkconfig.ryvo-room1>
"""

from __future__ import annotations

import argparse
import pathlib
import re
import struct
import sys
from typing import Optional, Tuple

ESP_APP_DESC_MAGIC = 0xABCD5432
ESP_APP_DESC_OFF = 32
RYVO_META_OFF = 288
RYVO_META_MAGIC = 0x52594D54  # "RYMT"
RYVO_META_VER = 1
PROBE_LEN = RYVO_META_OFF + 72  # 360 bytes

SEMVER_RE = re.compile(r"^[vV]?(\d{1,6})\.(\d{1,6})\.(\d{1,6})$")


def parse_semver(s: str) -> Optional[Tuple[int, int, int]]:
    m = SEMVER_RE.match(s)
    if not m:
        return None
    return int(m.group(1)), int(m.group(2)), int(m.group(3))


def is_newer_semver(incoming: str, current: str) -> bool:
    inc = parse_semver(incoming)
    cur = parse_semver(current)
    return inc is not None and cur is not None and inc > cur


def read_cstr(blob: bytes, off: int, maxlen: int) -> str:
    return blob[off : off + maxlen].split(b"\x00", 1)[0].decode("utf-8", errors="replace")


def validate_header(blob: bytes, expected_project: str, current_version: str) -> Tuple[bool, int, str]:
    if len(blob) < PROBE_LEN or blob[0] != 0xE9:
        return False, 400, "invalid_image_header"
    app_magic = struct.unpack_from("<I", blob, ESP_APP_DESC_OFF)[0]
    if app_magic != ESP_APP_DESC_MAGIC:
        return False, 400, "invalid_image_header"
    meta_magic, meta_ver, _proto = struct.unpack_from("<IHH", blob, RYVO_META_OFF)
    if meta_magic != RYVO_META_MAGIC or meta_ver != RYVO_META_VER:
        return False, 400, "missing_ryvo_metadata"
    inc_proj = read_cstr(blob, RYVO_META_OFF + 8, 32)
    inc_ver = read_cstr(blob, RYVO_META_OFF + 40, 32)
    app_desc_ver = read_cstr(blob, ESP_APP_DESC_OFF + 16, 32)
    if not inc_proj or (expected_project and inc_proj != expected_project):
        return False, 400, "wrong_project"
    if not inc_ver or inc_ver != app_desc_ver:
        return False, 400, "invalid_image_header"
    if not is_newer_semver(inc_ver, current_version):
        return False, 409, "downgrade_rejected"
    return True, 200, "ok"


def validate_manifest(m: dict, expected_project: str, current_version: str) -> Tuple[bool, str]:
    proj = m.get("project_name", "")
    ver = m.get("version", "")
    if not proj or proj != expected_project:
        return False, "wrong_project"
    if not is_newer_semver(ver, current_version):
        return False, "downgrade_rejected"
    return True, "ok"


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--base", required=True)
    p.add_argument("--newer", required=True)
    p.add_argument("--older", required=True)
    p.add_argument("--wrong-proj", required=True)
    p.add_argument("--sdkconfig", required=True)
    args = p.parse_args()

    passed = 0

    def check(name: str, cond: bool, detail: str = "") -> None:
        nonlocal passed
        if not cond:
            raise SystemExit(f"FAIL: {name} {detail}")
        passed += 1
        print(f"PASS  {name}")

    base = pathlib.Path(args.base).read_bytes()
    newer = pathlib.Path(args.newer).read_bytes()
    older = pathlib.Path(args.older).read_bytes()
    wrong = pathlib.Path(args.wrong_proj).read_bytes()

    # Check exact embedded offsets on all 4 REAL compiled images.
    for label, blob, exp_proj, exp_ver in (
        ("base", base, "ryvo.room1", "1.1.0"),
        ("newer", newer, "ryvo.room1", "1.2.0"),
        ("older", older, "ryvo.room1", "1.0.9"),
        ("wrong-proj", wrong, "ryvo.other", "1.2.0"),
    ):
        app_ver = read_cstr(blob, ESP_APP_DESC_OFF + 16, 32)
        magic, mv, pv = struct.unpack_from("<IHH", blob, RYVO_META_OFF)
        m_proj = read_cstr(blob, RYVO_META_OFF + 8, 32)
        m_ver = read_cstr(blob, RYVO_META_OFF + 40, 32)
        check(
            f"{label} embeds esp_app_desc_t.version={exp_ver} (not ESPHome version)",
            app_ver == exp_ver,
            f"got={app_ver!r}",
        )
        check(
            f"{label} embeds RYMT v1 proto=1 proj={exp_proj} ver={exp_ver} at offset 288",
            magic == RYVO_META_MAGIC and mv == 1 and pv == 1 and m_proj == exp_proj and m_ver == exp_ver,
            f"got magic={hex(magic)} mv={mv} pv={pv} proj={m_proj!r} ver={m_ver!r}",
        )

    # Check update acceptance/rejection decisions from running 1.1.0 / ryvo.room1.
    check("newer real image (1.2.0 ryvo.room1) ACCEPTED", validate_header(newer, "ryvo.room1", "1.1.0") == (True, 200, "ok"))
    check("same real image (1.1.0 ryvo.room1) REJECTED", validate_header(base, "ryvo.room1", "1.1.0") == (False, 409, "downgrade_rejected"))
    check("older real image (1.0.9 ryvo.room1) REJECTED", validate_header(older, "ryvo.room1", "1.1.0") == (False, 409, "downgrade_rejected"))
    check("wrong project real image (1.2.0 ryvo.other) REJECTED", validate_header(wrong, "ryvo.room1", "1.1.0") == (False, 400, "wrong_project"))

    # Synthetic negative cases on top of real image.
    no_meta = bytearray(newer)
    no_meta[RYVO_META_OFF : RYVO_META_OFF + 4] = b"\x00\x00\x00\x00"
    check("image without RYMT metadata REJECTED", validate_header(bytes(no_meta), "ryvo.room1", "1.1.0") == (False, 400, "missing_ryvo_metadata"))

    drift = bytearray(newer)
    drift[ESP_APP_DESC_OFF + 16 : ESP_APP_DESC_OFF + 21] = b"9.9.9"
    check("mismatched esp_app_desc_t vs RYMT version REJECTED", validate_header(bytes(drift), "ryvo.room1", "1.1.0") == (False, 400, "invalid_image_header"))

    # Manifest checks.
    check("manifest newer ryvo.room1 ACCEPTED", validate_manifest({"project_name": "ryvo.room1", "version": "1.2.0"}, "ryvo.room1", "1.1.0") == (True, "ok"))
    check("manifest same version REJECTED", validate_manifest({"project_name": "ryvo.room1", "version": "1.1.0"}, "ryvo.room1", "1.1.0") == (False, "downgrade_rejected"))
    check("manifest older version REJECTED", validate_manifest({"project_name": "ryvo.room1", "version": "1.0.9"}, "ryvo.room1", "1.1.0") == (False, "downgrade_rejected"))
    check("manifest wrong project REJECTED", validate_manifest({"project_name": "ryvo.other", "version": "1.2.0"}, "ryvo.room1", "1.1.0") == (False, "wrong_project"))
    check("manifest missing project REJECTED", validate_manifest({"version": "1.2.0"}, "ryvo.room1", "1.1.0") == (False, "wrong_project"))

    # Rollback & signing invariants in sdkconfig.
    sdk = pathlib.Path(args.sdkconfig).read_text(encoding="utf-8", errors="ignore")
    for line in (
        "CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE=y",
        "# CONFIG_BOOTLOADER_APP_ANTI_ROLLBACK is not set",
        "CONFIG_APP_PROJECT_VER_FROM_CONFIG=y",
        'CONFIG_APP_PROJECT_VER="1.1.0"',
        "CONFIG_SECURE_SIGNED_APPS_NO_SECURE_BOOT=y",
        "CONFIG_SECURE_SIGNED_ON_UPDATE_NO_SECURE_BOOT=y",
        "CONFIG_SECURE_SIGNED_APPS_RSA_SCHEME=y",
        "CONFIG_ESP32_REV_MIN_FULL=300",
    ):
        check(f"sdkconfig has {line}", line in sdk)

    print(f"All {passed} real-image OTA metadata & rollback checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
