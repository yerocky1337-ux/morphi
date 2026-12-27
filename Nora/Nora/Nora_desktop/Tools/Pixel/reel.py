"""Render a 60 fps preview from Pixel.blend with real skinned geometry."""
import sys, bpy
from mathutils import Vector
from pathlib import Path
out=Path(__file__).resolve().parent
sc=bpy.context.scene
rig=bpy.data.objects['Pixel']
rig.animation_data.action=None
for track in rig.animation_data.nla_tracks: track.mute=True
timeline=rig.animation_data.nla_tracks.new()
first=1
for clip in ['Idle','Wave','Walk','Walk','Run','Happy_Jump','Squint','Dance']:
    act=bpy.data.actions[clip]
    s=timeline.strips.new(clip,first,act)
    s.action_slot=act.slots[0]
    s.extrapolation='NOTHING'
    first+=int(act.frame_range[1])-1
sc.frame_start=1
sc.frame_end=first-1
sc.render.fps=60
sc.render.fps_base=1
sc.render.resolution_x=576
sc.render.resolution_y=432
sc.render.film_transparent=False
sc.render.use_persistent_data=True
sc.cycles.samples=3
sc.cycles.use_denoising=True
sc.cycles.max_bounces=1
sc.cycles.use_animated_seed=False
sc.cycles.use_adaptive_sampling=False
sc.camera.location=Vector((-.093,-.239,.115))
sc.camera.rotation_euler=(Vector((0,0,.027))-sc.camera.location).to_track_quat('-Z','Y').to_euler()
sc.camera.data.lens=75
bpy.ops.mesh.primitive_plane_add(size=10,location=(0,0,-.00001))
floor=bpy.context.object
mat=bpy.data.materials.new('Warm stone')
mat.diffuse_color=(.54,.48,.41,1)
floor.data.materials.append(mat)
sc.render.image_settings.media_type='VIDEO'
sc.render.image_settings.file_format='FFMPEG'
sc.render.ffmpeg.format='MPEG4'
sc.render.ffmpeg.codec='H264'
sc.render.ffmpeg.constant_rate_factor='HIGH'
sc.render.ffmpeg.ffmpeg_preset='GOOD'
sc.render.filepath=str(out/'Pixel.mp4')
if '--test' in sys.argv:
    sc.frame_start=232
    sc.frame_end=239
    sc.render.filepath=str(out.parent.parent/'work/Pixel-test.mp4')
bpy.ops.render.render(animation=True)
