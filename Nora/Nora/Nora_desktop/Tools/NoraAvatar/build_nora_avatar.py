"""NoraAvatar v2 (Polished) — Sculpted stylized 3D character generator for Blender 5.3.1.

Builds a lively, Pixar/Nendoroid-inspired stylized Nora mascot using:
- Continuous sculpted head with soft jaw, cheeks, eye sockets & upturned nose
- Rich warm painted 1024x1024 stylized iris (large expressive Pixar proportions) & airbrushed blush
- Silky tapered Bezier-curve hair locks with lush overlap, dark inner under-hair shadow & pointed tips
- Studio headphones with ergonomic band, swivel yokes, cushions, glowing mint ring & voice mic
- Layered folded blouse collar, mint ribbon bow, cardigan with buttons/pockets/enamel pin
- Articulated upper arms + forearms (real elbow bends!) + sculpted 5-finger hands
- Knife-pleated skirt with varsity mint stripe, ribbed crew socks, and laced chunky sneakers
- 22-bone armature rig, Blink/Open/Smile morph targets, 14 clips @ 60fps, GLB export (<4 MB),
  and balanced Apple Silicon Metal Cycles studio renders.
"""
import sys
import json
import math
from pathlib import Path
import numpy as np
import bpy
import bmesh
from mathutils import Vector, Euler

PI = math.pi
SIN = math.sin
COS = math.cos
SIDES = [(-1, 'R'), (1, 'L')]


def clamp(v, lo, hi):
    return lo if v < lo else (hi if v > hi else v)


def smoothstep(edge0, edge1, x):
    t = clamp((x - edge0) / max(1e-6, edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def srgb_to_linear(hex_str):
    vals = [v / 255.0 for v in bytes.fromhex(hex_str)]
    return tuple(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in vals) + (1.0,)


def enable_metal_gpu(scene):
    scene.render.engine = 'CYCLES'
    try:
        prefs = bpy.context.preferences.addons['cycles'].preferences
        prefs.compute_device_type = 'METAL'
        prefs.refresh_devices()
        gpu_found = False
        for d in prefs.devices:
            if d.type == 'METAL':
                d.use = True
                gpu_found = True
            else:
                d.use = False
        if gpu_found:
            scene.cycles.device = 'GPU'
    except Exception:
        scene.cycles.device = 'CPU'


def pack_image(name, arr_rgba, out_dir, colorspace='sRGB'):
    h, w, _ = arr_rgba.shape
    img = bpy.data.images.new(name, width=w, height=h, alpha=True)
    img.colorspace_settings.name = colorspace
    img.pixels.foreach_set(np.clip(arr_rgba, 0.0, 1.0).astype('f').ravel())
    p = out_dir / f'_tmp_{name}.png'
    img.filepath_raw = str(p)
    img.file_format = 'PNG'
    img.save()
    img.pack()
    p.unlink()
    return img


def generate_textures(out_dir):
    """Generate crisp painted stylized textures in NumPy."""
    imgs = {}

    # 1. Large Soulful Pixar/Anime Iris + Sclera Eye Texture (1024x1024)
    N = 1024
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    u = (xx / (N - 1)) * 2.0 - 1.0
    v = (yy / (N - 1)) * 2.0 - 1.0
    r = np.sqrt(u * u + v * v)
    ang = np.arctan2(v, u)

    # Warm soft ivory sclera with natural top eyelid shadow (eliminates harsh staring!)
    sclera = np.zeros((N, N, 3), dtype=np.float32)
    sclera[..., 0] = 0.97
    sclera[..., 1] = 0.96
    sclera[..., 2] = 0.95
    top_shadow = np.clip((v - 0.06) / 0.94, 0.0, 1.0) ** 1.35
    sclera[..., 0] -= 0.24 * top_shadow
    sclera[..., 1] -= 0.22 * top_shadow
    sclera[..., 2] -= 0.14 * top_shadow

    # Big expressive oval iris (radius ~0.78 horizontal, ~0.82 vertical)
    r_iris = np.sqrt((u / 0.78) ** 2 + ((v + 0.02) / 0.82) ** 2)
    fiber_freq = (
        0.52
        + 0.24 * np.sin(34.0 * ang + 1.5 * r)
        + 0.14 * np.cos(68.0 * ang - 2.6 * r)
        + 0.10 * np.sin(102.0 * ang)
    )
    t_vert = np.clip(((v + 0.02) / 0.82 + 1.0) * 0.5, 0.0, 1.0)
    crescent = np.exp(-(((r_iris - 0.58) / 0.20) ** 2)) * np.clip((-(v + 0.02) / 0.82 - 0.04) / 0.78, 0.0, 1.0) ** 1.1
    limbal = np.clip((r_iris - 0.78) / 0.22, 0.0, 1.0) ** 1.5

    # Deep lush emerald-teal -> vivid turquoise -> luminous aqua-mint bottom glow
    c_bot = np.array([0.32, 0.88, 0.78], dtype=np.float32)
    c_mid = np.array([0.07, 0.56, 0.58], dtype=np.float32)
    c_top = np.array([0.03, 0.18, 0.28], dtype=np.float32)
    c_rim = np.array([0.02, 0.10, 0.18], dtype=np.float32)

    iris_col = np.where(
        t_vert[..., None] < 0.45,
        c_bot * (1.0 - t_vert[..., None] / 0.45) + c_mid * (t_vert[..., None] / 0.45),
        c_mid * (1.0 - (t_vert[..., None] - 0.45) / 0.55) + c_top * ((t_vert[..., None] - 0.45) / 0.55),
    )
    iris_col = iris_col * (0.84 + 0.28 * fiber_freq[..., None])
    iris_col = iris_col + crescent[..., None] * np.array([0.32, 0.44, 0.34], dtype=np.float32)
    iris_col = iris_col * (1.0 - 0.84 * limbal[..., None]) + c_rim * (0.84 * limbal[..., None])
    # Rich upper eyelid shadow band across top of iris for depth & warmth
    iris_top_sh = np.clip(((v + 0.02) / 0.82 - 0.12) / 0.88, 0.0, 1.0) ** 1.35
    iris_col *= (1.0 - 0.52 * iris_top_sh[..., None])

    # Large glossy dark expressive pupil (gives huge warmth & soul!)
    r_pupil = np.sqrt((u / 0.35) ** 2 + ((v - 0.01) / 0.40) ** 2)
    pupil_mask = np.clip((1.0 - r_pupil) / 0.14, 0.0, 1.0)
    pupil_col = np.array([0.03, 0.05, 0.10], dtype=np.float32)
    iris_col = iris_col * (1.0 - pupil_mask[..., None]) + pupil_col * pupil_mask[..., None]

    iris_mask = np.clip((1.0 - r_iris) / 0.035, 0.0, 1.0)
    eye_rgb = sclera * (1.0 - iris_mask[..., None]) + iris_col * iris_mask[..., None]

    # Crisp stylized specular catchlights (big luminous upper-left pearl + twin lower-right sparkle)
    h1 = np.clip((1.0 - np.sqrt(((u + 0.27) / 0.175) ** 2 + ((v - 0.25) / 0.16) ** 2)) / 0.18, 0.0, 1.0)
    h2 = np.clip((1.0 - np.sqrt(((u - 0.26) / 0.085) ** 2 + ((v + 0.24) / 0.075) ** 2)) / 0.22, 0.0, 1.0)
    h3 = np.clip((1.0 - np.sqrt(((u + 0.06) / 0.055) ** 2 + ((v - 0.42) / 0.045) ** 2)) / 0.25, 0.0, 1.0)
    catch = np.clip(h1 + h2 * 0.90 + h3 * 0.72, 0.0, 1.0)
    eye_rgb = eye_rgb * (1.0 - catch[..., None]) + np.array([1.0, 1.0, 1.0], dtype=np.float32) * catch[..., None]

    imgs['EyeTex'] = pack_image('EyeTex', np.concatenate([eye_rgb, np.ones((N, N, 1), dtype=np.float32)], axis=-1), out_dir, 'sRGB')

    # 2. Rich Warm Airbrushed Face Skin Texture (1024x1024)
    S = 1024
    sy, sx = np.mgrid[0:S, 0:S].astype(np.float32) / (S - 1)
    # Warm lively peach skin base (rich enough to NEVER wash out!)
    skin = np.zeros((S, S, 3), dtype=np.float32)
    skin[..., 0] = 0.965
    skin[..., 1] = 0.785
    skin[..., 2] = 0.695

    # Soft rosy peach cheek blush apples
    blush_col = np.array([0.94, 0.48, 0.47], dtype=np.float32)
    for cx in (0.305, 0.695):
        d_blush = ((sx - cx) / 0.112) ** 2 + ((sy - 0.365) / 0.066) ** 2
        w = np.exp(-d_blush * 1.45) * 0.48
        skin = skin * (1.0 - w[..., None]) + blush_col * w[..., None]

    # Cute subtle warm nose-tip & bridge peach glow (makes the sculpted nose pop cleanly!)
    d_nose = ((sx - 0.50) / 0.044) ** 2 + ((sy - 0.388) / 0.034) ** 2
    wn = np.exp(-d_nose * 1.5) * 0.34
    skin = skin * (1.0 - wn[..., None]) + np.array([0.94, 0.56, 0.50], dtype=np.float32) * wn[..., None]
    # Subtle soft warm shadow just beneath nose tip
    d_unose = ((sx - 0.50) / 0.034) ** 2 + ((sy - 0.352) / 0.018) ** 2
    wun = np.exp(-d_unose * 1.8) * 0.22
    skin = skin * (1.0 - wun[..., None]) + np.array([0.78, 0.48, 0.42], dtype=np.float32) * wun[..., None]

    # Warm peach upper eyelid socket depth
    for ex in (0.355, 0.645):
        d_lid = ((sx - ex) / 0.095) ** 2 + ((sy - 0.535) / 0.044) ** 2
        wl = np.exp(-d_lid * 1.5) * 0.24
        skin = skin * (1.0 - wl[..., None]) + np.array([0.84, 0.54, 0.48], dtype=np.float32) * wl[..., None]

    # Subtle cute freckles on cheek apples
    for fx, fy in [(0.275, 0.375), (0.302, 0.358), (0.328, 0.374), (0.725, 0.375), (0.698, 0.358), (0.672, 0.374)]:
        df = ((sx - fx) / 0.0048) ** 2 + ((sy - fy) / 0.0048) ** 2
        wf = np.exp(-df * 1.8) * 0.18
        skin = skin * (1.0 - wf[..., None]) + np.array([0.76, 0.44, 0.36], dtype=np.float32) * wf[..., None]

    imgs['SkinTex'] = pack_image('SkinTex', np.concatenate([skin, np.ones((S, S, 1), dtype=np.float32)], axis=-1), out_dir, 'sRGB')

    # 3. Silky Hair Strand Normal + Rich Chestnut Gradient Map (512x512)
    H = 512
    hy, hx = np.mgrid[0:H, 0:H].astype(np.float32) * 2.0 * PI / H
    rng = np.random.default_rng(77)
    noise = rng.normal(size=(H, H)).astype(np.float32)
    strand = np.sin(24.0 * hy) * 0.32 + np.sin(56.0 * hy + 0.4 * np.sin(2.0 * hx)) * 0.22 + np.cos(96.0 * hy) * 0.12 + 0.03 * noise
    dx = (np.roll(strand, 1, 1) - np.roll(strand, -1, 1)) * 0.5
    dy = (np.roll(strand, 1, 0) - np.roll(strand, -1, 0)) * 0.5
    hnorm = np.stack([0.5 + dx * 0.28, 0.5 + dy * 0.28, np.ones_like(hx), np.ones_like(hx)], axis=-1)
    imgs['HairNorm'] = pack_image('HairNorm', hnorm, out_dir, 'Non-Color')

    u_lin = np.linspace(0.0, 1.0, H, dtype=np.float32)[None, :]
    angel_ring = np.exp(-((u_lin - 0.34) / 0.14) ** 2) * 0.16
    root_dark = 0.78 + 0.22 * np.clip(u_lin / 0.24, 0.0, 1.0)
    tip_warm = np.clip((u_lin - 0.62) / 0.38, 0.0, 1.0) * 0.12
    stripe = 0.93 + 0.07 * strand
    hp_r = np.clip((root_dark + angel_ring + tip_warm) * stripe, 0.0, 1.0)
    hp_g = np.clip((root_dark + angel_ring * 0.85 + tip_warm * 0.70) * stripe, 0.0, 1.0)
    hp_b = np.clip((root_dark + angel_ring * 0.72 + tip_warm * 0.50) * stripe, 0.0, 1.0)
    imgs['HairColor'] = pack_image('HairColor', np.stack([hp_r, hp_g, hp_b, np.ones((H, H), dtype=np.float32)], axis=-1), out_dir, 'sRGB')

    # 4. Crisp Ribbed Knit Sweater Normal Map (512x512)
    kx = hx * 38.0 / (2.0 * PI)
    ky = hy * 44.0 / (2.0 * PI)
    v_stitch = np.sin(2.0 * PI * (kx + 0.35 * np.abs((ky % 1.0) - 0.5))) * 0.55 + np.cos(2.0 * PI * ky) * 0.35 + 0.04 * noise
    kdx = (np.roll(v_stitch, 1, 1) - np.roll(v_stitch, -1, 1)) * 0.5
    kdy = (np.roll(v_stitch, 1, 0) - np.roll(v_stitch, -1, 0)) * 0.5
    knorm = np.stack([0.5 + kdx * 0.38, 0.5 + kdy * 0.38, np.ones_like(hx), np.ones_like(hx)], axis=-1)
    imgs['KnitNorm'] = pack_image('KnitNorm', knorm, out_dir, 'Non-Color')

    return imgs


def make_materials(imgs):
    mats = {}

    def new_mat(name, hex_col, rough=0.5, metal=0.0, coat=0.0, coat_rough=0.1,
                sheen=0.0, sheen_tint=(1, 1, 1, 1), sss=0.0, sss_rad=(1.0, 0.35, 0.22), sss_scale=0.015,
                emit_hex=None, emit_str=0.0, tex_img=None, norm_img=None, norm_str=0.35,
                uv_scale=(1.0, 1.0), mul_tex=None):
        m = bpy.data.materials.new(name)
        nt = m.node_tree
        bsdf = nt.nodes['Principled BSDF']
        rgba = srgb_to_linear(hex_col)
        bsdf.inputs['Base Color'].default_value = rgba
        bsdf.inputs['Roughness'].default_value = rough
        bsdf.inputs['Metallic'].default_value = metal
        bsdf.inputs['Coat Weight'].default_value = coat
        bsdf.inputs['Coat Roughness'].default_value = coat_rough
        bsdf.inputs['Sheen Weight'].default_value = sheen
        bsdf.inputs['Sheen Roughness'].default_value = 0.62
        bsdf.inputs['Sheen Tint'].default_value = sheen_tint
        if sss > 0.0:
            bsdf.inputs['Subsurface Weight'].default_value = sss
            bsdf.inputs['Subsurface Radius'].default_value = sss_rad
            bsdf.inputs['Subsurface Scale'].default_value = sss_scale
        if emit_hex is not None and emit_str > 0.0:
            bsdf.inputs['Emission Color'].default_value = srgb_to_linear(emit_hex)
            bsdf.inputs['Emission Strength'].default_value = emit_str

        mapping_out = None
        if tex_img or norm_img or mul_tex:
            tc = nt.nodes.new('ShaderNodeTexCoord')
            mp = nt.nodes.new('ShaderNodeMapping')
            mp.inputs['Scale'].default_value = (uv_scale[0], uv_scale[1], 1.0)
            nt.links.new(tc.outputs['UV'], mp.inputs['Vector'])
            mapping_out = mp.outputs['Vector']

        if tex_img is not None:
            ti = nt.nodes.new('ShaderNodeTexImage')
            ti.image = tex_img
            nt.links.new(mapping_out, ti.inputs['Vector'])
            nt.links.new(ti.outputs['Color'], bsdf.inputs['Base Color'])
        elif mul_tex is not None:
            ti = nt.nodes.new('ShaderNodeTexImage')
            ti.image = mul_tex
            nt.links.new(mapping_out, ti.inputs['Vector'])
            mix = nt.nodes.new('ShaderNodeMix')
            mix.data_type = 'RGBA'
            mix.blend_type = 'MULTIPLY'
            mix.inputs[0].default_value = 1.0
            mix.inputs[6].default_value = rgba
            nt.links.new(ti.outputs['Color'], mix.inputs[7])
            nt.links.new(mix.outputs[2], bsdf.inputs['Base Color'])

        if norm_img is not None:
            ni = nt.nodes.new('ShaderNodeTexImage')
            ni.image = norm_img
            nt.links.new(mapping_out, ni.inputs['Vector'])
            nm = nt.nodes.new('ShaderNodeNormalMap')
            nm.inputs['Strength'].default_value = norm_str
            nt.links.new(ni.outputs['Color'], nm.inputs['Color'])
            nt.links.new(nm.outputs['Normal'], bsdf.inputs['Normal'])

        mats[name] = m
        return m

    # Warm lively skin (zero washout, smooth Pixar SSS!)
    new_mat('SkinFace', 'F6CBB4', rough=0.50, sss=0.26, sss_rad=(1.0, 0.34, 0.22), sss_scale=0.016, tex_img=imgs['SkinTex'])
    new_mat('SkinBody', 'F5C7AF', rough=0.52, sss=0.24, sss_rad=(1.0, 0.34, 0.22), sss_scale=0.015)
    new_mat('Lip', 'E5747E', rough=0.30, coat=0.30, coat_rough=0.18, sss=0.16)
    new_mat('MouthInside', '5A1E26', rough=0.75)
    new_mat('Teeth', 'FFFBF4', rough=0.20, coat=0.30)
    new_mat('Eye', 'FFFFFF', rough=0.04, coat=1.0, coat_rough=0.02, tex_img=imgs['EyeTex'])
    new_mat('Lash', '201619', rough=0.40)
    new_mat('Brow', '462A22', rough=0.54)

    # Silky velvety Pixar stylized hair (NO harsh plastic reflections!)
    new_mat('HairMain', '543126', rough=0.44, coat=0.07, coat_rough=0.32,
            sheen=0.34, sheen_tint=(0.88, 0.68, 0.56, 1.0),
            mul_tex=imgs['HairColor'], norm_img=imgs['HairNorm'], norm_str=0.16, uv_scale=(1.0, 2.0))
    new_mat('HairAccent', '6B3F30', rough=0.42, coat=0.09, coat_rough=0.30,
            sheen=0.38, sheen_tint=(0.94, 0.74, 0.60, 1.0),
            mul_tex=imgs['HairColor'], norm_img=imgs['HairNorm'], norm_str=0.15, uv_scale=(1.0, 2.0))
    new_mat('HairShadow', '381F18', rough=0.55)

    # Cozy coastal-teal & mint Nora outfit
    new_mat('Cardigan', '264659', rough=0.82, sheen=0.55, sheen_tint=(0.80, 0.94, 0.96, 1.0),
            norm_img=imgs['KnitNorm'], norm_str=0.38, uv_scale=(3.5, 3.5))
    new_mat('CardiganTrim', '5BBBA4', rough=0.78, sheen=0.42,
            norm_img=imgs['KnitNorm'], norm_str=0.32, uv_scale=(3.5, 3.5))
    new_mat('Shirt', 'F2EEE6', rough=0.72, sheen=0.25)
    new_mat('Ribbon', '4FB59C', rough=0.46, sheen=0.40, coat=0.10)
    new_mat('Skirt', '222F3E', rough=0.76, sheen=0.34, norm_img=imgs['KnitNorm'], norm_str=0.14, uv_scale=(5.0, 5.0))
    new_mat('SkirtStripe', '6ACBB2', rough=0.68, sheen=0.25)
    new_mat('Socks', 'EFEAE0', rough=0.84, sheen=0.42, norm_img=imgs['KnitNorm'], norm_str=0.28, uv_scale=(4.0, 4.0))
    new_mat('SockStripe', '50B098', rough=0.78)
    new_mat('ShoeWhite', 'ECEFF2', rough=0.38, coat=0.14)
    new_mat('ShoeMint', '58B8A2', rough=0.38, coat=0.14)
    new_mat('ShoeSole', 'DCD8CE', rough=0.58)
    new_mat('ShoeOutsole', '333D48', rough=0.68)

    # Studio Nora Headphones
    new_mat('HPBody', '212B36', rough=0.30, metal=0.22, coat=0.26, coat_rough=0.16)
    new_mat('HPTrim', '3E4B5A', rough=0.28, metal=0.62)
    new_mat('HPPad', 'DFE6EA', rough=0.54, sheen=0.22)
    new_mat('Gold', 'E6B95E', rough=0.22, metal=0.85, coat=0.22)
    new_mat('NoraGlow', '7CF2D2', rough=0.18, emit_hex='62EBC2', emit_str=1.55)

    return mats


def create_mesh_obj(name, verts, faces, mat, uvs=None, smooth=True, subsurf=0, solidify=0.0):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    ob = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(ob)
    ob.data.materials.append(mat)
    if uvs is not None:
        uv_layer = mesh.uv_layers.new(name='UVMap')
        for poly in mesh.polygons:
            for li in poly.loop_indices:
                uv_layer.data[li].uv = uvs[mesh.loops[li].vertex_index]
    if smooth:
        for p in mesh.polygons:
            p.use_smooth = True
    if solidify > 0.0:
        mod = ob.modifiers.new('Solidify', 'SOLIDIFY')
        mod.thickness = solidify
        mod.offset = 0.0
    if subsurf > 0:
        mod = ob.modifiers.new('Subsurf', 'SUBSURF')
        mod.levels = subsurf
        mod.render_levels = subsurf
    return ob


def apply_modifiers(ob):
    bpy.context.view_layer.objects.active = ob
    for m in list(ob.modifiers):
        bpy.ops.object.modifier_apply(modifier=m.name)


def build_loft_mesh(name, rings, mat, closed_u=True, cap_bottom=False, cap_top=False,
                    smooth=True, subsurf=0, solidify=0.0):
    n_rings = len(rings)
    n_seg = len(rings[0])
    verts, uvs = [], []
    for ri, ring in enumerate(rings):
        v_coord = ri / max(1, n_rings - 1)
        for si, pt in enumerate(ring):
            verts.append(Vector(pt))
            uvs.append((si / max(1, n_seg if closed_u else (n_seg - 1)), v_coord))
    faces = []
    for ri in range(n_rings - 1):
        for si in range(n_seg if closed_u else n_seg - 1):
            si2 = (si + 1) % n_seg
            a = ri * n_seg + si
            b_ = ri * n_seg + si2
            c = (ri + 1) * n_seg + si2
            d = (ri + 1) * n_seg + si
            faces.append((a, b_, c, d))
    if cap_bottom:
        ci = len(verts)
        verts.append(sum((Vector(p) for p in rings[0]), Vector()) / n_seg)
        uvs.append((0.5, 0.0))
        for si in range(n_seg):
            faces.append((ci, (si + 1) % n_seg, si))
    if cap_top:
        top_start = (n_rings - 1) * n_seg
        ci = len(verts)
        verts.append(sum((Vector(p) for p in rings[-1]), Vector()) / n_seg)
        uvs.append((0.5, 1.0))
        for si in range(n_seg):
            faces.append((ci, top_start + si, top_start + (si + 1) % n_seg))

    ob = create_mesh_obj(name, verts, faces, mat, uvs=uvs, smooth=smooth, subsurf=subsurf, solidify=solidify)
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    return ob


def make_bevel_profile(name, w=0.072, h=0.025, shape='ribbon'):
    cu = bpy.data.curves.new(name + '_Data', 'CURVE')
    cu.dimensions = '2D'
    sp = cu.splines.new('POLY')
    if shape == 'ribbon':
        pts = [
            (-w, -h * 0.22),
            (-w * 0.68, h * 0.48),
            (0.0, h * 1.02),
            (w * 0.68, h * 0.48),
            (w, -h * 0.22),
            (w * 0.42, -h * 0.50),
            (-w * 0.42, -h * 0.50),
        ]
    elif shape == 'band':
        pts = [
            (-w, -h * 0.52),
            (-w * 0.88, h * 0.48),
            (-w * 0.45, h * 0.94),
            (0.0, h * 1.00),
            (w * 0.45, h * 0.94),
            (w * 0.88, h * 0.48),
            (w, -h * 0.52),
            (w * 0.58, -h * 0.94),
            (-w * 0.58, -h * 0.94),
        ]
    else:
        pts = [(w * COS(2 * PI * i / 8), h * SIN(2 * PI * i / 8)) for i in range(8)]
    sp.points.add(len(pts) - 1)
    for i, (px, py) in enumerate(pts):
        sp.points[i].co = (px, py, 0.0, 1.0)
    sp.use_cyclic_u = True
    ob = bpy.data.objects.new(name, cu)
    bpy.context.collection.objects.link(ob)
    return ob


def make_curve_mesh(name, pts, radii, mat, bevel_obj=None, bevel_depth=0.01,
                    res_u=8, bevel_res=2, tilts=None, fill_caps=True, smooth=True):
    cu = bpy.data.curves.new(name + '_Cu', 'CURVE')
    cu.dimensions = '3D'
    cu.resolution_u = res_u
    cu.use_fill_caps = fill_caps
    if bevel_obj is not None:
        cu.bevel_mode = 'OBJECT'
        cu.bevel_object = bevel_obj
    else:
        cu.bevel_mode = 'ROUND'
        cu.bevel_depth = bevel_depth
        cu.bevel_resolution = bevel_res

    sp = cu.splines.new('NURBS')
    sp.points.add(len(pts) - 1)
    for i, p in enumerate(pts):
        sp.points[i].co = (p[0], p[1], p[2], 1.0)
        sp.points[i].radius = radii[i]
        if tilts is not None:
            sp.points[i].tilt = tilts[i]
    sp.use_endpoint_u = True
    sp.order_u = min(4, len(pts))

    ob = bpy.data.objects.new(name, cu)
    bpy.context.collection.objects.link(ob)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.select_all(action='DESELECT')
    ob.select_set(True)
    bpy.ops.object.convert(target='MESH')
    ob = bpy.context.active_object
    ob.data.materials.append(mat)

    if not ob.data.uv_layers:
        uv_layer = ob.data.uv_layers.new(name='UVMap')
        zs = [v.co.z for v in ob.data.vertices]
        zmin, zmax = min(zs), max(zs)
        zspan = max(1e-4, zmax - zmin)
        for poly in ob.data.polygons:
            for li in poly.loop_indices:
                v = ob.data.vertices[ob.data.loops[li].vertex_index].co
                u = clamp((zmax - v.z) / zspan, 0.0, 1.0)
                ang = (math.atan2(v.y, v.x) + PI) / (2.0 * PI)
                uv_layer.data[li].uv = (u, ang)
    if smooth:
        for p in ob.data.polygons:
            p.use_smooth = True
    return ob


def build_sculpted_head(mats):
    """Continuous sculpted Pixar/chibi head with soft jaw, cheeks, eye sockets & defined upturned nose."""
    n_lat, n_lon = 34, 48
    center = Vector((0.0, -0.02, 1.70))

    verts, uvs = [], []
    for ilat in range(n_lat + 1):
        theta = 0.04 + (PI - 0.08) * (ilat / n_lat)
        st, ct = SIN(theta), COS(theta)
        for ilon in range(n_lon):
            phi = (ilon / n_lon) * 2.0 * PI
            sp, cp = SIN(phi), COS(phi)

            rx, ry, rz = 0.340, 0.326, 0.352
            low = clamp(-ct, 0.0, 1.0)
            cheek_zone = math.exp(-((ct + 0.32) / 0.24) ** 2) * smoothstep(-0.2, 0.7, cp)
            jaw_taper = 1.0 - 0.14 * (low ** 1.35) - 0.16 * (low ** 2.6) * smoothstep(-0.2, 0.9, cp)
            occiput_tuck = 1.0 - 0.10 * (low ** 1.5) * smoothstep(0.0, 1.0, -cp)

            x = st * sp * rx * jaw_taper * occiput_tuck
            y = -st * cp * ry * (1.0 - 0.07 * (low ** 2.0)) * occiput_tuck
            z = ct * rz

            cheek_bulge = 0.024 * cheek_zone * math.exp(-((abs(sp) - 0.55) / 0.30) ** 2)
            x += math.copysign(cheek_bulge * 0.55, x)
            y -= cheek_bulge * 0.85

            chin_w = math.exp(-((ct + 0.82) / 0.19) ** 2) * math.exp(-(sp / 0.34) ** 2) * smoothstep(0.3, 0.9, cp)
            y -= 0.020 * chin_w
            z -= 0.012 * chin_w

            fh_w = math.exp(-((ct - 0.45) / 0.28) ** 2) * smoothstep(0.2, 0.95, cp)
            y += 0.012 * fh_w

            # Soft concave eye sockets centered around (±0.128, Z=1.648)
            if cp > 0.35:
                for sx_sign in (-1.0, 1.0):
                    dx_e = (x - sx_sign * 0.128) / 0.092
                    dz_e = ((center.z + z) - 1.648) / 0.080
                    d2 = dx_e * dx_e + dz_e * dz_e
                    if d2 < 2.4:
                        y += math.exp(-d2 * 1.4) * 0.036

            # Defined cute sculpted nose extruded seamlessly from face!
            if cp > 0.65:
                dx_n = x / 0.032
                dz_n = ((center.z + z) - 1.564) / 0.026
                d2_n = dx_n * dx_n + dz_n * dz_n
                if d2_n < 3.0:
                    nose_tip = math.exp(-d2_n * 1.35) * 0.052
                    y -= nose_tip
                    z += nose_tip * 0.18
                dx_b = x / 0.022
                dz_b = ((center.z + z) - 1.602) / 0.044
                d2_b = dx_b * dx_b + dz_b * dz_b
                if d2_b < 2.5:
                    y -= math.exp(-d2_b * 1.55) * 0.020

            # Gentle mouth contour
            if cp > 0.60:
                dx_m = x / 0.068
                dz_m = ((center.z + z) - 1.472) / 0.030
                d2_m = dx_m * dx_m + dz_m * dz_m
                if d2_m < 2.5:
                    y -= math.exp(-d2_m * 1.5) * 0.012

            p = center + Vector((x, y, z))
            verts.append(p)
            uv_u = clamp(0.5 + p.x / 0.86, 0.01, 0.99)
            uv_v = clamp((p.z - 1.28) / 0.80, 0.01, 0.99)
            if p.y > 0.02:
                uv_u, uv_v = 0.50, 0.88
            uvs.append((uv_u, uv_v))

    faces = []
    for ilat in range(n_lat):
        for ilon in range(n_lon):
            ilon2 = (ilon + 1) % n_lon
            faces.append((ilat * n_lon + ilon, ilat * n_lon + ilon2, (ilat + 1) * n_lon + ilon2, (ilat + 1) * n_lon + ilon))

    top_ci = len(verts)
    verts.append(center + Vector((0.0, 0.0, 0.352)))
    uvs.append((0.5, 0.95))
    for ilon in range(n_lon):
        faces.append((top_ci, (ilon + 1) % n_lon, ilon))

    bot_start = n_lat * n_lon
    bot_ci = len(verts)
    verts.append(center + Vector((0.0, 0.02, -0.350)))
    uvs.append((0.5, 0.05))
    for ilon in range(n_lon):
        faces.append((bot_ci, bot_start + ilon, bot_start + (ilon + 1) % n_lon))

    head_ob = create_mesh_obj('Head', verts, faces, mats['SkinFace'], uvs=uvs, smooth=True, subsurf=1)
    bm = bmesh.new()
    bm.from_mesh(head_ob.data)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(head_ob.data)
    bm.free()
    head_ob.data.update()
    apply_modifiers(head_ob)
    return head_ob


def build_ears(mats):
    ear_objs = []
    for s, k in SIDES:
        bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=10, location=(0, 0, 0))
        ob = bpy.context.object
        ob.name = f'Ear_{k}'
        for v in ob.data.vertices:
            vx, vy, vz = v.co
            hollow = smoothstep(-0.3, 0.8, -vy) * math.exp(-((vz * 1.1) ** 2 + (vx * 1.4) ** 2))
            v.co.x = vx * 0.036 + s * hollow * 0.014
            v.co.y = vy * 0.056
            v.co.z = vz * 0.076
        ob.location = (s * 0.324, -0.02, 1.58)
        ob.rotation_euler = (0.05, s * 0.16, -s * 0.24)
        ob.data.materials.append(mats['SkinBody'])
        for p in ob.data.polygons:
            p.use_smooth = True
        bpy.context.view_layer.objects.active = ob
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        ear_objs.append(ob)
    return ear_objs


def build_eyes_and_brows(mats):
    """Build large soulful Pixar/anime eyes with flush thick upper eyelashes overlapping top of iris,
    soft curved upper eyelid hood, and warm expressive arched eyebrows."""
    eye_groups = {}
    brow_objs = []

    for s, k in SIDES:
        pivot = Vector((s * 0.128, -0.264, 1.648))
        yaw_out = -s * 0.16
        rot_m = Euler((0.02, 0.0, yaw_out), 'XYZ').to_matrix()

        # 1. Larger curved glossy eyeball
        bpy.ops.mesh.primitive_uv_sphere_add(segments=26, ring_count=18, location=(0, 0, 0))
        ball = bpy.context.object
        ball.name = f'EyeBall_{k}'
        rx, ry, rz = 0.084, 0.070, 0.092
        uv_layer = ball.data.uv_layers.active or ball.data.uv_layers.new(name='UVMap')
        for v in ball.data.vertices:
            v.co.x *= rx
            v.co.y *= ry
            v.co.z *= rz
        for poly in ball.data.polygons:
            for li in poly.loop_indices:
                co = ball.data.vertices[ball.data.loops[li].vertex_index].co
                if co.y < 0.015:
                    uu = clamp(0.5 + co.x / (rx * 1.92), 0.02, 0.98)
                    vv = clamp(0.5 + co.z / (rz * 1.92), 0.02, 0.98)
                else:
                    uu, vv = 0.04, 0.50
                uv_layer.data[li].uv = (uu, vv)
        for v in ball.data.vertices:
            v.co = pivot + rot_m @ v.co
        ball.data.materials.append(mats['Eye'])
        for p in ball.data.polygons:
            p.use_smooth = True

        # 2. Lush curved upper eyelash hugging DIRECTLY onto the upper eye rim (zero gap!)
        lash_pts, lash_r = [], []
        for i in range(9):
            t = i / 8.0
            ang = math.radians(162.0 - t * 158.0)
            # Tightly flush to eyeball front surface, overlapping top edge of iris for warm expression!
            lx = -s * COS(ang) * (rx * 0.96)
            lz = SIN(ang) * (rz * 0.80) + 0.008
            ny = math.sqrt(max(0.01, 1.0 - min(0.92, (lx / rx) ** 2 + (lz / rz) ** 2)))
            ly = -ny * ry - 0.004
            if i == 8:
                lx += s * 0.020
                lz += 0.010
                ly += 0.006
            lash_pts.append(pivot + rot_m @ Vector((lx, ly, lz)))
            rad = 0.004 + 0.0135 * SIN(PI * clamp(t * 0.94, 0.06, 0.94)) * (0.85 + 0.32 * t)
            if i == 8:
                rad = 0.0032
            lash_r.append(rad)
        upper_lash = make_curve_mesh(f'UpperLash_{k}', lash_pts, lash_r, mats['Lash'], bevel_depth=1.0, res_u=8, bevel_res=2)

        # Soft subtle flush upper eyelid crease resting directly behind/above lash
        lid_pts, lid_r = [], []
        for i in range(7):
            t = i / 6.0
            ang = math.radians(156.0 - t * 136.0)
            lx = -s * COS(ang) * (rx * 0.98)
            lz = SIN(ang) * (rz * 0.96) + 0.014
            ny = math.sqrt(max(0.01, 1.0 - min(0.92, (lx / (rx * 1.06)) ** 2 + (lz / (rz * 1.08)) ** 2)))
            ly = -ny * ry + 0.004
            lid_pts.append(pivot + rot_m @ Vector((lx, ly, lz)))
            lid_r.append(0.005 + 0.006 * SIN(PI * t))
        lid_fold = make_curve_mesh(f'Eyelid_{k}', lid_pts, lid_r, mats['SkinBody'], bevel_depth=1.0, res_u=7, bevel_res=2)

        eye_groups[f'Eye_{k}'] = [ball, upper_lash, lid_fold]

        # 3. Expressive warm curved eyebrows
        brow_pts = [
            pivot + rot_m @ Vector((-s * 0.066, -0.058, 0.118)),
            pivot + rot_m @ Vector((-s * 0.018, -0.068, 0.136)),
            pivot + rot_m @ Vector((s * 0.036, -0.064, 0.133)),
            pivot + rot_m @ Vector((s * 0.078, -0.046, 0.114)),
        ]
        brow_r = [0.0060, 0.0098, 0.0085, 0.0042]
        brow_objs.append(make_curve_mesh(f'Brow_{k}', brow_pts, brow_r, mats['Brow'], bevel_depth=1.0, res_u=7, bevel_res=2))

    return eye_groups, brow_objs


def build_sculpted_mouth(mats):
    objs = []
    up_pts = [
        (-0.054, -0.292, 1.484),
        (-0.025, -0.310, 1.474),
        (0.000, -0.315, 1.478),
        (0.025, -0.310, 1.474),
        (0.054, -0.292, 1.484),
    ]
    objs.append(make_curve_mesh('UpperLip', up_pts, [0.0036, 0.0080, 0.0074, 0.0080, 0.0036], mats['Lip'], bevel_depth=1.0, res_u=7, bevel_res=2))

    lo_pts = [
        (-0.050, -0.292, 1.482),
        (-0.023, -0.309, 1.462),
        (0.000, -0.314, 1.458),
        (0.023, -0.309, 1.462),
        (0.050, -0.292, 1.482),
    ]
    objs.append(make_curve_mesh('LowerLip', lo_pts, [0.0030, 0.0080, 0.0094, 0.0080, 0.0030], mats['Lip'], bevel_depth=1.0, res_u=7, bevel_res=2))

    in_pts = [(-0.042, -0.294, 1.480), (0.000, -0.307, 1.467), (0.042, -0.294, 1.480)]
    objs.append(make_curve_mesh('MouthCavity', in_pts, [0.004, 0.0090, 0.004], mats['MouthInside'], bevel_depth=1.0, res_u=6, bevel_res=2))

    teeth_pts = [(-0.028, -0.302, 1.475), (0.000, -0.309, 1.472), (0.028, -0.302, 1.475)]
    objs.append(make_curve_mesh('MouthTeeth', teeth_pts, [0.0028, 0.0048, 0.0028], mats['Teeth'], bevel_depth=1.0, res_u=6, bevel_res=2))
    return objs


def build_flowing_hair(mats):
    """Lush silky Pixar/anime bob hair with full overlap, pointed curved tips, and dark under-hair volume."""
    head_hair_objs = []
    back_hair_objs = []

    bevel_wide = make_bevel_profile('HairBevelWide', w=0.080, h=0.026, shape='ribbon')
    bevel_fine = make_bevel_profile('HairBevelFine', w=0.048, h=0.019, shape='ribbon')

    # 1. Snug inner dark under-hair cap extending smoothly down behind neck (ZERO scalp gaps from any angle!)
    bpy.ops.mesh.primitive_uv_sphere_add(segments=28, ring_count=18, location=(0, 0.015, 1.725))
    cap = bpy.context.object
    cap.name = 'HairCap'
    for v in cap.data.vertices:
        vx, vy, vz = v.co
        if vy < -0.15 and vz < 0.25:
            vy = max(vy, -0.18 + 0.14 * max(0.0, vz))
        v.co.x = vx * 0.368
        v.co.y = vy * 0.364
        v.co.z = vz * 0.365
    cap.data.materials.append(mats['HairShadow'])
    for p in cap.data.polygons:
        p.use_smooth = True
    bpy.context.view_layer.objects.active = cap
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    head_hair_objs.append(cap)

    crown = Vector((-0.025, -0.02, 2.088))

    def add_strand(name, pts, radii, tilts=None, fine=False, accent=False, target_list=None):
        bev = bevel_fine if fine else bevel_wide
        mat = mats['HairAccent'] if accent else mats['HairMain']
        ob = make_curve_mesh(name, pts, radii, mat, bevel_obj=bev, res_u=9, tilts=tilts)
        (target_list if target_list is not None else head_hair_objs).append(ob)

    # 2. Silky wispy side-swept bangs with clean tapered points framing eyebrows
    bang_specs = [
        (-0.26, -0.32, -0.25, -0.24, 1.70, 0.85,  0.55, False, False),
        (-0.20, -0.25, -0.31, -0.30, 1.74, 0.80,  0.38, True,  True),
        (-0.14, -0.18, -0.345, -0.335, 1.77, 0.90,  0.22, False, False),
        (-0.08, -0.11, -0.362, -0.352, 1.79, 0.82,  0.10, True,  True),
        (-0.02, -0.04, -0.368, -0.358, 1.76, 0.94,  0.02, False, False),
        ( 0.04,  0.06, -0.366, -0.356, 1.78, 0.80, -0.08, True,  True),
        ( 0.10,  0.13, -0.356, -0.345, 1.77, 0.92, -0.18, False, False),
        ( 0.16,  0.20, -0.335, -0.322, 1.75, 0.82, -0.32, True,  True),
        ( 0.22,  0.27, -0.296, -0.282, 1.71, 0.88, -0.48, False, False),
        ( 0.27,  0.33, -0.238, -0.222, 1.68, 0.82, -0.62, True,  False),
    ]
    for idx, (xm, xt, ym, yt, zt, ws, tilt, fine, acc) in enumerate(bang_specs):
        pts = [
            crown + Vector((xm * 0.22, -0.04, -0.01)),
            Vector((xm * 0.72, ym * 0.62, 2.035)),
            Vector((xm, ym, 1.925)),
            Vector(((xm + xt) * 0.52, (ym + yt) * 0.51 - 0.01, (1.91 + zt) * 0.495)),
            Vector((xt, yt + 0.020, zt)),
        ]
        radii = [0.55 * ws, 0.95 * ws, 1.05 * ws, 0.68 * ws, 0.04 * ws]
        tilts = [tilt * 0.4, tilt * 0.7, tilt, tilt, tilt * 1.1]
        add_strand(f'Bang_{idx}', pts, radii, tilts=tilts, fine=fine, accent=acc, target_list=head_hair_objs)

    # 3. Face-framing cheek bob locks curving cleanly inward to tapered tips!
    for s, k in SIDES:
        pts1 = [
            crown + Vector((s * 0.08, -0.02, -0.01)),
            Vector((s * 0.30, -0.14, 1.95)),
            Vector((s * 0.390, -0.15, 1.75)),
            Vector((s * 0.370, -0.16, 1.53)),
            Vector((s * 0.245, -0.18, 1.375)),
        ]
        add_strand(f'SideFrameOuter_{k}', pts1, [0.68, 1.12, 1.22, 0.86, 0.06],
                   tilts=[s * 0.6, s * 1.15, s * 1.35, s * 1.25, s * 0.9], fine=False, accent=False)
        pts2 = [
            crown + Vector((s * 0.06, -0.06, -0.015)),
            Vector((s * 0.27, -0.20, 1.91)),
            Vector((s * 0.345, -0.215, 1.70)),
            Vector((s * 0.312, -0.222, 1.51)),
            Vector((s * 0.215, -0.228, 1.40)),
        ]
        add_strand(f'SideFrameInner_{k}', pts2, [0.55, 0.90, 0.96, 0.62, 0.04],
                   tilts=[s * 0.45, s * 0.95, s * 1.10, s * 1.0, s * 0.75], fine=True, accent=True)
        pts3 = [
            crown + Vector((s * 0.10, 0.04, -0.01)),
            Vector((s * 0.34, -0.02, 1.93)),
            Vector((s * 0.420, -0.01, 1.71)),
            Vector((s * 0.398, 0.02, 1.49)),
            Vector((s * 0.295, 0.05, 1.335)),
        ]
        add_strand(f'SideVol_{k}', pts3, [0.74, 1.24, 1.34, 0.98, 0.08],
                   tilts=[s * 0.8, s * 1.4, s * 1.55, s * 1.45, s * 1.2], fine=False, accent=False, target_list=back_hair_objs)

    # 4. Lush overlapping layered bob back (15 wide outer locks + 9 upper accent locks, pointed inward-curling tips!)
    n_back_outer = 15
    for i in range(n_back_outer):
        t = (i / (n_back_outer - 1)) * 2.0 - 1.0
        az = t * math.radians(106.0)
        sx, sy = SIN(az), COS(az)
        z_bot = 1.305 + 0.042 * (t * t) + 0.012 * SIN(i * 2.1)
        r_mid = 0.426 + 0.008 * COS(i * 1.7)
        pts = [
            crown + Vector((sx * 0.06, sy * 0.06, -0.005)),
            Vector((sx * 0.31, sy * 0.30 + 0.02, 1.96)),
            Vector((sx * r_mid, sy * r_mid + 0.02, 1.72)),
            Vector((sx * (r_mid * 0.93), sy * (r_mid * 0.91) + 0.02, 1.47)),
            Vector((sx * (r_mid * 0.68), sy * (r_mid * 0.65) + 0.01, z_bot)),
        ]
        tilt = -az + PI
        add_strand(f'BackOuter_{i}', pts, [0.72, 1.26, 1.38, 1.04, 0.06], tilts=[tilt] * 5,
                   fine=False, accent=(i % 3 == 1), target_list=back_hair_objs)

    n_back_hi = 9
    for i in range(n_back_hi):
        t = (i / (n_back_hi - 1)) * 2.0 - 1.0
        az = t * math.radians(86.0)
        sx, sy = SIN(az), COS(az)
        r_mid = 0.438
        pts = [
            crown + Vector((sx * 0.05, sy * 0.05, 0.004)),
            Vector((sx * 0.30, sy * 0.29 + 0.02, 1.98)),
            Vector((sx * r_mid, sy * r_mid + 0.024, 1.77)),
            Vector((sx * 0.402, sy * 0.39 + 0.02, 1.54)),
            Vector((sx * 0.32, sy * 0.30, 1.40)),
        ]
        tilt = -az + PI
        add_strand(f'BackAccent_{i}', pts, [0.55, 0.94, 1.00, 0.64, 0.04], tilts=[tilt] * 5,
                   fine=True, accent=True, target_list=back_hair_objs)

    # 5. Playful signature Nora ahoge wisps
    ah1_pts = [
        crown + Vector((0.01, 0.0, -0.02)),
        Vector((0.02, -0.02, 2.14)),
        Vector((0.07, -0.04, 2.22)),
        Vector((0.15, -0.04, 2.235)),
        Vector((0.20, -0.02, 2.185)),
    ]
    add_strand('Ahoge_Main', ah1_pts, [0.42, 0.52, 0.40, 0.22, 0.03], tilts=[0.2] * 5, fine=True, accent=True)
    ah2_pts = [
        crown + Vector((-0.02, 0.01, -0.02)),
        Vector((-0.05, -0.01, 2.13)),
        Vector((-0.11, -0.02, 2.18)),
        Vector((-0.15, -0.01, 2.15)),
    ]
    add_strand('Ahoge_Small', ah2_pts, [0.30, 0.38, 0.24, 0.03], tilts=[-0.2] * 4, fine=True, accent=False)

    bpy.data.objects.remove(bevel_wide, do_unlink=True)
    bpy.data.objects.remove(bevel_fine, do_unlink=True)
    return head_hair_objs, back_hair_objs


def build_headphones(mats):
    hp_head_objs = []
    hp_ear_objs = {'R': [], 'L': []}

    bevel_band = make_bevel_profile('HPBandBevel', w=0.023, h=0.046, shape='band')
    bevel_pad = make_bevel_profile('HPPadBevel', w=0.019, h=0.034, shape='band')
    bevel_led = make_bevel_profile('HPLedBevel', w=0.008, h=0.013, shape='band')

    hb_pts, pad_pts, led_pts = [], [], []
    n_hb = 17
    for i in range(n_hb):
        t = (i / (n_hb - 1)) * 2.0 - 1.0
        ang = t * math.radians(85.0)
        hx = 0.448 * SIN(ang)
        hz = 1.65 + 0.482 * COS(ang)
        hy = -0.015
        hb_pts.append((hx, hy, hz))
        if abs(t) <= 0.62:
            pad_pts.append((hx * 0.96, hy, 1.65 + 0.456 * COS(ang)))
        if abs(t) <= 0.42:
            led_pts.append((hx * 1.02, hy, 1.65 + 0.505 * COS(ang)))

    hp_head_objs.append(make_curve_mesh('HP_Headband', hb_pts, [1.0] * len(hb_pts), mats['HPBody'], bevel_obj=bevel_band, res_u=10))
    hp_head_objs.append(make_curve_mesh('HP_HeadPad', pad_pts, [1.0] * len(pad_pts), mats['HPPad'], bevel_obj=bevel_pad, res_u=8))
    hp_head_objs.append(make_curve_mesh('HP_TopGlow', led_pts, [1.0] * len(led_pts), mats['NoraGlow'], bevel_obj=bevel_led, res_u=8))

    bpy.data.objects.remove(bevel_band, do_unlink=True)
    bpy.data.objects.remove(bevel_pad, do_unlink=True)
    bpy.data.objects.remove(bevel_led, do_unlink=True)

    for s, k in SIDES:
        ear_list = hp_ear_objs[k]
        cx, cy, cz = s * 0.428, -0.015, 1.605
        yoke_top = Vector((s * 0.445, cy, 1.705))
        for y_off in (-0.072, 0.072):
            yoke_pts = [yoke_top, Vector((s * 0.458, cy + y_off * 0.65, 1.665)), Vector((s * 0.450, cy + y_off, 1.605))]
            ear_list.append(make_curve_mesh(f'HP_Yoke_{k}_{y_off:.2f}', yoke_pts, [0.011, 0.009, 0.008], mats['HPTrim'], bevel_depth=1.0, res_u=6, bevel_res=2))

        def add_cup_ring(name, x_off, r_out, r_in, thick, mat, n=26):
            if r_in <= 0.0:
                bpy.ops.mesh.primitive_cylinder_add(vertices=n, radius=r_out, depth=thick, location=(cx + s * x_off, cy, cz), rotation=(0, PI / 2, 0))
                ob = bpy.context.object
                ob.name = name
                for v in ob.data.vertices:
                    rr = math.sqrt(v.co.y ** 2 + v.co.z ** 2) / max(1e-4, r_out)
                    if (s > 0 and v.co.x > 0) or (s < 0 and v.co.x < 0):
                        v.co.x += s * 0.014 * (1.0 - rr * rr)
                ob.data.materials.append(mat)
                for p in ob.data.polygons:
                    p.use_smooth = True
                bpy.context.view_layer.objects.active = ob
                bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
                ear_list.append(ob)
            else:
                bpy.ops.mesh.primitive_torus_add(
                    major_segments=n, minor_segments=10,
                    major_radius=(r_out + r_in) * 0.5,
                    minor_radius=(r_out - r_in) * 0.5,
                    location=(cx + s * x_off, cy, cz),
                    rotation=(0, PI / 2, 0),
                )
                ob = bpy.context.object
                ob.name = name
                ob.scale = (thick / max(1e-4, (r_out - r_in)), 0.94, 1.06)
                ob.data.materials.append(mat)
                for p in ob.data.polygons:
                    p.use_smooth = True
                bpy.context.view_layer.objects.active = ob
                bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
                ear_list.append(ob)

        add_cup_ring(f'HP_Pad_{k}', -0.025, 0.122, 0.052, 0.058, mats['HPPad'], n=26)
        add_cup_ring(f'HP_Shell_{k}', 0.012, 0.118, 0.0, 0.054, mats['HPBody'], n=26)
        add_cup_ring(f'HP_Rim_{k}', 0.024, 0.118, 0.100, 0.024, mats['HPTrim'], n=26)
        add_cup_ring(f'HP_Glow_{k}', 0.044, 0.088, 0.068, 0.016, mats['NoraGlow'], n=26)
        add_cup_ring(f'HP_Gold_{k}', 0.050, 0.056, 0.044, 0.012, mats['Gold'], n=22)
        add_cup_ring(f'HP_Center_{k}', 0.046, 0.046, 0.0, 0.012, mats['HPBody'], n=20)
        add_cup_ring(f'HP_Dot_{k}', 0.055, 0.016, 0.0, 0.008, mats['Gold'], n=14)

        if k == 'R':
            mic_pts = [
                (cx - 0.02, cy - 0.06, cz - 0.07),
                (cx - 0.04, cy - 0.17, cz - 0.125),
                (cx + 0.11, cy - 0.275, cz - 0.150),
                (cx + 0.22, cy - 0.310, cz - 0.145),
            ]
            ear_list.append(make_curve_mesh('HP_MicBoom', mic_pts, [0.008, 0.0065, 0.0055, 0.005], mats['HPTrim'], bevel_depth=1.0, res_u=8, bevel_res=2))
            bpy.ops.mesh.primitive_uv_sphere_add(segments=12, ring_count=8, location=mic_pts[-1])
            tip = bpy.context.object
            tip.name = 'HP_MicTip'
            tip.scale = (0.015, 0.011, 0.011)
            tip.data.materials.append(mats['NoraGlow'])
            for p in tip.data.polygons:
                p.use_smooth = True
            bpy.context.view_layer.objects.active = tip
            bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
            ear_list.append(tip)

    return hp_head_objs, hp_ear_objs


def build_torso_and_outfit(mats):
    """Build smooth neck, folded blouse collar, mint ribbon bow, cardigan with neat V-trim,
    articulated upper arms + forearms (real elbows!) + 5-finger hands, and knife-pleated skirt."""
    torso_objs, neck_objs, skirt_objs = [], [], []
    upper_arm_objs = {'R': [], 'L': []}
    forearm_objs = {'R': [], 'L': []}
    hand_objs = {'R': [], 'L': []}

    # 1. Slender smooth neck
    neck_rings = [[(rx * COS(2 * PI * i / 18), yoff + ry * SIN(2 * PI * i / 18), z) for i in range(18)]
                  for (z, rx, ry, yoff) in [(1.24, 0.086, 0.080, 0.00), (1.29, 0.070, 0.068, -0.004),
                                            (1.36, 0.066, 0.064, -0.008), (1.42, 0.072, 0.070, -0.010)]]
    neck_objs.append(build_loft_mesh('Neck', neck_rings, mats['SkinBody'], cap_bottom=True, cap_top=True, subsurf=1))

    # 2. Inner white shirt + crisp folded collar tucked neatly over cardigan V-opening
    shirt_rings = [[(rx * COS(2 * PI * i / 20), ry * SIN(2 * PI * i / 20), z) for i in range(20)]
                   for (z, rx, ry) in [(0.92, 0.162, 0.130), (1.06, 0.168, 0.138), (1.20, 0.164, 0.134), (1.28, 0.110, 0.100)]]
    torso_objs.append(build_loft_mesh('ShirtInner', shirt_rings, mats['Shirt'], cap_bottom=True, cap_top=True, subsurf=1))

    for s, k in SIDES:
        verts = [
            Vector((s * 0.010, -0.082, 1.290)),
            Vector((s * 0.086, -0.064, 1.298)),
            Vector((s * 0.106,  0.010, 1.302)),
            Vector((s * 0.072,  0.080, 1.305)),
            Vector((s * 0.005,  0.092, 1.307)),
            Vector((s * 0.032, -0.146, 1.224)),
            Vector((s * 0.136, -0.112, 1.242)),
            Vector((s * 0.156,  0.005, 1.258)),
            Vector((s * 0.108,  0.102, 1.266)),
            Vector((s * 0.005,  0.116, 1.270)),
        ]
        col = create_mesh_obj(f'ShirtCollar_{k}', verts, [(0, 1, 6, 5), (1, 2, 7, 6), (2, 3, 8, 7), (3, 4, 9, 8)],
                              mats['Shirt'], smooth=True, subsurf=1, solidify=0.009)
        apply_modifiers(col)
        neck_objs.append(col)

    # Sculpted mint ribbon bow right under the collar
    bpy.ops.mesh.primitive_uv_sphere_add(segments=12, ring_count=8, location=(0, -0.148, 1.226))
    knot = bpy.context.object
    knot.name = 'RibbonKnot'
    knot.scale = (0.022, 0.016, 0.020)
    knot.data.materials.append(mats['Ribbon'])
    for p in knot.data.polygons:
        p.use_smooth = True
    bpy.context.view_layer.objects.active = knot
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    torso_objs.append(knot)

    for s, k in SIDES:
        loop_pts = [(s * 0.012, -0.150, 1.226), (s * 0.052, -0.162, 1.244), (s * 0.082, -0.152, 1.224),
                    (s * 0.052, -0.160, 1.206), (s * 0.012, -0.150, 1.226)]
        torso_objs.append(make_curve_mesh(f'RibbonLoop_{k}', loop_pts, [0.007, 0.013, 0.014, 0.012, 0.007], mats['Ribbon'], bevel_depth=1.0, res_u=7, bevel_res=2))
        tail_pts = [(s * 0.010, -0.152, 1.220), (s * 0.028, -0.166, 1.170), (s * 0.044, -0.164, 1.122)]
        torso_objs.append(make_curve_mesh(f'RibbonTail_{k}', tail_pts, [0.009, 0.012, 0.013], mats['Ribbon'], bevel_depth=1.0, res_u=6, bevel_res=2))

    # 3. Cozy knit cardigan torso
    n_cseg = 30
    card_rings = []
    for z, rx, ry in [(0.865, 0.214, 0.170), (0.925, 0.204, 0.162), (1.015, 0.193, 0.156),
                      (1.110, 0.195, 0.158), (1.195, 0.200, 0.154), (1.258, 0.172, 0.130)]:
        ring = []
        for i in range(n_cseg):
            ang = (i / n_cseg) * 2.0 * PI
            front_w = smoothstep(0.55, 1.0, -SIN(ang))
            z_mod = z - (0.092 * front_w * ((z - 1.16) / 0.10) if z > 1.16 else 0.0)
            ring.append((rx * COS(ang), ry * SIN(ang), z_mod))
        card_rings.append(ring)
    card_ob = build_loft_mesh('Cardigan', card_rings, mats['Cardigan'], cap_bottom=True, cap_top=True, subsurf=1)
    apply_modifiers(card_ob)
    torso_objs.append(card_ob)

    hem_pts = [(0.216 * COS(2 * PI * i / 28), 0.172 * SIN(2 * PI * i / 28), 0.870) for i in range(29)]
    torso_objs.append(make_curve_mesh('CardiganHem', hem_pts, [0.017] * len(hem_pts), mats['CardiganTrim'], bevel_depth=1.0, res_u=6, bevel_res=2))

    # Neat tucked V-neck trim (stops cleanly under the folded white collar!)
    for s, k in SIDES:
        v_pts = [(s * 0.006, -0.164, 0.88), (s * 0.010, -0.160, 1.07), (s * 0.056, -0.146, 1.17), (s * 0.095, -0.116, 1.235)]
        torso_objs.append(make_curve_mesh(f'CardiganVTrim_{k}', v_pts, [0.009, 0.009, 0.010, 0.008], mats['CardiganTrim'], bevel_depth=1.0, res_u=7, bevel_res=2))

    for bz, by in [(1.055, -0.163), (0.985, -0.166), (0.918, -0.170)]:
        bpy.ops.mesh.primitive_uv_sphere_add(segments=12, ring_count=8, location=(0.0, by, bz))
        btn = bpy.context.object
        btn.name = f'Button_{bz:.2f}'
        btn.scale = (0.014, 0.006, 0.014)
        btn.data.materials.append(mats['Gold'])
        for p in btn.data.polygons:
            p.use_smooth = True
        bpy.context.view_layer.objects.active = btn
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        torso_objs.append(btn)

    for s, k in SIDES:
        px, py, pz = s * 0.105, -0.153, 0.945
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(px, py, pz))
        pk = bpy.context.object
        pk.name = f'Pocket_{k}'
        pk.scale = (0.076, 0.020, 0.070)
        pk.rotation_euler = (0.05, 0.0, s * 0.34)
        pk.data.materials.append(mats['Cardigan'])
        mod = pk.modifiers.new('Subsurf', 'SUBSURF')
        mod.levels = 1
        mod.render_levels = 1
        for p in pk.data.polygons:
            p.use_smooth = True
        apply_modifiers(pk)
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        torso_objs.append(pk)

        p_trim = [(px - s * 0.032, py - 0.011, pz + 0.031), (px, py - 0.016, pz + 0.032), (px + s * 0.032, py - 0.005, pz + 0.031)]
        torso_objs.append(make_curve_mesh(f'PocketTrim_{k}', p_trim, [0.005, 0.0055, 0.005], mats['CardiganTrim'], bevel_depth=1.0, res_u=6, bevel_res=2))

    # Crisp Nora enamel badge pin on left chest
    bx, by, bz = 0.108, -0.148, 1.132
    bpy.ops.mesh.primitive_cylinder_add(vertices=20, radius=0.034, depth=0.010, location=(bx, by, bz), rotation=(PI / 2 - 0.1, 0, -0.35))
    b_gold = bpy.context.object
    b_gold.name = 'NoraBadge_Gold'
    b_gold.data.materials.append(mats['Gold'])
    for p in b_gold.data.polygons:
        p.use_smooth = True
    bpy.context.view_layer.objects.active = b_gold
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    torso_objs.append(b_gold)

    bpy.ops.mesh.primitive_cylinder_add(vertices=20, radius=0.023, depth=0.012, location=(bx + 0.003, by - 0.003, bz), rotation=(PI / 2 - 0.1, 0, -0.35))
    b_glow = bpy.context.object
    b_glow.name = 'NoraBadge_Glow'
    b_glow.data.materials.append(mats['NoraGlow'])
    for p in b_glow.data.polygons:
        p.use_smooth = True
    bpy.context.view_layer.objects.active = b_glow
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    torso_objs.append(b_glow)

    # 4. Articulated Upper Arm + Forearm (clean elbow!) + 5-finger stylized hands!
    for s, k in SIDES:
        # Upper sleeve: shoulder (s*0.16, 1.21) -> elbow (s*0.275, 1.055)
        u_pts = [
            (s * 0.155, -0.005, 1.212),
            (s * 0.215, -0.008, 1.182),
            (s * 0.248, -0.010, 1.115),
            (s * 0.275, -0.012, 1.055),
        ]
        u_r = [0.084, 0.074, 0.065, 0.060]
        upper_arm_objs[k].append(make_curve_mesh(f'UpperSleeve_{k}', u_pts, u_r, mats['Cardigan'], bevel_depth=1.0, res_u=8, bevel_res=3))

        # Smooth rounded elbow cap so elbow bends cleanly without any gap!
        bpy.ops.mesh.primitive_uv_sphere_add(segments=14, ring_count=10, location=(s * 0.275, -0.012, 1.055))
        elb = bpy.context.object
        elb.name = f'ElbowCap_{k}'
        elb.scale = (0.058, 0.058, 0.058)
        elb.data.materials.append(mats['Cardigan'])
        for p in elb.data.polygons:
            p.use_smooth = True
        bpy.context.view_layer.objects.active = elb
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        upper_arm_objs[k].append(elb)

        # Forearm sleeve: elbow (s*0.275, 1.055) -> wrist cuff (s*0.326, 0.895)
        f_pts = [
            (s * 0.275, -0.012, 1.055),
            (s * 0.302, -0.017, 0.972),
            (s * 0.326, -0.022, 0.895),
        ]
        forearm_objs[k].append(make_curve_mesh(f'ForearmSleeve_{k}', f_pts, [0.059, 0.054, 0.051], mats['Cardigan'], bevel_depth=1.0, res_u=7, bevel_res=3))

        # Ribbed mint cuff
        bpy.ops.mesh.primitive_torus_add(
            major_segments=18, minor_segments=8,
            major_radius=0.051, minor_radius=0.014,
            location=(s * 0.326, -0.022, 0.895), rotation=(0.08, s * 0.20, 0),
        )
        cuff = bpy.context.object
        cuff.name = f'Cuff_{k}'
        cuff.data.materials.append(mats['CardiganTrim'])
        for p in cuff.data.polygons:
            p.use_smooth = True
        bpy.context.view_layer.objects.active = cuff
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        forearm_objs[k].append(cuff)

        # Slender wrist + sculpted cartoon 5-finger hand
        wrist = Vector((s * 0.332, -0.024, 0.880))
        palm_c = Vector((s * 0.348, -0.028, 0.828))
        h_list = hand_objs[k]
        h_list.append(make_curve_mesh(f'Wrist_{k}', [wrist + Vector((0, 0, 0.02)), palm_c + Vector((0, 0, 0.025))],
                                      [0.031, 0.035], mats['SkinBody'], bevel_depth=1.0, res_u=5, bevel_res=2))

        bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=10, location=palm_c)
        palm = bpy.context.object
        palm.name = f'Palm_{k}'
        palm.scale = (0.044, 0.026, 0.050)
        palm.rotation_euler = (0.04, s * 0.14, 0.0)
        palm.data.materials.append(mats['SkinBody'])
        for p in palm.data.polygons:
            p.use_smooth = True
        bpy.context.view_layer.objects.active = palm
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        h_list.append(palm)

        for fi, (fx, fy, flen, frad, curl) in enumerate([
            (-0.028, -0.006, 0.056, 0.0110, 0.012),
            (-0.009, -0.008, 0.062, 0.0114, 0.014),
            ( 0.010, -0.006, 0.057, 0.0108, 0.016),
            ( 0.027, -0.002, 0.045, 0.0094, 0.018),
        ]):
            fb = palm_c + Vector((s * fx, fy, -0.038))
            fm = fb + Vector((s * fx * 0.25, -curl * 0.6, -flen * 0.54))
            ft = fb + Vector((s * fx * 0.35, -curl * 1.35, -flen))
            h_list.append(make_curve_mesh(f'Finger_{k}_{fi}', [fb, fm, ft],
                                          [frad * 1.04, frad * 0.90, frad * 0.66], mats['SkinBody'], bevel_depth=1.0, res_u=6, bevel_res=2))

        th_b = palm_c + Vector((-s * 0.034, -0.012, 0.002))
        th_m = th_b + Vector((-s * 0.024, -0.016, -0.020))
        th_t = th_m + Vector((-s * 0.012, -0.014, -0.022))
        h_list.append(make_curve_mesh(f'Thumb_{k}', [th_b, th_m, th_t], [0.0128, 0.0108, 0.0078], mats['SkinBody'], bevel_depth=1.0, res_u=6, bevel_res=2))

    # 5. Crisp knife-pleated skirt with varsity mint stripe
    n_pleats = 16
    n_seg = n_pleats * 5
    n_rings = 8
    z_top, z_bot = 0.895, 0.560
    sk_rings = []
    for ri in range(n_rings + 1):
        t = ri / n_rings
        z = z_top + (z_bot - z_top) * t
        base_r = 0.195 + 0.145 * (t ** 0.88)
        fold_amp = 0.029 * (t ** 1.08)
        ring = []
        for si in range(n_seg):
            ang = 2.0 * PI * si / n_seg
            phase = (si % 5) / 5.0
            knife = (phase * 2.0 - 1.0) if phase < 0.70 else (1.0 - (phase - 0.70) / 0.30 * 2.0)
            rad = base_r + fold_amp * knife
            ring.append((rad * COS(ang) * 1.04, rad * SIN(ang) * 0.90, z))
        sk_rings.append(ring)
    skirt_ob = build_loft_mesh('Skirt', sk_rings, mats['Skirt'], solidify=0.008)
    apply_modifiers(skirt_ob)
    skirt_objs.append(skirt_ob)

    stripe_rings = []
    for t in (0.84, 0.90):
        z = z_top + (z_bot - z_top) * t
        base_r = 0.195 + 0.145 * (t ** 0.88) + 0.006
        fold_amp = 0.029 * (t ** 1.08)
        ring = []
        for si in range(n_seg):
            ang = 2.0 * PI * si / n_seg
            phase = (si % 5) / 5.0
            knife = (phase * 2.0 - 1.0) if phase < 0.70 else (1.0 - (phase - 0.70) / 0.30 * 2.0)
            rad = base_r + fold_amp * knife
            ring.append((rad * COS(ang) * 1.04, rad * SIN(ang) * 0.90, z))
        stripe_rings.append(ring)
    st_ob = build_loft_mesh('SkirtStripe', stripe_rings, mats['SkirtStripe'], solidify=0.003)
    apply_modifiers(st_ob)
    skirt_objs.append(st_ob)

    bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=10, location=(0, 0, 0.74))
    pel = bpy.context.object
    pel.name = 'Undershorts'
    pel.scale = (0.19, 0.15, 0.14)
    pel.data.materials.append(mats['Skirt'])
    for p in pel.data.polygons:
        p.use_smooth = True
    bpy.context.view_layer.objects.active = pel
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    skirt_objs.append(pel)

    return torso_objs, neck_objs, skirt_objs, upper_arm_objs, forearm_objs, hand_objs


def build_legs_and_sneakers(mats):
    leg_objs = {'R': [], 'L': []}
    for s, k in SIDES:
        objs = leg_objs[k]
        cx = s * 0.118

        leg_rings = [[(cx + rx * COS(2 * PI * i / 18), yoff + ry * SIN(2 * PI * i / 18), z) for i in range(18)]
                     for (z, rx, ry, yoff) in [(0.68, 0.084, 0.086, 0.000), (0.56, 0.072, 0.074, -0.004),
                                               (0.45, 0.062, 0.064, -0.006), (0.36, 0.060, 0.064, 0.004),
                                               (0.24, 0.052, 0.054, 0.000), (0.14, 0.048, 0.050, -0.002)]]
        leg_ob = build_loft_mesh(f'Leg_{k}', leg_rings, mats['SkinBody'], cap_bottom=True, cap_top=True, subsurf=1)
        apply_modifiers(leg_ob)
        objs.append(leg_ob)

        sock_rings = [[(cx + rx * COS(2 * PI * i / 18), yoff + ry * SIN(2 * PI * i / 18), z) for i in range(18)]
                      for (z, rx, ry, yoff) in [(0.375, 0.065, 0.068, 0.002), (0.350, 0.064, 0.067, 0.003),
                                                (0.250, 0.057, 0.059, 0.000), (0.130, 0.054, 0.056, -0.002)]]
        sock_ob = build_loft_mesh(f'Sock_{k}', sock_rings, mats['Socks'], cap_bottom=True, cap_top=True, subsurf=1)
        apply_modifiers(sock_ob)
        objs.append(sock_ob)

        for sz in (0.352, 0.326):
            bpy.ops.mesh.primitive_torus_add(major_segments=18, minor_segments=8, major_radius=0.064, minor_radius=0.006, location=(cx, 0.003, sz))
            st = bpy.context.object
            st.name = f'SockStripe_{k}_{sz:.2f}'
            st.data.materials.append(mats['SockStripe'])
            for p in st.data.polygons:
                p.use_smooth = True
            bpy.context.view_layer.objects.active = st
            bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
            objs.append(st)

        def make_shoe_layer(name, z0, z1, scale_x, scale_y, y_shift, mat, dome_top=0.0):
            bpy.ops.mesh.primitive_cylinder_add(vertices=22, radius=1.0, depth=z1 - z0, location=(0, 0, 0))
            ob = bpy.context.object
            ob.name = name
            for v in ob.data.vertices:
                vx, vy, vz = v.co
                toe_w = 1.08 if vy < 0 else 0.84
                x_new = vx * scale_x * toe_w
                y_new = vy * scale_y + y_shift
                z_new = vz + (z0 + z1) * 0.5
                if dome_top > 0.0 and vz > 0:
                    rr = clamp(math.sqrt(vx * vx + vy * vy), 0.0, 1.0)
                    instep = smoothstep(-0.9, 0.4, vy)
                    z_new += dome_top * (1.0 - rr * rr * 0.65) * (0.55 + 0.55 * instep)
                v.co = Vector((cx + x_new, y_new, z_new))
            ob.data.materials.append(mat)
            for p in ob.data.polygons:
                p.use_smooth = True
            mod = ob.modifiers.new('Subsurf', 'SUBSURF')
            mod.levels = 1
            mod.render_levels = 1
            apply_modifiers(ob)
            return ob

        objs.append(make_shoe_layer(f'ShoeOutsole_{k}', 0.000, 0.020, 0.088, 0.165, -0.068, mats['ShoeOutsole']))
        objs.append(make_shoe_layer(f'ShoeMidsole_{k}', 0.016, 0.056, 0.090, 0.168, -0.068, mats['ShoeSole']))
        objs.append(make_shoe_layer(f'ShoeUpper_{k}', 0.048, 0.116, 0.082, 0.156, -0.064, mats['ShoeWhite'], dome_top=0.048))

        bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=10, location=(cx, -0.172, 0.080))
        tcap = bpy.context.object
        tcap.name = f'ShoeToeCap_{k}'
        tcap.scale = (0.080, 0.066, 0.046)
        tcap.data.materials.append(mats['ShoeMint'])
        for p in tcap.data.polygons:
            p.use_smooth = True
        bpy.context.view_layer.objects.active = tcap
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        objs.append(tcap)

        bpy.ops.mesh.primitive_torus_add(major_segments=18, minor_segments=8, major_radius=0.062, minor_radius=0.018, location=(cx, -0.006, 0.132), rotation=(0.14, 0, 0))
        ank = bpy.context.object
        ank.name = f'ShoeCollar_{k}'
        ank.data.materials.append(mats['ShoeMint'])
        for p in ank.data.polygons:
            p.use_smooth = True
        bpy.context.view_layer.objects.active = ank
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        objs.append(ank)

        bpy.ops.mesh.primitive_uv_sphere_add(segments=14, ring_count=8, location=(cx, -0.072, 0.152))
        tng = bpy.context.object
        tng.name = f'ShoeTongue_{k}'
        tng.scale = (0.046, 0.022, 0.042)
        tng.rotation_euler = (-0.42, 0, 0)
        tng.data.materials.append(mats['ShoeWhite'])
        for p in tng.data.polygons:
            p.use_smooth = True
        bpy.context.view_layer.objects.active = tng
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        objs.append(tng)

        for li in range(3):
            ly = -0.088 - li * 0.030
            lz = 0.142 - li * 0.014
            lace1 = [(cx - 0.042, ly + 0.012, lz), (cx, ly, lz + 0.012), (cx + 0.042, ly - 0.012, lz - 0.006)]
            lace2 = [(cx + 0.042, ly + 0.012, lz), (cx, ly, lz + 0.012), (cx - 0.042, ly - 0.012, lz - 0.006)]
            objs.append(make_curve_mesh(f'LaceA_{k}_{li}', lace1, [0.0052] * 3, mats['Shirt'], bevel_depth=1.0, res_u=5, bevel_res=1))
            objs.append(make_curve_mesh(f'LaceB_{k}_{li}', lace2, [0.0052] * 3, mats['Shirt'], bevel_depth=1.0, res_u=5, bevel_res=1))

        for side_s in (-1, 1):
            sw_pts = [(cx + side_s * 0.080, 0.030, 0.095), (cx + side_s * 0.086, -0.045, 0.082), (cx + side_s * 0.082, -0.125, 0.072)]
            objs.append(make_curve_mesh(f'ShoeStripe_{k}_{side_s}', sw_pts, [0.009, 0.012, 0.008], mats['ShoeMint'], bevel_depth=1.0, res_u=6, bevel_res=2))
        tab_pts = [(cx, 0.068, 0.122), (cx, 0.088, 0.148), (cx, 0.066, 0.156)]
        objs.append(make_curve_mesh(f'HeelTab_{k}', tab_pts, [0.008, 0.008, 0.006], mats['ShoeMint'], bevel_depth=1.0, res_u=5, bevel_res=1))

    return leg_objs


def join_and_bind(group_name, objs, bone_name, rig, add_morphs=False):
    bpy.ops.object.select_all(action='DESELECT')
    for ob in objs:
        ob.select_set(True)
    ob = objs[0]
    bpy.context.view_layer.objects.active = ob
    if len(objs) > 1:
        bpy.ops.object.join()
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    ob.name = group_name
    ob.vertex_groups.clear()
    ob.vertex_groups.new(name=bone_name).add(list(range(len(ob.data.vertices))), 1.0, 'REPLACE')
    ob.parent = rig
    mod = ob.modifiers.new('Skin', 'ARMATURE')
    mod.object = rig

    if add_morphs and (group_name.startswith('Eye') or group_name == 'Mouth'):
        ob.shape_key_add(name='Basis')
        zs = [v.co.z for v in ob.data.vertices]
        center_z = 0.5 * (min(zs) + max(zs))
        keys = ['Open', 'Smile'] if group_name == 'Mouth' else ['Blink']
        for key in keys:
            sk = ob.shape_key_add(name=key, from_mix=False)
            sk.value = 1.0 if key == 'Smile' else 0.0
            for v in sk.data:
                if key == 'Open':
                    if v.co.z < center_z:
                        v.co.z -= 0.026
                elif key == 'Smile':
                    v.co.z += 2.6 * (v.co.x ** 2)
                else:
                    v.co.z = center_z + (v.co.z - center_z) * 0.07
    return ob


def build_rig_and_animations(rig, joints, out_dir):
    clips = dict(
        Idle=204, Blink=21, Wink=54, Nod=66, Look_Around=156,
        Walk=60, Run=44, Sit=120, Sleep=240, Happy_Jump=72,
        Love=108, Click_React=48, Wave=96, Think=132,
    )
    (out_dir / 'clips.json').write_text(json.dumps(dict(fps=60, durationFrames=clips), indent=2) + '\n')

    rig.animation_data_create()
    for name, length in clips.items():
        act = bpy.data.actions.new(name)
        rig.animation_data.action = act
        for frame in sorted(set(range(0, length, 4)) | {length}):
            t = frame / length
            a = t * 2.0 * PI
            wave = SIN(a)
            u = (1.0 - COS(a)) * 0.5
            for j in joints:
                j.rotation_mode = 'XYZ'
                j.rotation_euler = (0.0, 0.0, 0.0)
                j.location = (0.0, 0.0, 0.0)
                j.scale = (1.0, 1.0, 1.0)

            head = joints['head']
            hips = joints['hips']
            chest = joints['chest']

            if name == 'Idle':
                chest.scale.z = 1.0 + u * 0.022
                hips.rotation_euler.z = 0.03 * SIN(a)
                head.rotation_euler.z = 0.07 * (SIN(a) + 0.25 * SIN(2 * a))
                head.rotation_euler.x = 0.032 * SIN(a - 0.5)
                head.rotation_euler.y = 0.055 * SIN(a + 0.7)
                joints['hair_back'].rotation_euler.x = 0.045 * SIN(a - 0.8)
                for s, k in SIDES:
                    joints['arm_' + k].rotation_euler.x = 0.04 * SIN(a - 0.3 * s)
                    joints['forearm_' + k].rotation_euler.x = 0.14 + 0.04 * SIN(a)
            elif name == 'Wave':
                hips.rotation_euler.z = -0.05 * u
                chest.rotation_euler.z = 0.06 * u
                head.rotation_euler.y = 0.11 * u
                head.rotation_euler.z = -0.08 * u
                # Natural cute bent-elbow hello wave (hand up near shoulder, palm facing front!)
                joints['arm_L'].rotation_euler = (0.28 * u, 0.65 * u, 0.18 * u)
                joints['forearm_L'].rotation_euler = (0.35 * u, 1.35 * u, 0.25 * u)
                joints['hand_L'].rotation_euler = (0.0, 0.26 * SIN(4 * a) * u, 0.0)
                joints['arm_R'].rotation_euler = (0.08 * u, -0.08 * u, 0.0)
                joints['forearm_R'].rotation_euler = (0.26 * u, -0.14 * u, 0.0)
            elif name == 'Think':
                head.rotation_euler.y = 0.16 * u
                head.rotation_euler.x = -0.10 * u
                joints['arm_R'].rotation_euler = (0.55 * u, -0.25 * u, 0.0)
                joints['forearm_R'].rotation_euler = (1.15 * u, -0.45 * u, 0.0)
            elif name in ('Walk', 'Run'):
                hips.rotation_euler.y = wave * (0.06 if name == 'Walk' else 0.11)
                hips.location.z = abs(wave) * (0.035 if name == 'Walk' else 0.10)
                for s, k in SIDES:
                    joints['foot_' + k].rotation_euler.x = s * wave * (0.52 if name == 'Walk' else 0.78)
                    joints['arm_' + k].rotation_euler.x = -s * wave * (0.42 if name == 'Walk' else 0.68)
                    joints['forearm_' + k].rotation_euler.x = 0.25 + 0.18 * max(0.0, -s * wave)
                joints['hair_back'].rotation_euler.x = abs(wave) * 0.10
            elif name == 'Nod':
                head.rotation_euler.x = 0.24 * u
            elif name == 'Look_Around':
                head.rotation_euler.z = 0.42 * wave * (u ** 0.35)
            elif name == 'Love':
                head.rotation_euler.y = 0.20 * wave
                head.location.y = -0.05 * u
                for s, k in SIDES:
                    joints['arm_' + k].rotation_euler = (0.45 * u, s * 0.18 * u, 0.0)
                    joints['forearm_' + k].rotation_euler = (0.85 * u, s * 0.35 * u, 0.0)
            elif name == 'Happy_Jump':
                hips.location.z = 0.32 * (u ** 2)
                for s, k in SIDES:
                    joints['arm_' + k].rotation_euler.y = s * u * 1.15
                    joints['forearm_' + k].rotation_euler.y = s * u * 0.55
            elif name == 'Click_React':
                head.rotation_euler.x = -0.18 * u
                hips.scale.z = 1.0 - 0.08 * SIN(2 * a) * u
            elif name == 'Sit':
                hips.location.z = -0.22
                for s, k in SIDES:
                    joints['foot_' + k].rotation_euler.x = -1.20
            elif name == 'Sleep':
                hips.location.z = -0.06
                head.rotation_euler.x = 0.22
                chest.scale.z = 1.0 + u * 0.020
            if name in ('Sleep', 'Blink', 'Wink'):
                for s, k in SIDES:
                    if name != 'Wink' or k == 'L':
                        joints['eye_' + k].scale.z = 1.0 - 0.94 * (1.0 if name == 'Sleep' else u ** 0.6)
            if name == 'Wink':
                head.rotation_euler.y = 0.12 * u

            for j in joints:
                for prop in ('location', 'rotation_euler', 'scale'):
                    j.keyframe_insert(prop, frame=frame)

        slot = rig.animation_data.action_slot
        rig.animation_data.action = None
        track = rig.animation_data.nla_tracks.new()
        track.name = name
        strip = track.strips.new(name, 0, act)
        strip.action_slot = slot
        track.mute = True

    for j in joints:
        j.matrix_basis.identity()
    bpy.context.scene.frame_set(0)


def apply_hero_pose(joints):
    """Apply a lively, warm, natural asymmetric Pixar-style greeting pose using bent elbows!"""
    for j in joints:
        j.rotation_mode = 'XYZ'
        j.rotation_euler = (0.0, 0.0, 0.0)
        j.location = (0.0, 0.0, 0.0)
        j.scale = (1.0, 1.0, 1.0)

    # Note: bone local axes have head->tail pointing along +Y!
    # So bone local +Y = world +Y (back), local +X = world +X (left), local +Z = world -Z (down).
    # Let's use explicit world-intuitive rotations tested in Blender's bone space:
    joints['hips'].rotation_euler = (0.0, 0.025, -0.06)
    joints['chest'].rotation_euler = (0.0, -0.025, 0.08)
    joints['head'].rotation_euler = (-0.03, 0.10, -0.08)
    joints['hair_back'].rotation_euler = (0.03, 0.04, 0.0)

    # Left arm: upper arm raised gently outward/forward, forearm bent cleanly UP toward shoulder in a cute wave!
    # Bone +Y points backward (+Y world), bone +X points left (+X world), bone +Z points down (-Z world):
    # - Rotation around local +Y by negative angle lifts left arm (+X, -Z) outward & up!
    # - Rotation around local +X by negative angle swings arm forward (-Y)!
    joints['arm_L'].rotation_euler = (-0.28, -0.58, 0.12)
    joints['forearm_L'].rotation_euler = (-0.32, -1.28, -0.18)
    joints['hand_L'].rotation_euler = (0.08, -0.12, -0.22)

    # Right arm: natural gentle bend resting softly by hip/skirt
    joints['arm_R'].rotation_euler = (-0.12, 0.10, -0.06)
    joints['forearm_R'].rotation_euler = (-0.36, 0.16, 0.08)
    joints['hand_R'].rotation_euler = (0.05, 0.06, 0.04)

    # Relaxed asymmetric natural stance
    joints['foot_L'].rotation_euler = (0.02, 0.0, 0.18)
    joints['foot_R'].rotation_euler = (-0.02, 0.0, -0.14)


def setup_studio_and_render(scene, rig, out_dir):
    enable_metal_gpu(scene)
    scene.cycles.samples = 48
    scene.cycles.use_denoising = True
    scene.cycles.adaptive_threshold = 0.035
    scene.cycles.max_bounces = 8
    scene.cycles.diffuse_bounces = 4
    scene.cycles.glossy_bounces = 4

    scene.render.film_transparent = True
    scene.render.image_settings.color_mode = 'RGBA'
    scene.render.resolution_percentage = 100
    scene.view_settings.view_transform = 'Standard'
    scene.view_settings.exposure = -0.35

    # Soft balanced studio world (keeps skin peachy & fabric rich, zero overexposure!)
    world = bpy.data.worlds.new('StudioWorld')
    scene.world = world
    bg = world.node_tree.nodes.get('Background')
    if bg:
        bg.inputs['Color'].default_value = (0.54, 0.58, 0.68, 1.0)
        bg.inputs['Strength'].default_value = 0.24

    # Balanced softbox Pixar studio 3-point + rim lighting (zero blown-out whites!)
    lights = [
        # Warm softbox key light (45° front-left)
        ((-2.6, -4.0, 3.6), 165, (1.0, 0.94, 0.89), 2.8, (0, 0, 1.32)),
        # Cool airy fill light (front-right)
        ((3.2, -3.2, 2.4), 72, (0.84, 0.92, 1.0), 3.6, (0, 0, 1.25)),
        # Crisp subtle mint rim light (back-right catching hair & headphones)
        ((2.2, 3.1, 3.2), 210, (0.84, 1.0, 0.95), 2.2, (0, 0, 1.42)),
        # Soft warm back-left rim
        ((-2.4, 2.8, 2.9), 135, (1.0, 0.91, 0.82), 2.4, (0, 0, 1.35)),
        # Subtle under-chin peach bounce
        ((0.0, -2.2, 0.28), 22, (1.0, 0.88, 0.82), 2.4, (0, 0, 1.52)),
    ]
    for pos, energy, col, size, target in lights:
        bpy.ops.object.light_add(type='AREA', location=pos)
        lp = bpy.context.object
        lp.data.energy = energy
        lp.data.color = col
        lp.data.size = size
        lp.rotation_euler = (Vector(target) - lp.location).to_track_quat('-Z', 'Y').to_euler()

    bpy.ops.object.camera_add(location=(1.15, -4.75, 1.48))
    cam = bpy.context.object
    cam.data.type = 'PERSP'
    cam.data.lens = 65.0
    scene.camera = cam

    joints = rig.pose.bones

    # 1. Hero 3/4 Full-Body Portrait (1536x1536 transparent PNG)
    rig.animation_data.action = None
    apply_hero_pose(joints)
    bpy.context.view_layer.update()
    cam.location = (1.15, -4.75, 1.48)
    cam.rotation_euler = (Vector((0.04, 0.0, 1.12)) - cam.location).to_track_quat('-Z', 'Y').to_euler()
    cam.data.lens = 65.0
    scene.render.resolution_x = scene.render.resolution_y = 1536
    scene.render.filepath = str(out_dir / 'NoraAvatar.png')
    bpy.ops.render.render(write_still=True)

    # 2. High-Detail Face & Upper-Body Close-Up (1200x1200)
    scene.render.resolution_x = scene.render.resolution_y = 1200
    scene.cycles.samples = 44
    cam.location = (0.48, -2.55, 1.66)
    cam.rotation_euler = (Vector((0.0, 0.0, 1.58)) - cam.location).to_track_quat('-Z', 'Y').to_euler()
    cam.data.lens = 72.0
    scene.render.filepath = str(out_dir / 'NoraAvatar_closeup.png')
    bpy.ops.render.render(write_still=True)

    # 3. Side Profile (1024x1024, relaxed neutral pose)
    scene.render.resolution_x = scene.render.resolution_y = 1024
    scene.cycles.samples = 36
    for j in joints:
        j.matrix_basis.identity()
    joints['foot_L'].rotation_euler = (0, 0, 0.14)
    joints['foot_R'].rotation_euler = (0, 0, -0.14)
    joints['forearm_L'].rotation_euler = (-0.18, 0, 0)
    joints['forearm_R'].rotation_euler = (-0.18, 0, 0)
    bpy.context.view_layer.update()

    cam.location = (4.65, -0.15, 1.25)
    cam.rotation_euler = (Vector((0.0, 0.0, 1.12)) - cam.location).to_track_quat('-Z', 'Y').to_euler()
    cam.data.lens = 68.0
    scene.render.filepath = str(out_dir / 'NoraAvatar_side.png')
    bpy.ops.render.render(write_still=True)

    # 4. Back 3/4 View (1024x1024)
    cam.location = (-1.15, 4.55, 1.48)
    cam.rotation_euler = (Vector((0.0, 0.0, 1.12)) - cam.location).to_track_quat('-Z', 'Y').to_euler()
    scene.render.filepath = str(out_dir / 'NoraAvatar_back.png')
    bpy.ops.render.render(write_still=True)


def main():
    out_dir = Path(sys.argv[sys.argv.index('--') + 1]).resolve()
    out_dir.mkdir(exist_ok=True, parents=True)

    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 60

    imgs = generate_textures(out_dir)
    mats = make_materials(imgs)

    head_ob = build_sculpted_head(mats)
    ear_objs = build_ears(mats)
    eye_groups, brow_objs = build_eyes_and_brows(mats)
    mouth_objs = build_sculpted_mouth(mats)
    head_hair_objs, back_hair_objs = build_flowing_hair(mats)
    hp_head_objs, hp_ear_objs = build_headphones(mats)
    torso_objs, neck_objs, skirt_objs, upper_arm_objs, forearm_objs, hand_objs = build_torso_and_outfit(mats)
    leg_objs = build_legs_and_sneakers(mats)

    # Clean 22-bone armature (now with dedicated forearm/elbow joints!)
    bones_def = [
        ('root', (0, 0, 0), None),
        ('hips', (0, 0, 0.80), 'root'),
        ('spine', (0, 0, 0.96), 'hips'),
        ('chest', (0, 0, 1.14), 'spine'),
        ('neck', (0, 0, 1.28), 'chest'),
        ('head', (0, -0.02, 1.38), 'neck'),
        ('jaw', (0, -0.30, 1.47), 'head'),
        ('hair_back', (0, 0.24, 1.72), 'head'),
    ]
    for s, k in SIDES:
        bones_def.append(('eye_' + k, (s * 0.128, -0.264, 1.648), 'head'))
        bones_def.append(('ear_' + k, (s * 0.428, -0.015, 1.605), 'head'))
        bones_def.append(('arm_' + k, (s * 0.215, -0.008, 1.185), 'chest'))
        bones_def.append(('forearm_' + k, (s * 0.275, -0.012, 1.055), 'arm_' + k))
        bones_def.append(('hand_' + k, (s * 0.332, -0.024, 0.880), 'forearm_' + k))
        bones_def.append(('foot_' + k, (s * 0.118, 0.0, 0.680), 'hips'))

    bpy.ops.object.armature_add(enter_editmode=True)
    rig = bpy.context.object
    rig.name = 'NoraAvatar'
    edits = rig.data.edit_bones
    edits.remove(edits[0])
    for bname, pos, parent in bones_def:
        jb = edits.new(bname)
        jb.head = pos
        jb.tail = Vector(pos) + Vector((0, 0.08, 0))
        if parent:
            jb.parent = edits[parent]
    bpy.ops.object.mode_set(mode='OBJECT')

    join_and_bind('Head', [head_ob] + ear_objs + brow_objs, 'head', rig)
    for k in ('L', 'R'):
        join_and_bind(f'Eye_{k}', eye_groups[f'Eye_{k}'], f'eye_{k}', rig, add_morphs=True)
    join_and_bind('Mouth', mouth_objs, 'jaw', rig, add_morphs=True)
    join_and_bind('HairFront', head_hair_objs, 'head', rig)
    join_and_bind('HairBack', back_hair_objs, 'hair_back', rig)
    join_and_bind('Headband', hp_head_objs, 'head', rig)
    for k in ('L', 'R'):
        join_and_bind(f'Headphone_{k}', hp_ear_objs[k], f'ear_{k}', rig)
    join_and_bind('Neck', neck_objs, 'neck', rig)
    join_and_bind('Torso', torso_objs, 'chest', rig)
    join_and_bind('Skirt', skirt_objs, 'hips', rig)
    for k in ('L', 'R'):
        join_and_bind(f'UpperArm_{k}', upper_arm_objs[k], f'arm_{k}', rig)
        join_and_bind(f'Forearm_{k}', forearm_objs[k], f'forearm_{k}', rig)
        join_and_bind(f'Hand_{k}', hand_objs[k], f'hand_{k}', rig)
        join_and_bind(f'Leg_{k}', leg_objs[k], f'foot_{k}', rig)

    bpy.ops.wm.save_as_mainfile(filepath=str(out_dir / 'NoraAvatar.blend'))

    build_rig_and_animations(rig, rig.pose.bones, out_dir)
    bpy.ops.export_scene.gltf(
        filepath=str(out_dir / 'NoraAvatar.glb'),
        export_format='GLB',
        export_animation_mode='ACTIONS',
        export_anim_single_armature=True,
        export_force_sampling=True,
        export_frame_step=1,
        export_def_bones=False,
    )

    setup_studio_and_render(scene, rig, out_dir)
    print('DONE_NORA_AVATAR_V2_POLISHED')


if __name__ == '__main__':
    main()
