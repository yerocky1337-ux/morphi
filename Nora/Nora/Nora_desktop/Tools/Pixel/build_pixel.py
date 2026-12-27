"""Blender 5.3. Run in an empty session. Distances below in cm, GLB in metres."""
import bpy, math, sys, json
from pathlib import Path
from math import sin, cos, pi, radians
from mathutils import Vector, Euler
out=Path(__file__).resolve().parent
bpy.ops.wm.read_factory_settings(use_empty=True)
sc=bpy.context.scene
sc.render.fps=60
sc.render.fps_base=1.0
sc.unit_settings.system='METRIC'
sc.unit_settings.length_unit='CENTIMETERS'
sc.render.engine='CYCLES'
sc.cycles.samples=7
sc.cycles.use_denoising=True
sc.render.film_transparent=True
sc.render.resolution_x=sc.render.resolution_y=640
sc.render.resolution_percentage=100
sc.view_settings.view_transform='Standard'
sc.view_settings.exposure=-.25
bpy.context.preferences.filepaths.save_version=0
def vec(p): return Vector(p)*.01
def add(name,data):
    o=bpy.data.objects.new(name,data)
    sc.collection.objects.link(o)
    return o
def material(name,color,rough):
    m=bpy.data.materials.new(name)
    m.diffuse_color=(*color,1)
    m.use_nodes=True
    p=m.node_tree.nodes.get('Principled BSDF')
    p.inputs['Base Color'].default_value=m.diffuse_color
    p.inputs['Roughness'].default_value=rough
    p.inputs['Specular IOR Level'].default_value=.24
    return m
orange=material('Tangerine',(1,.155,.002),.53)
black=material('Ink',(.005,.003,.006),.44)
rig=add('Pixel',bpy.data.armatures.new('Pixel rig'))
bpy.context.view_layer.objects.active=rig
rig.select_set(True)
bpy.ops.object.mode_set(mode='EDIT')
def bone(name,pos,parent=None,length=.55):
    b=rig.data.edit_bones.new(name)
    b.head=vec(pos)
    b.tail=b.head+vec((0,length,0))
    if parent: b.parent=rig.data.edit_bones[parent]
bone('Root',(0,0,0))
bone('Body',(0,0,1.1),'Root',1.2)
pieces=[('Body',(0,0,3.3),(6.86,2.4,4.4),.07,orange)]
feet={}
for sign,side in ((-1,'R'),(1,'L')):
    arm='Arm_'+side
    bone(arm,(sign*3.29,0,2.97),'Body')
    pieces.append((arm,(sign*3.84,0,2.97),(1.32,2.30,1.20),.055,orange))
    for k,x in enumerate((1.53,2.77)):
        foot='Foot_'+side+str(k+1)
        bone(foot,(sign*x,0,1.1),'Root')
        pieces.append((foot,(sign*x,0,.71),(.86,1.81,1.42),.052,orange))
        feet[foot]=sign*(-1 if k else 1)
    eye='Ink_'+side
    bone(eye,(sign*2.08,-1.23,3.88),'Body',.25)
    for k in (-1,1):
        half=eye+('_Top' if k>0 else '_Base')
        bone(half,(sign*2.08,-1.23,3.88),eye,.18)
        pieces.append((half,(sign*2.08,-1.23+k*.002,3.88+k*.205),(.324,.136,.546),.047,black))
bpy.ops.object.mode_set(mode='OBJECT')
bpy.ops.object.select_all(action='DESELECT')
parts=[]
for name,center,size,r,m in pieces:
    bpy.ops.mesh.primitive_cube_add(size=1,location=vec(center))
    ob=bpy.context.object
    ob.name='Block_'+name
    ob.dimensions=vec(size)
    bpy.ops.object.transform_apply(location=True,rotation=False,scale=True)
    ob.data.materials.append(m)
    mod=ob.modifiers.new('Soft edge','BEVEL')
    mod.width=r*.01
    mod.segments=4
    mod.harden_normals=True
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.ops.object.shade_smooth()
    mod=ob.modifiers.new('Flat faces','WEIGHTED_NORMAL')
    mod.keep_sharp=True
    bpy.ops.object.modifier_apply(modifier=mod.name)
    g=ob.vertex_groups.new(name=name)
    g.add(list(range(len(ob.data.vertices))),1,'REPLACE')
    parts.append(ob)
for ob in parts: ob.select_set(True)
bpy.context.view_layer.objects.active=parts[0]
bpy.ops.object.join()
mesh=bpy.context.object
mesh.name='Pixel_Skin'
mesh.data.name='Orange blocks'
# Distinct islands for all 11 bevelled blocks.
for layer in list(mesh.data.uv_layers): mesh.data.uv_layers.remove(layer)
bpy.ops.object.mode_set(mode='EDIT')
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.smart_project(angle_limit=radians(55),island_margin=.004)
bpy.ops.object.mode_set(mode='OBJECT')
mesh.parent=rig
mesh.modifiers.new('Skin','ARMATURE').object=rig
assert all(len(v.groups)==1 and v.groups[0].weight==1 for v in mesh.data.vertices)
assert all(abs(a-b)<.00001 for a,b in zip(mesh.dimensions,(.09,.025,.055))), mesh.dimensions[:]
print('Dimensions mm', [round(a*1000,3) for a in mesh.dimensions],flush=True)
B=rig.pose.bones
sole={name:[v.co-rig.data.bones[name].head_local for v in mesh.data.vertices
            if mesh.vertex_groups[v.groups[0].group].name==name] for name in feet}
def pose(name,x=0,y=0,z=0,rx=0,ry=0,rz=0,sx=1,sy=1,sz=1):
    b=B[name]
    b.location=vec((x,y,z))
    b.rotation_mode='QUATERNION'
    b.rotation_quaternion=Euler(tuple(map(radians,(rx,ry,rz)))).to_quaternion()
    b.scale=(sx,sy,sz)
    return b
clips={'Idle':180,'Wave':120,'Walk':72,'Run':42,'Happy_Jump':72,'Blink':24,'Blink_Twice':54,
       'Wink':60,'Squint':84,'Sleep':240,'Sit':180,'Look_Around':144,'Nod':66,
       'Click_React':54,'Fall_Land':48,'Love':108,'Yawn':126,'Stretch':96,'Dance':120}
def pulse(t,a,b): return sin(pi*max(0,min(1,(t-a)/(b-a))))**2
def ease(t): return (1-cos(pi*max(0,min(1,t))))/2
def hold(t,a,b,c,d):return ease((t-a)/(b-a))*(1-ease((t-c)/(d-c)))
def animate(clip,t,n):
    u=t/n
    w=u*2*pi
    h=pulse(u,0,1)
    g=hold(u,0,.21,.76,1)
    x=y=z=rx=ry=rz=jump=closed=squeeze=wink=nod=0
    size=1
    arms=[0,0]
    swing=0
    step=0
    leg=1
    if clip=='Idle':
        size+=.038*h
        arms=[-4*h,-4*h]
    elif clip=='Wave':
        arms=[g*(53-23*cos(3*w)), -9*g]
        ry=3*g
        x=.07*g
        wink=pulse(u,.37,.59)
    elif clip in ('Walk','Run'):
        fast=clip=='Run'
        step=sin(w)
        swing=(7 if fast else 5)*step**2
        z=(.16 if fast else .095)*step**2
        x=.095*step
        ry=2*step
        rx=1.5*step**2 if fast else 0
        arms=[-7*step,7*step]
    elif clip=='Happy_Jump':
        jump=.78*pulse(u,.18,.78)
        size+=.048*h-.135*pulse(u,0,.29)-.11*pulse(u,.69,1)
        arms=[48*h]*2
        squeeze=g
    elif clip=='Dance':
        x=.31*sin(2*w)
        ry=5*sin(2*w)
        size-=.07*sin(2*w)**2
        arms=[35*sin(2*w),-35*sin(2*w)]
        step=sin(2*w)
        squeeze=pulse(u,.18,.55)
    elif clip.startswith('Blink'):
        closed=pulse(t,5,19)+(pulse(t,30,44) if clip=='Blink_Twice' else 0)
    elif clip=='Wink':
        wink=g
        ry=-3*h
    elif clip=='Squint':
        squeeze=g
        size-=.065*h
    elif clip in ('Sleep','Sit'):
        closed=1 if clip=='Sleep' else 0
        leg=.39 if closed else .55
        z=1.1*(leg-1)
        size=.87+.044*h if closed else .95+.027*h
        arms=[-31+3*h]*2
        rx=5 if closed else 0
    elif clip=='Look_Around':
        rz=22*sin(w)**3
        ry=-3*sin(w)**3
        rx=-5*h
        closed=pulse(u,.44,.55)
    elif clip=='Nod':
        rx=12*sin(w)**2
        size-=.055*sin(w)**2
    elif clip in ('Click_React','Fall_Land'):
        k=pulse(u,0,.38)-.5*pulse(u,.33,.68)+.17*pulse(u,.63,1)
        size-=.18*k
        squeeze=pulse(u,0,.62)
        arms=[-20*k]*2
    elif clip=='Love':
        squeeze=g
        arms=[35*g]*2
        ry=4*sin(w)**3
        size+=.06*sin(w)**2
    elif clip in ('Yawn','Stretch'):
        closed=g if clip=='Yawn' else 0
        arms=[63*g]*2
        rx=-9*g
        size+=.115*g
    pose('Root')
    pose('Body',x,y,z+jump,rx,ry,rz,1-(size-1)*.35,1,size)
    for i,(side,sign) in enumerate((('R',-1),('L',1))):
        lift=g if clip=='Wave' and not i else max(0,arms[i]/100)
        pose('Arm_'+side,x=sign*.41*lift,y=-.25*lift,z=.28*lift,sx=1+.39*lift,ry=-sign*arms[i],rz=sin(w)*17 if clip in ('Walk','Run') else 0)
        eye='Ink_'+side
        blink=max(closed,wink if not i else 0)
        pose(eye,x=-sign*.30*squeeze,sx=1+blink*.86,sz=1-.86*blink)
        for k,suffix in ((1,'_Top'),(-1,'_Base')):
            pose(eye+suffix,x=sign*.063*squeeze,ry=sign*k*67*squeeze,sx=1-.48*squeeze,sz=1+.66*squeeze)
    for name,phase in feet.items():
        b=pose(name,y=-.14*step*phase,rx=swing*phase if step*phase>0 else 0,sz=leg)
        # Contact from the actual bevel vertices. Parent is static, even when breathing.
        if swing:
            m=b.matrix_basis.to_3x3()
            low=min((m@p).z for p in sole[name])
            b.location.z=-.011-low
        else: b.location.z=.011*(leg-1)
        b.location.z+=.01*(jump+(.225 if clip=='Run' else .17)*max(0,phase*step)**2)
    for b in B:
        for path in ('location','rotation_quaternion','scale'):
            b.keyframe_insert(data_path=path,frame=t+1,group=b.name)
ad=rig.animation_data_create()
for clip,n in clips.items():
    a=bpy.data.actions.new(clip)
    ad.action=a
    for t in range(n+1): animate(clip,t,n)
    assert a.frame_range[:]==(1,n+1)
    a.use_fake_user=True
    slot=ad.action_slot
    ad.action=None
    track=ad.nla_tracks.new()
    track.name=clip
    track.strips.new(clip,1,a).action_slot=slot
    track.mute=True
ad.action=bpy.data.actions['Idle']
sc.frame_start=1
sc.frame_end=180
sc.frame_set(1)
bpy.ops.object.select_all(action='DESELECT')
rig.select_set(True)
mesh.select_set(True)
bpy.context.view_layer.objects.active=rig
bpy.ops.export_scene.gltf(filepath=str(out/'Pixel.glb'),export_format='GLB',use_selection=True,
    export_animations=True,export_animation_mode='ACTIONS',export_anim_single_armature=True,
    export_force_sampling=True,export_anim_slide_to_zero=True,export_frame_step=1,export_def_bones=False)
(out/'clips.json').write_text(json.dumps(clips,indent=2)+'\n')
def aim(o,p):o.rotation_euler=(vec(p)-o.location).to_track_quat('-Z','Y').to_euler()
camera=add('Portrait',bpy.data.cameras.new('Portrait'))
sc.camera=camera
camera.data.lens=82
camera.data.clip_start=.001
camera.location=vec((-8,-24,8))
aim(camera,(0,0,2.73))
sc.world=bpy.data.worlds.new('Studio')
sc.world.use_nodes=True
sc.world.node_tree.nodes.get('Background').inputs[0].default_value=(.48,.46,.44,1)
for name,loc,watts,width,tint in [('Softbox',(-8,-9,16),.34,10,(1,.89,.76)),('Fill',(12,-7,7),.16,10,(.85,.94,1)),('Rim',(2,6,12),.25,8,(1,.77,.48))]:
    light=add(name,bpy.data.lights.new(name,'AREA'))
    light.data.energy=watts
    light.data.color=tint
    light.data.size=width*.01
    light.location=vec(loc)
    aim(light,(0,0,3))
for area in bpy.context.screen.areas:
    if area.type=='VIEW_3D':
        v=area.spaces.active
        v.clip_start=.001
        v.region_3d.view_distance=.15
        v.region_3d.view_location=vec((0,0,2.75))
        v.region_3d.view_rotation=camera.rotation_euler.to_quaternion()
        v.shading.color_type='MATERIAL'
        v.overlay.show_overlays=False
bpy.ops.object.select_all(action='DESELECT')
rig.select_set(True)
bpy.ops.wm.save_as_mainfile(filepath=str(out/'Pixel.blend'),compress=True)
for name,t in [('Idle',1),('Wave',55),('Squint',43),('Walk',19),('Happy_Jump',35),('Sleep',30)]:
    ad.action=bpy.data.actions[name]
    sc.frame_set(t)
    sc.render.filepath=str(out/('Pixel.png' if name=='Idle' else name+'.png'))
    bpy.ops.render.render(write_still=True)
