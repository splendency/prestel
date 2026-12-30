"""Separates the renders from render-computer.py into the layers of Prestel.icon.

python3 Icon/Source/split-layers.py <render folder> Icon/Prestel.icon
Every part becomes a plain SVG shape that Icon Composer colors, plus PNGs that hold only its light
(white) and shadow (black). Writes Assets only; icon.json is edited in Icon Composer.
"""
import math
import os
import sys

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

renders, icon = sys.argv[1:3]
assets = os.path.join(icon, "Assets")
os.makedirs(assets, exist_ok=True)

SIZE, POINTS, LEFT, TOP = 1024, 14, 204, 148


def rounded(left, top, right, bottom, radius):
    """The outline from render-computer.py, in canvas points."""
    x0, y0, x1, y1 = LEFT + left * POINTS, TOP + top * POINTS, LEFT + right * POINTS, TOP + bottom * POINTS
    r = radius * POINTS
    points = []
    for cx, cy, start in ((x1 - r, y0 + r, 0), (x0 + r, y0 + r, 90), (x0 + r, y1 - r, 180), (x1 - r, y1 - r, 270)):
        for i in range(25):
            angle = math.radians(start + 90 * i / 24)
            c, s = math.cos(angle), math.sin(angle)
            points.append((cx + r * math.copysign(abs(c) ** 0.86, c), cy - r * math.copysign(abs(s) ** 0.86, s)))
    return points


def save_svg(name, body):
    with open(os.path.join(assets, f"{name}.svg"), "w") as file:
        file.write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{SIZE}" height="{SIZE}" '
                   f'viewBox="0 0 {SIZE} {SIZE}">{body}</svg>\n')


def shape(name, *outlines):
    """Writes a shape whose first outline is solid and whose other outlines are holes."""
    path = "".join("M" + "L".join(f"{x:.2f} {y:.2f}" for x, y in rounded(*o)) + "Z" for o in outlines)
    save_svg(name, f'<path fill-rule="evenodd" d="{path}"/>')


def mask(*outlines):
    scale = 4
    image = Image.new("L", (SIZE * scale, SIZE * scale))
    draw = ImageDraw.Draw(image)
    for i, o in enumerate(outlines):
        draw.polygon([(x * scale, y * scale) for x, y in rounded(*o)], fill=0 if i else 255)
    return image.resize((SIZE, SIZE), Image.LANCZOS)


def save_alpha(name, alpha, value):
    """Writes a layer of one gray value that is visible only where alpha says."""
    gray = Image.new("L", (SIZE, SIZE), value)
    Image.merge("RGBA", (gray, gray, gray, alpha)).save(os.path.join(assets, f"{name}.png"), optimize=True)


def light_and_shade(name, parts, clip, suffix=""):
    """Splits a render into what is brighter and what is darker than the part's own plain color.

    The plain color is a vertical gradient fitted to the middle tones of each row, so laying the two
    layers over a shape with that gradient gives the render back.
    """
    light, shade = np.zeros((SIZE, SIZE)), np.zeros((SIZE, SIZE))
    for part in parts:
        pixels = np.asarray(Image.open(os.path.join(renders, f"{part}.png")).convert("RGBA")).astype(float) / 255
        tone, solid = pixels[..., :3].mean(2), (pixels[..., 3] > 0.05) & (np.asarray(clip) > 0)
        rows = np.where(solid.sum(1) > 4)[0]
        if len(rows) == 0:
            continue
        slope, start = np.polyfit(rows, [np.median(tone[y][solid[y]]) for y in rows], 1)
        plain = np.clip(start + slope * np.arange(SIZE), 0.02, 0.98)[:, None]
        light = np.where(solid, np.clip((tone - plain) / (1 - plain), 0, 1), light)
        shade = np.where(solid, np.clip(1 - tone / plain, 0, 1), shade)
    for kind, amount, value in (("Highlight", light, 255), ("Shade", shade, 0)):
        # Levels this faint are render noise and would dirty the plain color.
        amount = np.clip((amount - 0.012) / 0.988, 0, 1)
        alpha = Image.fromarray((amount * 255).round().astype("uint8"))
        save_alpha(f"{name} {kind}{suffix}", ImageChops.multiply(alpha, clip), value)


def cast(name, source, offset, blur, opacity, clip=None):
    """Writes the soft shadow that a mask throws below itself."""
    shadow = ImageChops.offset(source, 0, offset).filter(ImageFilter.GaussianBlur(blur)).point(lambda a: a * opacity)
    save_alpha(name, ImageChops.multiply(shadow, clip) if clip else shadow, 0)


MONITOR = ((0, 0, 44, 38.6, 3.6), (5, 6, 39, 32, 2.6))
FRAME = ((4.4, 5.4, 39.6, 32.6, 2.8), (6, 7, 38, 31, 2.0))
SCREEN = (5.8, 6.8, 38.2, 31.2, 2.2)
BASE = ((0, 40, 44, 50, 2.0), (22, 43.4, 39, 45.6, 1.0), (5, 43, 8, 46, 0.8))
BUTTON = (5.55, 43.55, 7.45, 45.45, 0.5)
NECK = (1.6, 36, 42.4, 42, 0.6)
FEET = ((4, 48, 10, 51.6, 0.7), (34, 48, 40, 51.6, 0.7))

shape("Monitor", *MONITOR)
shape("Screen Frame", *FRAME)
shape("Screen", SCREEN)
shape("Base", *BASE)
shape("Power Button", BUTTON)
shape("Drive Slot", (21, 42.8, 40, 46.2, 0.6))
shape("Button Hole", (4.4, 42.4, 8.6, 46.6, 0.6))
shape("Neck", NECK)
shape("Feet", *FEET)

feet = ImageChops.lighter(mask(FEET[0]), mask(FEET[1]))
for mode, suffix in (("Light", ""), ("Dark", " Dark")):
    light_and_shade("Monitor", [f"Monitor {mode}"], mask(*MONITOR), suffix)
    light_and_shade("Base", [f"Base {mode}"], mask(*BASE), suffix)
light_and_shade("Screen Frame", ["Screen Frame Light"], mask((5.1, 6.1, 38.9, 31.9, 2.5), FRAME[1]))
light_and_shade("Power Button", ["Power Button Light"], mask(BUTTON))
light_and_shade("Feet", ["Feet Dark"], feet)

below = ImageChops.lighter(mask(*BASE), mask(NECK))
cast("Monitor Shadow", mask(MONITOR[0]), 16, 9, 0.6, below)
cast("Base Shadow", mask(BASE[0]), 10, 6, 0.7, feet)
cast("Screen Inner Shadow", ImageChops.invert(mask(SCREEN)), 14, 13, 0.75, mask(SCREEN))
cast("Slot Inner Shadow", ImageChops.invert(mask(BASE[1])), 6, 4, 0.7, mask((21, 42.8, 40, 46.2, 0.6)))

ground = Image.new("L", (SIZE, SIZE))
draw = ImageDraw.Draw(ground)
draw.rounded_rectangle((236, 858, 788, 884), 13, fill=150)
for left in (4, 34):
    draw.rounded_rectangle((LEFT + left * POINTS - 6, 862, LEFT + (left + 6) * POINTS + 6, 880), 9, fill=255)
save_alpha("Ground Shadow", ground.filter(ImageFilter.GaussianBlur(11)).point(lambda a: a * 0.5), 0)

# The prompt: a rounded chevron and cursor, and the glow they throw on the screen.
half = 1.75 * POINTS
tip = (LEFT + 18.6 * POINTS, TOP + 19 * POINTS)
start = (LEFT + 12.4 * POINTS, TOP + 13.6 * POINTS)
end = (start[0], 2 * tip[1] - start[1])
length = math.dist(start, tip)
nx, ny = (tip[1] - start[1]) / length * half, -(tip[0] - start[0]) / length * half
inner = tip[0] - half * length / (tip[1] - start[1])
arc = f"A{half} {half} 0 0 1 "
save_svg("Chevron", f'<path d="M{start[0] + nx:.2f} {start[1] + ny:.2f}L{tip[0] + nx:.2f} {tip[1] + ny:.2f}'
                    f'{arc}{tip[0] + nx:.2f} {tip[1] - ny:.2f}L{end[0] + nx:.2f} {end[1] - ny:.2f}'
                    f'{arc}{end[0] - nx:.2f} {end[1] + ny:.2f}L{inner:.2f} {tip[1]:.2f}'
                    f'L{start[0] - nx:.2f} {start[1] - ny:.2f}{arc}{start[0] + nx:.2f} {start[1] + ny:.2f}Z"/>')
cursor = [LEFT + 22.2 * POINTS, TOP + 22.65 * POINTS, LEFT + 32.4 * POINTS, TOP + 26.15 * POINTS]
save_svg("Cursor", f'<rect x="{cursor[0]:.1f}" y="{cursor[1]:.1f}" width="{cursor[2] - cursor[0]:.1f}" '
                   f'height="{cursor[3] - cursor[1]:.1f}" rx="{half}"/>')

glow = Image.new("L", (SIZE, SIZE))
draw = ImageDraw.Draw(glow)
draw.line([start, tip, end], fill=255, width=int(2 * half), joint="curve")
draw.rounded_rectangle(cursor, half, fill=255)
glow = ImageChops.add(glow.filter(ImageFilter.GaussianBlur(16)), glow.filter(ImageFilter.GaussianBlur(44)))
save_alpha("Prompt Glow", ImageChops.multiply(glow.point(lambda a: min(255, a) * 0.45), mask(SCREEN)), 255)

# The reflection covers the top of the screen and fades out along a shallow curve.
bow = Image.new("L", (SIZE, SIZE))
ImageDraw.Draw(bow).ellipse((-500, -900, 1300, 400), fill=255)
fade = Image.fromarray((np.clip((420 - np.arange(SIZE)) / 190, 0, 1)[:, None] * np.ones(SIZE) * 60).astype("uint8"))
inset = mask((6.5, 7.5, 37.5, 30.5, 1.7))
save_alpha("Screen Reflection",
           ImageChops.multiply(ImageChops.multiply(bow.filter(ImageFilter.GaussianBlur(22)), fade), inset), 255)
