"""Writes Icon/Prestel.icon: a two-piece computer in flat vector layers.

Icon Composer adds all depth. The prompt uses the JetBrains Mono Regular
outlines from Prestel/Fonts (SIL Open Font License 1.1), thickened and rounded.

Usage: build-icon.py [output.icon] [palette]
"""
import json
import shutil
import sys
from pathlib import Path

CANVAS = 1024
MARGIN = 128
BEZEL = 52
MONITOR = (168, 128, 688, 616)
MONITOR_RADIUS = 120
BASE = (MARGIN, 688, 768, 208)
BASE_RADIUS = 44
SLOT = (592, 802, 240, 36)
SLOT_RADIUS = 14

PROMPT_SCALE = 0.36
CORNER_ROUNDING = 64
CHEVRON = "M85 65V152L395 304Q414 313 430.5 319.5Q447 326 455 328Q446 330 429 337Q412 344 395 352L85 505V595L515 380V280Z"
CURSOR = "M610 -115V-40H1070V-115Z"
PROMPT_INK = (85, -115, 1070, 595)


GRAY_BODY = ("F4F4F4", "C8C8C8")
WHITE = ("FFFFFF", "FFFFFF")
SCREEN_BLACK = ("26282F", "101115")
# Each part: default, dark, tinted; each value: top, bottom.
PALETTES = {
    "tangerine": {
        "tile": (("FFFFFF", "F1F2F5"), ("36373D", "1A1B1F"), ("3A3A3A", "1E1E1E")),
        "base": (("FF7A14", "E64F00"), ("FF7A14", "D94A00"), ("B4B4B4", "8C8C8C")),
        "slot": (("8F3000", "8F3000"), ("7A2900", "7A2900"), ("404040", "404040")),
        "monitor": (("FF9D33", "FF6A00"), ("FF9D33", "FF6A00"), GRAY_BODY),
        "screen": (SCREEN_BLACK, SCREEN_BLACK, ("262626", "0E0E0E")),
        "chevron": (WHITE, WHITE, WHITE),
        "cursor": (("FFB870", "FFB870"), ("FFB870", "FFB870"), ("B8B8B8", "B8B8B8")),
    },
    "graphite": {
        "tile": (("33353D", "1C1D22"), ("2C2D32", "151619"), ("3A3A3A", "1E1E1E")),
        "base": (("A9ADB8", "80848F"), ("9A9EA9", "70747F"), ("B4B4B4", "8C8C8C")),
        "slot": (("3A3C44", "3A3C44"), ("303239", "303239"), ("404040", "404040")),
        "monitor": (("FFFFFF", "E8EBF1"), ("FFFFFF", "DFE2E8"), GRAY_BODY),
        "screen": (("FF9D33", "FF6A00"), ("FF9D33", "FF6A00"), ("4A4A4A", "303030")),
        "chevron": (WHITE, WHITE, WHITE),
        "cursor": (WHITE, WHITE, ("D8D8D8", "D8D8D8")),
    },
}


def rounded(box, radius):
    """A rounded rectangle with continuous corners."""
    x, y, w, h = box
    r, b = x + w, y + h
    e = min(1.28 * radius, w / 2, h / 2)
    k = 0.3 * radius
    return (
        f"M{x+e:g} {y}H{r-e:g}C{r-k:g} {y} {r} {y+k:g} {r} {y+e:g}V{b-e:g}"
        f"C{r} {b-k:g} {r-k:g} {b} {r-e:g} {b}H{x+e:g}"
        f"C{x+k:g} {b} {x} {b-k:g} {x} {b-e:g}V{y+e:g}C{x} {y+k:g} {x+k:g} {y} {x+e:g} {y}Z"
    )


def svg(path, transform=""):
    attr = ""
    if transform:
        attr = (
            f' transform="{transform}" stroke="#ffffff" '
            f'stroke-width="{CORNER_ROUNDING}" stroke-linejoin="round"'
        )
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS}" height="{CANVAS}" '
        f'viewBox="0 0 {CANVAS} {CANVAS}"><path{attr} d="{path}" fill="#ffffff"/></svg>\n'
    )


def color(value):
    channels = [int(value[i : i + 2], 16) / 255 for i in (0, 2, 4)]
    return "srgb:" + ",".join(f"{c:.5f}" for c in channels) + ",1.00000"


def gradient(top, bottom):
    return {
        "linear-gradient": [color(top), color(bottom)],
        "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 1}},
    }


def fills(default, dark, tinted):
    return [
        {"value": gradient(*default)},
        {"appearance": "dark", "value": gradient(*dark)},
        {"appearance": "tinted", "value": gradient(*tinted)},
    ]


def layer(name, fill, glass):
    return {
        "name": name,
        "image-name": f"{name}.svg",
        "glass": glass,
        "fill-specializations": fills(*fill),
    }


def group(name, layers, shadow, translucency=None, specular="inside"):
    return {
        "name": name,
        "layers": layers,
        "lighting": "individual",
        "specular": specular,
        "shadow": {"kind": "neutral" if shadow else "none", "opacity": shadow or 0.5},
        "translucency": {"enabled": translucency is not None, "value": translucency or 0},
    }


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).parents[1] / "Prestel.icon"
    x, y, w, h = MONITOR
    screen = (x + BEZEL, y + BEZEL, w - 2 * BEZEL, h - 2 * BEZEL)
    left, bottom, right, top = PROMPT_INK
    s = PROMPT_SCALE
    dx = screen[0] + screen[2] / 2 - s * (left + right) / 2
    dy = screen[1] + screen[3] / 2 + s * (bottom + top) / 2
    place = f"translate({dx:g} {dy:g}) scale({s} {-s})"

    shutil.rmtree(out, ignore_errors=True)
    assets = out / "Assets"
    assets.mkdir(parents=True)
    (assets / "Base.svg").write_text(svg(rounded(BASE, BASE_RADIUS)))
    (assets / "Slot.svg").write_text(svg(rounded(SLOT, SLOT_RADIUS)))
    (assets / "Monitor.svg").write_text(svg(rounded(MONITOR, MONITOR_RADIUS)))
    (assets / "Screen.svg").write_text(svg(rounded(screen, MONITOR_RADIUS - BEZEL)))
    (assets / "Chevron.svg").write_text(svg(CHEVRON, place))
    (assets / "Cursor.svg").write_text(svg(CURSOR, place))

    palette = PALETTES[sys.argv[2] if len(sys.argv) > 2 else "graphite"]
    icon = {
        "features": ["refractivity", "specular-location"],
        "fill-specializations": fills(*palette["tile"]),
        "groups": [
            group("Prompt", [layer("Chevron", palette["chevron"], False), layer("Cursor", palette["cursor"], False)], 0),
            group("Screen", [layer("Screen", palette["screen"], True)], 0),
            group("Monitor", [layer("Monitor", palette["monitor"], True)], 0.5),
            group("Base", [layer("Slot", palette["slot"], False), layer("Base", palette["base"], True)], 0.4),
        ],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }
    (out / "icon.json").write_text(json.dumps(icon, indent=2) + "\n")


if __name__ == "__main__":
    main()
