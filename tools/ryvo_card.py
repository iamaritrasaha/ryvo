#!/usr/bin/env python3
"""Read an already-flashed unclaimed Ryvo board over USB serial and emit its A7 QR card.

Never erases or flashes the board. Never prints the setup code, SoftAP password,
PAIR_QR URI, or raw serial logs. Refuses output directories inside the git repo.

Requires visual relay-OFF ('OFF') and 8-LED ('PASS') confirmation to emit a
PASSED card. Pass --pending-led ONLY for bench testing when the LED strip is
not wired yet; that emits a clearly amber-badged PENDING card, never PASSED.
"""

from __future__ import annotations

import argparse
import json
import pathlib
import shutil
import sys
import tempfile
from typing import Optional

from PIL import Image, ImageDraw

TOOLS_DIR = pathlib.Path(__file__).resolve().parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import factory_provision as fp  # noqa: E402
import qr_verify  # noqa: E402


def _rebadge_pending(png_path: pathlib.Path, html_path: pathlib.Path, info: dict) -> None:
    """Overlay an amber PENDING badge so an unverified bench card cannot look PASSED."""
    import base64, html

    with Image.open(png_path) as im:
        rgb = im.convert("RGB")
        draw = ImageDraw.Draw(rgb)
        badge_font = fp._load_font(("arialbd.ttf", "DejaVuSans-Bold.ttf"), 20)
        draw.rounded_rectangle((fp.CARD_W_PX - 216, 46, fp.CARD_W_PX - 52, 88), radius=10, fill=(196, 128, 12))
        bb = draw.textbbox((0, 0), "PENDING", font=badge_font)
        tw = bb[2] - bb[0]
        draw.text((fp.CARD_W_PX - 216 + (164 - tw) // 2, 56), "PENDING", fill=(255, 255, 255), font=badge_font)
        rgb.save(png_path, format="PNG", dpi=(300, 300))

    b64 = base64.b64encode(png_path.read_bytes()).decode("ascii")
    title = html.escape(f"Ryvo Setup Card {info['id6']} (PENDING)")
    html_path.write_text(
        f"""<!doctype html>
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
""",
        encoding="utf-8",
    )


def main(argv: Optional[list[str]] = None) -> int:
    p = argparse.ArgumentParser(description="Generate and verify a printable QR card from an already-flashed unclaimed Ryvo board.")
    p.add_argument("--port", required=True, help="Serial port (e.g. COM5)")
    p.add_argument("--out-dir", default=r"D:\RyvoCards", help="Output dir outside the git repo")
    p.add_argument("--fw-version", default="1.1.0", help="Firmware version label printed on card")
    p.add_argument("--boot-timeout", type=float, default=35.0, help="Seconds to wait for unclaimed boot banner")
    p.add_argument("--skip-led-test", action="store_true", help="Skip triggering the USB-serial RGB LED sequence")
    p.add_argument("--pending-led", action="store_true", help="Emit a clearly marked PENDING card instead of PASSED (bench onboarding without LED strip)")
    args = p.parse_args(argv)

    if args.skip_led_test and not args.pending_led:
        p.error("--skip-led-test requires --pending-led (cannot emit a PASSED card without running the LED test)")

    out_dir = fp.ensure_outside_repo(pathlib.Path(args.out_dir), "--out-dir")
    backend = fp.EsptoolBackend(args.port)
    try:
        boot_lines = backend.capture_boot_lines(timeout_s=args.boot_timeout)
        try:
            pair_info = fp.parse_boot_lines(boot_lines)
        finally:
            boot_lines.clear()

        if not args.skip_led_test:
            print("Running factory-only RGB LED test on GPIO13 (Red -> Green -> Blue -> Off, no relays switched)...")
            led_lines = backend.run_factory_led_test(pair_info["id6"])
            try:
                fp.verify_factory_led_lines(led_lines)
            finally:
                led_lines.clear()

        status = "PENDING" if args.pending_led else "PASS"
        if not args.pending_led:
            relay_ans = fp._prompt("Confirm all 8 relays stayed OFF. Type 'OFF': ")
            if relay_ans != "OFF":
                raise fp.ProvisionError("Relay-OFF check was not confirmed; no PASSED card generated")
            led_ans = fp._prompt("Confirm all 8 LEDs on GPIO13 lit cleanly in Red, Green, and Blue, then turned Off. Type 'PASS': ")
            if led_ans != "PASS":
                raise fp.ProvisionError("8-LED visual check was not confirmed; no PASSED card generated")

        with tempfile.TemporaryDirectory(prefix="ryvo-card-") as td:
            work = pathlib.Path(td)
            tmp_png = work / "card.png"
            tmp_html = work / "card.html"
            qr_matrix = fp.encode_qr_with_dart(pair_info["uri"])
            crop_box = fp.render_printable_card(pair_info, qr_matrix, args.fw_version, tmp_png, tmp_html)
            if args.pending_led:
                _rebadge_pending(tmp_png, tmp_html, pair_info)

            decoded = qr_verify.decode_qr_png(str(tmp_png), crop_box=crop_box)
            if decoded["text"] != pair_info["uri"]:
                raise fp.ProvisionError("Rendered card QR pixel scan did not match PAIR_QR")
            fp.verify_qr_with_app_parser(str(decoded["text"]), pair_info)

            out_dir.mkdir(parents=True, exist_ok=True)
            suffix = "-PENDING" if args.pending_led else ""
            stem = f"ryvo-card-{pair_info['id6']}{suffix}"
            final_png = out_dir / f"{stem}.png"
            final_html = out_dir / f"{stem}.html"
            shutil.move(str(tmp_png), str(final_png))
            shutil.move(str(tmp_html), str(final_html))

            # Clean up any temporary Stage 7 pending state file after card generation.
            pending_file = out_dir / ".pending-stage7.json"
            if pending_file.is_file() and not args.pending_led:
                pending_file.unlink()

        print(json.dumps({
            "status": status,
            "board_id6": pair_info["id6"],
            "hostname": pair_info["hostname"],
            "ap_ssid": pair_info["ap_ssid"],
            "qr_scan_check": f"PASS (v{decoded['version']} ECC-{decoded['ecc']} {decoded['module_px']}px/mod)",
            "app_parser_check": "PASS",
            "card_png": str(final_png),
            "card_html": str(final_html),
        }, indent=2))
        return 0
    except fp.ProvisionError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
