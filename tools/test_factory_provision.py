"""Comprehensive tests for Stage 4 factory provisioning tool & QR verifier.

Uses a simulated ESP32 backend (never touches serial ports, never erases or
flashes hardware), a throwaway RSA-3072 keypair, the real Dart `package:qr`
encoder, the pixel-level ISO/IEC 18004 decoder, and the app's own
`PairingQrPayload.tryParse` Dart parser.

Run from repo root:
    .venv/Scripts/python.exe tools/test_factory_provision.py
"""

from __future__ import annotations

import hashlib
import io
import json
import os
import pathlib
import struct
import subprocess
import sys
import tempfile
from contextlib import redirect_stderr, redirect_stdout
from typing import Any, Dict, List, Optional

from PIL import Image

REPO = pathlib.Path(__file__).resolve().parent.parent
TOOLS = REPO / "tools"
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

import factory_provision as fp  # noqa: E402
import qr_verify  # noqa: E402

PASS = 0


def check(name: str, cond: bool, detail: str = "") -> None:
    global PASS
    if not cond:
        raise SystemExit(f"FAIL: {name} {detail}")
    PASS += 1
    print(f"PASS  {name}")


def make_fake_app_bin(path: pathlib.Path, project: str = "ryvo.room1", version: str = "1.1.0") -> None:
    # Minimal valid 4 KB ESP32 app header + esp_app_desc_t at offset 32.
    buf = bytearray(4096)
    buf[0] = 0xE9
    struct.pack_into("<III", buf, 32, fp.ESP_APP_DESC_MAGIC, 0, 0)
    ver_b = version.encode("utf-8")[:31]
    proj_b = project.encode("utf-8")[:31]
    buf[32 + 16 : 32 + 16 + len(ver_b)] = ver_b
    buf[32 + 48 : 32 + 48 + len(proj_b)] = proj_b
    path.write_bytes(bytes(buf))


def make_fake_build_dir(root: pathlib.Path) -> pathlib.Path:
    root.mkdir(parents=True, exist_ok=True)
    (root / "bootloader.bin").write_bytes(b"\xE9" + b"\x00" * 511)
    pt = bytearray(0x1000)
    # Minimal partition table matching room1 layout (nvs at 0x390000).
    pt[0:32] = struct.pack("<2sBBII16sI", b"\xaa\x50", 1, 0, 0x9000, 0x2000, b"otadata", 0)
    pt[32:64] = struct.pack("<2sBBII16sI", b"\xaa\x50", 0, 0x10, 0x10000, 0x1C0000, b"app0", 0)
    pt[64:96] = struct.pack("<2sBBII16sI", b"\xaa\x50", 1, 2, 0x390000, 0x70000, b"nvs", 0)
    (root / "partitions.bin").write_bytes(bytes(pt))
    (root / "ota_data_initial.bin").write_bytes(b"\xFF" * 0x2000)
    make_fake_app_bin(root / "firmware.bin")
    make_fake_app_bin(root / "firmware.factory.bin")
    flasher_args = {
        "flash_settings": {"flash_mode": "dio", "flash_freq": "40m", "flash_size": "keep"},
        "bootloader": {"offset": "0x1000", "file": "bootloader.bin"},
        "partition-table": {"offset": "0x8000", "file": "partitions.bin"},
        "otadata": {"offset": "0x9000", "file": "ota_data_initial.bin"},
        "app": {"offset": "0x10000", "file": "firmware.bin"},
    }
    (root / "flasher_args.json").write_text(json.dumps(flasher_args), encoding="utf-8")
    return root


def make_boot_lines(
    board_id: str = "a1b2c3d4e5f60123456789abcdef0123",
    ap_pw: str = "TestApPw98765432",
    code: str = "0123456789ABCDEFGHJK",
    paired_already: bool = False,
    crash: bool = False,
) -> List[str]:
    id6 = board_id[:6]
    host = f"ryvo-{id6}.local"
    ssid = f"ryvo-{id6}-setup"
    grouped = fp.format_code_grouped(code)
    lines = [
        "\x1b[0;32m[I][ryvo_api:240]: Paired-only /ryvo/v1/* handler registered (web control page removed)\x1b[0m",
    ]
    if crash:
        lines.append("Guru Meditation Error: Core 0 panic'ed (LoadProhibited)")
    if paired_already:
        lines.append(f"[I][ryvo_pairing:583]: Paired mode active (1 paired phone(s), board_id={board_id}, host={host})")
    else:
        lines.append(f"\x1b[0;32m[I][ryvo_pairing:1582]: UNCLAIMED SETUP AP SSID={ssid} AP_PW={ap_pw} HOST={host} CODE={grouped}\x1b[0m")
        lines.append(
            f"\x1b[0;32m[I][ryvo_pairing:1584]: PAIR_QR=ryvo://pair?v=1&mode=ap&id={board_id}&ap={ssid}&pw={ap_pw}&host={host}&code={code}\x1b[0m"
        )
    return lines


class FakeBoard:
    def __init__(
        self,
        mac: str = "AA:BB:CC:DD:EE:01",
        chip_name: str = "ESP32",
        chip_rev: int = 301,
        flash_size: int = 4 * 1024 * 1024,
        blank: bool = True,
        boot_lines: Optional[List[str]] = None,
        add_nvs_marker: bool = False,
    ) -> None:
        self.mac = mac
        self.chip_name = chip_name
        self.chip_rev = chip_rev
        self.flash_size = flash_size
        self.flash = bytearray(b"\xFF" * flash_size)
        if not blank:
            self.flash[0x1000] = 0xE9
            self.flash[0x8000:0x8002] = b"\xaa\x50"
            self.flash[0x8000:0x8020] = struct.pack("<2sBBII16sI", b"\xaa\x50", 1, 2, 0x390000, 0x70000, b"nvs", 0)
            self.flash[0x10000] = 0xE9
            self.flash[0x390000:0x390010] = b"RYID" + b"\x11" * 12 if add_nvs_marker else b"\x00" * 16
        self.boot_lines = boot_lines if boot_lines is not None else make_boot_lines()
        self.erased = False
        self.flashed_offsets: List[int] = []
        self.signed_app_bytes: bytes = b""

    def connect(self) -> Dict[str, Any]:
        return {
            "chip_name": self.chip_name,
            "chip_revision": self.chip_rev,
            "mac": self.mac,
            "flash_size_str": "4MB",
            "flash_size_bytes": self.flash_size,
        }

    def read_flash(self, address: int, size: int) -> bytes:
        return bytes(self.flash[address : address + size])

    def create_backup(self, out_path: pathlib.Path, flash_size_bytes: int) -> str:
        resolved = fp.ensure_outside_repo(out_path, "--backup-out")
        blob = bytes(self.flash[:flash_size_bytes])
        resolved.write_bytes(blob)
        sha = hashlib.sha256(blob).hexdigest().lower()
        pathlib.Path(str(resolved) + ".sha256").write_text(f"{sha}  {resolved.name}\n", encoding="utf-8")
        return sha

    def erase_and_flash(self, flash_plan: Dict[str, Any], signed_app_path: pathlib.Path) -> None:
        self.erased = True
        self.flashed_offsets = [
            flash_plan["bootloader"][0],
            flash_plan["partitions"][0],
            flash_plan["otadata"][0],
            flash_plan["app"][0],
        ]
        self.signed_app_bytes = signed_app_path.read_bytes()

    def capture_boot_lines(self, timeout_s: float = 45.0) -> List[str]:
        return list(self.boot_lines)

    def run_factory_led_test(self, id6: str, timeout_s: float = 12.0) -> List[str]:
        return [
            "[I][ryvo_factory_led:128]: FACTORY_LED_TEST COLOR=RED",
            "[I][ryvo_factory_led:55]: FACTORY_LED_TEST COLOR=GREEN",
            "[I][ryvo_factory_led:59]: FACTORY_LED_TEST COLOR=BLUE",
            "[I][ryvo_factory_led:66]: FACTORY_LED_TEST DONE",
        ]

    def close(self) -> None:
        pass


def make_args(argv: List[str]):
    return fp.build_parser().parse_args(argv)


def run_expect_fail(args, backend, answers: List[str], secret_tokens: List[str] = ()) -> str:
    it = iter(answers)
    buf_out, buf_err = io.StringIO(), io.StringIO()
    failed = False
    msg = ""
    with redirect_stdout(buf_out), redirect_stderr(buf_err):
        try:
            fp.run_provision(args, backend=backend, input_fn=lambda _: next(it, ""))
        except fp.ProvisionError as exc:
            failed = True
            msg = str(exc)
    combined = msg + "\n" + buf_out.getvalue() + "\n" + buf_err.getvalue()
    for tok in secret_tokens:
        if tok and tok in combined:
            raise SystemExit(f"FAIL: leaked sensitive token in error/output!")
    if not failed:
        raise SystemExit(f"FAIL: expected ProvisionError but succeeded: {buf_out.getvalue()}")
    return msg


with tempfile.TemporaryDirectory(prefix="ryvo-s4-test-") as td:
    tmp = pathlib.Path(td)
    build_dir = make_fake_build_dir(tmp / "build")
    key = tmp / "test-key.pem"
    pub = tmp / "test-pub.pem"
    wrong_pub = tmp / "wrong-pub.pem"
    wrong_key = tmp / "wrong-key.pem"
    subprocess.run(
        [sys.executable, "-m", "espsecure", "generate-signing-key", "--version", "2", "--scheme", "rsa3072", str(key)],
        check=True, capture_output=True,
    )
    subprocess.run(
        [sys.executable, "-m", "espsecure", "extract-public-key", "--version", "2", "--keyfile", str(key), str(pub)],
        check=True, capture_output=True,
    )
    subprocess.run(
        [sys.executable, "-m", "espsecure", "generate-signing-key", "--version", "2", "--scheme", "rsa3072", str(wrong_key)],
        check=True, capture_output=True,
    )
    subprocess.run(
        [sys.executable, "-m", "espsecure", "extract-public-key", "--version", "2", "--keyfile", str(wrong_key), str(wrong_pub)],
        check=True, capture_output=True,
    )

    # 1. Default is dry-run: never erases or flashes even with a blank board.
    board = FakeBoard()
    out_dir = tmp / "cards-dry"
    res = fp.run_provision(
        make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub), "--out-dir", str(out_dir)]),
        backend=board,
    )
    check("default is dry-run with zero erase/flash",
          res["mode"] == "dry-run" and res["signed_verified"] is True and not board.erased and not out_dir.exists())

    # 2. Refuses chip revisions below 3.0.
    for old_rev in (0, 100, 200, 201):
        old_board = FakeBoard(chip_rev=old_rev)
        msg = run_expect_fail(
            make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub), "--out-dir", str(tmp / "c")]),
            old_board,
            [],
        )
        check(f"refuses chip rev {old_rev // 100}.{old_rev % 100}", "3.0" in msg and not old_board.erased)

    # 3. Refuses key, out-dir, and backup inside the git repo.
    repo_key = REPO / "tools" / "fake-key.pem"
    repo_out = REPO / "dist"
    repo_bak = REPO / "backup.bin"
    check("refuses --key inside repo", "inside the git repository" in run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--key", str(repo_key), "--pub-key", str(pub)]), None, []))
    check("refuses --out-dir inside repo", "inside the git repository" in run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--out-dir", str(repo_out)]), None, []))
    check("refuses --backup-file inside repo", "inside the git repository" in run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--backup-file", str(repo_bak)]), None, []))

    # 4. Refuses unsigned factory binary and mismatched public key before erase.
    b_fac = FakeBoard()
    msg = run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--app-bin", str(build_dir / "firmware.factory.bin"),
                   "--key", str(key), "--pub-key", str(pub), "--out-dir", str(tmp / "c1"), "--execute"]),
        b_fac, ["AA:BB:CC:DD:EE:01"],
    )
    check("refuses factory binary", "factory" in msg.lower() and not b_fac.erased)

    b_sig = FakeBoard()
    msg = run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(wrong_pub),
                   "--out-dir", str(tmp / "c2"), "--execute"]),
        b_sig, ["AA:BB:CC:DD:EE:01"],
    )
    check("refuses mismatched pub-key before erase", "verification failed" in msg.lower() and not b_sig.erased)

    # 5. Secret-leak check blocks binary containing a secret without printing it.
    secret_val = "SecretWifiPassword99999"
    sec_file = tmp / "secrets.yaml"
    sec_file.write_text(f'wifi_password: "{secret_val}"\n', encoding="utf-8")
    leaky_app = tmp / "leaky.bin"
    make_fake_app_bin(leaky_app)
    data = bytearray(leaky_app.read_bytes())
    data[1000 : 1000 + len(secret_val)] = secret_val.encode("utf-8")
    leaky_app.write_bytes(bytes(data))
    b_leak = FakeBoard()
    msg = run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--app-bin", str(leaky_app),
                   "--key", str(key), "--pub-key", str(pub), "--check-no-secrets-from", str(sec_file),
                   "--out-dir", str(tmp / "c3"), "--execute"]),
        b_leak, ["AA:BB:CC:DD:EE:01"], secret_tokens=[secret_val],
    )
    check("secret-leak check fails cleanly without printing value", "wifi_password" in msg and not b_leak.erased)

    # 6. MAC typing gate required even on a blank board.
    b_mac = FakeBoard()
    msg = run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub),
                   "--out-dir", str(tmp / "c4"), "--execute"]),
        b_mac, ["AA:BB:CC:DD:EE:99"],
    )
    check("wrong MAC blocks erase on blank board", "mac confirmation" in msg.lower() and not b_mac.erased)

    b_eof = FakeBoard()
    msg = run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub),
                   "--out-dir", str(tmp / "c5"), "--execute"]),
        b_eof, [],
    )
    check("EOF MAC blocks erase", "mac confirmation" in msg.lower() and not b_eof.erased)

    # 7. Already-set-up board requires verified backup AND second confirmation.
    used_board = FakeBoard(blank=False, add_nvs_marker=True)
    msg = run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub),
                   "--out-dir", str(tmp / "c6"), "--execute"]),
        used_board, ["AA:BB:CC:DD:EE:01"],
    )
    check("already-set-up board blocks erase without backup", "already set up" in msg.lower() and not used_board.erased)

    bak_path = tmp / "board-backup.bin"
    bak_bytes = bytes(used_board.flash)
    bak_path.write_bytes(bak_bytes)
    bak_sha = hashlib.sha256(bak_bytes).hexdigest()
    pathlib.Path(str(bak_path) + ".sha256").write_text(f"{bak_sha}  {bak_path.name}\n", encoding="utf-8")

    # Tampered backup SHA-256 rejected.
    msg = run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub),
                   "--backup-file", str(bak_path), "--backup-sha256", "0" * 64,
                   "--out-dir", str(tmp / "c7"), "--execute"]),
        used_board, ["AA:BB:CC:DD:EE:01", "ERASE EXISTING AA:BB:CC:DD:EE:01"],
    )
    check("mismatched backup SHA-256 rejected", "sha-256 mismatch" in msg.lower() and not used_board.erased)

    # Wrong second confirmation rejected even with valid backup.
    msg = run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub),
                   "--backup-file", str(bak_path), "--out-dir", str(tmp / "c8"), "--execute"]),
        used_board, ["AA:BB:CC:DD:EE:01", "YES"],
    )
    check("missing second confirmation blocks erase on existing board",
          "second confirmation" in msg.lower() and not used_board.erased)

    # 8. Boot marker failures never leak pairing secrets or serial logs.
    secret_pw = "TestApPw98765432"
    secret_code = "0123456789ABCDEFGHJK"
    b_crash = FakeBoard(boot_lines=make_boot_lines(crash=True))
    msg = run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub),
                   "--out-dir", str(tmp / "c9"), "--execute"]),
        b_crash, ["AA:BB:CC:DD:EE:01", "OFF", "PASS"],
        secret_tokens=[secret_pw, secret_code, "PAIR_QR="],
    )
    check("crash during boot stops with no card", "guru meditation" in msg.lower() and not (tmp / "c9").exists())

    b_paired = FakeBoard(boot_lines=make_boot_lines(paired_already=True))
    msg = run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub),
                   "--out-dir", str(tmp / "c10"), "--execute"]),
        b_paired, ["AA:BB:CC:DD:EE:01", "OFF", "PASS"],
    )
    check("already-paired boot state stops with no card", "already paired" in msg.lower() and not (tmp / "c10").exists())

    # 9. LED and relay-OFF confirmation gates refuse shortcuts ('yes', 'y', EOF).
    for bad_led in ("yes", "y", "ok", ""):
        b_led = FakeBoard()
        out_led = tmp / f"cards-led-{bad_led or 'eof'}"
        msg = run_expect_fail(
            make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub),
                       "--out-dir", str(out_led), "--execute"]),
            b_led, ["AA:BB:CC:DD:EE:01", "OFF", bad_led],
            secret_tokens=[secret_pw, secret_code, "PAIR_QR="],
        )
        check(f"LED gate rejects '{bad_led}' and emits no card",
              "8-led" in msg.lower() and not out_led.exists())

    b_rel = FakeBoard()
    out_rel = tmp / "cards-rel"
    msg = run_expect_fail(
        make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub),
                   "--out-dir", str(out_rel), "--execute"]),
        b_rel, ["AA:BB:CC:DD:EE:01", "ON", "PASS"],
        secret_tokens=[secret_pw, secret_code, "PAIR_QR="],
    )
    check("relay-OFF gate rejects non-OFF and emits no card",
          "relay-off" in msg.lower() and not out_rel.exists())

    # 10. Full happy path on blank board: real Dart QR encoder, real pixel scan,
    # real app PairingQrPayload.tryParse, zero secret leakage.
    happy_board = FakeBoard()
    out_happy = tmp / "cards-happy"
    buf_out, buf_err = io.StringIO(), io.StringIO()
    with redirect_stdout(buf_out), redirect_stderr(buf_err):
        summary = fp.run_provision(
            make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub),
                       "--out-dir", str(out_happy), "--execute"]),
            backend=happy_board,
            input_fn=lambda p: {"MAC": "aabbccddee01", "OFF": "OFF", "PASS": "PASS"}[
                "MAC" if "MAC" in p else ("OFF" if "'OFF'" in p else "PASS")
            ],
        )
    check("happy path flashed exact partition offsets",
          happy_board.flashed_offsets == [0x1000, 0x8000, 0x9000, 0x10000])
    check("happy path signed app is sector-aligned",
          len(happy_board.signed_app_bytes) > 4096 and len(happy_board.signed_app_bytes) % 4096 == 0)
    check("happy path passed all checks",
          summary["boot_check"] == "PASS"
          and summary["relay_off_check"] == "PASS"
          and summary["led_check"] == "PASS"
          and summary["qr_scan_check"].startswith("PASS")
          and summary["app_parser_check"] == "PASS")

    card_png = pathlib.Path(summary["card_png"])
    card_html = pathlib.Path(summary["card_html"])
    log_path = out_happy / "provision-log.jsonl"
    with Image.open(card_png) as ci:
        check("card PNG is A7 300 DPI (1240x874)", ci.size == (1240, 874))
    check("card HTML is single small sheet with @page 105mm 74mm",
          card_html.is_file() and "105mm 74mm" in card_html.read_text(encoding="utf-8"))

    # Confirm zero secrets leaked into summary, stdout, stderr, or audit log.
    text_blob = json.dumps(summary) + buf_out.getvalue() + buf_err.getvalue() + log_path.read_text(encoding="utf-8")
    for tok in (secret_pw, secret_code, "0123-4567-89AB", "PAIR_QR=", "ryvo://pair?"):
        check(f"no secret leaked ({tok[:6]}...)", tok not in text_blob)

    # 11. Tampered QR pixels caught by qr_verify (breaks RS syndromes).
    with Image.open(card_png) as orig:
        tampered = orig.copy()
        # Flip a 9x9 data module block inside the middle of the QR code.
        px = tampered.load()
        for y in range(420, 440):
            for x in range(280, 300):
                px[x, y] = (255 - px[x, y][0], 255 - px[x, y][1], 255 - px[x, y][2])
        bad_png = tmp / "tampered-card.png"
        tampered.save(bad_png)
    tamper_failed = False
    try:
        qr_verify.decode_qr_png(str(bad_png), crop_box=(44, 160, 44 + 513, 160 + 513))
    except qr_verify.QrVerifyError:
        tamper_failed = True
    check("qr_verify rejects tampered QR pixels", tamper_failed)

    # 12. Existing-board happy path with verified backup + second confirmation.
    used_ok = FakeBoard(blank=False, add_nvs_marker=True)
    out_used = tmp / "cards-used-ok"
    seq = iter(["AA:BB:CC:DD:EE:01", "ERASE EXISTING AA:BB:CC:DD:EE:01", "OFF", "PASS"])
    res_used = fp.run_provision(
        make_args(["--build-dir", str(build_dir), "--key", str(key), "--pub-key", str(pub),
                   "--backup-file", str(bak_path), "--out-dir", str(out_used), "--execute"]),
        backend=used_ok,
        input_fn=lambda _: next(seq),
    )
    check("existing board succeeds only with verified backup + 2nd confirm",
          res_used["backup_verified"] is True and used_ok.erased and pathlib.Path(res_used["card_png"]).is_file())

    # Optional visual copy requested? Keep out of repo; test completes cleanly inside TemporaryDirectory.

    # 13. ESPHome defines.h overrides ESPHome runtime version in esp_app_desc_t.
    esphome_build = tmp / "esphome" / ".pioenvs" / "ryvo-room1"
    make_fake_build_dir(esphome_build)
    make_fake_app_bin(esphome_build / "firmware.bin", project="ryvo-room1", version="2026.6.5")
    defs = tmp / "esphome" / "src" / "esphome" / "core" / "defines.h"
    defs.parent.mkdir(parents=True, exist_ok=True)
    defs.write_text('#define ESPHOME_PROJECT_NAME "ryvo.room1"\n#define ESPHOME_PROJECT_VERSION "1.1.0"\n', encoding="utf-8")
    res_def = fp.run_provision(
        make_args(["--build-dir", str(esphome_build)]),
    )
    check("prefers ESPHOME_PROJECT_NAME/VERSION from defines.h",
          res_def["project_name"] == "ryvo.room1" and res_def["fw_version"] == "1.1.0")

print(f"All {PASS} factory_provision checks passed.")
