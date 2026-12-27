"""Pure-Python pixel-level ISO/IEC 18004 QR decoder and validator.

Reads an actual rendered PNG image (standalone QR or cropped region of a
printable card), locates the dark QR grid strictly from pixel intensities,
checks contrast, quiet zone, finder patterns, timing patterns, dark module,
BCH format info, Reed-Solomon syndromes across every block, and decodes the
Byte-mode UTF-8 payload string.

Supports QR versions 1 through 15 across ECC levels L, M, Q, and H.
Requires only Pillow (already present in the project venv).
"""

from __future__ import annotations

from typing import Dict, List, Optional, Tuple

from PIL import Image

# ISO/IEC 18004 RS block tables for versions 1..15: (count, total, data, ...)
_RS_TABLE: List[Tuple[int, ...]] = [
    # 1: L, M, Q, H
    (1, 26, 19), (1, 26, 16), (1, 26, 13), (1, 26, 9),
    # 2
    (1, 44, 34), (1, 44, 28), (1, 44, 22), (1, 44, 16),
    # 3
    (1, 70, 55), (1, 70, 44), (2, 35, 17), (2, 35, 13),
    # 4
    (1, 100, 80), (2, 50, 32), (2, 50, 24), (4, 25, 9),
    # 5
    (1, 134, 108), (2, 67, 43), (2, 33, 15, 2, 34, 16), (2, 33, 11, 2, 34, 12),
    # 6
    (2, 86, 68), (4, 43, 27), (4, 43, 19), (4, 43, 15),
    # 7
    (2, 98, 78), (4, 49, 31), (2, 32, 14, 4, 33, 15), (4, 39, 13, 1, 40, 14),
    # 8
    (2, 121, 97), (2, 60, 38, 2, 61, 39), (4, 40, 18, 2, 41, 19), (4, 40, 14, 2, 41, 15),
    # 9
    (2, 146, 116), (3, 58, 36, 2, 59, 37), (4, 36, 16, 4, 37, 17), (4, 36, 12, 4, 37, 13),
    # 10
    (2, 86, 68, 2, 87, 69), (4, 69, 43, 1, 70, 44), (6, 43, 19, 2, 44, 20), (6, 43, 15, 2, 44, 16),
    # 11
    (4, 101, 81), (1, 80, 50, 4, 81, 51), (4, 50, 22, 4, 51, 23), (3, 36, 12, 8, 37, 13),
    # 12
    (2, 116, 92, 2, 117, 93), (6, 58, 36, 2, 59, 37), (4, 46, 20, 6, 47, 21), (7, 42, 14, 4, 43, 15),
    # 13
    (4, 133, 107), (8, 59, 37, 1, 60, 38), (8, 44, 20, 4, 45, 21), (12, 33, 11, 4, 34, 12),
    # 14
    (3, 145, 115, 1, 146, 116), (4, 64, 40, 5, 65, 41), (11, 36, 16, 5, 37, 17), (11, 36, 12, 5, 37, 13),
    # 15
    (5, 109, 87, 1, 110, 88), (5, 65, 41, 5, 66, 42), (5, 54, 24, 7, 55, 25), (11, 36, 12, 7, 37, 13),
]

_ALIGN_POS: List[Tuple[int, ...]] = [
    (),
    (6, 18),
    (6, 22),
    (6, 26),
    (6, 30),
    (6, 34),
    (6, 22, 38),
    (6, 24, 42),
    (6, 26, 46),
    (6, 28, 50),
    (6, 30, 54),
    (6, 32, 58),
    (6, 34, 62),
    (6, 26, 46, 66),
    (6, 26, 48, 70),
]

_ECC_BITS_TO_INFO = {
    0b01: ("L", 0),
    0b00: ("M", 1),
    0b11: ("Q", 2),
    0b10: ("H", 3),
}

_G15 = (1 << 10) | (1 << 8) | (1 << 5) | (1 << 4) | (1 << 2) | (1 << 1) | 1
_G15_MASK = (1 << 14) | (1 << 12) | (1 << 10) | (1 << 4) | (1 << 1)

# GF(256) with primitive polynomial x^8 + x^4 + x^3 + x^2 + 1 (0x11D).
_GF_EXP = [0] * 512
_GF_LOG = [0] * 256
_x = 1
for _i in range(255):
    _GF_EXP[_i] = _x
    _GF_LOG[_x] = _i
    _x <<= 1
    if _x & 0x100:
        _x ^= 0x11D
for _i in range(255, 512):
    _GF_EXP[_i] = _GF_EXP[_i - 255]


def _gf_mul(a: int, b: int) -> int:
    if a == 0 or b == 0:
        return 0
    return _GF_EXP[_GF_LOG[a] + _GF_LOG[b]]


def _bch_format(data5: int) -> int:
    d = data5 << 10
    while d.bit_length() >= 11:
        d ^= _G15 << (d.bit_length() - 11)
    return ((data5 << 10) | d) ^ _G15_MASK


_VALID_FORMATS = {_bch_format(d): d for d in range(32)}


class QrVerifyError(ValueError):
    """Raised when a QR image fails geometric, format, RS, or payload checks."""


def _unmask(mask: int, r: int, c: int) -> bool:
    if mask == 0:
        return (r + c) % 2 == 0
    if mask == 1:
        return r % 2 == 0
    if mask == 2:
        return c % 3 == 0
    if mask == 3:
        return (r + c) % 3 == 0
    if mask == 4:
        return ((r // 2) + (c // 3)) % 2 == 0
    if mask == 5:
        return ((r * c) % 2) + ((r * c) % 3) == 0
    if mask == 6:
        return (((r * c) % 2) + ((r * c) % 3)) % 2 == 0
    if mask == 7:
        return (((r + c) % 2) + ((r * c) % 3)) % 2 == 0
    raise QrVerifyError(f"unsupported mask {mask}")


def _build_function_mask(version: int, size: int) -> List[List[bool]]:
    fn = [[False] * size for _ in range(size)]
    # Finder patterns + 1-module separator + format info strips
    for r in range(9):
        for c in range(9):
            fn[r][c] = True
    for r in range(9):
        for c in range(size - 8, size):
            fn[r][c] = True
    for r in range(size - 8, size):
        for c in range(9):
            fn[r][c] = True
    # Timing patterns
    for i in range(size):
        fn[6][i] = True
        fn[i][6] = True
    # Alignment patterns
    pos = _ALIGN_POS[version - 1]
    for ar in pos:
        for ac in pos:
            if (ar <= 8 and ac <= 8) or (ar <= 8 and ac >= size - 8) or (ar >= size - 8 and ac <= 8):
                continue
            for dr in range(-2, 3):
                for dc in range(-2, 3):
                    fn[ar + dr][ac + dc] = True
    # Version info (versions >= 7)
    if version >= 7:
        for r in range(6):
            for c in range(size - 11, size - 8):
                fn[r][c] = True
                fn[c][r] = True
    return fn


def _rs_syndromes_zero(codewords: List[int], ec_count: int) -> bool:
    for i in range(ec_count):
        root = _GF_EXP[i]
        acc = 0
        for cw in codewords:
            acc = _gf_mul(acc, root) ^ cw
        if acc != 0:
            return False
    return True


def _check_finder(grid: List[List[int]], r0: int, c0: int) -> bool:
    pattern = [
        [1, 1, 1, 1, 1, 1, 1],
        [1, 0, 0, 0, 0, 0, 1],
        [1, 0, 1, 1, 1, 0, 1],
        [1, 0, 1, 1, 1, 0, 1],
        [1, 0, 1, 1, 1, 0, 1],
        [1, 0, 0, 0, 0, 0, 1],
        [1, 1, 1, 1, 1, 1, 1],
    ]
    for r in range(7):
        for c in range(7):
            if grid[r0 + r][c0 + c] != pattern[r][c]:
                return False
    return True


def _read_format(grid: List[List[int]], size: int) -> Tuple[int, int]:
    # Copy 1 around top-left finder: bit 14 at (8,0) .. bit 0 at (0,8).
    c1_coords = [
        (8, 0), (8, 1), (8, 2), (8, 3), (8, 4), (8, 5), (8, 7), (8, 8),
        (7, 8), (5, 8), (4, 8), (3, 8), (2, 8), (1, 8), (0, 8),
    ]
    # Copy 2 around bottom-left and top-right: bit 14 at (N-1,8) .. bit 0 at (8,N-1).
    c2_coords = [
        (size - 1, 8), (size - 2, 8), (size - 3, 8), (size - 4, 8),
        (size - 5, 8), (size - 6, 8), (size - 7, 8),
        (8, size - 8), (8, size - 7), (8, size - 6), (8, size - 5),
        (8, size - 4), (8, size - 3), (8, size - 2), (8, size - 1),
    ]
    vals = []
    for coords in (c1_coords, c2_coords):
        bits = 0
        for r, c in coords:
            bits = (bits << 1) | grid[r][c]
        vals.append(bits)

    if vals[0] != vals[1]:
        raise QrVerifyError("QR format copies disagree")
    raw = vals[0]
    if raw not in _VALID_FORMATS:
        raise QrVerifyError("QR format BCH validation failed")
    data5 = _VALID_FORMATS[raw]
    return (data5 >> 3) & 0x3, data5 & 0x7


def _extract_matrix_from_image(img: Image.Image) -> Tuple[List[List[int]], int, float, int]:
    gray = img.convert("L")
    w, h = gray.size
    if w < 50 or h < 50:
        raise QrVerifyError("QR image too small")
    px = gray.load()
    lo, hi = gray.getextrema()
    if hi - lo < 120:
        raise QrVerifyError(f"QR contrast too low ({hi - lo})")
    thresh = (lo + hi) // 2

    # Tight bounding box of dark pixels.
    x0, y0, x1, y1 = w, h, -1, -1
    for y in range(h):
        for x in range(w):
            if px[x, y] < thresh:
                if x < x0:
                    x0 = x
                if x > x1:
                    x1 = x
                if y < y0:
                    y0 = y
                if y > y1:
                    y1 = y
    if x1 <= x0 or y1 <= y0:
        raise QrVerifyError("no dark QR modules found")

    qr_w = x1 - x0 + 1
    qr_h = y1 - y0 + 1
    if abs(qr_w - qr_h) > max(4, int(0.03 * max(qr_w, qr_h))):
        raise QrVerifyError(f"QR bounding box is not square ({qr_w}x{qr_h})")

    # Estimate module pitch from the top-left finder's 7-module dark top bar.
    run = 0
    while x0 + run <= x1 and px[x0 + run, y0] < thresh:
        run += 1
    if run < 7:
        raise QrVerifyError("top-left finder pattern run too narrow")
    est_pitch = run / 7.0
    est_size = round(qr_w / est_pitch)
    version = round((est_size - 17) / 4)
    if version < 1 or version > 15:
        raise QrVerifyError(f"unsupported QR version estimate ({version})")
    size = 17 + 4 * version
    pitch_x = qr_w / size
    pitch_y = qr_h / size

    min_margin = min(x0, y0, w - 1 - x1, h - 1 - y1)
    if min_margin < 3.5 * min(pitch_x, pitch_y):
        raise QrVerifyError(
            f"QR quiet zone too small ({min_margin}px for pitch {min(pitch_x, pitch_y):.2f}px)"
        )

    # Sample the center patch of each module to verify clean crisp modules.
    grid: List[List[int]] = []
    for r in range(size):
        row_bits: List[int] = []
        cy = y0 + (r + 0.5) * pitch_y
        for c in range(size):
            cx = x0 + (c + 0.5) * pitch_x
            # Sample 3x3 patch around module center (clamped to module).
            s_vals = []
            for dy in (-0.15, 0.0, 0.15):
                for dx in (-0.15, 0.0, 0.15):
                    sx = min(w - 1, max(0, int(cx + dx * pitch_x)))
                    sy = min(h - 1, max(0, int(cy + dy * pitch_y)))
                    s_vals.append(px[sx, sy])
            avg = sum(s_vals) / len(s_vals)
            row_bits.append(1 if avg < thresh else 0)
        grid.append(row_bits)

    return grid, version, min(pitch_x, pitch_y), min_margin


def decode_qr_matrix(grid: List[List[int]], version: int) -> Dict[str, object]:
    """Decode and strictly verify an N x N binary QR module matrix."""
    size = 17 + 4 * version
    if len(grid) != size or any(len(r) != size for r in grid):
        raise QrVerifyError("QR matrix dimensions do not match version")

    if not (
        _check_finder(grid, 0, 0)
        and _check_finder(grid, 0, size - 7)
        and _check_finder(grid, size - 7, 0)
    ):
        raise QrVerifyError("QR finder pattern verification failed")

    for i in range(8, size - 8):
        expected = 1 if (i % 2 == 0) else 0
        if grid[6][i] != expected or grid[i][6] != expected:
            raise QrVerifyError("QR timing pattern verification failed")

    if grid[size - 8][8] != 1:
        raise QrVerifyError("QR dark module missing")

    ecc_bits, mask = _read_format(grid, size)
    ecc_char, ecc_idx = _ECC_BITS_TO_INFO[ecc_bits]
    fn_mask = _build_function_mask(version, size)

    # Read data bits in ISO/IEC 18004 zigzag order.
    bits: List[int] = []
    col = size - 1
    going_up = True
    while col > 0:
        if col == 6:
            col -= 1
        rows = range(size - 1, -1, -1) if going_up else range(size)
        for r in rows:
            for c in (col, col - 1):
                if not fn_mask[r][c]:
                    bit = grid[r][c] ^ (1 if _unmask(mask, r, c) else 0)
                    bits.append(bit)
        going_up = not going_up
        col -= 2

    raw_bytes = [
        int("".join(str(b) for b in bits[i : i + 8]), 2)
        for i in range(0, (len(bits) // 8) * 8, 8)
    ]

    spec = _RS_TABLE[(version - 1) * 4 + ecc_idx]
    blocks: List[Tuple[int, int]] = []
    for i in range(0, len(spec), 3):
        count, total_c, data_c = spec[i], spec[i + 1], spec[i + 2]
        for _ in range(count):
            blocks.append((total_c, data_c))

    total_expected = sum(t for t, _ in blocks)
    if len(raw_bytes) < total_expected:
        raise QrVerifyError("QR codeword stream truncated")
    raw_bytes = raw_bytes[:total_expected]

    max_data = max(d for _, d in blocks)
    ec_len = blocks[0][0] - blocks[0][1]
    data_blocks: List[List[int]] = [[] for _ in blocks]
    ec_blocks: List[List[int]] = [[] for _ in blocks]
    idx = 0
    for i in range(max_data):
        for bi, (_, data_c) in enumerate(blocks):
            if i < data_c:
                data_blocks[bi].append(raw_bytes[idx])
                idx += 1
    for i in range(ec_len):
        for bi, (total_c, data_c) in enumerate(blocks):
            if total_c - data_c != ec_len:
                raise QrVerifyError("inconsistent RS EC length")
            ec_blocks[bi].append(raw_bytes[idx])
            idx += 1

    for bi in range(len(blocks)):
        if not _rs_syndromes_zero(data_blocks[bi] + ec_blocks[bi], ec_len):
            raise QrVerifyError(f"QR Reed-Solomon check failed on block {bi}")

    stream_bytes = b"".join(bytes(b) for b in data_blocks)
    bit_str = "".join(f"{b:08b}" for b in stream_bytes)
    pos = 0
    mode = int(bit_str[pos : pos + 4], 2)
    pos += 4
    if mode != 0b0100:
        raise QrVerifyError(f"expected Byte mode (0100), got {mode:04b}")
    len_bits = 8 if version <= 9 else 16
    length = int(bit_str[pos : pos + len_bits], 2)
    pos += len_bits
    if pos + length * 8 > len(bit_str):
        raise QrVerifyError("QR payload length exceeds data capacity")
    payload = bytes(
        int(bit_str[pos + i * 8 : pos + (i + 1) * 8], 2) for i in range(length)
    )
    try:
        text = payload.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise QrVerifyError("QR payload is not valid UTF-8") from exc

    return {
        "text": text,
        "version": version,
        "size": size,
        "ecc": ecc_char,
        "mask": mask,
        "rs_blocks": len(blocks),
    }


def decode_qr_image(
    img: Image.Image, crop_box: Optional[Tuple[int, int, int, int]] = None
) -> Dict[str, object]:
    """Decode and verify a QR code from a PIL image (optionally cropped)."""
    target = img.crop(crop_box) if crop_box is not None else img
    grid, version, pitch, min_margin = _extract_matrix_from_image(target)
    res = decode_qr_matrix(grid, version)
    res["module_px"] = round(pitch, 2)
    res["quiet_zone_px"] = min_margin
    return res


def decode_qr_png(
    png_path: str, crop_box: Optional[Tuple[int, int, int, int]] = None
) -> Dict[str, object]:
    """Load a PNG from disk and decode/verify its QR code."""
    with Image.open(png_path) as img:
        return decode_qr_image(img, crop_box=crop_box)
