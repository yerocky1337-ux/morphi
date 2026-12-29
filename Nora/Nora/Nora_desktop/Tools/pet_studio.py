"""Shared Blender stage. Coordinates in metres, front towards -Y."""
import bpy as b, sys, json, math, numpy as np
from pathlib import Path
from math import sin,cos,pi
from mathutils import Vector

def setup(name, palette):
    global scene, output, species, parts, bones, materials, swatches
    species=name
    swatches=palette
    output=Path(sys.argv[sys.argv.index('--')+1]).resolve()
    output.mkdir(exist_ok=True,parents=True)
    b.ops.wm.read_factory_settings(use_empty=True)
    scene=b.context.scene
    scene.render.fps=60
    parts={}
    bones={}
    materials={}
    # Periodic height fields in UV space. Keep the fine relief in the normal
    # map, with a matching pigment layer for small, diffusely lit views.
    y,x=np.mgrid[:512,:512]*2*pi/512
    rng=np.random.default_rng(42)
    noise=rng.normal(size=x.shape)
    if name=='Ember':
        row=18*y/(2*pi)
        arc=np.cos(38*x+pi*np.floor(row))
        ridge=(row-.19*arc)%1
        h=.55*np.sin(pi*ridge)**.55+.04*noise
        pigment=.55+.45*np.sin(pi*ridge)**.32
    elif name=='Neya':
        bloom=np.cos(17*x+2*np.sin(7*y))*np.sin(11*y+np.cos(8*x))
        h=.027*noise+.08*bloom
        pigment=.87+.13*bloom**4
    else:
        # Comb fibres in the growth direction with a low-frequency bend.
        u=(np.arange(512)[None,:]+(2.6*np.sin(6*y+np.sin(12*x))).round().astype(int))%512
        f=sum(np.roll(noise,k,axis=0)*np.exp(-(k/5)**2) for k in range(-10,11))
        f=np.tanh(f[np.arange(512)[:,None],u]*.44)
        h=.32*f+.045*noise
        pigment=.84+.16*f
    for label,field in [('Fiber',h),('Pigment',pigment),('Wool',np.cos(48*x+1.9*np.cos(31*y))+.16*noise)]:
        tex=b.data.images.new(label,512,512,alpha=False)
        tex.colorspace_settings.name='sRGB' if label=='Pigment' else 'Non-Color'
        if label=='Pigment':
            g=np.round(field*64)/64
            channels=[g,g,g]
        else:
            dx=(np.roll(field,1,1)-np.roll(field,-1,1))*.5
            dy=(np.roll(field,1,0)-np.roll(field,-1,0))*.5
            channels=[.5+dx*.42,.5+dy*.42,np.ones_like(x)]
        tex.pixels.foreach_set(np.stack(channels+[np.ones_like(x)],axis=-1).astype('f').ravel())
        tex.filepath_raw=str(output/(name+label+'.png'))
        tex.file_format='PNG'
        tex.save()
        tex.pack()
        Path(tex.filepath_raw).unlink()
    bone('root',(0,0,0),None)
    bone('hips',(0,0,.42),'root')
    bone('spine',(0,0,.64),'hips')
    bone('chest',(0,0,.93),'spine')
    bone('neck',(0,-.04,1.15),'chest')
    bone('head',(0,-.09,1.26),'neck')
    bone('jaw',(0,-.57,1.31),'head')
    bone('tail',(0,.43,.48),'hips')
    for s,k in sides:
        bone('ear_'+k,(s*.48,-.09,1.87),'head')
        bone('arm_'+k,(s*.52,0,1.02),'chest')
        bone('foot_'+k,(s*.32,0,.36),'hips')

sides=[(-1,'R'),(1,'L')]
def bone(n,p,parent):
    bones[n]=(p,parent)

def material(key):
    if key in materials: return materials[key]
    m=b.data.materials.new(key)
    materials[key]=m
    m.use_nodes=True
    nodes=m.node_tree.nodes
    shader=nodes.get('Principled BSDF')
    rgb=tuple((v/255)**2.2 for v in bytes.fromhex(swatches.get(key,key)))+(1,)
    shader.inputs['Base Color'].default_value=rgb
    shader.inputs['Roughness'].default_value=.18 if key in ['Ink','Glint','Nose'] else (.3 if species=='Neya' else .74)
    if key in ('Knit','BodyCoat','FFE2A3','F3B464','F4F7FB'):
        tex=nodes.new('ShaderNodeTexImage')
        tex.image=b.data.images['Wool' if key=='Knit' else 'Fiber']
        nm=nodes.new('ShaderNodeNormalMap')
        nm.inputs['Strength'].default_value=.18 if species=='Neya' else (.92 if key=='Knit' else .62)
        m.node_tree.links.new(tex.outputs['Color'],nm.inputs['Color'])
        m.node_tree.links.new(nm.outputs[0],shader.inputs['Normal'])
    color=nodes.new('ShaderNodeVertexColor')
    color.layer_name='Wash'
    # glTF recognises two successive RGBA multipliers as map × COLOR_0 × baseColorFactor.
    source=color.outputs[0]
    if key=='BodyCoat':
        pigment=nodes.new('ShaderNodeTexImage')
        pigment.image=b.data.images['Pigment']
        paint=nodes.new('ShaderNodeMix')
        paint.data_type='RGBA'
        paint.blend_type='MULTIPLY'
        paint.inputs[0].default_value=1
        m.node_tree.links.new(pigment.outputs[0],paint.inputs[6])
        m.node_tree.links.new(source,paint.inputs[7])
        source=paint.outputs[2]
    tint=nodes.new('ShaderNodeMix')
    tint.data_type='RGBA'
    tint.blend_type='MULTIPLY'
    tint.inputs[0].default_value=1
    tint.inputs[6].default_value=rgb
    m.node_tree.links.new(source,tint.inputs[7])
    m.node_tree.links.new(tint.outputs[2],shader.inputs['Base Color'])
    if key in ['Fire','Fin']:
        shader.inputs['Emission Color'].default_value=rgb
        shader.inputs['Emission Strength'].default_value=.85 if key=='Fire' else .14
    if key=='Fin':
        shader.inputs['Alpha'].default_value=.63
        m.surface_render_method='BLENDED'
    return m

def oval(parent,key,xyz,r,angle=0,n=12,power=1,taper=0,group='Coat',pitch=0):
    b.ops.mesh.primitive_uv_sphere_add(segments=n,ring_count=max(4,n//2),location=xyz)
    ob=b.context.object
    wash=ob.data.color_attributes.new(name='Wash',type='BYTE_COLOR',domain='POINT')
    for v in ob.data.vertices:
        x,y,z=v.co
        shade=.69+.31*(z+1)/2
        rgb=(shade**.72,shade,shade**.83)
        if key=='BodyCoat':
            light=(z+1)*.5
            shadow=dict(Mocha=(.68,.37,.31),Neya=(1,.38,.66),Snow=(.31,.43,.81),Ember=(.52,.36,.63),Chestnut=(.48,.26,.18))[species]
            rgb=tuple(c+(1-c)*light for c in shadow)
        if key=='Ink' and group.startswith('Eye'):
            rgb=(.28,.34,.54)
        if key=='Iris':
            glow=max(0,-z)**.65
            rgb=(.12+.88*glow,.1+.9*glow,.19+.81*glow)
        if key=='Knit':
            rgb=(1,.72+.26*z*z,.76+.23*z*z)
        if key in ['Glint','Fire']: rgb=(1,1,1)
        if key in ['E81A68','FF498A','Fin']:
            rgb=(1,.38+.62*(z+1)/2,.66+.34*(z+1)/2)
        wash.data[v.index].color=(*rgb,1)
        for i in range(3):
            a=v.co[i]
            v.co[i]=math.copysign(abs(a)**power,a)*r[i]*(1-taper*z if i<2 else 1)
    ob.rotation_euler=(pitch,angle,0)
    ob.data.materials.append(material(key))
    ob.vertex_groups.new(name=parent).add(list(range(len(ob.data.vertices))),1,'REPLACE')
    parts.setdefault(group,[]).append(ob)

def face(x,y,z,r,lipY,lipZ):
    r*=1.29 if species!='Ember' else 1.16
    for s,k in sides:
        pivot=(s*x,y,z)
        bone('eye_'+k,pivot,'head')
        group='Eye_'+k
        def eye(color,offset,size,n=12):
            oval('eye_'+k,color,Vector(pivot)+Vector(offset),size,n=n,group=group)
        swatches['Iris']=dict(Ember='FF9900',Mocha='EB8423',Snow='1BA5FF',Neya='BF42FF',Chestnut='E08B32')[species]
        h=r*(.78 if species=='Mocha' else 1.09)
        eye('Ink',(0,0,0),(r,.076,h),24)
        eye('Iris',(0,-.024,-h*.043),(r*.89,.065,h*.9),24)
        eye('Ink',(0,-.048,h*.092),(r*(.46 if species=='Ember' else .69),.055,h*.71),20)
        eye('Glint',(-r*.31,-.098,h*.34),(r*.23,.013,r*.223),14)
        eye('Glint',(r*.26,-.103,h*.12),(r*.084,.008,r*.084),10)
        eye('Glint',(r*.41,-.078,-h*.56),(r*.08,.006,r*.055),8)
    width=dict(Ember=.142,Mocha=.108,Neya=.174,Snow=.079,Chestnut=.094)[species]
    oval('jaw','Ink',(0,lipY,lipZ),(width,.023,.016),n=24,group='Mouth')

def rigging():
    b.ops.object.armature_add(enter_editmode=True)
    rig=b.context.object
    rig.name=species
    edits=rig.data.edit_bones
    edits.remove(edits[0])
    for name,(p,parent) in bones.items():
        joint=edits.new(name)
        joint.head=p
        joint.tail=Vector(p)+Vector((0,.09,0))
        if parent: joint.parent=edits[parent]
    b.ops.object.mode_set(mode='OBJECT')
    for group,objs in parts.items():
        b.ops.object.select_all(action='DESELECT')
        for obj in objs: obj.select_set(True)
        obj=objs[0]
        b.context.view_layer.objects.active=obj
        if len(objs)>1: b.ops.object.join()
        b.ops.object.transform_apply(location=True,rotation=True,scale=True)
        b.ops.object.shade_smooth()
        obj.name=group
        obj.parent=rig
        obj.modifiers.new('Skin','ARMATURE').object=rig
        if group.startswith('Eye') or group=='Mouth':
            obj.shape_key_add(name='Basis')
            center=(min(v.co.z for v in obj.data.vertices)+max(v.co.z for v in obj.data.vertices))/2
            for key in (['Open','Smile'] if group=='Mouth' else ['Blink']):
                shape=obj.shape_key_add(name=key,from_mix=False)
                shape.value=1.0 if key=='Smile' else 0.0
                for v in shape.data:
                    if key=='Open': v.co.z+=(v.co.z-center)*3-.035
                    elif key=='Smile': v.co.z+=(1.46 if species=="Neya" else 2.45)*v.co.x**2
                    else: v.co.z=center+(v.co.z-center)*.065
    return rig

def finish(extra,pose):
    rig=rigging()
    clips=dict(Idle=204,Blink=21,Wink=54,Nod=66,Look_Around=156,Walk=60,Run=44,Sit=120,Sleep=240,Happy_Jump=72,Love=108,Click_React=48,**extra)
    (output/'clips.json').write_text(json.dumps(dict(fps=60,durationFrames=clips),indent=2)+'\n')
    rig.animation_data_create()
    joints=rig.pose.bones
    for name,length in clips.items():
        act=b.data.actions.new(name)
        rig.animation_data.action=act
        for frame in sorted(set(range(0,length,3))|{length}):
            t=frame/length
            a=t*2*pi
            wave=sin(a)
            u=(1-cos(a))/2
            for j in joints:
                j.rotation_mode='XYZ'
                j.rotation_euler=(0,0,0)
                j.location=(0,0,0)
                j.scale=(1,1,1)
            head=joints['head']
            hips=joints['hips']
            if name in ['Idle','Sleep','Sit']:
                joints['chest'].scale.z=1+u*(.038 if name=='Idle' else .021)
                head.rotation_euler.y=.032*wave
                if name=='Idle':
                    joints['ear_L'].rotation_euler.y=.16*sin(6*a)*u**12
                    curiosity={'Mocha':.065,'Neya':.11,'Snow':.16,'Ember':.135,'Chestnut':.11}[species]
                    head.rotation_euler.z=curiosity*(sin(a)+.31*sin(2*a))
                    head.rotation_euler.x=.048*sin(a-.55)+.018*sin(2*a)
                    head.rotation_euler.y=curiosity*.51*sin(a+.74)
                    joints['chest'].rotation_euler.z=-.035*sin(a-.32)
                    for side,k in sides:
                        joints['arm_'+k].rotation_euler.x=.074*sin(a+.48*side)
                        joints['arm_'+k].rotation_euler.y=side*.067*sin(a-.44)
                else:
                    hips.location.z=-.13
                    hips.scale.z=.75 if name=='Sleep' else .86
                    head.rotation_euler.x=.32 if name=='Sleep' else .09
            if name in ['Walk','Run']:
                hips.rotation_euler.y=wave*(.085 if name=='Walk' else .13)
                hips.location.z=abs(wave)*(.055 if name=='Walk' else .14)
                for s,k in sides:
                    joints['foot_'+k].rotation_euler.x=s*wave*.65
                    joints['arm_'+k].rotation_euler.x=-s*wave*.52
            if name=='Nod': head.rotation_euler.x=.32*u
            if name=='Look_Around': head.rotation_euler.z=.52*wave*u**.35
            if name=='Love':
                head.rotation_euler.y=.32*wave
                head.location.y=-.12*u
            if name=='Happy_Jump':
                hips.location.z=.43*u**2
                for s,k in sides: joints['arm_'+k].rotation_euler.y=-s*u*1.35
            if name=='Click_React':
                head.rotation_euler.x=-.24*u
                hips.scale.z=1-.12*sin(2*a)*u
            if name in ['Sleep','Blink','Wink']:
                for s,k in sides:
                    if name!='Wink' or k=='L': joints['eye_'+k].scale.z=1-.94*(1 if name=='Sleep' else u**.6)
            if name=='Wink': head.rotation_euler.y=.14*u
            pose(joints,name,a,u)
            for j in joints:
                for prop in ['location','rotation_euler','scale']: j.keyframe_insert(prop,frame=frame)
        slot=rig.animation_data.action_slot
        rig.animation_data.action=None
        track=rig.animation_data.nla_tracks.new()
        track.name=name
        strip=track.strips.new(name,0,act)
        strip.action_slot=slot
        track.mute=True
    for j in joints: j.matrix_basis.identity()
    scene.frame_set(0)
    b.ops.export_scene.gltf(export_vertex_color='ACTIVE',filepath=str(output/(species+'.glb')),export_format='GLB',export_animation_mode='ACTIONS',
        export_anim_single_armature=True,export_force_sampling=True,export_frame_step=1,export_def_bones=False)
    rig.animation_data.action=b.data.actions['Idle']
    scene.frame_set(0)
    if "--glb-only" not in sys.argv:
        render()

def render():
    scene.render.engine='CYCLES'
    scene.cycles.samples=24
    scene.cycles.use_denoising=True
    scene.cycles.adaptive_threshold=.055
    scene.render.film_transparent=True
    scene.render.image_settings.color_mode='RGBA'
    scene.render.resolution_x=scene.render.resolution_y=1536
    scene.render.resolution_percentage=100
    scene.view_settings.view_transform='Standard'
    scene.world=b.data.worlds.new('Studio')
    scene.world.color=(.32,.29,.36)
    for pos,strength,color in [((-3,-4,5),254,(1,.91,.83)),((3,-2,3),120,(.76,.86,1)),((1,3,4),370,(1,.83,.68))]:
        b.ops.object.light_add(type='AREA',location=pos)
        lamp=b.context.object
        lamp.data.energy=strength
        lamp.data.color=color
        lamp.data.size=3
        lamp.rotation_euler=(Vector((0,0,1))-lamp.location).to_track_quat('-Z','Y').to_euler()
    b.ops.object.camera_add(location=(2.65,-7,2.52))
    camera=b.context.object
    camera.rotation_euler=(Vector((0,0,1.18))-camera.location).to_track_quat('-Z','Y').to_euler()
    camera.data.type='ORTHO'
    camera.data.ortho_scale=3.48 if species in ['Neya','Ember'] else 2.92
    scene.camera=camera
    scene.render.filepath=str(output/(species+'.png'))
    b.ops.render.render(write_still=True)
