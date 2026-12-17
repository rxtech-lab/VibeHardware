"""Build a layered 12 oz drink can in Blender and export it as USDZ.

Run from anywhere:
    blender -b --factory-startup --python Resources/Models/Can/build_can.py -- <output-dir>

Outputs written to <output-dir> (defaults to this script's folder):
    can.blend        editable Blender scene (modifiers kept live)
    can.usdz         Y-up, metres, USD Preview Surface materials, label texture packed
    label.png        generated label texture
    preview.png      Cycles render

Layer hierarchy (Blender collections + USD prims):
    Can
    ├── Body    aluminium shell with domed base and necked shoulder
    ├── Label   printed sleeve wrapped around the body
    ├── Lid     countersunk top end
    │   └── Rivet
    └── Tab     pull tab with finger hole
"""

import math
import os
import sys

import bmesh
import bpy
import numpy as np

MM = 0.001
SEGMENTS = 128

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.abspath(argv[0]) if argv else os.path.dirname(os.path.abspath(__file__))
os.makedirs(OUT, exist_ok=True)

# --------------------------------------------------------------------------- scene

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.unit_settings.system = "METRIC"
scene.unit_settings.length_unit = "MILLIMETERS"


def collection(name, parent=None):
    col = bpy.data.collections.new(name)
    (parent or scene.collection).children.link(col)
    return col


# --------------------------------------------------------------------------- materials


def material(name, color, metallic, roughness, image=None):
    mat = bpy.data.materials.new(name)
    if mat.node_tree is None:
        mat.use_nodes = True
    nodes = mat.node_tree.nodes
    bsdf = nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if image is not None:
        tex = nodes.new("ShaderNodeTexImage")
        tex.image = image
        tex.location = (-400, 200)
        mat.node_tree.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    mat.diffuse_color = (*color, 1.0)
    return mat


GLYPHS = {
    "V": ["10001", "10001", "10001", "10001", "10001", "01010", "00100"],
    "I": ["11111", "00100", "00100", "00100", "00100", "00100", "11111"],
    "B": ["11110", "10001", "10001", "11110", "10001", "10001", "11110"],
    "E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
}


def label_image(width=2048, height=840):
    """Red sleeve, white wave, two 'VIBE' wordmarks. Row 0 is the bottom (v = 0)."""
    u = np.linspace(0.0, 1.0, width, endpoint=False)[None, :]
    v = np.linspace(0.0, 1.0, height)[:, None]
    rgb = np.empty((height, width, 3), dtype=np.float32)
    rgb[:] = (0.80, 0.05, 0.09)

    def paint(mask, color):
        rgb[np.broadcast_to(mask, (height, width))] = color

    wave = 0.27 + 0.07 * np.sin(2.0 * math.pi * 2.0 * u)
    paint(np.abs(v - wave) < 0.055, (0.98, 0.97, 0.94))
    paint(np.abs(v - (wave - 0.095)) < 0.012, (0.98, 0.97, 0.94))
    paint((v < 0.035) | (v > 0.965), (0.85, 0.85, 0.87))

    cell = 26  # pixels per glyph cell
    text = "VIBE"
    text_w = (len(text) * 6 - 1) * cell
    top = int(height * 0.86)
    for centre in (0.335, 0.835):  # 0.835 faces the preview camera
        x0 = int(centre * width) - text_w // 2
        for k, ch in enumerate(text):
            for row, bits in enumerate(GLYPHS[ch]):
                for col, bit in enumerate(bits):
                    if bit == "1":
                        x = x0 + (k * 6 + col) * cell
                        y = top - (row + 1) * cell
                        rgb[y:y + cell, x:x + cell] = (0.98, 0.97, 0.94)

    rgba = np.concatenate([rgb, np.ones((height, width, 1), np.float32)], axis=2)
    img = bpy.data.images.new("label", width, height, alpha=False)
    img.pixels.foreach_set(rgba.ravel())
    img.filepath_raw = os.path.join(OUT, "label.png")
    img.file_format = "PNG"
    img.save()
    img.pack()
    return img


label_img = label_image()
MAT_ALU = material("Aluminium", (0.82, 0.83, 0.85), 1.0, 0.22)
MAT_LID = material("LidAluminium", (0.74, 0.75, 0.77), 1.0, 0.32)
MAT_LABEL = material("LabelPrint", (0.80, 0.05, 0.09), 0.35, 0.28, label_img)
MAT_TAB = material("TabAluminium", (0.78, 0.79, 0.81), 1.0, 0.26)

# --------------------------------------------------------------------------- geometry


def lathe(profile_mm, segments=SEGMENTS, with_uv=False):
    """Revolve an (r, z) profile in mm around Z. Profile order sets the normal side:
    walking up or outward along the bottom gives outward normals."""
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.new("UVMap") if with_uv else None
    z_values = [z for _, z in profile_mm]
    z_min, z_span = min(z_values), (max(z_values) - min(z_values)) or 1.0
    rings = []
    for r, z in profile_mm:
        if r < 1e-9:
            rings.append([bm.verts.new((0.0, 0.0, z * MM))])
        else:
            rings.append([
                bm.verts.new((r * MM * math.cos(2 * math.pi * j / segments),
                              r * MM * math.sin(2 * math.pi * j / segments), z * MM))
                for j in range(segments)
            ])
    for i in range(len(rings) - 1):
        a, b = rings[i], rings[i + 1]
        va = (profile_mm[i][1] - z_min) / z_span
        vb = (profile_mm[i + 1][1] - z_min) / z_span
        for j in range(segments):
            j2 = (j + 1) % segments
            u0, u1 = j / segments, (j + 1) / segments
            if len(a) == 1:
                verts, uvs = [a[0], b[j2], b[j]], [((u0 + u1) / 2, va), (u1, vb), (u0, vb)]
            elif len(b) == 1:
                verts, uvs = [a[j], a[j2], b[0]], [(u0, va), (u1, va), ((u0 + u1) / 2, vb)]
            else:
                verts, uvs = [a[j], a[j2], b[j2], b[j]], [(u0, va), (u1, va), (u1, vb), (u0, vb)]
            face = bm.faces.new(verts)
            if uv_layer is not None:
                for loop, uv in zip(face.loops, uvs):
                    loop[uv_layer].uv = uv
    return bm


def rounded_rect(x0, x1, y0, y1, radius, steps=10):
    pts = []
    corners = [(x1 - radius, y0 + radius, -90), (x1 - radius, y1 - radius, 0),
               (x0 + radius, y1 - radius, 90), (x0 + radius, y0 + radius, 180)]
    for cx, cy, start in corners:
        for s in range(steps + 1):
            a = math.radians(start + 90 * s / steps)
            pts.append((cx + radius * math.cos(a), cy + radius * math.sin(a)))
    return pts


def tab_bmesh():
    bm = bmesh.new()
    edges = []
    for loop in (rounded_rect(-6.0, 6.0, -6.5, 15.0, 4.5),
                 rounded_rect(-3.6, 3.6, 4.5, 11.5, 2.6)):
        verts = [bm.verts.new((x * MM, y * MM, 0.0)) for x, y in loop]
        edges += [bm.edges.new((verts[k], verts[(k + 1) % len(verts)])) for k in range(len(verts))]
    bmesh.ops.triangle_fill(bm, use_beauty=True, use_dissolve=False, edges=edges)
    for face in bm.faces:
        if face.normal.z < 0:
            face.normal_flip()
    return bm


def mesh_object(name, bm, mat, col, parent, thickness_mm=None, location=(0, 0, 0), smooth_angle=35):
    me = bpy.data.meshes.new(f"{name}Mesh")
    bm.to_mesh(me)
    bm.free()
    obj = bpy.data.objects.new(name, me)
    col.objects.link(obj)
    obj.parent = parent
    obj.location = location
    me.materials.append(mat)
    if thickness_mm:
        mod = obj.modifiers.new("Thickness", "SOLIDIFY")
        mod.thickness = thickness_mm * MM
        mod.offset = 0.0
        mod.use_even_offset = True
        mod.use_quality_normals = True
    try:
        me.shade_smooth()
        me.set_sharp_from_angle(angle=math.radians(smooth_angle))
    except AttributeError:
        for poly in me.polygons:
            poly.use_smooth = True
    return obj


root_col = collection("Can")
cols = {name: collection(name, root_col) for name in ("Body", "Label", "Lid", "Tab")}

can = bpy.data.objects.new("Can", None)
can.empty_display_type = "PLAIN_AXES"
can.empty_display_size = 0.04
root_col.objects.link(can)

BODY_PROFILE = [  # (r, z) mm, bottom centre -> outer rim curl
    (0.0, 5.5), (8.0, 5.2), (15.0, 4.2), (20.0, 2.6), (23.5, 1.0), (25.0, 0.2), (26.0, 0.0),
    (27.0, 0.2), (28.5, 1.2), (30.5, 3.2), (32.2, 6.5), (33.0, 10.0), (33.1, 12.0),
    (33.1, 104.0), (33.0, 106.0), (32.2, 109.0), (30.5, 113.0), (28.8, 116.5), (27.9, 118.8),
    (27.6, 120.2), (27.7, 121.3), (28.2, 122.0), (28.8, 122.2), (29.2, 121.8),
]
LID_PROFILE = [  # outer seam -> countersink -> centre panel
    (28.4, 122.45), (27.3, 122.5), (26.6, 121.9), (26.2, 120.5), (25.9, 118.2), (25.6, 116.9),
    (25.2, 116.5), (24.7, 116.7), (24.4, 117.4), (24.2, 117.8), (20.0, 117.9), (10.0, 118.0),
    (0.0, 118.05),
]
LABEL_PROFILE = [(33.45, 16.0), (33.45, 102.0)]

body = mesh_object("Body", lathe(BODY_PROFILE), MAT_ALU, cols["Body"], can, thickness_mm=0.25)
label = mesh_object("Label", lathe(LABEL_PROFILE, with_uv=True), MAT_LABEL, cols["Label"], can,
                    thickness_mm=0.1)
lid = mesh_object("Lid", lathe(LID_PROFILE), MAT_LID, cols["Lid"], can, thickness_mm=0.3)

rivet_bm = bmesh.new()
bmesh.ops.create_cone(rivet_bm, cap_ends=True, cap_tris=False, segments=32,
                      radius1=1.8 * MM, radius2=1.5 * MM, depth=0.9 * MM)
rivet = mesh_object("Rivet", rivet_bm, MAT_LID, cols["Lid"], lid, location=(0, 0, 118.5 * MM))
tab = mesh_object("Tab", tab_bmesh(), MAT_TAB, cols["Tab"], can, thickness_mm=0.5,
                  location=(0, 0, 118.55 * MM))

# --------------------------------------------------------------------------- save + export

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "can.blend"), compress=True)

for obj in scene.objects:
    obj.select_set(obj.name in {"Can", "Body", "Label", "Lid", "Rivet", "Tab"})

bpy.ops.wm.usd_export(
    filepath=os.path.join(OUT, "can.usdz"),
    selected_objects_only=True,
    export_materials=True,
    generate_preview_surface=True,
    export_uvmaps=True,
    export_normals=True,
    export_lights=False,
    export_cameras=False,
    convert_world_material=False,
    convert_orientation=True,
    export_global_forward_selection="NEGATIVE_Z",
    export_global_up_selection="Y",
    convert_scene_units="METERS",
    root_prim_path="/root",
    evaluation_mode="RENDER",
    triangulate_meshes=False,
)

# --------------------------------------------------------------------------- preview render

stage = collection("Stage")
cam_data = bpy.data.cameras.new("Camera")
cam_data.lens = 70
cam = bpy.data.objects.new("Camera", cam_data)
stage.objects.link(cam)
cam.location = (0.2, -0.34, 0.26)
target = bpy.data.objects.new("Target", None)
stage.objects.link(target)
target.location = (0, 0, 0.062)
track = cam.constraints.new("TRACK_TO")
track.target = target
scene.camera = cam

for name, loc, energy, size in (("Key", (0.35, -0.25, 0.4), 9, 0.3),
                                ("Fill", (-0.4, -0.2, 0.15), 3, 0.4),
                                ("Rim", (-0.1, 0.4, 0.3), 6, 0.2)):
    light_data = bpy.data.lights.new(name, "AREA")
    light_data.energy = energy
    light_data.size = size
    light = bpy.data.objects.new(name, light_data)
    light.location = loc
    stage.objects.link(light)
    c = light.constraints.new("TRACK_TO")
    c.target = target

floor_bm = bmesh.new()
bmesh.ops.create_grid(floor_bm, x_segments=1, y_segments=1, size=1.0)
mesh_object("Floor", floor_bm, material("Floor", (0.55, 0.56, 0.6), 0.0, 0.6), stage, None)

world = bpy.data.worlds.new("World")
scene.world = world
if world.node_tree is None:
    world.use_nodes = True
world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.75, 0.77, 0.8, 1.0)
world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.35

scene.render.engine = "CYCLES"
scene.cycles.samples = 96
scene.cycles.use_denoising = True
scene.render.resolution_x = 900
scene.render.resolution_y = 1200
scene.render.filepath = os.path.join(OUT, "preview.png")
bpy.ops.render.render(write_still=True)

print("Wrote", OUT)
