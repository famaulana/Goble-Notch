"""Generates the GitHub social preview (1280x640) from the same pet and colours as the app icon.

Run from the repo root:  python3 scripts/assets/make_social.py
Writes docs/assets/social-preview.png. Upload it in GitHub: Settings > General > Social preview.
"""
from PIL import Image, ImageDraw, ImageFilter, ImageFont
import os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_icon import render, PET, HONEY, BG_TOP, BG_BOTTOM  # single source of truth

W, H, SS = 1280, 640, 2

# Fonts: SF Pro on macOS, Inter elsewhere, then whatever is available.
FONT_CANDIDATES = {
    "bold": ["/System/Library/Fonts/SFNSRounded.ttf", "/System/Library/Fonts/SFNS.ttf",
             "/usr/share/fonts/opentype/inter/InterDisplay-Bold.otf",
             "/System/Library/Fonts/Helvetica.ttc", "DejaVuSans-Bold.ttf"],
    "medium": ["/System/Library/Fonts/SFNS.ttf",
               "/usr/share/fonts/opentype/inter/InterDisplay-Medium.otf",
               "/System/Library/Fonts/Helvetica.ttc", "DejaVuSans.ttf"],
}


def font(kind, size):
    for path in FONT_CANDIDATES[kind]:
        try:
            f = ImageFont.truetype(path, size)
            if path.endswith("SFNS.ttf"):  # variable font: pick a weight
                try:
                    f.set_variation_by_name("Bold" if kind == "bold" else "Medium")
                except Exception:
                    pass
            return f
        except OSError:
            continue
    return ImageFont.load_default()


def main(root="."):
    N_W, N_H = W * SS, H * SS
    img = Image.new("RGBA", (N_W, N_H))
    d = ImageDraw.Draw(img)
    for y in range(N_H):
        t = y / N_H
        col = tuple(int(BG_TOP[k] + (BG_BOTTOM[k] - BG_TOP[k]) * t) for k in range(3)) + (255,)
        d.line([(0, y), (N_W, y)], fill=col)

    # black notch fused to the top edge, centred, like the real thing
    nw, nh = 300 * SS, 64 * SS
    nx = (N_W - nw) // 2
    d.rounded_rectangle([nx, -40 * SS, nx + nw, nh], radius=32 * SS, fill=(0, 0, 0, 255))
    d.ellipse([N_W // 2 - 7 * SS, nh // 2 - 9 * SS, N_W // 2 + 7 * SS, nh // 2 + 5 * SS], fill=(28, 34, 60, 255))

    # warm glow behind the icon
    icon_size = 400 * SS
    ix, iy = 110 * SS, (N_H - icon_size) // 2 + 20 * SS
    glow = Image.new("RGBA", (N_W, N_H), (0, 0, 0, 0))
    r = 260 * SS
    cx, cy = ix + icon_size // 2, iy + icon_size // 2
    ImageDraw.Draw(glow).ellipse([cx - r, cy - r, cx + r, cy + r], fill=HONEY + (60,))
    img = Image.alpha_composite(img, glow.filter(ImageFilter.GaussianBlur(110 * SS)))

    icon = render(1024, small=False).resize((icon_size, icon_size), Image.LANCZOS)
    img.alpha_composite(icon, (ix, iy))

    d = ImageDraw.Draw(img)
    tx = ix + icon_size + 70 * SS
    title = font("bold", 104 * SS)
    tag = font("medium", 44 * SS)
    sub = font("medium", 28 * SS)

    y = 190 * SS
    d.text((tx, y), "Goble", font=title, fill=(245, 245, 247, 255))
    gw = d.textlength("Goble ", font=title)
    d.text((tx + gw, y), "Notch", font=title, fill=HONEY + (255,))

    y += 140 * SS
    d.text((tx, y), "Click it. Shake it.", font=tag, fill=(245, 245, 247, 255))
    dw = d.textlength("Click it. Shake it. ", font=tag)
    d.text((tx + dw, y), "Done.", font=tag, fill=HONEY + (255,))

    y += 76 * SS
    d.text((tx, y), "The all-in-one notch app for Mac", font=sub, fill=(142, 142, 147, 255))
    y += 42 * SS
    d.text((tx, y), "Free & open source  ·  Apple Silicon & Intel  ·  macOS 14+", font=sub, fill=(142, 142, 147, 255))

    out = img.resize((W, H), Image.LANCZOS).convert("RGB")
    os.makedirs(os.path.join(root, "docs/assets"), exist_ok=True)
    out.save(os.path.join(root, "docs/assets/social-preview.png"), optimize=True)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else ".")
