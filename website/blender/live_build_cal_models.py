"""
DockFlow v3 — LIVE Visible Blender 5.3.1 Interactive Modeling Director
Runs inside the visible macOS Blender GUI window so the user watches every 3D model
being sculpted step-by-step in real time!

Aesthetic: Cal.com (awwwards.com/sites/cal-com-2) neutral architectural industrial design.
Materials: 100% SOLID tactile matte ceramic, bead-blasted aluminum & satin charcoal — ZERO GLASS.
Optimization: Merges static parts per logical group for ultra-low WebGL draw calls (~16 calls).

Outputs:
  - blender/v3_dockflow_hero.blend      -> public/models/dockflow-stage.glb
                                        -> public/assets/hero-poster.webp
                                        -> public/assets/studio-env.webp
  - blender/v3_dockflow_genie.blend     -> public/models/genie-window.glb
  - blender/v3_dockflow_monolith.blend  -> public/models/dockflow-icon.glb
"""

import math
import os
import bpy
import bmesh
from mathutils import Vector, Euler

PROJECT_ROOT = "/Users/minosssh1./.gemini/antigravity/scratch/dockflow-promo"
BLENDER_DIR = os.path.join(PROJECT_ROOT, "blender")
MODELS_DIR = os.path.join(PROJECT_ROOT, "public", "models")
ASSETS_DIR = os.path.join(PROJECT_ROOT, "public", "assets")
DONE_FLAG = os.path.join(BLENDER_DIR, ".v3_build_done")

os.makedirs(BLENDER_DIR, exist_ok=True)
os.makedirs(MODELS_DIR, exist_ok=True)
os.makedirs(ASSETS_DIR, exist_ok=True)
if os.path.exists(DONE_FLAG):
    os.remove(DONE_FLAG)


def configure_viewport(distance=8.4, yaw_deg=-24, pitch_deg=74, target=(0.0, 0.0, 0.0)):
    """Configures the visible Blender 3D Viewport to Material Preview & frames the model nicely."""
    for window in bpy.context.window_manager.windows:
        for area in window.screen.areas:
            if area.type == "VIEW_3D":
                for space in area.spaces:
                    if space.type == "VIEW_3D":
                        space.shading.type = "MATERIAL"
                        space.shading.use_scene_lights = True
                        space.shading.use_scene_world = False
                        space.shading.studio_light = "studio.exr"
                        space.overlay.show_floor = True
                        space.overlay.show_axis_x = False
                        space.overlay.show_axis_y = False
                        rv3d = space.region_3d
                        rv3d.view_perspective = "PERSP"
                        rv3d.view_location = Vector(target)
                        rv3d.view_distance = distance
                        rv3d.view_rotation = Euler(
                            (math.radians(pitch_deg), 0.0, math.radians(yaw_deg)), "XYZ"
                        ).to_quaternion()
                area.tag_redraw()


def clear_scene():
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for mesh in list(bpy.data.meshes):
        bpy.data.meshes.remove(mesh, do_unlink=True)
    for mat in list(bpy.data.materials):
        bpy.data.materials.remove(mat, do_unlink=True)
    for light in list(bpy.data.lights):
        bpy.data.lights.remove(light, do_unlink=True)
    for cam in list(bpy.data.cameras):
        bpy.data.cameras.remove(cam, do_unlink=True)

    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.view_settings.view_transform = "AgX"
    try:
        scene.view_settings.look = "AgX - Medium Contrast"
    except Exception:
        pass
    scene.view_settings.exposure = 0.15


def make_solid_mat(
    name,
    base_color=(0.94, 0.94, 0.93, 1.0),
    metallic=0.0,
    roughness=0.35,
    coat_weight=0.0,
    coat_roughness=0.12,
    emission_color=(0.0, 0.0, 0.0, 1.0),
    emission_strength=0.0,
):
    """100% opaque solid tactile PBR material — ZERO glass, ZERO transmission, ZERO alpha."""
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    def set_inp(key, val):
        if key in bsdf.inputs:
            bsdf.inputs[key].default_value = val

    set_inp("Base Color", base_color)
    set_inp("Metallic", metallic)
    set_inp("Roughness", roughness)
    set_inp("Transmission Weight", 0.0)
    set_inp("Alpha", 1.0)
    set_inp("Coat Weight", coat_weight)
    set_inp("Coat Roughness", coat_roughness)
    set_inp("Emission Color", emission_color)
    set_inp("Emission Strength", emission_strength)
    return mat


def create_solid_materials():
    """Cal.com-inspired tactile solid palette: matte ceramic white, bead-blasted aluminum, satin graphite."""
    return {
        "ceramic_white": make_solid_mat(
            "CeramicMatteWhite",
            base_color=(0.93, 0.93, 0.92, 1.0),
            metallic=0.02,
            roughness=0.38,
            coat_weight=0.12,
            coat_roughness=0.22,
        ),
        "ceramic_soft": make_solid_mat(
            "CeramicSoftStone",
            base_color=(0.86, 0.86, 0.85, 1.0),
            metallic=0.04,
            roughness=0.42,
        ),
        "aluminum_silver": make_solid_mat(
            "BeadBlastedAluminum",
            base_color=(0.74, 0.75, 0.76, 1.0),
            metallic=0.78,
            roughness=0.28,
            coat_weight=0.18,
            coat_roughness=0.18,
        ),
        "aluminum_mid": make_solid_mat(
            "AnodizedMidGray",
            base_color=(0.48, 0.49, 0.51, 1.0),
            metallic=0.68,
            roughness=0.30,
        ),
        "charcoal_satin": make_solid_mat(
            "SatinCharcoal",
            base_color=(0.11, 0.112, 0.12, 1.0),
            metallic=0.14,
            roughness=0.34,
            coat_weight=0.18,
            coat_roughness=0.20,
        ),
        "graphite_matte": make_solid_mat(
            "GraphiteMatte",
            base_color=(0.18, 0.185, 0.195, 1.0),
            metallic=0.22,
            roughness=0.36,
        ),
        "ink_accent": make_solid_mat(
            "SolidInkBlack",
            base_color=(0.06, 0.062, 0.068, 1.0),
            metallic=0.08,
            roughness=0.28,
            coat_weight=0.25,
        ),
        "ui_line": make_solid_mat(
            "NeutralUILine",
            base_color=(0.66, 0.67, 0.69, 1.0),
            metallic=0.05,
            roughness=0.45,
        ),
        "dot_red": make_solid_mat("DotRed", base_color=(0.94, 0.35, 0.32, 1.0), roughness=0.30),
        "dot_yellow": make_solid_mat("DotYellow", base_color=(0.95, 0.72, 0.22, 1.0), roughness=0.30),
        "dot_green": make_solid_mat("DotGreen", base_color=(0.20, 0.74, 0.34, 1.0), roughness=0.30),
        "led_active": make_solid_mat(
            "DockLedActive",
            base_color=(0.12, 0.12, 0.13, 1.0),
            roughness=0.22,
            emission_color=(0.96, 0.96, 0.96, 1.0),
            emission_strength=1.1,
        ),
    }


def rounded_rect_points(width, height, radius, corner_segs=18):
    hw, hh = width * 0.5, height * 0.5
    r = min(radius, hw * 0.95, hh * 0.95)
    corners = [
        (hw - r, hh - r, 0.0, math.pi * 0.5),
        (-hw + r, hh - r, math.pi * 0.5, math.pi),
        (-hw + r, -hh + r, math.pi, math.pi * 1.5),
        (hw - r, -hh + r, math.pi * 1.5, math.pi * 2.0),
    ]
    pts = []
    for cx, cy, a0, a1 in corners:
        for i in range(corner_segs + 1):
            ang = a0 + (a1 - a0) * (i / corner_segs)
            pts.append((cx + math.cos(ang) * r, cy + math.sin(ang) * r))
    cleaned = []
    for p in pts:
        if not cleaned or abs(p[0] - cleaned[-1][0]) > 1e-5 or abs(p[1] - cleaned[-1][1]) > 1e-5:
            cleaned.append(p)
    if len(cleaned) > 1 and abs(cleaned[0][0] - cleaned[-1][0]) < 1e-5 and abs(cleaned[0][1] - cleaned[-1][1]) < 1e-5:
        cleaned.pop()
    return cleaned


def create_rounded_slab(
    name,
    width,
    height,
    depth,
    radius=0.18,
    corner_segs=18,
    bevel_width=0.022,
    bevel_segs=6,
    material=None,
    location=(0.0, 0.0, 0.0),
    rotation=(0.0, 0.0, 0.0),
    parent=None,
):
    mesh = bpy.data.meshes.new(name)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)

    bm = bmesh.new()
    pts = rounded_rect_points(width, height, radius, corner_segs)
    hz = depth * 0.5
    verts = [bm.verts.new((x, y, -hz)) for (x, y) in pts]
    bm.faces.new(verts)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    res = bmesh.ops.extrude_face_region(bm, geom=bm.faces[:])
    ex = [g for g in res["geom"] if isinstance(g, bmesh.types.BMVert)]
    bmesh.ops.translate(bm, verts=ex, vec=(0.0, 0.0, depth))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    if bevel_width > 0.0:
        edges = [e for e in bm.edges if abs(e.verts[0].co.z - e.verts[1].co.z) < 1e-4]
        bmesh.ops.bevel(
            bm,
            geom=edges,
            offset=min(bevel_width, depth * 0.45),
            offset_type="OFFSET",
            segments=bevel_segs,
            profile=0.55,
            affect="EDGES",
            clamp_overlap=True,
        )

    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    bm.to_mesh(mesh)
    bm.free()
    for p in mesh.polygons:
        p.use_smooth = True

    obj.location = location
    obj.rotation_euler = rotation
    if material:
        obj.data.materials.append(material)
    if parent:
        obj.parent = parent
    return obj


def create_sphere(name, radius, location, material, parent=None, segs=28, rings=18):
    mesh = bpy.data.meshes.new(name)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=radius)
    bm.to_mesh(mesh)
    bm.free()
    for p in mesh.polygons:
        p.use_smooth = True
    obj.location = location
    obj.data.materials.append(material)
    if parent:
        obj.parent = parent
    return obj


def create_cylinder(name, radius, depth, location, rotation, material, parent=None, segs=36):
    mesh = bpy.data.meshes.new(name)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    bm = bmesh.new()
    bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=segs,
        radius1=radius,
        radius2=radius,
        depth=depth,
    )
    bmesh.ops.bevel(
        bm,
        geom=[e for e in bm.edges if abs(e.verts[0].co.z - e.verts[1].co.z) < 1e-4],
        offset=min(0.008, depth * 0.25),
        segments=2,
        affect="EDGES",
        clamp_overlap=True,
    )
    bm.to_mesh(mesh)
    bm.free()
    for p in mesh.polygons:
        p.use_smooth = True
    obj.location = location
    obj.rotation_euler = rotation
    obj.data.materials.append(material)
    if parent:
        obj.parent = parent
    return obj


def create_extruded_poly(name, pts_2d, depth, bevel_w, material, location=(0, 0, 0), rotation=(0, 0, 0), parent=None):
    mesh = bpy.data.meshes.new(name)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    bm = bmesh.new()
    hz = depth * 0.5
    verts = [bm.verts.new((px, py, -hz)) for (px, py) in pts_2d]
    bm.faces.new(verts)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    res = bmesh.ops.extrude_face_region(bm, geom=bm.faces[:])
    ex = [g for g in res["geom"] if isinstance(g, bmesh.types.BMVert)]
    bmesh.ops.translate(bm, verts=ex, vec=(0.0, 0.0, depth))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if bevel_w > 0:
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=bevel_w, segments=5, profile=0.55, affect="EDGES", clamp_overlap=True)
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    bm.to_mesh(mesh)
    bm.free()
    for p in mesh.polygons:
        p.use_smooth = True
    obj.location = location
    obj.rotation_euler = rotation
    obj.data.materials.append(material)
    if parent:
        obj.parent = parent
    return obj


def join_children_into_single_mesh(parent_obj, final_name):
    """
    Optimization: merges all child meshes under a logical parent into ONE multi-material mesh
    while preserving parent transform & exact material slots -> slashes WebGL draw calls by 5x!
    """
    children = [o for o in parent_obj.children if o.type == "MESH"]
    if len(children) <= 1:
        if children:
            children[0].name = final_name
        return parent_obj

    bpy.ops.object.select_all(action="DESELECT")
    for ch in children:
        ch.select_set(True)
    bpy.context.view_layer.objects.active = children[0]
    bpy.ops.object.join()
    joined = bpy.context.view_layer.objects.active
    joined.name = final_name
    bpy.ops.object.select_all(action="DESELECT")
    return parent_obj


def add_cal_studio_lights():
    scene = bpy.context.scene
    world = bpy.data.worlds.new("CalNeutralStudio")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        # Crisp bright-neutral light studio backdrop (Cal.com #F4F4F5!)
        bg.inputs[0].default_value = (1.0, 1.0, 1.0, 1.0)
        bg.inputs[1].default_value = 1.15

    lights = [
        ("KeyOverhead", "AREA", (1.8, -4.5, 6.2), (math.radians(38), math.radians(14), 0), 420, (1.0, 1.0, 1.0), 7.0, 3.0),
        ("LeftFill", "AREA", (-6.0, -2.5, 2.8), (math.radians(65), 0, math.radians(-62)), 240, (0.97, 0.97, 0.99), 5.0, 2.2),
        ("RightRim", "AREA", (6.2, -1.8, 2.4), (math.radians(68), 0, math.radians(65)), 210, (0.99, 0.98, 0.96), 4.5, 1.8),
    ]
    for lname, ltype, loc, rot, energy, col, sx, sy in lights:
        ld = bpy.data.lights.new(name=lname, type=ltype)
        ld.energy = energy
        ld.color = col
        ld.shape = "RECTANGLE"
        ld.size = sx
        ld.size_y = sy
        lo = bpy.data.objects.new(name=lname, object_data=ld)
        bpy.context.collection.objects.link(lo)
        lo.location = loc
        lo.rotation_euler = rot


def generate_light_neutral_env_webp():
    """Bright neutral photographic softbox environment map (1024x512 WebP) for crisp solid matte/aluminum shading."""
    w, h = 1024, 512
    img = bpy.data.images.new("CalNeutralEnv", width=w, height=h, alpha=False, float_buffer=False)
    pixels = [0.0] * (w * h * 4)

    for y in range(h):
        v = y / (h - 1)
        for x in range(w):
            u = x / (w - 1)
            # Clean bright neutral cyclorama gradient (light stone floor -> soft neutral white ceiling)
            base = 0.38 + 0.34 * v
            r = base
            g = base
            b = base * 1.01

            # Soft architectural horizon contrast band for metallic aluminum bevels
            horizon = math.exp(-((v - 0.48) / 0.055) ** 2) * 0.20
            r -= horizon * 0.65
            g -= horizon * 0.65
            b -= horizon * 0.63

            # Large overhead white softbox
            key = math.exp(-((v - 0.82) / 0.11) ** 2) * math.exp(-((u - 0.50) / 0.28) ** 2)
            r += key * 0.45
            g += key * 0.45
            b += key * 0.45

            # Left crisp studio softbox
            left = math.exp(-((u - 0.22) / 0.06) ** 2) * math.exp(-((v - 0.58) / 0.24) ** 2)
            r += left * 0.36
            g += left * 0.36
            b += left * 0.37

            # Right soft specular card
            right = math.exp(-((u - 0.78) / 0.06) ** 2) * math.exp(-((v - 0.60) / 0.22) ** 2)
            r += right * 0.34
            g += right * 0.34
            b += right * 0.34

            idx = (y * w + x) * 4
            pixels[idx] = max(0.0, min(1.0, r))
            pixels[idx + 1] = max(0.0, min(1.0, g))
            pixels[idx + 2] = max(0.0, min(1.0, b))
            pixels[idx + 3] = 1.0

    img.pixels.foreach_set(pixels)
    img.filepath_raw = os.path.join(ASSETS_DIR, "studio-env.webp")
    img.file_format = "WEBP"
    bpy.context.scene.render.image_settings.quality = 90
    img.save()


def export_glb(filepath):
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format="GLB",
        use_selection=False,
        export_apply=False,
        export_materials="EXPORT",
        export_normals=True,
        export_morph=True,
        export_morph_normal=True,
        export_lights=False,
        export_cameras=False,
        export_draco_mesh_compression_enable=True,
        export_draco_mesh_compression_level=6,
        export_draco_position_quantization=14,
        export_draco_normal_quantization=10,
    )


def genie_deform_point(x, y, z, width, height, target_x, target_y, progress):
    u = x / (width * 0.5)
    v = (y + height * 0.5) / height

    def smoothstep(e0, e1, val):
        t = max(0.0, min(1.0, (val - e0) / max(1e-5, e1 - e0)))
        return t * t * (3.0 - 2.0 * t)

    funnel_strength = smoothstep(0.0, 0.46, progress)
    slide = smoothstep(0.16, 1.0, progress)
    y_shifted = v - slide * (1.10 + 0.16 * (1.0 - v))
    y_clamped = max(0.0, y_shifted)

    neck_w = 0.082
    curve_s = smoothstep(0.0, 0.86, y_clamped)
    width_factor = (1.0 - funnel_strength) + funnel_strength * (neck_w + (1.0 - neck_w) * curve_s)
    if y_shifted < 0.0:
        width_factor *= max(0.055, math.exp(y_shifted * 5.2))

    center_pull = min(1.0, funnel_strength * (1.0 - curve_s * 0.85) + slide * 0.86)
    cx = target_x * center_pull
    new_x = cx + u * (width * 0.5) * width_factor

    top_y, bot_y = height * 0.5, -height * 0.5
    cur_bot = bot_y + (target_y - bot_y) * smoothstep(0.0, 0.42, progress)
    new_y = cur_bot + y_clamped * (top_y - cur_bot)
    if y_shifted < 0.0:
        new_y = target_y + max(-0.07, y_shifted * 0.11)

    depth_bow = math.sin(y_clamped * math.pi) * funnel_strength * (1.0 - slide * 0.68) * 0.24
    z_scale = 0.16 + 0.84 * max(0.0, min(1.0, width_factor))
    return (new_x, new_y, z * z_scale - depth_bow - slide * 0.12)


# ==============================================================================
# LIVE STEPPED BUILDER (Runs via bpy.app.timers so the user watches live in GUI!)
# ==============================================================================
class LiveBlenderDirector:
    def __init__(self):
        self.step_idx = 0
        self.mats = {}
        self.dock_root = None
        self.dock_icon_roots = []
        self.win_roots = []
        self.genie_obj = None
        self.mono_root = None

        self.steps = [
            (0.4, self.s01_init_hero),
            (0.6, self.s02_build_dock_chassis),
            (0.6, self.s03_build_dock_icons_left),
            (0.6, self.s04_build_dock_icons_right),
            (0.6, self.s05_build_primary_window),
            (0.6, self.s06_build_side_windows),
            (0.7, self.s07_optimize_and_export_hero),
            (0.6, self.s08_build_genie_mesh),
            (0.6, self.s09_preview_genie_bend),
            (0.6, self.s10_export_genie),
            (0.6, self.s11_build_monolith_base),
            (0.6, self.s12_build_monolith_details),
            (0.6, self.s13_export_monolith_and_finish),
        ]

    def run_next(self):
        if self.step_idx >= len(self.steps):
            return None
        delay, fn = self.steps[self.step_idx]
        self.step_idx += 1
        try:
            fn()
        except Exception as exc:
            print(f"[LiveDirector] Step {self.step_idx} error: {exc}")
            import traceback
            traceback.print_exc()
            return None
        return delay

    # --- PHASE 1: SOLID TACTILE HERO SCENE ---
    def s01_init_hero(self):
        clear_scene()
        self.mats = create_solid_materials()
        self.dock_icon_roots = []
        self.win_roots = []
        configure_viewport(distance=8.2, yaw_deg=-22, pitch_deg=76, target=(0.0, 0.0, 0.0))

    def s02_build_dock_chassis(self):
        m = self.mats
        self.dock_root = bpy.data.objects.new("Dock_Root", None)
        bpy.context.collection.objects.link(self.dock_root)
        self.dock_root.location = (0.0, -0.22, -1.30)

        # Solid milled dark charcoal base foot
        create_rounded_slab(
            "Dock_Foot",
            width=5.32,
            height=0.96,
            depth=0.06,
            radius=0.33,
            bevel_width=0.018,
            material=m["charcoal_satin"],
            location=(0.0, 0.0, -0.095),
            parent=self.dock_root,
        )
        # Solid bead-blasted aluminum Dock deck (NO GLASS, ultra-smooth high-poly bevels!)
        create_rounded_slab(
            "Dock_Chassis",
            width=5.60,
            height=1.12,
            depth=0.155,
            radius=0.40,
            corner_segs=22,
            bevel_width=0.044,
            bevel_segs=6,
            material=m["aluminum_silver"],
            location=(0.0, 0.0, 0.0),
            parent=self.dock_root,
        )
        # Subtle recessed matte ceramic inlay surface
        create_rounded_slab(
            "Dock_Inlay",
            width=5.40,
            height=0.96,
            depth=0.025,
            radius=0.34,
            corner_segs=20,
            bevel_width=0.010,
            bevel_segs=4,
            material=m["ceramic_white"],
            location=(0.0, 0.0, 0.076),
            parent=self.dock_root,
        )
        # Precision divider bar
        create_rounded_slab(
            "Dock_Separator",
            width=0.026,
            height=0.50,
            depth=0.026,
            radius=0.012,
            bevel_width=0.005,
            material=m["aluminum_mid"],
            location=(0.76, 0.0, 0.092),
            parent=self.dock_root,
        )
        configure_viewport(distance=7.8, yaw_deg=-18, pitch_deg=72, target=(0.0, 0.0, -0.8))

    def _build_single_dock_icon(self, name, kind, ix, idx):
        m = self.mats
        root = bpy.data.objects.new(name, None)
        bpy.context.collection.objects.link(root)
        root.location = (ix, 0.04, 0.39)
        root.rotation_euler = (math.radians(80), 0.0, 0.0)
        root.parent = self.dock_root

        body_mat = {
            "finder": m["ceramic_white"],
            "safari": m["charcoal_satin"],
            "dockflow": m["ink_accent"],
            "code": m["graphite_matte"],
            "telegram": m["aluminum_silver"],
            "music": m["ceramic_soft"],
        }[kind]

        create_rounded_slab(
            f"{name}_Body",
            width=0.58,
            height=0.58,
            depth=0.115,
            radius=0.165,
            corner_segs=18,
            bevel_width=0.036,
            bevel_segs=6,
            material=body_mat,
            parent=root,
        )

        if kind == "finder":
            create_rounded_slab(f"{name}_L", 0.25, 0.45, 0.024, 0.075, 6, 0.005, 2, m["charcoal_satin"], (-0.12, 0, 0.056), parent=root)
            for ex in (-0.09, 0.09):
                create_rounded_slab(f"{name}_E{ex:.1f}", 0.036, 0.09, 0.02, 0.014, 4, 0.004, 1, m["aluminum_silver"], (ex, 0.08, 0.070), parent=root)
            create_rounded_slab(f"{name}_S", 0.24, 0.036, 0.02, 0.014, 4, 0.004, 1, m["aluminum_mid"], (0, -0.10, 0.070), parent=root)
        elif kind == "safari":
            create_cylinder(f"{name}_Dial", 0.195, 0.024, (0, 0, 0.058), (0, 0, 0), m["ceramic_white"], parent=root)
            create_extruded_poly(f"{name}_N", [(0, 0.155), (-0.045, 0), (0.045, 0)], 0.024, 0.004, m["dot_red"], (0, 0, 0.074), (0, 0, math.radians(-38)), parent=root)
            create_extruded_poly(f"{name}_S", [(0, -0.155), (0.045, 0), (-0.045, 0)], 0.024, 0.004, m["charcoal_satin"], (0, 0, 0.074), (0, 0, math.radians(-38)), parent=root)
        elif kind == "dockflow":
            create_rounded_slab(f"{name}_Win", 0.34, 0.22, 0.028, 0.045, 6, 0.006, 2, m["ceramic_white"], (0, 0.06, 0.064), parent=root)
            create_rounded_slab(f"{name}_Bar", 0.33, 0.08, 0.028, 0.032, 5, 0.006, 2, m["aluminum_silver"], (0, -0.135, 0.064), parent=root)
            create_extruded_poly(f"{name}_Arr", [(-0.095, 0.01), (0.095, 0.01), (0, -0.095)], 0.032, 0.005, m["charcoal_satin"], (0, 0.0, 0.086), parent=root)
        elif kind == "code":
            create_rounded_slab(f"{name}_B1", 0.18, 0.042, 0.024, 0.015, 4, 0.004, 1, m["ceramic_white"], (-0.09, 0.045, 0.066), (0, 0, math.radians(38)), parent=root)
            create_rounded_slab(f"{name}_B2", 0.18, 0.042, 0.024, 0.015, 4, 0.004, 1, m["ceramic_white"], (-0.09, -0.045, 0.066), (0, 0, math.radians(-38)), parent=root)
            create_rounded_slab(f"{name}_B3", 0.16, 0.042, 0.024, 0.015, 4, 0.004, 1, m["aluminum_silver"], (0.10, -0.06, 0.066), parent=root)
        elif kind == "telegram":
            create_extruded_poly(f"{name}_P", [(-0.18, 0.01), (0.17, 0.14), (0.09, -0.15), (-0.01, -0.05)], 0.032, 0.006, m["charcoal_satin"], (0, 0, 0.070), parent=root)
        elif kind == "music":
            for nx in (-0.08, 0.10):
                create_cylinder(f"{name}_NH{nx:.1f}", 0.052, 0.028, (nx, -0.10 + (0.02 if nx > 0 else 0), 0.066), (0, 0, 0), m["charcoal_satin"], parent=root)
                create_rounded_slab(f"{name}_ST{nx:.1f}", 0.032, 0.22, 0.024, 0.012, 4, 0.004, 1, m["charcoal_satin"], (nx + 0.034, 0.01 + (0.02 if nx > 0 else 0), 0.066), parent=root)
            create_rounded_slab(f"{name}_BM", 0.22, 0.048, 0.026, 0.014, 4, 0.004, 1, m["dot_red"], (0.045, 0.13, 0.068), (0, 0, math.radians(8)), parent=root)

        self.dock_icon_roots.append((root, f"{name}_Mesh"))

        # Solid optical dot on Dock lip
        create_sphere(f"Dock_Dot_{idx}", 0.038, (ix, -0.36, 0.095), m["led_active"], parent=self.dock_root)

    def s03_build_dock_icons_left(self):
        for idx, (n, k, x) in enumerate([("DockIcon_Finder", "finder", -2.04), ("DockIcon_Safari", "safari", -1.25), ("DockIcon_DockFlow", "dockflow", -0.46)]):
            self._build_single_dock_icon(n, k, x, idx)
        configure_viewport(distance=7.2, yaw_deg=-12, pitch_deg=74, target=(-0.6, 0.0, -0.75))

    def s04_build_dock_icons_right(self):
        for idx, (n, k, x) in enumerate([("DockIcon_Code", "code", 0.33), ("DockIcon_Telegram", "telegram", 1.20), ("DockIcon_Music", "music", 1.99)], start=3):
            self._build_single_dock_icon(n, k, x, idx)
        configure_viewport(distance=7.8, yaw_deg=8, pitch_deg=75, target=(0.3, 0.0, -0.7))

    def _build_solid_window(self, name, width, height, depth, loc, rot, layout):
        m = self.mats
        root = bpy.data.objects.new(name, None)
        bpy.context.collection.objects.link(root)
        root.location = loc
        root.rotation_euler = rot

        # Outer solid anodized aluminum bezel chassis (NO GLASS, ultra-smooth high-poly corners!)
        create_rounded_slab(
            f"{name}_Chassis",
            width,
            height,
            depth,
            radius=0.19,
            corner_segs=20,
            bevel_width=0.028,
            bevel_segs=6,
            material=m["aluminum_silver"] if layout != "primary" else m["ceramic_white"],
            parent=root,
        )
        # Recessed matte ceramic face plate
        create_rounded_slab(
            f"{name}_Face",
            width - 0.07,
            height - 0.07,
            0.016,
            radius=0.16,
            corner_segs=18,
            bevel_width=0.006,
            bevel_segs=4,
            material=m["ceramic_soft"] if layout != "primary" else m["ceramic_white"],
            location=(0, 0, depth * 0.44),
            parent=root,
        )
        # Solid satin charcoal titlebar header
        th = 0.24
        ty = height * 0.5 - th * 0.5 - 0.055
        create_rounded_slab(
            f"{name}_Header",
            width - 0.12,
            th,
            0.018,
            radius=0.085,
            corner_segs=6,
            bevel_width=0.005,
            material=m["charcoal_satin"] if layout == "primary" else m["ceramic_white"],
            location=(0, ty, depth * 0.50),
            parent=root,
        )
        # Traffic lights
        dx0 = -width * 0.5 + 0.19
        for idx, (ck, dx) in enumerate([("dot_red", 0.0), ("dot_yellow", 0.125), ("dot_green", 0.25)]):
            create_sphere(f"{name}_Dot_{idx}", 0.041, (dx0 + dx, ty, depth * 0.62), m[ck], parent=root)

        # Tactile interior UI blocks
        top_e = ty - th * 0.5 - 0.085
        bot_e = -height * 0.5 + 0.11
        ch = top_e - bot_e
        cy = (top_e + bot_e) * 0.5

        if layout == "primary":
            sb_w = width * 0.255
            sb_x = -width * 0.5 + sb_w * 0.5 + 0.095
            create_rounded_slab(f"{name}_SB", sb_w, ch, 0.016, 0.075, 6, 0.005, 2, m["ceramic_soft"], (sb_x, cy, depth * 0.50), parent=root)
            create_rounded_slab(f"{name}_SBAct", sb_w - 0.12, 0.11, 0.018, 0.045, 5, 0.004, 1, m["charcoal_satin"], (sb_x, top_e - 0.15, depth * 0.58), parent=root)
            for row in range(3):
                create_rounded_slab(f"{name}_SBR{row}", sb_w - 0.16, 0.06, 0.012, 0.025, 4, 0.003, 1, m["ui_line"], (sb_x - 0.02, top_e - 0.34 - row * 0.15, depth * 0.56), parent=root)

            mw = width - sb_w - 0.27
            mx = width * 0.5 - mw * 0.5 - 0.095
            create_rounded_slab(f"{name}_Main", mw, ch, 0.016, 0.075, 6, 0.005, 2, m["ceramic_soft"], (mx, cy, depth * 0.50), parent=root)
            create_rounded_slab(f"{name}_Title", mw * 0.50, 0.078, 0.018, 0.036, 5, 0.004, 1, m["ink_accent"], (mx - mw * 0.19, top_e - 0.17, depth * 0.60), parent=root)
            for row in range(3):
                rw = mw * (0.76 - row * 0.15)
                create_rounded_slab(f"{name}_LN{row}", rw, 0.034, 0.012, 0.015, 4, 0.003, 1, m["ui_line"], (mx - (mw - rw) * 0.42, top_e - 0.35 - row * 0.14, depth * 0.58), parent=root)
            # Lower modular solid charcoal preview module (Cal.com bento accent!)
            create_rounded_slab(f"{name}_Card", mw * 0.84, ch * 0.34, 0.020, 0.065, 5, 0.006, 2, m["charcoal_satin"], (mx, bot_e + ch * 0.22, depth * 0.58), parent=root)
        else:
            create_rounded_slab(f"{name}_Main", width - 0.22, ch, 0.016, 0.08, 6, 0.005, 2, m["ceramic_white"], (0, cy, depth * 0.50), parent=root)
            create_rounded_slab(f"{name}_Bar", width * 0.42, 0.068, 0.016, 0.032, 5, 0.004, 1, m["charcoal_satin"], (-width * 0.18, top_e - 0.18, depth * 0.58), parent=root)
            for row in range(2):
                rw = width * (0.60 - row * 0.16)
                create_rounded_slab(f"{name}_L{row}", rw, 0.032, 0.012, 0.014, 4, 0.003, 1, m["ui_line"], (-width * 0.38 + rw * 0.5, top_e - 0.35 - row * 0.14, depth * 0.57), parent=root)

        self.win_roots.append((root, f"{name}_Mesh"))

    def s05_build_primary_window(self):
        self._build_solid_window(
            "Window_Primary", 3.24, 2.04, 0.086,
            (0.15, -0.15, 0.60), (math.radians(88), 0.0, math.radians(-5.5)), "primary"
        )
        configure_viewport(distance=8.5, yaw_deg=-20, pitch_deg=78, target=(0.0, 0.0, 0.1))

    def s06_build_side_windows(self):
        self._build_solid_window(
            "Window_Secondary", 2.45, 1.62, 0.068,
            (-1.46, 0.74, 0.88), (math.radians(88), 0.0, math.radians(10.5)), "secondary"
        )
        self._build_solid_window(
            "Window_Tertiary", 2.30, 1.52, 0.064,
            (1.74, 1.04, 0.38), (math.radians(88), 0.0, math.radians(-13.5)), "tertiary"
        )
        configure_viewport(distance=9.2, yaw_deg=-18, pitch_deg=80, target=(0.0, 0.0, 0.0))

    def s07_optimize_and_export_hero(self):
        # Merge static sub-meshes per logical assembly -> reduces WebGL draw calls from 97 to ~20!
        for root, mname in self.dock_icon_roots:
            join_children_into_single_mesh(root, mname)
        for root, mname in self.win_roots:
            join_children_into_single_mesh(root, mname)

        # Merge static Dock chassis pieces (excluding icons & dots)
        static_dock = [o for o in self.dock_root.children if o.type == "MESH" and not o.name.startswith("Dock_Dot_")]
        if len(static_dock) > 1:
            bpy.ops.object.select_all(action="DESELECT")
            for ch in static_dock:
                ch.select_set(True)
            bpy.context.view_layer.objects.active = static_dock[0]
            bpy.ops.object.join()
            bpy.context.view_layer.objects.active.name = "Dock_Chassis_Merged"
            bpy.ops.object.select_all(action="DESELECT")

        export_glb(os.path.join(MODELS_DIR, "dockflow-stage.glb"))

        # Add lights & camera, save .blend, render light studio hero-poster.webp + studio-env.webp
        add_cal_studio_lights()
        cam_data = bpy.data.cameras.new("HeroCamera")
        cam_data.lens = 42
        cam_obj = bpy.data.objects.new("HeroCamera", cam_data)
        bpy.context.collection.objects.link(cam_obj)
        cam_obj.location = (-2.65, -8.85, 0.90)
        cam_obj.rotation_euler = (Vector((-1.55, 0.0, -0.02)) - cam_obj.location).to_track_quat("-Z", "Y").to_euler()
        bpy.context.scene.camera = cam_obj

        bpy.ops.wm.save_as_mainfile(filepath=os.path.join(BLENDER_DIR, "v3_dockflow_hero.blend"))

        scene = bpy.context.scene
        scene.render.resolution_x = 1600
        scene.render.resolution_y = 1000
        scene.render.image_settings.file_format = "WEBP"
        scene.render.image_settings.quality = 88
        scene.render.filepath = os.path.join(ASSETS_DIR, "hero-poster.webp")
        try:
            scene.eevee.taa_render_samples = 24
        except Exception:
            pass
        bpy.ops.render.render(write_still=True)
        generate_light_neutral_env_webp()
        print("LIVE_V3: Exported dockflow-stage.glb + hero-poster.webp + studio-env.webp")

    # --- PHASE 2: SOLID CERAMIC GENIE WINDOW ---
    def s08_build_genie_mesh(self):
        clear_scene()
        m = create_solid_materials()
        width, height, depth = 3.24, 2.04, 0.072
        nx, ny, radius = 72, 48, 0.19

        mesh = bpy.data.meshes.new("GenieWindowSolidV3")
        obj = bpy.data.objects.new("Genie_Window", mesh)
        bpy.context.collection.objects.link(obj)
        bm = bmesh.new()

        def rclamp(px, py):
            hw, hh = width * 0.5, height * 0.5
            ix, iy = hw - radius, hh - radius
            dx, dy = max(0.0, abs(px) - ix), max(0.0, abs(py) - iy)
            d = math.hypot(dx, dy)
            if d > radius and d > 1e-6:
                sc = radius / d
                px = math.copysign(ix + dx * sc, px)
                py = math.copysign(iy + dy * sc, py)
            return px, py

        fgrid, bgrid = [], []
        hz = depth * 0.5
        for j in range(ny + 1):
            py_raw = -height * 0.5 + (j / ny) * height
            frow, brow = [], []
            for i in range(nx + 1):
                px_raw = -width * 0.5 + (i / nx) * width
                px, py = rclamp(px_raw, py_raw)
                ed = min((width * 0.5 - abs(px)) / 0.065, (height * 0.5 - abs(py)) / 0.065, 1.0)
                ez = hz * (0.42 + 0.58 * math.sqrt(max(0.0, ed)))
                frow.append(bm.verts.new((px, py, ez)))
                brow.append(bm.verts.new((px, py, -ez)))
            fgrid.append(frow)
            bgrid.append(brow)

        uv_layer = bm.loops.layers.uv.new("UVMap")
        for j in range(ny):
            for i in range(nx):
                f1 = bm.faces.new((fgrid[j][i], fgrid[j][i + 1], fgrid[j + 1][i + 1], fgrid[j + 1][i]))
                f2 = bm.faces.new((bgrid[j][i], bgrid[j + 1][i], bgrid[j + 1][i + 1], bgrid[j][i + 1]))
                for fc in (f1, f2):
                    for lp in fc.loops:
                        co = lp.vert.co
                        lp[uv_layer].uv = ((co.x + width * 0.5) / width, (co.y + height * 0.5) / height)
        for i in range(nx):
            bm.faces.new((bgrid[0][i], bgrid[0][i + 1], fgrid[0][i + 1], fgrid[0][i]))
            bm.faces.new((fgrid[ny][i], fgrid[ny][i + 1], bgrid[ny][i + 1], bgrid[ny][i]))
        for j in range(ny):
            bm.faces.new((fgrid[j][0], fgrid[j + 1][0], bgrid[j + 1][0], bgrid[j][0]))
            bm.faces.new((bgrid[j][nx], bgrid[j + 1][nx], fgrid[j + 1][nx], fgrid[j][nx]))

        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.to_mesh(mesh)
        bm.free()
        for p in mesh.polygons:
            p.use_smooth = True

        obj.data.materials.append(m["ceramic_white"])
        obj.rotation_euler = (math.radians(90), 0.0, 0.0)

        basis = obj.shape_key_add(name="Basis", from_mix=False)
        for sk_name, prog in [("Genie_Curve", 0.30), ("Genie_Funnel", 0.62), ("Genie_Pinch", 0.84), ("Genie_Dock", 1.00)]:
            sk = obj.shape_key_add(name=sk_name, from_mix=False)
            for idx, bv in enumerate(basis.data):
                sk.data[idx].co = Vector(genie_deform_point(bv.co.x, bv.co.y, bv.co.z, width, height, -0.46, -1.92, prog))

        self.genie_obj = obj
        configure_viewport(distance=6.4, yaw_deg=-16, pitch_deg=80, target=(0.0, 0.0, -0.2))

    def s09_preview_genie_bend(self):
        # Visually flex Genie_Funnel right inside Blender GUI so the user watches it deform!
        if self.genie_obj and self.genie_obj.data.shape_keys:
            self.genie_obj.data.shape_keys.key_blocks["Genie_Funnel"].value = 0.85
        configure_viewport(distance=6.4, yaw_deg=14, pitch_deg=78, target=(0.0, 0.0, -0.4))

    def s10_export_genie(self):
        if self.genie_obj and self.genie_obj.data.shape_keys:
            self.genie_obj.data.shape_keys.key_blocks["Genie_Funnel"].value = 0.0
        export_glb(os.path.join(MODELS_DIR, "genie-window.glb"))
        add_cal_studio_lights()
        bpy.ops.wm.save_as_mainfile(filepath=os.path.join(BLENDER_DIR, "v3_dockflow_genie.blend"))
        print("LIVE_V3: Exported genie-window.glb")

    # --- PHASE 3: SOLID CERAMIC & ANODIZED CHARCOAL MONOLITH ---
    def s11_build_monolith_base(self):
        clear_scene()
        self.mats = create_solid_materials()
        m = self.mats
        self.mono_root = bpy.data.objects.new("DockFlow_Monolith_Root", None)
        bpy.context.collection.objects.link(self.mono_root)
        self.mono_root.rotation_euler = (math.radians(90), 0.0, 0.0)

        # Solid precision CNC anodized charcoal outer squircle body (NO GLASS, ultra-smooth bevels!)
        create_rounded_slab(
            "Mono_OuterBody",
            2.62, 2.62, 0.46,
            radius=0.64, corner_segs=24, bevel_width=0.12, bevel_segs=7,
            material=m["charcoal_satin"],
            location=(0, 0, -0.06),
            parent=self.mono_root,
        )
        # Milled bead-blasted aluminum inner framing shoulder
        create_rounded_slab(
            "Mono_Shoulder",
            2.26, 2.26, 0.06,
            radius=0.48, corner_segs=20, bevel_width=0.024, bevel_segs=5,
            material=m["aluminum_silver"],
            location=(0, 0, 0.155),
            parent=self.mono_root,
        )
        # Inset dark graphite recess
        create_rounded_slab(
            "Mono_Recess",
            2.12, 2.12, 0.04,
            radius=0.42, corner_segs=18, bevel_width=0.014, bevel_segs=4,
            material=m["ink_accent"],
            location=(0, 0, 0.175),
            parent=self.mono_root,
        )
        configure_viewport(distance=6.2, yaw_deg=-24, pitch_deg=80, target=(0.0, 0.0, 0.0))

    def s12_build_monolith_details(self):
        m = self.mats
        # Solid matte ceramic macOS window block
        create_rounded_slab(
            "Mono_Window", 1.44, 1.00, 0.14, 0.17, 10, 0.032, 4,
            m["ceramic_white"], (0.0, 0.06, 0.25), parent=self.mono_root
        )
        for idx, (mat, dx) in enumerate([(m["dot_red"], -0.54), (m["dot_yellow"], -0.42), (m["dot_green"], -0.30)]):
            create_sphere(f"Mono_Dot_{idx}", 0.042, (dx, 0.41, 0.34), mat, parent=self.mono_root)
        for idx, (lw, ly) in enumerate([(0.72, 0.21), (0.64, 0.10), (0.46, -0.01)]):
            create_rounded_slab(f"Mono_Line_{idx}", lw, 0.044, 0.018, 0.02, 4, 0.005, 2, m["ui_line"], (-0.54 + lw * 0.5, ly, 0.33), parent=self.mono_root)

        # Bead-blasted aluminum Dock pill
        create_rounded_slab(
            "Mono_Dock", 1.40, 0.38, 0.14, 0.13, 10, 0.032, 4,
            m["aluminum_silver"], (0.0, -0.70, 0.23), parent=self.mono_root
        )
        create_rounded_slab(
            "Mono_DockBar", 0.56, 0.066, 0.024, 0.03, 5, 0.006, 2,
            m["charcoal_satin"], (0.0, -0.75, 0.31), parent=self.mono_root
        )

        # Tactile satin-ink downward arrow plunging into Dock
        create_rounded_slab(
            "Mono_ArrowStem", 0.18, 0.30, 0.11, 0.07, 6, 0.02, 3,
            m["ink_accent"], (0.0, -0.05, 0.36), parent=self.mono_root
        )
        create_extruded_poly(
            "Mono_ArrowHead", [(-0.29, -0.03), (0.29, -0.03), (0.0, -0.35)],
            0.108, 0.02, m["ink_accent"], (0.0, 0.0, 0.36), parent=self.mono_root
        )
        configure_viewport(distance=5.8, yaw_deg=18, pitch_deg=78, target=(0.0, 0.0, 0.0))

    def s13_export_monolith_and_finish(self):
        join_children_into_single_mesh(self.mono_root, "DockFlow_Monolith_Merged")
        export_glb(os.path.join(MODELS_DIR, "dockflow-icon.glb"))
        add_cal_studio_lights()
        bpy.ops.wm.save_as_mainfile(filepath=os.path.join(BLENDER_DIR, "v3_dockflow_monolith.blend"))

        # Re-open the finished Hero scene inside the visible Blender window so the user can inspect it!
        bpy.ops.wm.open_mainfile(filepath=os.path.join(BLENDER_DIR, "v3_dockflow_hero.blend"))
        configure_viewport(distance=8.6, yaw_deg=-22, pitch_deg=78, target=(0.0, 0.0, 0.0))

        with open(DONE_FLAG, "w", encoding="utf-8") as f:
            f.write("ALL_V3_LIVE_MODELS_DONE\n")
        print("ALL_V3_LIVE_MODELS_DONE")


director = LiveBlenderDirector()


def _timer_cb():
    return director.run_next()


bpy.app.timers.register(_timer_cb, first_interval=1.2)
