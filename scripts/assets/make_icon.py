"""Generates the Goble app icon set from the same 13x11 pixel pet as the menu-bar icon.

Run from the repo root:  python3 scripts/assets/make_icon.py
Writes GobleNotch/Resources/Assets.xcassets/AppIcon.appiconset/* and docs/assets/icon.png.
"""
from PIL import Image, ImageDraw, ImageFilter
import json, os, sys

# Same grid as GobleNotch/App/TrayIcon.swift — keep the two in sync.
PET = [
    "....XXXXX....",
    "..XXXXXXXXX..",
    ".XXXXXXXXXXX.",
    ".XX.XXXXX.XX.",
    "XXX.XXXXX.XXX",
    "XXXXXXXXXXXXX",
    "XXXX.....XXXX",
    "XXXX.....XXXX",
    "XXXXX...XXXXX",
    ".XXXXXXXXXXX.",
    "..XXXXXXXXX..",
]

# Brand colours
HONEY = (255, 200, 72)        # pet body
HONEY_LIGHT = (255, 226, 140)  # top-left highlight
HONEY_DARK = (232, 160, 40)    # lower rows, gives volume
BG_TOP = (30, 32, 52)          # smoked glass, top
BG_BOTTOM = (11, 12, 20)       # smoked glass, bottom
NOTCH = (0, 0, 0)

SS = 4  # supersampling


def squircle_mask(n, inset, exp=4.0):
    """Continuous-corner (superellipse) mask, closer to Apple's icon shape than a rounded rect."""
    m = Image.new("L", (n, n), 0)
    px = m.load()
    a = (n - 2 * inset) / 2
    c = n / 2
    for y in range(n):
        dy = abs((y + 0.5 - c) / a)
        if dy > 1:
            continue
        # |x|^e + |y|^e <= 1  ->  |x| <= (1 - |y|^e)^(1/e)
        dx = (1 - dy ** exp) ** (1 / exp) * a
        x0, x1 = int(c - dx), int(c + dx)
        for x in range(max(0, x0), min(n, x1)):
            px[x, y] = 255
    return m


HOLE = (24, 18, 30)            # eyes and mouth


def draw_pet(d, ox, oy, p, shaded=True):
    rows = len(PET)
    for j, row in enumerate(PET):
        for i, ch in enumerate(row):
            if ch != "X":
                # holes inside the face (eyes, mouth) get a solid dark fill so they read crisply
                inside = 0 < i < len(row) - 1 and "X" in row[:i] and "X" in row[i + 1:] and 2 < j < rows - 2
                if inside:
                    d.rectangle([ox + i * p, oy + j * p, ox + (i + 1) * p - 1, oy + (j + 1) * p - 1], fill=HOLE + (255,))
                continue
            col = HONEY
            if shaded:
                if j >= rows - 2:
                    col = HONEY_DARK
                # highlight: a 2-pixel glint on the upper-left of the head
                if (i, j) in {(3, 1), (2, 2)}:
                    col = HONEY_LIGHT
            d.rectangle([ox + i * p, oy + j * p, ox + (i + 1) * p - 1, oy + (j + 1) * p - 1], fill=col + (255,))


def render(size_full=1024, small=False):
    S = size_full
    N = S * SS
    inset = 100 * SS  # Apple grid: 824pt shape inside 1024 canvas
    mask = squircle_mask(N, inset)

    # background gradient
    bg = Image.new("RGBA", (N, N))
    gd = ImageDraw.Draw(bg)
    for y in range(N):
        t = y / N
        col = tuple(int(BG_TOP[k] + (BG_BOTTOM[k] - BG_TOP[k]) * t) for k in range(3)) + (255,)
        gd.line([(0, y), (N, y)], fill=col)

    body = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    body.paste(bg, (0, 0), mask)

    cols, rows = len(PET[0]), len(PET)
    if small:
        p = 50 * SS                      # pet fills the icon at 16/32 px
        oy = (N - rows * p) // 2 + 10 * SS
    else:
        p = 40 * SS
        oy = 400 * SS
    ox = (N - cols * p) // 2

    # warm glow behind the pet
    glow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    gw = ImageDraw.Draw(glow)
    cx, cy = N // 2, oy + rows * p // 2
    r = int(cols * p * 0.62)
    gw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=HONEY + (55,))
    glow = glow.filter(ImageFilter.GaussianBlur(90 * SS))
    gl = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    gl.paste(glow, (0, 0), mask)
    body = Image.alpha_composite(body, gl)

    d = ImageDraw.Draw(body)
    if not small:
        # black notch fused to the top edge (the "hardware anchor" from the design doc)
        nw, nh = 360 * SS, 118 * SS
        nx = (N - nw) // 2
        notch = Image.new("RGBA", (N, N), (0, 0, 0, 0))
        ImageDraw.Draw(notch).rounded_rectangle([nx, inset - 80 * SS, nx + nw, inset + nh], radius=60 * SS, fill=NOTCH + (255,))
        nm = Image.new("RGBA", (N, N), (0, 0, 0, 0))
        nm.paste(notch, (0, 0), mask)
        body = Image.alpha_composite(body, nm)
        d = ImageDraw.Draw(body)
        # tiny camera dot
        cr = 14 * SS
        ccx, ccy = N // 2, inset + nh // 2 - 4 * SS
        d.ellipse([ccx - cr, ccy - cr, ccx + cr, ccy + cr], fill=(28, 34, 60, 255))

    draw_pet(d, ox, oy, p, shaded=not small)

    # thin glass edge: light at the top, fading down
    edge = Image.new("L", (N, N), 0)
    inner = squircle_mask(N, inset + 5 * SS)
    from PIL import ImageChops
    edge = ImageChops.subtract(mask, inner)
    fade = Image.new("L", (N, N))
    fd = ImageDraw.Draw(fade)
    for y in range(N):
        fd.line([(0, y), (N, y)], fill=int(120 * (1 - y / N) + 25))
    edge = ImageChops.multiply(edge, fade)
    stroke = Image.new("RGBA", (N, N), (255, 255, 255, 0))
    stroke.putalpha(edge)
    body = Image.alpha_composite(body, stroke)

    # soft drop shadow under the shape
    sh = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    shm = mask.filter(ImageFilter.GaussianBlur(22 * SS)).point(lambda v: int(v * 0.45))
    sh.paste(Image.new("RGBA", (N, N), (0, 0, 0, 255)), (0, 12 * SS), shm)
    out = body if small else Image.alpha_composite(sh, body)
    return out.resize((S, S), Image.LANCZOS)


def main(root="."):
    big = render(1024, small=False)
    small = render(1024, small=True)
    out = os.path.join(root, "GobleNotch/Resources/Assets.xcassets/AppIcon.appiconset")
    os.makedirs(out, exist_ok=True)
    images = []
    for pt in [16, 32, 128, 256, 512]:
        for sc in [1, 2]:
            px = pt * sc
            src = small if px <= 64 else big
            fn = f"icon_{pt}x{pt}{'@2x' if sc == 2 else ''}.png"
            src.resize((px, px), Image.LANCZOS).save(os.path.join(out, fn))
            images.append({"idiom": "mac", "size": f"{pt}x{pt}", "scale": f"{sc}x", "filename": fn})
    json.dump({"images": images, "info": {"version": 1, "author": "xcode"}},
              open(os.path.join(out, "Contents.json"), "w"), indent=2)
    json.dump({"info": {"version": 1, "author": "xcode"}},
              open(os.path.join(root, "GobleNotch/Resources/Assets.xcassets/Contents.json"), "w"), indent=2)
    os.makedirs(os.path.join(root, "docs/assets"), exist_ok=True)
    big.resize((256, 256), Image.LANCZOS).save(os.path.join(root, "docs/assets/icon.png"))
    big.save(os.path.join(root, "docs/assets/icon-1024.png"))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else ".")
