"""Writes Icon/Prestel.icon: a two-piece computer in flat vector layers.

Icon Composer adds all depth. The prompt uses the JetBrains Mono Bold outlines
that ship in Prestel/Fonts (SIL Open Font License 1.1).

Usage: build-icon.py [output.icon]
"""
import json
import shutil
import sys
from pathlib import Path

CANVAS = 1024
MARGIN = 128
BEZEL = 72
GAP = 32
MONITOR = (MARGIN, 132, 768, 600)
MONITOR_RADIUS = 128
BASE = (MARGIN, 132 + 600 + GAP, 768, 128)
BASE_RADIUS = 52

PROMPT_SCALE = 0.42
CHEVRON = "M76 56V171L366 305Q386 314 405.5 320Q425 326 436 329Q425 331 405 337Q385 343 366 351L76 486V603L524 392V267Z"
CURSOR = "M540 -138V-25H1020V-138Z"
PROMPT_INK = (76, -138, 1020, 603)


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
    attr = f' transform="{transform}"' if transform else ""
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
    (assets / "Monitor.svg").write_text(svg(rounded(MONITOR, MONITOR_RADIUS)))
    (assets / "Screen.svg").write_text(svg(rounded(screen, MONITOR_RADIUS - BEZEL)))
    (assets / "Chevron.svg").write_text(svg(CHEVRON, place))
    (assets / "Cursor.svg").write_text(svg(CURSOR, place))

    white = (("FFFFFF", "ECEFF4"), ("FFFFFF", "DFE2E8"), ("FFFFFF", "E0E0E0"))
    ink = (("FFFFFF", "FFFFFF"),) * 3
    orange = (("FF9A45", "FF8430"), ("FF9A45", "FF8430"), ("C8C8C8", "C8C8C8"))
    glass_black = (("2A2C33", "0F1013"), ("2A2C33", "0F1013"), ("262626", "0E0E0E"))
    tile = (("FFA23F", "FF5E1C"), ("3A3B40", "151619"), ("3A3A3A", "161616"))

    icon = {
        "features": ["refractivity", "specular-location"],
        "fill-specializations": fills(*tile),
        "groups": [
            group("Prompt", [layer("Chevron", ink, False), layer("Cursor", orange, False)], 0),
            group("Screen", [layer("Screen", glass_black, True)], 0),
            group("Monitor", [layer("Monitor", white, True)], 0.4),
            group("Base", [layer("Base", white, True)], 0.3, translucency=0.35),
        ],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }
    (out / "icon.json").write_text(json.dumps(icon, indent=2) + "\n")


if __name__ == "__main__":
    main()
