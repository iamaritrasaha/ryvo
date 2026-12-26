#!/usr/bin/env python3
"""Offline helper: render a Ryvo USB-serial pairing URI as a local QR PNG.

Reads the `ryvo://pair?...` URI from stdin or an interactive prompt (so secrets
stay out of shell history) and saves a PNG outside the repository.

NEVER commit, share, or upload the generated QR image — it contains your
board's unique setup code and SoftAP password.
"""

from __future__ import annotations

import getpass
import pathlib
import sys


def main() -> int:
    if len(sys.argv) != 2:
        print("Usage: python tools/make_pairing_qr.py <output-path.png>", file=sys.stderr)
        return 2

    out_path = pathlib.Path(sys.argv[1]).expanduser().resolve()
    repo_root = pathlib.Path(__file__).resolve().parent.parent
    try:
        out_path.relative_to(repo_root)
        print("Refusing to write pairing QR inside the git repository.", file=sys.stderr)
        return 2
    except ValueError:
        pass

    uri = sys.stdin.read().strip() if not sys.stdin.isatty() else getpass.getpass(
        "Paste PAIR_QR URI (input hidden): "
    ).strip()
    if not uri.startswith("ryvo://pair?"):
        print("Invalid URI: expected a ryvo://pair?... string.", file=sys.stderr)
        return 2

    try:
        import qrcode  # type: ignore
    except ImportError:
        print(
            "The optional 'qrcode' package is not installed.\n"
            "Install locally in your venv with: pip install qrcode[pil]",
            file=sys.stderr,
        )
        return 1

    img = qrcode.make(uri)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    img.save(out_path)
    print(f"Saved pairing QR to {out_path} (keep private; never commit or upload).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
