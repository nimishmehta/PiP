"""Generates the PiP app icon (Assets/AppIcon.icns) — run: python3 Assets/make_icon.py

Design: macOS-style rounded square, deep indigo gradient; a large "screen" outline
with a bright floating mini-window docked in the bottom-right corner.
"""
import os
import subprocess
import tempfile

from PIL import Image, ImageDraw, ImageFilter

S = 1024
HERE = os.path.dirname(os.path.abspath(__file__))


def vertical_gradient(size, top, bottom):
    w, h = size
    grad = Image.new("RGB", (1, h))
    for y in range(h):
        t = y / (h - 1)
        grad.putpixel((0, y), tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    return grad.resize((w, h))


def rounded_mask(size, box, radius):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle(box, radius=radius, fill=255)
    return m


def render(scale=4):
    s = S * scale
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))

    # Base tile (Apple grid: 824px tile centred in 1024 canvas)
    inset, radius = 100 * scale, 186 * scale
    tile_box = (inset, inset, s - inset, s - inset)

    shadow = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        (tile_box[0], tile_box[1] + 14 * scale, tile_box[2], tile_box[3] + 14 * scale),
        radius=radius, fill=(0, 0, 0, 110))
    img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(22 * scale)))

    bg = vertical_gradient((s, s), (52, 56, 120), (18, 20, 48)).convert("RGBA")
    img.paste(bg, (0, 0), rounded_mask((s, s), tile_box, radius))

    d = ImageDraw.Draw(img)

    # Big "screen" outline
    sx0, sy0, sx1, sy1 = 220 * scale, 270 * scale, 804 * scale, 700 * scale
    d.rounded_rectangle((sx0, sy0, sx1, sy1), radius=46 * scale,
                        outline=(255, 255, 255, 120), width=26 * scale)

    # Floating mini window (bottom-right) with glow
    mx0, my0, mx1, my1 = 520 * scale, 500 * scale, 856 * scale, 744 * scale
    glow = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    ImageDraw.Draw(glow).rounded_rectangle((mx0, my0, mx1, my1), radius=40 * scale,
                                           fill=(80, 170, 255, 170))
    img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(40 * scale)))

    mini = vertical_gradient((mx1 - mx0, my1 - my0), (110, 196, 255), (40, 110, 255)).convert("RGBA")
    img.paste(mini, (mx0, my0), rounded_mask((mx1 - mx0, my1 - my0),
                                             (0, 0, mx1 - mx0, my1 - my0), 40 * scale))

    # Play triangle in the mini window
    cx, cy, r = (mx0 + mx1) / 2 + 8 * scale, (my0 + my1) / 2, 62 * scale
    d.polygon([(cx - r * 0.75, cy - r), (cx - r * 0.75, cy + r), (cx + r, cy)], fill=(255, 255, 255, 245))

    return img.resize((S, S), Image.LANCZOS)


def main():
    icon = render()
    icon.save(os.path.join(HERE, "AppIcon.png"))

    with tempfile.TemporaryDirectory() as tmp:
        iconset = os.path.join(tmp, "AppIcon.iconset")
        os.makedirs(iconset)
        for base in (16, 32, 128, 256, 512):
            for mult in (1, 2):
                px = base * mult
                name = f"icon_{base}x{base}{'@2x' if mult == 2 else ''}.png"
                icon.resize((px, px), Image.LANCZOS).save(os.path.join(iconset, name))
        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", os.path.join(HERE, "AppIcon.icns")], check=True)
    print("Wrote Assets/AppIcon.png and Assets/AppIcon.icns")


if __name__ == "__main__":
    main()
