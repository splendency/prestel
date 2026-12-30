"""Draws the soft light and shadow layers of a three-quarter computer icon.

python3 light-layers.py <name>.icon
Reads the outlines in Assets and writes the PNG layers next to them; icon.json places them.
"""
import os
import re
import sys

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

assets = os.path.join(sys.argv[1], "Assets")
SIZE, SCALE = 1024, 2


def outline(name):
    """The first closed path of a layer, as canvas points."""
    path = re.search(r' d="M([^Z"]*)', open(os.path.join(assets, f"{name}.svg")).read()).group(1)
    return np.array(re.findall(r"(-?[\d.]+) (-?[\d.]+)", path), float)


def mask(name):
    image = Image.new("L", (SIZE * SCALE, SIZE * SCALE))
    ImageDraw.Draw(image).polygon([tuple(p) for p in outline(name) * SCALE], fill=255)
    return image.resize((SIZE, SIZE), Image.LANCZOS)


def save(name, color, alpha):
    image = Image.new("RGBA", (SIZE, SIZE), color + (0,))
    image.putalpha(alpha)
    image.save(os.path.join(assets, f"{name}.png"), optimize=True)


def sides(part, depth):
    """Lights the faces that run back from a front outline by the direction each one points in."""
    points = outline(f"{part} Front")
    ahead = np.roll(points, -1, 0)
    normal = np.stack([(ahead - points)[:, 1], -(ahead - points)[:, 0]], 1)
    normal /= np.linalg.norm(normal, axis=1)[:, None] + 1e-9
    if np.mean(np.sum(normal * (points - points.mean(0)), 1)) < 0:
        normal = -normal
    light, shade = (Image.new("L", (SIZE * SCALE,) * 2) for _ in range(2))
    draw_light, draw_shade = ImageDraw.Draw(light), ImageDraw.Draw(shade)
    steps, depth = 48, np.array(depth, float)
    for p, q, (nx, ny) in zip(points, ahead, normal):
        if np.dot((nx, ny), depth) <= 0:
            continue
        up, right = max(-ny, 0), max(nx, 0)
        gloss = np.exp(-((nx - 0.62) / 0.16) ** 2) if ny < 0 else 0
        for i in range(steps):
            t = i / steps
            quad = [tuple((c + depth * s) * SCALE) for c, s in ((p, t), (q, t), (q, t + 1.6 / steps), (p, t + 1.6 / steps))]
            draw_light.polygon(quad, fill=int(255 * min(1, 0.55 * up ** 3 * (1 - 0.45 * t) + 0.5 * gloss * (1 - 0.6 * t)
                                                       + 0.3 * right ** 4 * t ** 2.5)))
            draw_shade.polygon(quad, fill=int(255 * 0.34 * right ** 4 * (1 - t) ** 1.4))
    body = mask(f"{part} Body")
    for kind, color, image in (("Light", (214, 238, 255), light), ("Shade", (10, 20, 150), shade)):
        soft = image.resize((SIZE, SIZE), Image.LANCZOS).filter(ImageFilter.GaussianBlur(5))
        save(f"{part} {kind}", color, ImageChops.multiply(soft, body))


def inside(part, depth):
    """Draws what shows through a glass body: its far edge, and the light that gathers along it."""
    far = outline(f"{part} Front") + np.array(depth)
    image = Image.new("L", (SIZE * SCALE, SIZE * SCALE))
    ImageDraw.Draw(image).polygon([tuple(p) for p in far * SCALE], fill=255)
    back = image.resize((SIZE, SIZE), Image.LANCZOS)
    body = mask(f"{part} Body")
    rim = ImageChops.subtract(back, back.filter(ImageFilter.GaussianBlur(3)).point(lambda a: max(0, a * 2 - 255)))
    gather = ImageChops.subtract(back, back.filter(ImageFilter.GaussianBlur(26)))
    glow = ImageChops.add(rim.point(lambda a: a * 0.6), gather.point(lambda a: min(255, a * 1.1)))
    save(f"{part} Inside", (190, 236, 255), ImageChops.multiply(glow, body))


for part, depth in (("Monitor", (148, -101)), ("Base", (180, -122))):
    sides(part, depth)
    inside(part, depth)

y, x = np.mgrid[0:SIZE, 0:SIZE].astype(float)
screen = mask("Screen")
prompt = ImageChops.lighter(mask("Chevron"), mask("Cursor"))
glow = ImageChops.add(prompt.filter(ImageFilter.GaussianBlur(14)).point(lambda a: a * 0.35),
                      prompt.filter(ImageFilter.GaussianBlur(46)).point(lambda a: a * 0.75))
save("Prompt Glow", (90, 170, 255), ImageChops.multiply(glow, screen))

pool = np.exp(-(((x - 470) / 190) ** 2 + ((y - 690 - (x - 470) * 0.27) / 105) ** 2)) * 215
save("Screen Light", (40, 130, 255), ImageChops.multiply(Image.fromarray(pool.astype("uint8")), screen))

sheen = np.clip(1 - (y - 298 - (x - 265) * 0.27) / 170, 0, 1) ** 1.6 * 44
save("Screen Reflection", (255, 255, 255), ImageChops.multiply(Image.fromarray(sheen.astype("uint8")), screen))

contact = ImageChops.offset(mask("Monitor Front"), 14, 26).filter(ImageFilter.GaussianBlur(16)).point(lambda a: a * 0.7)
save("Contact Shadow", (14, 28, 150), ImageChops.multiply(contact, ImageChops.lighter(mask("Base Body"), mask("Base Front"))))

whole = ImageChops.lighter(mask("Base Body"), mask("Monitor Body"))
halo = ImageChops.offset(whole, 0, 34).filter(ImageFilter.GaussianBlur(70)).point(lambda a: a * 0.85)
save("Halo", (70, 110, 255), halo)
