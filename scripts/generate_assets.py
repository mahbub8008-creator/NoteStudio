#!/usr/bin/env python3
"""Generate Assets.xcassets (AccentColor + 1024x1024 AppIcon.png) using stdlib only."""

import json
import math
import os
import struct
import zlib

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS_DIR = os.path.join(BASE_DIR, "NoteStudio", "Resources", "Assets.xcassets")


def write_json(path: str, data: dict) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, indent=2)
        f.write("\n")


def png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def blend(bg: tuple[int, int, int], fg: tuple[int, int, int], alpha: float) -> tuple[int, int, int]:
    a = max(0.0, min(1.0, alpha))
    return (
        int(bg[0] * (1.0 - a) + fg[0] * a),
        int(bg[1] * (1.0 - a) + fg[1] * a),
        int(bg[2] * (1.0 - a) + fg[2] * a),
    )


def rounded_rect_sdf(x: float, y: float, cx: float, cy: float, hw: float, hh: float, r: float) -> float:
    dx = abs(x - cx) - (hw - r)
    dy = abs(y - cy) - (hh - r)
    outside = math.hypot(max(dx, 0.0), max(dy, 0.0))
    inside = min(max(dx, dy), 0.0)
    return outside + inside - r


def generate_app_icon(path: str, size: int = 1024) -> None:
    """Render a crisp 1024x1024 notebook + pencil icon in pure Python."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    raw_rows = bytearray()

    # Pencil vector segment from (690, 290) to (410, 690)
    px0, py0 = 695.0, 275.0
    px1, py1 = 425.0, 675.0
    vx, vy = px1 - px0, py1 - py0
    vlen = math.hypot(vx, vy)
    ux, uy = vx / vlen, vy / vlen  # unit along pencil toward tip
    nx, ny = -uy, ux               # unit perpendicular

    for y in range(size):
        row = bytearray([0])  # filter type 0
        ny_norm = y / (size - 1)
        for x in range(size):
            nx_norm = x / (size - 1)
            # Deep indigo-to-cobalt gradient background
            r = int(38 + 26 * nx_norm + 18 * (1.0 - ny_norm))
            g = int(76 + 44 * (1.0 - ny_norm) + 18 * nx_norm)
            b = int(214 + 34 * (1.0 - ny_norm))
            col = (r, g, b)

            # White rounded notebook page card
            d_page = rounded_rect_sdf(x, y, 500.0, 512.0, 290.0, 355.0, 52.0)
            if d_page < 14.0:
                # Subtle drop shadow
                if d_page > 0.0:
                    shadow_a = 0.22 * (1.0 - d_page / 14.0)
                    col = blend(col, (12, 20, 55), shadow_a)
                else:
                    page_col = (249, 250, 253)
                    # Left coral margin line
                    if 296.0 <= x <= 301.0 and 205.0 <= y <= 820.0:
                        page_col = (232, 114, 114)
                    # Horizontal ruled lines
                    elif 250.0 <= x <= 748.0 and 245.0 <= y <= 800.0:
                        if ((y - 250) % 68) < 3:
                            page_col = (206, 219, 240)
                    # Anti-aliased page border
                    edge_a = min(1.0, max(0.0, -d_page))
                    col = blend(col, page_col, edge_a)

            # Diagonal Apple-Pencil-style stylus
            rx = x - px0
            ry = y - py0
            proj = rx * ux + ry * uy
            perp = abs(rx * nx + ry * ny)

            # Body + tapered tip
            if -24.0 <= proj <= vlen + 54.0 and perp <= 34.0:
                if proj <= vlen:
                    # Barrel (width 26)
                    if perp <= 27.0:
                        aa = min(1.0, max(0.0, 27.0 - perp))
                        if proj < 32.0:
                            pcol = (242, 118, 128)  # eraser cap
                        elif proj < 52.0:
                            pcol = (188, 198, 214)  # metal band
                        else:
                            # subtle cylindrical shading
                            signed_p = rx * nx + ry * ny
                            pcol = (255, 186, 66) if signed_p < 0 else (238, 154, 42)
                        col = blend(col, pcol, aa)
                else:
                    # Cone tip tapering from 26 down to 0 over 54px
                    t = (proj - vlen) / 54.0
                    half_w = 27.0 * (1.0 - t)
                    if perp <= half_w:
                        aa = min(1.0, max(0.0, half_w - perp))
                        pcol = (44, 52, 72) if t > 0.68 else (244, 218, 182)
                        col = blend(col, pcol, aa)

            row.extend(col)
        raw_rows.extend(row)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    idat = zlib.compress(bytes(raw_rows), level=6)
    png_bytes = b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", ihdr) + png_chunk(b"IDAT", idat) + png_chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png_bytes)


def main() -> None:
    write_json(
        os.path.join(ASSETS_DIR, "Contents.json"),
        {"info": {"author": "xcode", "version": 1}},
    )
    write_json(
        os.path.join(ASSETS_DIR, "AccentColor.colorset", "Contents.json"),
        {
            "colors": [
                {
                    "color": {
                        "color-space": "srgb",
                        "components": {
                            "alpha": "1.000",
                            "blue": "0.965",
                            "green": "0.431",
                            "red": "0.231",
                        },
                    },
                    "idiom": "universal",
                }
            ],
            "info": {"author": "xcode", "version": 1},
        },
    )
    write_json(
        os.path.join(ASSETS_DIR, "AppIcon.appiconset", "Contents.json"),
        {
            "images": [
                {
                    "filename": "AppIcon.png",
                    "idiom": "universal",
                    "platform": "ios",
                    "size": "1024x1024",
                }
            ],
            "info": {"author": "xcode", "version": 1},
        },
    )
    icon_path = os.path.join(ASSETS_DIR, "AppIcon.appiconset", "AppIcon.png")
    generate_app_icon(icon_path, 1024)
    print(f"Generated AppIcon.png (1024x1024) at {icon_path}")


if __name__ == "__main__":
    main()
