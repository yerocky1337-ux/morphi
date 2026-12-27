"""Render selected in-scene poses to PNG with Cycles, without changing the saved file."""
import sys
from pathlib import Path
import bpy
from mathutils import Vector

args=sys.argv[sys.argv.index("--")+1:] if "--" in sys.argv else []
folder=Path(args[0]) if args else Path(bpy.data.filepath).parent/"Poses"
folder.mkdir(parents=True,exist_ok=True)
size=int(args[1]) if len(args)>1 else 640
clips=args[2:] or ["Idle:60","Run:12","Happy:14","IdleSit:51","Sleep:72","LookAround:69","SmokeCigarette:195","SmokeBong:225"]
scene=bpy.context.scene
scene.render.resolution_x=scene.render.resolution_y=size
scene.render.resolution_percentage=100
scene.render.image_settings.file_format='PNG'
scene.cycles.samples=4 if size<460 else 18
scene.cycles.device="CPU"
scene.cycles.use_denoising=size>=460
scene.cycles.volume_max_steps=64
if size<460:
    bpy.data.objects['Bear_LOD0'].modifiers['Plush subdivision'].render_levels=1
camera=scene.camera
camera.data.lens=88
camera.location=(2.65,-6.8,2.95)
camera.rotation_euler=(Vector((0,-.1,1.12))-camera.location).to_track_quat("-Z","Y").to_euler()
preview=bpy.data.texts["Preview clip.py"].as_string()
for arg in clips:
    clip,frame=arg.split(":")
    exec(preview.replace('CLIP = "SmokeBong"',f'CLIP = "{clip}"'))
    scene.frame_set(1+int(frame))
    for fx in bpy.data.collections["Smoke · animation tracks"].objects:
        fx.hide_render=fx.get("clip")!=clip or fx.scale.x<.006
    print("Rendering",clip,frame,flush=True)
    obj=bpy.data.objects['Bear_LOD2']
    obj.hide_set(False)
    deps=bpy.context.evaluated_depsgraph_get()
    mesh=obj.evaluated_get(deps)
    vert=min(mesh.data.vertices,key=lambda v:v.co.z)
    print("LOWEST",clip,frame,vert.co[:],[(obj.vertex_groups[i.group].name,i.weight) for i in vert.groups])
    obj.hide_set(True)
    scene.render.filepath=str(folder/f"{clip}-{frame}.png")
    bpy.ops.render.render(write_still=True)
