#!/usr/bin/env python3
"""Zero-dependency pixel-art Brownie macOS AppIcon generator (stdlib only)."""

import argparse
import os
import struct
import zlib

SPRITE_SIZE = 24

ICONSET_SPECS = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

ICNS_CHUNKS = [
    (b"icp4", 16),
    (b"icp5", 32),
    (b"icp6", 64),
    (b"ic07", 128),
    (b"ic08", 256),
    (b"ic09", 512),
    (b"ic10", 1024),
]


def rgba(hex_color, alpha=255):
    return (
        (hex_color >> 16) & 0xFF,
        (hex_color >> 8) & 0xFF,
        hex_color & 0xFF,
        alpha,
    )


def blend_pixel(buf, width, height, x, y, color):
    if x < 0 or x >= width or y < 0 or y >= height:
        return
    r, g, b, a = color
    if a <= 0:
        return
    idx = (y * width + x) * 4
    if a >= 255:
        buf[idx] = r
        buf[idx + 1] = g
        buf[idx + 2] = b
        buf[idx + 3] = 255
        return
    src_a = a / 255.0
    dst_a = buf[idx + 3] / 255.0
    out_a = src_a + dst_a * (1.0 - src_a)
    if out_a <= 0.0:
        return
    inv = dst_a * (1.0 - src_a)
    buf[idx] = min(255, max(0, int(round((r * src_a + buf[idx] * inv) / out_a))))
    buf[idx + 1] = min(255, max(0, int(round((g * src_a + buf[idx + 1] * inv) / out_a))))
    buf[idx + 2] = min(255, max(0, int(round((b * src_a + buf[idx + 2] * inv) / out_a))))
    buf[idx + 3] = min(255, max(0, int(round(out_a * 255.0))))


def fill_rect(buf, x, y, w, h, color):
    for py in range(y, y + h):
        for px in range(x, x + w):
            blend_pixel(buf, SPRITE_SIZE, SPRITE_SIZE, px, py, color)


def set_px(buf, x, y, color):
    blend_pixel(buf, SPRITE_SIZE, SPRITE_SIZE, x, y, color)


def build_brownie_sprite():
    """Draw the 24x24 pixel Brownie sprite matching PixelSpriteView's drawCodexBrownie."""
    sprite = bytearray(SPRITE_SIZE * SPRITE_SIZE * 4)

    outline = rgba(0x14532D)
    green_dark = rgba(0x16A34A)
    green_main = rgba(0x22C55E)
    green_bright = rgba(0x4ADE80)
    green_mint = rgba(0x86EFAC)

    hat_outline = rgba(0x854D0E)
    hat_shade = rgba(0xEAB308)
    hat_main = rgba(0xFACC15)
    hat_hi = rgba(0xFEF08A)
    lamp_core = rgba(0xFFFBEB)

    overall = rgba(0x334155)
    overall_dark = rgba(0x1E293B)
    overall_hi = rgba(0x475569)
    buckle = rgba(0xFACC15)
    eye_dark = rgba(0x0F172A)
    blush = rgba(0xF472B6, 210)
    smile_pink = rgba(0xFB7185)

    # Wide pointy elf ears
    for px, py, col in [
        (1, 8, outline), (2, 8, outline),
        (2, 9, outline), (3, 9, green_bright), (4, 9, green_bright), (5, 9, green_bright),
        (2, 10, outline), (3, 10, green_mint), (4, 10, green_mint), (5, 10, green_bright),
        (3, 11, outline), (4, 11, green_main), (5, 11, green_main),
        (4, 12, outline), (5, 12, outline),
        (22, 8, outline), (21, 8, outline),
        (21, 9, outline), (20, 9, green_bright), (19, 9, green_bright), (18, 9, green_bright),
        (21, 10, outline), (20, 10, green_mint), (19, 10, green_mint), (18, 10, green_bright),
        (20, 11, outline), (19, 11, green_main), (18, 11, green_main),
        (19, 12, outline), (18, 12, outline),
    ]:
        set_px(sprite, px, py, col)

    # Boots
    fill_rect(sprite, 8, 20, 3, 3, overall_dark)
    fill_rect(sprite, 9, 20, 2, 2, overall)
    fill_rect(sprite, 13, 20, 3, 3, overall_dark)
    fill_rect(sprite, 13, 20, 2, 2, overall)

    # Compact body & slate overalls
    fill_rect(sprite, 7, 15, 10, 6, outline)
    fill_rect(sprite, 8, 15, 8, 5, overall)
    fill_rect(sprite, 8, 15, 8, 1, green_main)
    fill_rect(sprite, 9, 15, 1, 2, overall)
    fill_rect(sprite, 14, 15, 1, 2, overall)
    set_px(sprite, 9, 16, buckle)
    set_px(sprite, 14, 16, buckle)
    fill_rect(sprite, 10, 17, 4, 2, overall_dark)
    fill_rect(sprite, 10, 17, 4, 1, overall_hi)

    # Cheerful arms (left relaxed, right tiny wave)
    fill_rect(sprite, 5, 16, 2, 3, green_main)
    fill_rect(sprite, 5, 18, 2, 2, outline)
    set_px(sprite, 5, 18, green_bright)

    fill_rect(sprite, 17, 15, 2, 3, green_main)
    fill_rect(sprite, 18, 13, 3, 3, outline)
    set_px(sprite, 19, 14, green_bright)

    # Face oval
    fill_rect(sprite, 6, 8, 12, 6, outline)
    fill_rect(sprite, 7, 14, 10, 1, outline)
    fill_rect(sprite, 7, 8, 10, 5, green_bright)
    fill_rect(sprite, 8, 13, 8, 1, green_main)
    fill_rect(sprite, 8, 8, 8, 2, green_mint)
    set_px(sprite, 7, 12, green_dark)
    set_px(sprite, 16, 12, green_dark)

    # Rosy cheeks
    set_px(sprite, 7, 11, blush)
    set_px(sprite, 16, 11, blush)

    # Joyful ^ ^ eyes and happy smile
    for px, py in [
        (8, 10), (9, 9), (10, 10),
        (13, 10), (14, 9), (15, 10),
    ]:
        set_px(sprite, px, py, eye_dark)
    fill_rect(sprite, 10, 12, 4, 1, outline)
    fill_rect(sprite, 11, 12, 2, 1, smile_pink)

    # Bright yellow miner hardhat
    fill_rect(sprite, 8, 1, 8, 1, hat_outline)
    fill_rect(sprite, 6, 2, 12, 1, hat_outline)
    fill_rect(sprite, 5, 3, 14, 4, hat_outline)

    fill_rect(sprite, 8, 2, 8, 1, hat_hi)
    fill_rect(sprite, 6, 3, 12, 3, hat_main)
    fill_rect(sprite, 7, 3, 2, 2, hat_hi)
    fill_rect(sprite, 15, 3, 2, 3, hat_shade)
    fill_rect(sprite, 6, 6, 12, 1, hat_shade)

    # Hardhat brim
    fill_rect(sprite, 3, 7, 18, 2, hat_outline)
    fill_rect(sprite, 4, 7, 16, 1, hat_main)
    fill_rect(sprite, 5, 7, 5, 1, hat_hi)
    fill_rect(sprite, 14, 7, 5, 1, hat_shade)

    # Glowing headlamp centered on crown
    fill_rect(sprite, 9, 2, 6, 5, hat_outline)
    fill_rect(sprite, 10, 3, 4, 3, rgba(0xFEF08A, 175))
    fill_rect(sprite, 10, 3, 4, 2, hat_hi)
    fill_rect(sprite, 11, 3, 2, 2, lamp_core)
    set_px(sprite, 11, 1, rgba(0xFEF08A, 170))
    set_px(sprite, 12, 1, rgba(0xFEF08A, 170))

    # Subtle twinkling corner sparkles (golden & cyan)
    gold = rgba(0xFDE047)
    cyan = rgba(0x67E8F9)
    white = rgba(0xFFFFFF)
    for cx, cy, col in [(3, 3, gold), (20, 4, cyan)]:
        set_px(sprite, cx, cy - 1, col)
        set_px(sprite, cx, cy + 1, col)
        set_px(sprite, cx - 1, cy, col)
        set_px(sprite, cx + 1, cy, col)
        set_px(sprite, cx, cy, white)

    return sprite


def rounded_rect_sdf(x, y, left, top, right, bottom, radius):
    cx = (left + right) * 0.5
    cy = (top + bottom) * 0.5
    hw = (right - left) * 0.5 - radius
    hh = (bottom - top) * 0.5 - radius
    dx = abs(x - cx) - hw
    dy = abs(y - cy) - hh
    ox = dx if dx > 0.0 else 0.0
    oy = dy if dy > 0.0 else 0.0
    outside = (ox * ox + oy * oy) ** 0.5
    inside = min(max(dx, dy), 0.0)
    return outside + inside - radius


def lerp_color(c0, c1, t):
    return (
        c0[0] + (c1[0] - c0[0]) * t,
        c0[1] + (c1[1] - c0[1]) * t,
        c0[2] + (c1[2] - c0[2]) * t,
    )


def render_icon_rgba(size, sprite):
    """Render an RGBA square icon with macOS squircle badge and nearest-neighbor Brownie."""
    pixels = bytearray(size * size * 4)

    margin = size * 0.098
    left = margin
    top = margin
    right = size - margin
    bottom = size - margin
    badge_size = right - left
    radius = badge_size * 0.225  # ~18.5% of full canvas (macOS icon proportion)

    c_top = (0x1E, 0x1B, 0x4B)     # twilight indigo
    c_mid = (0x17, 0x25, 0x54)     # deep blue
    c_bot = (0x0F, 0x3D, 0x3E)     # cozy pine
    border_col = (0xFE, 0xF3, 0xC7)  # subtle warm hairline
    border_width = max(1.0, size * 0.008)
    aa_width = 1.25

    # Position the 24x24 pixel Brownie centered inside the badge with crisp padding.
    sprite_draw_size = badge_size * 0.78
    sprite_x0 = (size - sprite_draw_size) * 0.5
    sprite_y0 = (size - sprite_draw_size) * 0.5 + badge_size * 0.015
    sprite_inv = SPRITE_SIZE / sprite_draw_size

    glow_cx = size * 0.5
    glow_cy = sprite_y0 + sprite_draw_size * 0.16
    glow_r = badge_size * 0.36
    glow_r2 = glow_r * glow_r

    # Precompute vertical gradient table per row for fast rendering.
    row_bg = []
    for y in range(size):
        t = (y + 0.5 - top) / badge_size
        if t < 0.0:
            t = 0.0
        elif t > 1.0:
            t = 1.0
        if t < 0.5:
            row_bg.append(lerp_color(c_top, c_mid, t * 2.0))
        else:
            row_bg.append(lerp_color(c_mid, c_bot, (t - 0.5) * 2.0))

    # Precompute nearest-neighbor sprite column/row lookup.
    sx_map = [
        int((x + 0.5 - sprite_x0) * sprite_inv)
        if sprite_x0 <= x + 0.5 < sprite_x0 + sprite_draw_size
        else -1
        for x in range(size)
    ]
    sy_map = [
        int((y + 0.5 - sprite_y0) * sprite_inv)
        if sprite_y0 <= y + 0.5 < sprite_y0 + sprite_draw_size
        else -1
        for y in range(size)
    ]

    for y in range(size):
        py = y + 0.5
        base_r, base_g, base_b = row_bg[y]
        sy = sy_map[y]
        row_offset = y * size * 4
        dy_g = py - glow_cy
        dy_g2 = dy_g * dy_g
        sprite_row = sy * SPRITE_SIZE * 4 if 0 <= sy < SPRITE_SIZE else -1

        for x in range(size):
            px = x + 0.5
            dist = rounded_rect_sdf(px, py, left, top, right, bottom, radius)
            if dist > aa_width:
                continue

            if dist <= -aa_width:
                badge_alpha = 1.0
            else:
                badge_alpha = 0.5 - (dist / (2.0 * aa_width))
                if badge_alpha <= 0.0:
                    continue
                if badge_alpha > 1.0:
                    badge_alpha = 1.0

            r = base_r
            g = base_g
            b = base_b

            # Soft warm headlamp halo behind the top of the sprite
            dx_g = px - glow_cx
            d2 = dx_g * dx_g + dy_g2
            if d2 < glow_r2:
                gfall = 1.0 - (d2 / glow_r2)
                glow_a = 0.20 * gfall * gfall
                r = r + (254.0 - r) * glow_a
                g = g + (240.0 - g) * glow_a
                b = b + (138.0 - b) * glow_a

            # Subtle warm inner hairline border
            if -border_width - aa_width < dist < -aa_width * 0.2:
                ba = 0.22
                if dist < -border_width:
                    ba *= max(0.0, 1.0 + (dist + border_width) / aa_width)
                r = r + (border_col[0] - r) * ba
                g = g + (border_col[1] - g) * ba
                b = b + (border_col[2] - b) * ba

            # Composite crisp nearest-neighbor pixel Brownie
            sx = sx_map[x]
            if sprite_row >= 0 and 0 <= sx < SPRITE_SIZE:
                sidx = sprite_row + sx * 4
                sa = sprite[sidx + 3]
                if sa > 0:
                    sf = sa / 255.0
                    inv = 1.0 - sf
                    r = sprite[sidx] * sf + r * inv
                    g = sprite[sidx + 1] * sf + g * inv
                    b = sprite[sidx + 2] * sf + b * inv

            idx = row_offset + x * 4
            pixels[idx] = min(255, max(0, int(round(r))))
            pixels[idx + 1] = min(255, max(0, int(round(g))))
            pixels[idx + 2] = min(255, max(0, int(round(b))))
            pixels[idx + 3] = min(255, max(0, int(round(badge_alpha * 255.0))))

    return pixels


def png_chunk(chunk_type, data):
    crc = zlib.crc32(chunk_type)
    crc = zlib.crc32(data, crc) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def encode_png_rgba(width, height, rgba_bytes):
    stride = width * 4
    raw = bytearray((stride + 1) * height)
    for y in range(height):
        src_start = y * stride
        dst_start = y * (stride + 1)
        raw[dst_start] = 0  # filter type None
        raw[dst_start + 1 : dst_start + 1 + stride] = rgba_bytes[src_start : src_start + stride]

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=6)
    return (
        b"\x89PNG\r\n\x1a\n"
        + png_chunk(b"IHDR", ihdr)
        + png_chunk(b"IDAT", idat)
        + png_chunk(b"IEND", b"")
    )


def write_file(path, data):
    parent = os.path.dirname(os.path.abspath(path))
    if parent:
        os.makedirs(parent, exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)


def main():
    parser = argparse.ArgumentParser(description="Generate pixel-art Brownie macOS AppIcon assets.")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--iconset", help="Output directory for Apple .iconset PNG files.")
    group.add_argument("--icns", help="Output path for standalone PNG-packed .icns file.")
    group.add_argument("--preview", help="Output path for a single 512x512 preview PNG.")
    args = parser.parse_args()

    sprite = build_brownie_sprite()
    png_cache = {}

    def get_png(size):
        if size not in png_cache:
            png_cache[size] = encode_png_rgba(size, size, render_icon_rgba(size, sprite))
        return png_cache[size]

    if args.iconset:
        os.makedirs(args.iconset, exist_ok=True)
        for filename, size in ICONSET_SPECS:
            write_file(os.path.join(args.iconset, filename), get_png(size))
    elif args.icns:
        chunks = bytearray()
        for ostype, size in ICNS_CHUNKS:
            png_data = get_png(size)
            chunks.extend(ostype)
            chunks.extend(struct.pack(">I", len(png_data) + 8))
            chunks.extend(png_data)
        total_len = len(chunks) + 8
        icns_bytes = b"icns" + struct.pack(">I", total_len) + bytes(chunks)
        write_file(args.icns, icns_bytes)
    elif args.preview:
        write_file(args.preview, get_png(512))


if __name__ == "__main__":
    main()
