"""Builds the computer in the app icon and renders each part on its own transparent 1024-point canvas,
once with the light-mode lamps and once with the dark-mode lamps.

blender -b -P Icon/Source/render-computer.py -- <output folder> [pixels] [samples]
Writes "<layer> Light.png" and "<layer> Dark.png" for each entry in LAYERS, and prestel-computer.blend.
split-layers.py then separates the light and shadow in them from the plain shapes.
"""
import math
import os
import sys

import bpy

args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
out = os.path.abspath(args[0])
pixels = int(args[1]) if len(args) > 1 else 2048
samples = int(args[2]) if len(args) > 2 else 256

# One unit is one pixel of the original pixel-art icon: 44 wide, 52 tall, 14 points each.
COLUMNS, ROWS, POINTS = 44, 52, 14

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def plastic(name, color, roughness, coat=0.0):
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    shader = next(n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Roughness"].default_value = roughness
    shader.inputs["Coat Weight"].default_value = coat
    shader.inputs["Coat Roughness"].default_value = 0.25
    return material


CASE = plastic("Case", (0.74, 0.68, 0.58), 0.46, 0.12)
TRIM = plastic("Trim", (0.60, 0.55, 0.47), 0.5)
DARK = plastic("Dark", (0.075, 0.071, 0.067), 0.45)


def outline(curve, left, top, right, bottom, radius):
    """Adds a rounded rectangle, given in icon pixels, to a curve."""
    x0, x1 = left - COLUMNS / 2, right - COLUMNS / 2
    y0, y1 = ROWS / 2 - bottom, ROWS / 2 - top
    corners = [(x1 - radius, y1 - radius, 0), (x0 + radius, y1 - radius, 90),
               (x0 + radius, y0 + radius, 180), (x1 - radius, y0 + radius, 270)]
    steps = 24
    points = []
    for cx, cy, start in corners:
        for i in range(steps + 1):
            # The superellipse exponent gives the corners a continuous curve instead of a circular arc.
            angle = math.radians(start + 90 * i / steps)
            c, s = math.cos(angle), math.sin(angle)
            points.append((cx + radius * math.copysign(abs(c) ** 0.86, c),
                           cy + radius * math.copysign(abs(s) ** 0.86, s)))
    spline = curve.splines.new("POLY")
    spline.points.add(len(points) - 1)
    for point, (x, y) in zip(spline.points, points):
        point.co = (x, y, 0, 1)
    spline.use_cyclic_u = True


def slab(name, shapes, front, back, bevel, material):
    """Extrudes outlines between two depths; the first is the solid, the rest are holes."""
    curve = bpy.data.curves.new(name, "CURVE")
    curve.dimensions = "2D"
    curve.fill_mode = "BOTH"
    for shape in shapes:
        outline(curve, *shape)
    curve.offset = -bevel
    curve.bevel_depth = bevel
    curve.bevel_resolution = 8
    curve.extrude = (front - back) / 2 - bevel
    curve.materials.append(material)
    part = bpy.data.objects.new(name, curve)
    part.rotation_euler = (math.radians(90), 0, 0)
    part.location = (0, -(front + back) / 2, 0)
    scene.collection.objects.link(part)
    return part


SCREEN = (5, 6, 39, 32)
SLOT = (22, 43.4, 39, 45.6)
BUTTON = (5, 43, 8, 46)

slab("Monitor", [(0, 0, 44, 38.6, 3.6), (*SCREEN, 2.6)], 6, -10, 0.9, CASE)
slab("Screen Frame", [(3, 4, 41, 34, 2.6), (6, 7, 38, 31, 2.0)], 4.2, 2.4, 0.5, TRIM)
slab("Base", [(0, 40, 44, 50, 2.0), (*SLOT, 1.0), (*BUTTON, 0.8)], 7, -10, 0.7, CASE)
slab("Drive Well", [(20, 42, 41, 47, 0.4)], 4.6, 4.0, 0.05, DARK)
slab("Button Well", [(4, 42, 9, 47, 0.4)], 4.6, 4.0, 0.05, DARK)
slab("Power Button", [(5.55, 43.55, 7.45, 45.45, 0.5)], 6.3, 4.0, 0.25, TRIM)
slab("Neck", [(1.6, 36, 42.4, 42, 0.6)], 4, -10, 0.2, DARK)
slab("Left Foot", [(4, 48, 10, 51.6, 0.7)], 4.5, -8, 0.3, DARK)
slab("Right Foot", [(34, 48, 40, 51.6, 0.7)], 4.5, -8, 0.3, DARK)

# Each layer lists the parts it shows, then the parts that only shade it.
LAYERS = {
    "Monitor": (["Monitor"], []),
    "Screen Frame": (["Screen Frame"], ["Monitor"]),
    "Power Button": (["Power Button"], []),
    "Base": (["Base"], []),
    "Drive Slot": (["Drive Well", "Button Well"], ["Base"]),
    "Neck": (["Neck"], []),
    "Feet": (["Left Foot", "Right Foot"], []),
}


LAMPS = {}


def light(name, mode, location, size, power, color=(1, 1, 1)):
    data = bpy.data.lights.new(name, "AREA")
    data.shape = "RECTANGLE"
    data.size, data.size_y = size
    data.energy = power
    data.color = color
    lamp = bpy.data.objects.new(name, data)
    lamp.location = location
    LAMPS[name] = (lamp, mode)
    scene.collection.objects.link(lamp)
    aim = lamp.constraints.new("TRACK_TO")
    aim.target = target
    aim.track_axis, aim.up_axis = "TRACK_NEGATIVE_Z", "UP_Y"


target = bpy.data.objects.new("Aim", None)
target.location = (0, -6, 4)
scene.collection.objects.link(target)
light("Key", "Light", (-12, -60, 78), (60, 34), 62000, (1, 0.985, 0.96))
light("Fill", "Light", (0, -120, 6), (90, 90), 34000, (0.95, 0.975, 1))

light("Dark Fill", "Dark", (0, -120, 10), (90, 90), 22000, (0.95, 0.975, 1))
light("Dark Top Rim", "Dark", (0, -14, 90), (90, 14), 70000)
light("Dark Left Rim", "Dark", (-90, -18, 10), (14, 80), 26000, (0.9, 0.95, 1))
light("Dark Right Rim", "Dark", (90, -18, 10), (14, 80), 26000, (0.9, 0.95, 1))

world = bpy.data.worlds.new("World")
world.use_nodes = True
background = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
background.inputs["Color"].default_value = (1, 1, 1, 1)
background.inputs["Strength"].default_value = 0.22
scene.world = world

camera_data = bpy.data.cameras.new("Camera")
camera_data.type = "ORTHO"
camera_data.ortho_scale = 1024 / POINTS
camera_data.clip_end = 500
camera = bpy.data.objects.new("Camera", camera_data)
camera.location = (0, -100, 0)
camera.rotation_euler = (math.radians(90), 0, 0)
scene.collection.objects.link(camera)
scene.camera = camera

scene.render.engine = "CYCLES"
scene.cycles.samples = samples
scene.cycles.use_denoising = True
scene.render.film_transparent = True
scene.render.resolution_x = scene.render.resolution_y = pixels
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = "RGBA"
scene.render.image_settings.color_depth = "8"
scene.view_settings.view_transform = "Standard"

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(out, "prestel-computer.blend"), compress=True)

for layer, (shown, shading) in LAYERS.items():
    for part in scene.objects:
        if part.type == "CURVE":
            part.hide_render = part.name not in shown + shading
            part.visible_camera = part.name in shown
    for mode in ("Light", "Dark"):
        for lamp, lamp_mode in LAMPS.values():
            lamp.hide_render = lamp_mode != mode
        scene.render.filepath = os.path.join(out, f"{layer} {mode}.png")
        bpy.ops.render.render(write_still=True)
