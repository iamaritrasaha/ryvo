#!/usr/bin/env python3
"""Ryvo factory provisioning tool (ESP32 rev >= 3.0, RSA-3072 signed).

Safety invariants:
- Defaults to DRY RUN. Pass --execute to erase or flash a board.
- Refuses ESP32 chip revisions below 3.0 before any erase or flash.
- Signs the app image and verifies the RSA-3072 signature against the public
  key BEFORE any erase or flash. Refuses unsigned factory binaries.
- Requires the operator to type the board's exact MAC address before ANY erase.
- Detects already-set-up boards (non-empty NVS or existing app image) and
  refuses to erase without a verified full flash backup outside the repo AND
  a second explicit confirmation phrase.
- Never prints or saves the signing private key, setup code, SoftAP password,
  PAIR_QR URI, or raw serial logs. Refuses output/key/backup paths inside the
  git repository.
- Requires visual confirmation ('OFF' for relays, 'PASS' for all 8 LEDs on
  GPIO13 by eye). No bypass flag exists.
- Renders a compact single-sheet A7 (105x74 mm, 300 DPI) printable card using
  the app's own `package:qr` encoder, scans the rendered PNG pixels back via
  ISO/IEC 18004 verification, and parses the decoded URI with the app's own
  `PairingQrPayload.tryParse` before publishing the card as PASSED.
"""

from __future__ import annotations

import argparse
import base64
import datetime
import hashlib
import html
import json
import os
import pathlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
from typing import Any, Dict, List, Optional, Tuple
from urllib.parse import parse_qs, urlparse

from PIL import Image, ImageDraw, ImageFont

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
TOOLS_DIR = pathlib.Path(__file__).resolve().parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import make_release  # noqa: E402
import qr_verify  # noqa: E402

DEFAULT_BUILD_DIR = (
    REPO_ROOT / "firmware" / "nodes" / ".esphome" / "build" / "ryvo-room1" / ".pioenvs" / "ryvo-room1"
)
DEFAULT_PUB_KEY = REPO_ROOT / "firmware" / "keys" / "ryvo-release-pub.pem"
DEFAULT_SECRETS_YAML = REPO_ROOT / "firmware" / "nodes" / "secrets.yaml"
APP_DIR = REPO_ROOT / "app"

MIN_CHIP_REVISION = 300  # ESP32 rev 3.0+
ESP_APP_DESC_MAGIC = 0xABCD5432
RYVO_META_OFFSET = 288
RYVO_META_MAGIC = 0x52594D54  # "RYMT"
RYVO_META_VER = 1
CARD_W_PX = 1240  # 105 mm at 300 DPI (A7 landscape)
CARD_H_PX = 874   # 74 mm at 300 DPI

_ANSI_RE = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
_UNCLAIMED_RE = re.compile(
    r"UNCLAIMED SETUP AP\s+SSID=(\S+)\s+AP_PW=(\S+)\s+HOST=(\S+)\s+CODE=(\S+)"
)
_PAIR_QR_RE = re.compile(r"PAIR_QR=(ryvo://pair\?\S+)")
_CRASH_MARKERS = (
    "Guru Meditation Error",
    "Brownout detector was triggered",
    "abort() was called",
    "panic'ed",
)
_FLASH_SIZE_MAP = {
    "256KB": 256 * 1024,
    "512KB": 512 * 1024,
    "1MB": 1024 * 1024,
    "2MB": 2 * 1024 * 1024,
    "4MB": 4 * 1024 * 1024,
    "8MB": 8 * 1024 * 1024,
    "16MB": 16 * 1024 * 1024,
}


class ProvisionError(RuntimeError):
    """Sanitized failure safe to print without leaking secrets or serial logs."""


def normalize_mac(raw: str) -> str:
    hex_only = re.sub(r"[^0-9A-Fa-f]", "", raw or "").upper()
    if len(hex_only) != 12:
        return ""
    return ":".join(hex_only[i : i + 2] for i in range(0, 12, 2))


def format_code_grouped(raw: str) -> str:
    clean = re.sub(r"[^0-9A-Za-z]", "", raw or "").upper()
    return "-".join(clean[i : i + 4] for i in range(0, len(clean), 4))


def ensure_outside_repo(path: pathlib.Path, label: str, repo_root: pathlib.Path = REPO_ROOT) -> pathlib.Path:
    resolved = path.expanduser().resolve()
    root = repo_root.resolve()
    try:
        resolved.relative_to(root)
    except ValueError:
        return resolved
    raise ProvisionError(f"Refusing {label} inside the git repository: {resolved}")


def read_esphome_defines(build_dir: pathlib.Path) -> Dict[str, str]:
    """Read ESPHOME_PROJECT_NAME/VERSION from generated defines.h when available."""
    defines_path = build_dir.parent.parent / "src" / "esphome" / "core" / "defines.h"
    if not defines_path.is_file():
        return {}
    out: Dict[str, str] = {}
    text = defines_path.read_text(encoding="utf-8", errors="ignore")
    for macro, key in (
        ("ESPHOME_PROJECT_NAME", "project_name"),
        ("ESPHOME_PROJECT_VERSION", "version"),
    ):
        m = re.search(rf'^#define\s+{macro}\s+"([^"]+)"', text, re.MULTILINE)
        if m:
            out[key] = m.group(1).strip()
    return out


def parse_app_desc(app_bin_path: pathlib.Path) -> Dict[str, str]:
    """Read project_name and version from RYMT custom desc (offset 288) or esp_app_desc_t (offset 32)."""
    with open(app_bin_path, "rb") as f:
        head = f.read(RYVO_META_OFFSET + 72)
    if len(head) < 32 + 256 or head[0] != 0xE9:
        raise ProvisionError("App image header magic is invalid (expected 0xE9)")
    magic, _sec, _res = struct.unpack_from("<III", head, 32)
    if magic != ESP_APP_DESC_MAGIC:
        raise ProvisionError("App image missing esp_app_desc_t magic (0xABCD5432)")
    version = head[32 + 16 : 32 + 48].split(b"\x00", 1)[0].decode("utf-8", errors="replace").strip()
    project = head[32 + 48 : 32 + 80].split(b"\x00", 1)[0].decode("utf-8", errors="replace").strip()
    if len(head) >= RYVO_META_OFFSET + 72:
        m_magic, m_ver, _m_proto = struct.unpack_from("<IHH", head, RYVO_META_OFFSET)
        if m_magic == RYVO_META_MAGIC and m_ver == RYVO_META_VER:
            m_proj = head[RYVO_META_OFFSET + 8 : RYVO_META_OFFSET + 40].split(b"\x00", 1)[0].decode("utf-8", errors="replace").strip()
            m_version = head[RYVO_META_OFFSET + 40 : RYVO_META_OFFSET + 72].split(b"\x00", 1)[0].decode("utf-8", errors="replace").strip()
            if m_proj and m_version:
                if m_version != version:
                    raise ProvisionError(
                        f"RYMT project_version '{m_version}' does not match esp_app_desc_t version '{version}'"
                    )
                return {"project_name": m_proj, "version": m_version}
    if not version or not project:
        raise ProvisionError("App image descriptor missing project_name or version")
    return {"project_name": project, "version": version}


def parse_partition_table(raw: bytes) -> List[Dict[str, Any]]:
    parts: List[Dict[str, Any]] = []
    for i in range(0, len(raw) - 31, 32):
        entry = raw[i : i + 32]
        if entry[:2] != b"\xaa\x50":
            break
        typ, sub, off, sz, name_b, _flags = struct.unpack("<BBII16sI", entry[2:])
        parts.append(
            {
                "name": name_b.split(b"\x00", 1)[0].decode("ascii", errors="ignore"),
                "type": typ,
                "subtype": sub,
                "offset": off,
                "size": sz,
            }
        )
    return parts


def load_flash_plan(build_dir: pathlib.Path, app_bin_override: Optional[pathlib.Path] = None) -> Dict[str, Any]:
    """Read flasher_args.json and resolve bootloader, partitions, otadata, and app."""
    flasher_args_path = build_dir / "flasher_args.json"
    if not flasher_args_path.is_file():
        raise ProvisionError(f"flasher_args.json not found in {build_dir}")
    data = json.loads(flasher_args_path.read_text(encoding="utf-8"))
    settings = data.get("flash_settings", {})

    def resolve_part(entry_key: str, fallback_rel: Optional[str] = None) -> Tuple[int, pathlib.Path]:
        entry = data.get(entry_key)
        if not isinstance(entry, dict):
            raise ProvisionError(f"flasher_args.json missing '{entry_key}'")
        off = int(entry["offset"], 16) if isinstance(entry["offset"], str) else int(entry["offset"])
        rel = entry["file"]
        candidates = [build_dir / rel, build_dir / pathlib.Path(rel).name]
        if fallback_rel:
            candidates.append(build_dir / fallback_rel)
        for cand in candidates:
            if cand.is_file():
                return off, cand
        raise ProvisionError(f"Missing flash artifact for '{entry_key}': {rel}")

    bl_off, bl_path = resolve_part("bootloader", "bootloader.bin")
    pt_off, pt_path = resolve_part("partition-table", "partitions.bin")
    ota_off, ota_path = resolve_part("otadata", "ota_data_initial.bin")

    if app_bin_override is not None:
        app_path = app_bin_override.expanduser().resolve()
        if "factory" in app_path.name.lower():
            raise ProvisionError("Refusing factory binary; provide the app .bin so it can be signed and verified")
        if not app_path.is_file():
            raise ProvisionError(f"App binary not found: {app_path}")
        app_off = int(data["app"]["offset"], 16)
    else:
        app_off, app_path = resolve_part("app", "firmware.bin")

    return {
        "flash_mode": settings.get("flash_mode", "dio"),
        "flash_freq": settings.get("flash_freq", "40m"),
        "flash_size": settings.get("flash_size", "keep"),
        "bootloader": (bl_off, bl_path),
        "partitions": (pt_off, pt_path),
        "otadata": (ota_off, ota_path),
        "app": (app_off, app_path),
    }


def sign_and_verify_app(
    app_bin: pathlib.Path,
    key_path: pathlib.Path,
    pub_key_path: pathlib.Path,
    workdir: pathlib.Path,
    secrets_yaml: Optional[pathlib.Path] = None,
) -> Dict[str, Any]:
    """Sign app_bin (RSA-3072), verify against pub_key, check no secrets leaked."""
    ensure_outside_repo(key_path, "--key")
    if not key_path.is_file():
        raise ProvisionError(f"Signing private key not found: {key_path}")
    if not pub_key_path.is_file():
        raise ProvisionError(f"Public verification key not found: {pub_key_path}")
    if "factory" in app_bin.name.lower():
        raise ProvisionError("Refusing unsigned merged factory image")

    desc = parse_app_desc(app_bin)
    staged = workdir / "app.bin"
    shutil.copyfile(app_bin, staged)
    try:
        signed_path = pathlib.Path(make_release.sign(str(staged), str(key_path), "rsa3072", str(workdir)))
        make_release.verify_signature(str(signed_path), str(pub_key_path), "rsa3072")
        if secrets_yaml is not None and secrets_yaml.is_file():
            make_release.check_no_secrets(str(signed_path), str(secrets_yaml))
    except SystemExit as exc:
        raise ProvisionError(str(exc)) from exc

    return {
        "signed_path": signed_path,
        "size": signed_path.stat().st_size,
        "sha256": make_release.digest_of(str(signed_path), "sha256"),
        "md5": make_release.digest_of(str(signed_path), "md5"),
        "project_name": desc["project_name"],
        "version": desc["version"],
    }


def probe_board_existing_state(backend: Any) -> Dict[str, Any]:
    """Non-destructively inspect whether a board already contains firmware or NVS data."""
    pt_raw = backend.read_flash(0x8000, 0x1000)
    bl_head = backend.read_flash(0x1000, 64)
    app_head = backend.read_flash(0x10000, 64)
    legacy_nvs = backend.read_flash(0x9000, 0x5000)

    parts = parse_partition_table(pt_raw) if pt_raw[:2] == b"\xaa\x50" else []
    nvs_part = next((p for p in parts if p["name"] == "nvs"), None)
    if nvs_part is not None:
        nvs_off = nvs_part["offset"]
        nvs_probe_len = min(nvs_part["size"], 0x10000)
        nvs_sample = backend.read_flash(nvs_off, nvs_probe_len)
    else:
        nvs_off = 0x390000
        nvs_sample = backend.read_flash(nvs_off, 0x10000)

    def count_non_ff(blob: bytes) -> int:
        return len(blob) - blob.count(0xFF)

    nvs_used = count_non_ff(nvs_sample)
    legacy_nvs_used = count_non_ff(legacy_nvs)
    has_app = len(app_head) >= 1 and app_head[0] == 0xE9
    has_pairing_markers = any(m in nvs_sample for m in (b"RYID", b"RYAP", b"RYSC", b"RYPR"))
    already_set_up = has_app or nvs_used > 0 or legacy_nvs_used > 0 or has_pairing_markers
    return {
        "already_set_up": already_set_up,
        "has_app": has_app,
        "has_pairing_markers": has_pairing_markers,
        "nvs_offset": nvs_off,
        "nvs_used_bytes": nvs_used,
        "legacy_nvs_used_bytes": legacy_nvs_used,
        "bl_head": bl_head,
        "pt_head": pt_raw[:64],
        "app_head": app_head,
    }


def verify_backup_file(
    backup_path: pathlib.Path,
    expected_flash_size: int,
    live_probe: Dict[str, Any],
    expected_sha256: Optional[str] = None,
) -> Dict[str, Any]:
    """Verify a full flash backup outside the repo matches size, hash, and live headers."""
    resolved = ensure_outside_repo(backup_path, "--backup-file")
    if not resolved.is_file():
        raise ProvisionError(f"Verified backup file not found: {resolved}")
    size = resolved.stat().st_size
    if size != expected_flash_size:
        raise ProvisionError(
            f"Backup size mismatch: got {size} bytes, expected {expected_flash_size} bytes"
        )

    actual_sha = make_release.digest_of(str(resolved), "sha256").lower()
    sidecar = pathlib.Path(str(resolved) + ".sha256")
    ref_sha = (expected_sha256 or "").strip().lower()
    if not ref_sha and sidecar.is_file():
        first_tok = sidecar.read_text(encoding="utf-8").strip().split()[0]
        ref_sha = first_tok.lower()
    if not ref_sha:
        raise ProvisionError(
            "Backup SHA-256 verification missing: pass --backup-sha256 or provide <backup>.sha256"
        )
    if actual_sha != ref_sha:
        raise ProvisionError("Backup SHA-256 mismatch; refusing to erase board")

    with open(resolved, "rb") as f:
        f.seek(0x1000)
        b_bl = f.read(64)
        f.seek(0x8000)
        b_pt = f.read(64)
        f.seek(0x10000)
        b_app = f.read(64)

    if b_bl != live_probe["bl_head"] or b_pt != live_probe["pt_head"] or b_app != live_probe["app_head"]:
        raise ProvisionError(
            "Backup headers do not match the connected board; refusing to erase"
        )

    return {"path": str(resolved), "size": size, "sha256": actual_sha}


def verify_factory_led_lines(lines: List[str]) -> None:
    """Confirm the unclaimed USB-serial RGB LED sequence ran cleanly and turned off."""
    clean = [_ANSI_RE.sub("", line).strip() for line in lines]
    for line in clean:
        for marker in _CRASH_MARKERS:
            if marker in line:
                raise ProvisionError(f"Factory LED test failed: detected '{marker}'")
        if "FACTORY_LED_TEST REJECTED" in line or "FACTORY_LED_TEST ABORTED" in line:
            raise ProvisionError("Factory LED test was rejected or aborted by board")
    for required in (
        "FACTORY_LED_TEST COLOR=RED",
        "FACTORY_LED_TEST COLOR=GREEN",
        "FACTORY_LED_TEST COLOR=BLUE",
        "FACTORY_LED_TEST DONE",
    ):
        if not any(required in s for s in clean):
            raise ProvisionError(f"Factory LED test incomplete: missing '{required}'")


def parse_boot_lines(lines: List[str]) -> Dict[str, str]:
    """Validate captured boot serial lines strictly in memory (never echoed)."""
    clean_lines = [_ANSI_RE.sub("", line).strip() for line in lines]
    for line in clean_lines:
        for marker in _CRASH_MARKERS:
            if marker in line:
                raise ProvisionError(f"Board boot failed: detected '{marker}'")
        if "Paired mode active" in line:
            raise ProvisionError("Board booted already paired; expected unclaimed factory state")

    banner_match = None
    qr_match = None
    api_ready = False
    for line in clean_lines:
        if "Paired-only /ryvo/v1/* handler registered" in line:
            api_ready = True
        bm = _UNCLAIMED_RE.search(line)
        if bm:
            banner_match = bm
        qm = _PAIR_QR_RE.search(line)
        if qm:
            qr_match = qm

    if not api_ready:
        raise ProvisionError("Boot check failed: paired API handler marker not seen")
    if banner_match is None or qr_match is None:
        raise ProvisionError("Boot check failed: unclaimed setup banner or PAIR_QR not seen")

    b_ssid, b_pw, b_host, b_code_grouped = banner_match.groups()
    qr_uri = qr_match.group(1)
    parsed = urlparse(qr_uri)
    if parsed.scheme != "ryvo" or parsed.netloc != "pair":
        raise ProvisionError("Boot check failed: PAIR_QR has invalid scheme/host")
    qp = parse_qs(parsed.query)
    mode = (qp.get("mode") or [""])[0]
    ver = (qp.get("v") or [""])[0]
    board_id = (qp.get("id") or [""])[0].lower()
    q_ap = (qp.get("ap") or [""])[0]
    q_pw = (qp.get("pw") or [""])[0]
    q_host = (qp.get("host") or [""])[0]
    q_code = (qp.get("code") or [""])[0].upper()

    if ver != "1" or mode != "ap":
        raise ProvisionError("Boot check failed: PAIR_QR version/mode mismatch")
    if len(board_id) != 32 or not re.fullmatch(r"[0-9a-f]{32}", board_id):
        raise ProvisionError("Boot check failed: invalid board_id in PAIR_QR")
    id6 = board_id[:6]
    exp_host = f"ryvo-{id6}.local"
    exp_ssid = f"ryvo-{id6}-setup"
    if q_host != exp_host or b_host != exp_host:
        raise ProvisionError("Boot check failed: hostname does not match board ID")
    if q_ap != exp_ssid or b_ssid != exp_ssid:
        raise ProvisionError("Boot check failed: SoftAP SSID does not match board ID")
    if q_pw != b_pw or len(q_pw) < 12:
        raise ProvisionError("Boot check failed: SoftAP password mismatch or too short")
    b_code = re.sub(r"[^0-9A-Za-z]", "", b_code_grouped).upper()
    if q_code != b_code or len(q_code) != 20:
        raise ProvisionError("Boot check failed: setup code mismatch or invalid length")

    return {
        "mode": mode,
        "board_id": board_id,
        "id6": id6,
        "hostname": q_host,
        "ap_ssid": q_ap,
        "ap_password": q_pw,
        "code": q_code,
        "code_grouped": format_code_grouped(q_code),
        "uri": qr_uri,
    }


def encode_qr_with_dart(uri: str, app_dir: pathlib.Path = APP_DIR) -> Dict[str, Any]:
    """Generate QR matrix JSON using the app's own `package:qr` via stdin."""
    dart_exe = shutil.which("dart") or shutil.which("dart.bat")
    if not dart_exe:
        raise ProvisionError("Dart CLI not found on PATH; cannot run app QR encoder")
    proc = subprocess.run(
        [dart_exe, "run", "tool/factory_qr_helper.dart"],
        input=uri + "\n",
        text=True,
        capture_output=True,
        cwd=str(app_dir),
    )
    if proc.returncode != 0:
        raise ProvisionError("App QR encoder failed")
    try:
        payload = json.loads(proc.stdout.strip())
    except json.JSONDecodeError as exc:
        raise ProvisionError("App QR encoder returned invalid JSON") from exc
    if "rows" not in payload or "size" not in payload or "version" not in payload:
        raise ProvisionError("App QR encoder JSON missing required fields")
    return payload


def _load_font(candidates: Tuple[str, ...], size: int) -> ImageFont.ImageFont:
    for name in candidates:
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default(size=size)


def render_printable_card(
    info: Dict[str, str],
    qr_matrix: Dict[str, Any],
    fw_version: str,
    out_png: pathlib.Path,
    out_html: pathlib.Path,
) -> Tuple[int, int, int, int]:
    """Render an A7 landscape (105x74 mm, 300 DPI) card PNG + print HTML.

    Returns the QR crop box (x0, y0, x1, y1) inside out_png for pixel scanning.
    """
    rows: List[str] = qr_matrix["rows"]
    mod_count = int(qr_matrix["size"])
    quiet = 4
    total_mods = mod_count + quiet * 2

    # Choose crisp integer module size that fits inside left panel (580px max).
    mod_px = max(6, min(10, 560 // total_mods))
    qr_img_px = total_mods * mod_px

    img = Image.new("RGB", (CARD_W_PX, CARD_H_PX), (255, 255, 255))
    draw = ImageDraw.Draw(img)

    # Outer subtle cut-border frame (keeps clean margin for home/office printers).
    draw.rounded_rectangle(
        (18, 18, CARD_W_PX - 19, CARD_H_PX - 19),
        radius=20,
        outline=(198, 194, 186),
        width=3,
    )

    f_brand = _load_font(("arialbd.ttf", "DejaVuSans-Bold.ttf"), 42)
    f_sub = _load_font(("arial.ttf", "DejaVuSans.ttf"), 24)
    f_badge = _load_font(("arialbd.ttf", "DejaVuSans-Bold.ttf"), 22)
    f_head = _load_font(("arialbd.ttf", "DejaVuSans-Bold.ttf"), 26)
    f_body = _load_font(("arial.ttf", "DejaVuSans.ttf"), 23)
    f_label = _load_font(("arial.ttf", "DejaVuSans.ttf"), 20)
    f_mono = _load_font(("consolab.ttf", "consola.ttf", "DejaVuSansMono-Bold.ttf", "DejaVuSansMono.ttf"), 26)
    f_mono_sm = _load_font(("consola.ttf", "DejaVuSansMono.ttf"), 21)
    f_foot = _load_font(("arial.ttf", "DejaVuSans.ttf"), 19)

    # Header band
    draw.text((52, 42), "RYVO", fill=(20, 20, 20), font=f_brand)
    draw.text((196, 54), "Room Controller Setup Card", fill=(86, 82, 76), font=f_sub)
    draw.rounded_rectangle((CARD_W_PX - 198, 46, CARD_W_PX - 52, 88), radius=10, fill=(24, 118, 72))
    draw.text((CARD_W_PX - 168, 55), "PASSED", fill=(255, 255, 255), font=f_badge)
    draw.line((52, 108, CARD_W_PX - 52, 108), fill=(214, 210, 202), width=2)

    # Left: QR code with guaranteed pure-white quiet zone (>= 4 modules).
    qr_x0 = 44
    qr_y0 = 152 + max(0, (580 - qr_img_px) // 2)
    draw.rectangle((qr_x0, qr_y0, qr_x0 + qr_img_px, qr_y0 + qr_img_px), fill=(255, 255, 255))
    for r, row in enumerate(rows):
        for c, ch in enumerate(row):
            if ch == "1":
                mx = qr_x0 + (c + quiet) * mod_px
                my = qr_y0 + (r + quiet) * mod_px
                draw.rectangle((mx, my, mx + mod_px - 1, my + mod_px - 1), fill=(0, 0, 0))
    crop_box = (qr_x0, qr_y0, qr_x0 + qr_img_px, qr_y0 + qr_img_px)
    draw.text((qr_x0 + 28, qr_y0 + qr_img_px + 14), "Scan with the Ryvo Android app", fill=(86, 82, 76), font=f_label)

    # Right: setup steps and manual fallback credentials.
    rx = 610
    ry = 138
    draw.text((rx, ry), "Quick setup", fill=(20, 20, 20), font=f_head)
    ry += 40
    for step in (
        "1. Open Ryvo -> Add device -> Scan QR",
        "2. Join this board's Wi-Fi hotspot",
        "3. Pick your 2.4 GHz home Wi-Fi",
        "4. Name your room and switches",
    ):
        draw.text((rx, ry), step, fill=(44, 42, 39), font=f_body)
        ry += 34

    ry += 18
    draw.line((rx, ry, CARD_W_PX - 52, ry), fill=(214, 210, 202), width=2)
    ry += 20
    draw.text((rx, ry), "Manual fallback", fill=(20, 20, 20), font=f_head)
    ry += 40

    draw.text((rx, ry), "Hotspot", fill=(96, 92, 86), font=f_label)
    ry += 24
    draw.text((rx, ry), info["ap_ssid"], fill=(18, 18, 18), font=f_mono)
    ry += 40

    draw.text((rx, ry), "Hotspot password", fill=(96, 92, 86), font=f_label)
    ry += 24
    draw.text((rx, ry), info["ap_password"], fill=(18, 18, 18), font=f_mono)
    ry += 40

    draw.text((rx, ry), "Setup code", fill=(96, 92, 86), font=f_label)
    ry += 24
    draw.text((rx, ry), info["code_grouped"], fill=(18, 18, 18), font=f_mono)
    ry += 46

    draw.text(
        (rx, ry),
        f"ID: {info['id6']}   Host: {info['hostname']}",
        fill=(70, 68, 64),
        font=f_mono_sm,
    )
    ry += 28
    draw.text(
        (rx, ry),
        f"FW: {fw_version}   Chip: ESP32 rev 3.0+",
        fill=(70, 68, 64),
        font=f_mono_sm,
    )

    # Footer
    draw.line((52, CARD_H_PX - 82, CARD_W_PX - 52, CARD_H_PX - 82), fill=(214, 210, 202), width=2)
    draw.text(
        (52, CARD_H_PX - 62),
        "Keep this card private. Hold BOOT for 10 s to reset Wi-Fi and phones; this card stays valid.",
        fill=(86, 82, 76),
        font=f_foot,
    )

    img.save(out_png, format="PNG", dpi=(300, 300))

    b64 = base64.b64encode(out_png.read_bytes()).decode("ascii")
    title = html.escape(f"Ryvo Setup Card {info['id6']}")
    html_doc = f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>{title}</title>
<style>
  @page {{ size: 105mm 74mm; margin: 0; }}
  html, body {{ margin: 0; padding: 0; background: #fff; }}
  img {{ display: block; width: 105mm; height: 74mm; image-rendering: pixelated; }}
</style>
</head>
<body>
<img alt="{title}" src="data:image/png;base64,{b64}">
</body>
</html>
"""
    out_html.write_text(html_doc, encoding="utf-8")
    return crop_box


def verify_qr_with_app_parser(uri: str, expected: Dict[str, str], app_dir: pathlib.Path = APP_DIR) -> None:
    """Invoke the app's own PairingQrPayload.tryParse via a temp file outside the repo."""
    flutter_exe = shutil.which("flutter") or shutil.which("flutter.bat")
    if not flutter_exe:
        raise ProvisionError("Flutter CLI not found on PATH; cannot run app QR parser check")

    with tempfile.TemporaryDirectory(prefix="ryvo-qr-check-") as td:
        tmp_json = pathlib.Path(td) / "verify.json"
        payload = {
            "uri": uri,
            "expected": {
                "mode": expected["mode"],
                "board_id": expected["board_id"],
                "ap_ssid": expected["ap_ssid"],
                "ap_password": expected["ap_password"],
                "host": expected["hostname"],
                "code": expected["code"],
            },
        }
        tmp_json.write_text(json.dumps(payload), encoding="utf-8")
        env = os.environ.copy()
        env["RYVO_QR_VERIFY_FILE"] = str(tmp_json)
        proc = subprocess.run(
            [flutter_exe, "test", "--no-pub", "tool/verify_qr_parser_test.dart"],
            cwd=str(app_dir),
            env=env,
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            raise ProvisionError("App QR parser check FAILED (PairingQrPayload.tryParse rejected card QR)")


class EsptoolBackend:
    """Hardware backend wrapping esptool 5.x and pyserial."""

    def __init__(self, port: str, baud: int = 460800) -> None:
        self.port = port
        self.baud = baud
        self._esp: Any = None

    def connect(self) -> Dict[str, Any]:
        import esptool.cmds as cmds

        esp = cmds.detect_chip(port=self.port, baud=115200)
        esp = esp.run_stub()
        if self.baud != 115200:
            try:
                esp.change_baud(self.baud)
            except Exception:
                self.baud = 115200
        self._esp = esp
        chip_name = esp.CHIP_NAME
        rev = int(esp.get_chip_revision())
        mac_bytes = esp.read_mac()
        mac = ":".join(f"{b:02X}" for b in mac_bytes)
        flash_size_str = cmds.detect_flash_size(esp) or "4MB"
        flash_bytes = _FLASH_SIZE_MAP.get(flash_size_str.upper(), 4 * 1024 * 1024)
        return {
            "chip_name": chip_name,
            "chip_revision": rev,
            "mac": mac,
            "flash_size_str": flash_size_str,
            "flash_size_bytes": flash_bytes,
        }

    def read_flash(self, address: int, size: int) -> bytes:
        return self._esp.read_flash(address, size)

    def create_backup(self, out_path: pathlib.Path, flash_size_bytes: int) -> str:
        resolved = ensure_outside_repo(out_path, "--backup-out")
        resolved.parent.mkdir(parents=True, exist_ok=True)
        # Always read backups at 115200 for rock-solid serial reliability.
        self._esp.change_baud(115200)
        blob = self._esp.read_flash(0x0, flash_size_bytes)
        if len(blob) != flash_size_bytes:
            raise ProvisionError("Full flash backup read was incomplete")
        resolved.write_bytes(blob)
        sha = hashlib.sha256(blob).hexdigest().lower()
        pathlib.Path(str(resolved) + ".sha256").write_text(f"{sha}  {resolved.name}\n", encoding="utf-8")
        return sha

    def erase_and_flash(
        self,
        flash_plan: Dict[str, Any],
        signed_app_path: pathlib.Path,
    ) -> None:
        import esptool.cmds as cmds

        cmds.erase_flash(self._esp)
        images: List[Tuple[int, pathlib.Path]] = [
            flash_plan["bootloader"],
            flash_plan["partitions"],
            flash_plan["otadata"],
            (flash_plan["app"][0], signed_app_path),
        ]
        # Disconnect stub session cleanly, then invoke esptool write-flash with verify.
        try:
            self._esp._port.close()
        except Exception:
            pass
        self._esp = None

        cmd = [
            sys.executable,
            "-m",
            "esptool",
            "--chip",
            "esp32",
            "--port",
            self.port,
            "--baud",
            str(self.baud),
            "--after",
            "no-reset",
            "write-flash",
            "--flash-mode",
            flash_plan["flash_mode"],
            "--flash-freq",
            flash_plan["flash_freq"],
            "--flash-size",
            flash_plan["flash_size"],
        ]
        for off, path in images:
            cmd.append(hex(off))
            cmd.append(str(path))
        proc = subprocess.run(cmd, capture_output=True, text=True)
        if proc.returncode != 0:
            raise ProvisionError("esptool write-flash failed")

        # esptool 5.x removed --verify from write-flash; run explicit verify-flash.
        vcmd = [
            sys.executable,
            "-m",
            "esptool",
            "--chip",
            "esp32",
            "--port",
            self.port,
            "--baud",
            str(self.baud),
            "verify-flash",
            "--flash-mode",
            flash_plan["flash_mode"],
            "--flash-freq",
            flash_plan["flash_freq"],
            "--flash-size",
            flash_plan["flash_size"],
        ]
        for off, path in images:
            vcmd.append(hex(off))
            vcmd.append(str(path))
        vproc = subprocess.run(vcmd, capture_output=True, text=True)
        if vproc.returncode != 0:
            raise ProvisionError("esptool verify-flash failed")

    def capture_boot_lines(self, timeout_s: float = 45.0) -> List[str]:
        import serial

        lines: List[str] = []
        deadline = time.monotonic() + timeout_s
        with serial.Serial(self.port, 115200, timeout=0.5) as ser:
            # Clean hardware reset so we catch the complete unclaimed banner.
            ser.dtr = False
            ser.rts = True
            time.sleep(0.1)
            ser.rts = False
            while time.monotonic() < deadline:
                raw = ser.readline()
                if not raw:
                    continue
                line = raw.decode("utf-8", errors="replace").strip()
                if line:
                    lines.append(line)
                # Stop early once both markers and API handler line are captured.
                has_api = any("Paired-only /ryvo/v1/* handler registered" in s for s in lines)
                has_banner = any(_UNCLAIMED_RE.search(s) for s in lines)
                has_qr = any(_PAIR_QR_RE.search(s) for s in lines)
                if has_api and has_banner and has_qr:
                    break
        return lines

    def run_factory_led_test(self, id6: str, timeout_s: float = 15.0) -> List[str]:
        import serial

        lines: List[str] = []
        deadline = time.monotonic() + timeout_s
        ser = serial.Serial()
        ser.port = self.port
        ser.baudrate = 115200
        ser.timeout = 0.5
        # Keep DTR/RTS deasserted so opening the port does not reset the ESP32.
        ser.dtr = False
        ser.rts = False
        ser.open()
        try:
            ser.reset_input_buffer()
            ser.write(f"RYVO_FACTORY_LED_TEST {id6}\n".encode("ascii"))
            ser.flush()
            while time.monotonic() < deadline:
                raw = ser.readline()
                if not raw:
                    continue
                line = raw.decode("utf-8", errors="replace").strip()
                if line:
                    lines.append(line)
                if "FACTORY_LED_TEST DONE" in line or "FACTORY_LED_TEST REJECTED" in line or "FACTORY_LED_TEST ABORTED" in line:
                    break
        finally:
            ser.close()
        return lines

    def close(self) -> None:
        if self._esp is not None:
            try:
                self._esp._port.close()
            except Exception:
                pass
            self._esp = None


def _prompt(text: str, input_fn=input) -> str:
    try:
        return input_fn(text).strip()
    except EOFError:
        return ""


def run_provision(
    args: argparse.Namespace,
    backend: Optional[Any] = None,
    input_fn=input,
    qr_encoder=encode_qr_with_dart,
    app_parser_check=verify_qr_with_app_parser,
    repo_root: pathlib.Path = REPO_ROOT,
) -> Dict[str, Any]:
    """Execute dry-run or full factory provisioning with strict safety gates."""
    build_dir = pathlib.Path(args.build_dir).expanduser().resolve()
    pub_key = pathlib.Path(args.pub_key).expanduser().resolve()
    key_path = pathlib.Path(args.key).expanduser().resolve() if args.key else None
    out_dir = pathlib.Path(args.out_dir).expanduser().resolve() if args.out_dir else None
    backup_file = pathlib.Path(args.backup_file).expanduser().resolve() if args.backup_file else None
    backup_out = pathlib.Path(args.backup_out).expanduser().resolve() if args.backup_out else None
    app_override = pathlib.Path(args.app_bin).expanduser().resolve() if args.app_bin else None
    secrets_yaml = (
        pathlib.Path(args.check_no_secrets_from).expanduser().resolve()
        if args.check_no_secrets_from
        else DEFAULT_SECRETS_YAML
    )

    if key_path is not None:
        ensure_outside_repo(key_path, "--key", repo_root=repo_root)
    if out_dir is not None:
        ensure_outside_repo(out_dir, "--out-dir", repo_root=repo_root)
    if backup_file is not None:
        ensure_outside_repo(backup_file, "--backup-file", repo_root=repo_root)
    if backup_out is not None:
        ensure_outside_repo(backup_out, "--backup-out", repo_root=repo_root)

    flash_plan = load_flash_plan(build_dir, app_bin_override=app_override)
    app_desc = parse_app_desc(flash_plan["app"][1])
    defines_meta = read_esphome_defines(build_dir)
    project_name = defines_meta.get("project_name") or app_desc["project_name"]
    fw_version = defines_meta.get("version") or app_desc["version"]

    summary: Dict[str, Any] = {
        "mode": "execute" if args.execute else "dry-run",
        "project_name": project_name,
        "fw_version": fw_version,
        "signed_verified": False,
        "erased": False,
        "flashed_verified": False,
        "boot_check": "skipped",
        "relay_off_check": "skipped",
        "led_check": "skipped",
        "qr_scan_check": "skipped",
        "app_parser_check": "skipped",
        "card_png": None,
        "card_html": None,
    }

    if args.execute:
        if key_path is None:
            raise ProvisionError("--key is required with --execute (refusing unsigned firmware)")
        if out_dir is None:
            raise ProvisionError("--out-dir is required with --execute (must be outside the repo)")
        if not args.port and backend is None:
            raise ProvisionError("--port is required with --execute")

    with tempfile.TemporaryDirectory(prefix="ryvo-factory-") as workdir_str:
        workdir = pathlib.Path(workdir_str)

        # Always sign + verify BEFORE touching hardware (in dry-run too if --key given).
        signed_info: Optional[Dict[str, Any]] = None
        if key_path is not None:
            signed_info = sign_and_verify_app(
                flash_plan["app"][1],
                key_path,
                pub_key,
                workdir,
                secrets_yaml=secrets_yaml if secrets_yaml.is_file() else None,
            )
            summary["signed_verified"] = True
            summary["signed_size"] = signed_info["size"]
            summary["signed_sha256"] = signed_info["sha256"]
        elif args.execute:
            raise ProvisionError("Signing key required before flashing")

        own_backend = False
        active_backend = backend
        if active_backend is None and args.port:
            active_backend = EsptoolBackend(args.port, baud=args.baud)
            own_backend = True

        try:
            chip_info: Optional[Dict[str, Any]] = None
            live_probe: Optional[Dict[str, Any]] = None
            if active_backend is not None:
                chip_info = active_backend.connect()
                chip_name = str(chip_info["chip_name"])
                chip_rev = int(chip_info["chip_revision"])
                mac = normalize_mac(str(chip_info["mac"]))
                if not mac:
                    raise ProvisionError("Could not read valid board MAC address")
                summary["chip_name"] = chip_name
                summary["chip_revision"] = f"{chip_rev // 100}.{chip_rev % 100}"
                summary["mac"] = mac
                summary["flash_size_bytes"] = int(chip_info["flash_size_bytes"])

                if chip_name.upper() != "ESP32":
                    raise ProvisionError(f"Unsupported chip '{chip_name}': expected ESP32")
                if chip_rev < MIN_CHIP_REVISION:
                    raise ProvisionError(
                        f"Refusing ESP32 chip revision {chip_rev // 100}.{chip_rev % 100} (minimum required: 3.0)"
                    )

                live_probe = probe_board_existing_state(active_backend)
                summary["already_set_up"] = bool(live_probe["already_set_up"])
                summary["has_app"] = bool(live_probe["has_app"])
                summary["nvs_used_bytes"] = int(live_probe["nvs_used_bytes"])
                summary["legacy_nvs_used_bytes"] = int(live_probe["legacy_nvs_used_bytes"])

            if not args.execute:
                return summary

            assert active_backend is not None and chip_info is not None and live_probe is not None
            assert signed_info is not None and out_dir is not None

            mac = summary["mac"]
            flash_size_bytes = summary["flash_size_bytes"]

            # Gate 1: operator must type exact board MAC before ANY erase.
            typed_mac = normalize_mac(
                _prompt(f"Type the board's exact MAC address ({mac}) to confirm erasing and flashing: ", input_fn)
            )
            if typed_mac != mac:
                raise ProvisionError("MAC confirmation did not match; aborting with no changes made")

            # Gate 2: if already set up, require verified full backup + second confirmation.
            verified_backup: Optional[Dict[str, Any]] = None
            if live_probe["already_set_up"]:
                if backup_file is None and backup_out is None:
                    raise ProvisionError(
                        "Board is already set up; refusing to erase without --backup-file or --backup-out"
                    )
                if backup_file is None and backup_out is not None:
                    b_sha = active_backend.create_backup(backup_out, flash_size_bytes)
                    backup_file = backup_out
                    args.backup_sha256 = b_sha
                assert backup_file is not None
                verified_backup = verify_backup_file(
                    backup_file,
                    flash_size_bytes,
                    live_probe,
                    expected_sha256=args.backup_sha256,
                )
                summary["backup_verified"] = True
                summary["backup_sha256"] = verified_backup["sha256"]

                expected_phrase = f"ERASE EXISTING {mac}"
                print(
                    f"WARNING: Board {mac} already contains firmware/data. "
                    f"Verified backup: {verified_backup['path']} (sha256 {verified_backup['sha256'][:12]}...)"
                )
                typed_second = _prompt(
                    f"Type '{expected_phrase}' to confirm erasing this existing board: ",
                    input_fn,
                )
                if typed_second.upper() != expected_phrase:
                    raise ProvisionError("Second confirmation did not match; aborting with no changes made")

            # Erase + flash signed & verified image.
            active_backend.erase_and_flash(flash_plan, signed_info["signed_path"])
            summary["erased"] = True
            summary["flashed_verified"] = True

            # Boot verification strictly in memory (never echo or save raw serial logs).
            boot_lines = active_backend.capture_boot_lines(timeout_s=args.boot_timeout)
            try:
                pair_info = parse_boot_lines(boot_lines)
            finally:
                boot_lines.clear()

            summary["boot_check"] = "PASS"
            summary["board_id6"] = pair_info["id6"]
            summary["hostname"] = pair_info["hostname"]
            summary["ap_ssid"] = pair_info["ap_ssid"]

            # Gate 3: mandatory relay-OFF visual/audible check.
            relay_ans = _prompt(
                "Check all 8 relays stayed OFF during boot and setup. Type 'OFF' to confirm: ",
                input_fn,
            )
            if relay_ans != "OFF":
                summary["relay_off_check"] = "FAIL"
                raise ProvisionError("Relay-OFF check was not confirmed; no PASSED card generated")
            summary["relay_off_check"] = "PASS"

            # Gate 4: trigger factory-only unclaimed USB-serial RGB LED test (no relays switched),
            # verify sequence in memory, then require operator confirmation by eye.
            print(
                "Starting factory-only LED test on GPIO13 (all 8 LEDs: Red -> Green -> Blue -> Off, no relays switched)..."
            )
            led_lines = active_backend.run_factory_led_test(pair_info["id6"])
            try:
                verify_factory_led_lines(led_lines)
            finally:
                led_lines.clear()
            led_ans = _prompt(
                "Confirm all 8 LEDs lit cleanly in Red, Green, and Blue, then turned Off (no dead, stuck, or swapped LED). "
                "Type 'PASS' to confirm by eye: ",
                input_fn,
            )
            if led_ans != "PASS":
                summary["led_check"] = "FAIL"
                raise ProvisionError("8-LED visual check was not confirmed; no PASSED card generated")
            summary["led_check"] = "PASS"

            # Generate card in temporary directory first; never publish until QR checks pass.
            qr_matrix = qr_encoder(pair_info["uri"])
            tmp_png = workdir / "card.png"
            tmp_html = workdir / "card.html"
            crop_box = render_printable_card(
                pair_info,
                qr_matrix,
                fw_version,
                tmp_png,
                tmp_html,
            )

            # Scan the ACTUAL rendered card PNG pixels back via ISO/IEC 18004 decoder.
            decoded = qr_verify.decode_qr_png(str(tmp_png), crop_box=crop_box)
            if decoded["text"] != pair_info["uri"]:
                raise ProvisionError("Rendered card QR pixel scan did not match PAIR_QR")
            summary["qr_scan_check"] = (
                f"PASS (v{decoded['version']} ECC-{decoded['ecc']} {decoded['module_px']}px/mod)"
            )

            # Verify decoded URI parses cleanly with the app's own PairingQrPayload.tryParse.
            app_parser_check(str(decoded["text"]), pair_info)
            summary["app_parser_check"] = "PASS"

            # All checks passed: move card to external output directory + append non-secret log.
            out_dir.mkdir(parents=True, exist_ok=True)
            stem = f"ryvo-card-{pair_info['id6']}"
            final_png = out_dir / f"{stem}.png"
            final_html = out_dir / f"{stem}.html"
            shutil.move(str(tmp_png), str(final_png))
            shutil.move(str(tmp_html), str(final_html))
            summary["card_png"] = str(final_png)
            summary["card_html"] = str(final_html)

            audit_record = {
                "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                "status": "PASS",
                "mac": mac,
                "chip_name": summary["chip_name"],
                "chip_revision": summary["chip_revision"],
                "board_id6": pair_info["id6"],
                "hostname": pair_info["hostname"],
                "ap_ssid": pair_info["ap_ssid"],
                "fw_version": fw_version,
                "fw_sha256": signed_info["sha256"],
                "backup_verified": bool(summary.get("backup_verified", False)),
                "relay_off_check": "PASS",
                "led_check": "PASS",
                "qr_scan_check": summary["qr_scan_check"],
                "app_parser_check": "PASS",
                "card_png": final_png.name,
                "card_html": final_html.name,
            }
            audit_path = out_dir / "provision-log.jsonl"
            with open(audit_path, "a", encoding="utf-8") as f:
                f.write(json.dumps(audit_record) + "\n")
            return summary
        finally:
            if own_backend and active_backend is not None:
                active_backend.close()


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="Ryvo factory provisioning tool (defaults to dry run).")
    p.add_argument("--port", default=None, help="Serial port (e.g. COM5 or /dev/ttyUSB0)")
    p.add_argument("--baud", type=int, default=460800, help="Flashing baud rate (default 460800)")
    p.add_argument("--build-dir", default=str(DEFAULT_BUILD_DIR), help="PlatformIO build dir containing flasher_args.json")
    p.add_argument("--app-bin", default=None, help="Optional override for unsigned app firmware.bin")
    p.add_argument("--key", default=None, help="RSA-3072 private signing key PEM (MUST be outside repo)")
    p.add_argument("--pub-key", default=str(DEFAULT_PUB_KEY), help="Public verification key PEM")
    p.add_argument("--check-no-secrets-from", default=None, help="Optional secrets.yaml to scan binary against")
    p.add_argument("--out-dir", default=None, help="Customer card output dir (MUST be outside repo)")
    p.add_argument("--backup-file", default=None, help="Verified full flash backup path (outside repo)")
    p.add_argument("--backup-sha256", default=None, help="Expected SHA-256 of --backup-file (or use <file>.sha256)")
    p.add_argument("--backup-out", default=None, help="Read and verify a fresh full flash backup to this path (outside repo)")
    p.add_argument("--boot-timeout", type=float, default=45.0, help="Seconds to wait for unclaimed boot banner")
    p.add_argument("--execute", action="store_true", help="Actually erase, flash, test, and generate card (default is dry run)")
    return p


def main(argv: Optional[List[str]] = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        summary = run_provision(args)
    except ProvisionError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    print(json.dumps(summary, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
