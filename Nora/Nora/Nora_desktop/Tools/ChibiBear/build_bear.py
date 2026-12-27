"""Blender 4.5 LTS / 5.3: blender -b --python build_bear.py -- /path/to/output."""
import bpy
import numpy as np
import json
import math
import sys
import struct
from pathlib import Path
from mathutils import Vector, Quaternion

FPS = 60
PI = math.pi
OUT = Path(sys.argv[sys.argv.index("--") + 1]) if "--" in sys.argv else Path(__file__).parent
OUT.mkdir(parents=True, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.fps = FPS
scene.render.fps_base = 1.0
scene.frame_start, scene.frame_end = 1, 481

def plush_normal():
    # Deterministic microfibres baked once as a tangent-space normal map.
    rng=np.random.default_rng(42)
    size=512
    grain=rng.normal(0,.040,(size,size)).astype("float32")
    z=np.roll(grain,1,axis=0)-np.roll(grain,-1,axis=0)
    x=np.roll(grain,1,axis=1)-np.roll(grain,-1,axis=1)
    strength=np.sqrt(1+x*x+z*z)
    rgba=np.stack((.5+.5*x/strength,.5+.5*z/strength,.5+.5/strength,np.ones_like(x)),axis=-1)
    image=bpy.data.images.new("Plush fibres",width=size,height=size,alpha=True)
    image.colorspace_settings.name="Non-Color"
    image.pixels.foreach_set(rgba.ravel())
    image.pack()
    return image

micro_texture=plush_normal()

def material(name, color, roughness=.56, noise=None, emission=0):
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = (*color, 1)
    if bpy.app.version < (5,0,0): mat.use_nodes = True
    nodes = mat.node_tree.nodes
    surface = nodes.get("Principled BSDF")
    surface.inputs["Base Color"].default_value = (*color, 1)
    surface.inputs["Roughness"].default_value = roughness
    if emission:
        surface.inputs["Emission Color"].default_value = (*color, 1)
        surface.inputs["Emission Strength"].default_value = emission
    if noise:
        texture=nodes.new("ShaderNodeTexImage")
        texture.image=micro_texture
        texture.interpolation="Linear"
        normal=nodes.new("ShaderNodeNormalMap")
        normal.inputs["Strength"].default_value=.48
        mat.node_tree.links.new(texture.outputs["Color"],normal.inputs["Color"])
        mat.node_tree.links.new(normal.outputs["Normal"],surface.inputs["Normal"])
    return mat

fur = material("Honey plush", (.42,.188,.095), noise=True)
cream = material("Oat milk plush", (.89,.68,.46), noise=True)
dark = material("Dark chocolate", (.037,.015,.013), .30)
eye = material("Glossy obsidian", (.013,.008,.009), .13)
glint = material("Eye catchlight", (1,.94,.86), .24, emission=.22)
pad = material("Peach suede", (.69,.29,.26), noise=True)
ear_mat = material("Cinnamon suede", (.52,.24,.18), noise=True)
collar = material("Blueberry cotton", (.085,.18,.40), noise=True)
metal = material("Brass tag", (.94,.59,.22), .32)

def active(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj

def ellipsoid(name, center, size, mat, detail=24):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=detail, ring_count=max(6, detail//2), location=center)
    obj = bpy.context.object
    obj.name = name
    obj.scale = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    obj.data.materials.append(mat)
    for polygon in obj.data.polygons:
        polygon.use_smooth = True
    return obj

def empty(name, loc=(0,0,0), parent=None):
    obj = bpy.data.objects.new(name, None)
    scene.collection.objects.link(obj)
    obj.parent, obj.location = parent, loc
    obj.empty_display_size = .08
    return obj

armature = bpy.data.armatures.new("Teddy Skeleton")
rig = bpy.data.objects.new("BearRig", armature)
scene.collection.objects.link(rig)
rig.show_in_front = True
active(rig)
bpy.ops.object.mode_set(mode="EDIT")
specs = {}
def bone(name, head, tail, parent=None, deform=True):
    b = armature.edit_bones.new(name)
    b.head, b.tail = head, tail
    if parent: b.parent = armature.edit_bones[parent]
    b.use_deform = deform
    if name.startswith(("LowerArm_", "Hand_", "PropAnchor_")):
        b.inherit_scale = "NONE"
    specs[name] = (Vector(head), Vector(tail))
    return b

bone("Root",(0,0,0),(0,0,.24),deform=False)
bone("Hips",(0,.015,.57),(0,.015,.76),"Root")
bone("Spine",(0,.015,.76),(0,.015,1.04),"Hips")
bone("Neck",(0,-.015,1.04),(0,-.015,1.16),"Spine")
bone("Head",(0,-.035,1.145),(0,-.035,1.67),"Neck")
bone("Jaw",(0,-.31,1.23),(0,-.43,1.25),"Head")
bone("Tail",(0,.302,.61),(0,.47,.65),"Hips")
for side, sign in (("L",1),("R",-1)):
    x = sign*.232
    bone(f"UpperLeg_{side}",(x,.025,.59),(x,-.06,.36),"Hips")
    bone(f"LowerLeg_{side}",(x,-.06,.36),(x,-.015,.145),f"UpperLeg_{side}")
    bone(f"Foot_{side}",(x,-.015,.145),(x,-.19,.145),f"LowerLeg_{side}")
    bone(f"UpperArm_{side}",(sign*.31,0,1.02),(sign*.44,-.055,.81),"Spine")
    bone(f"LowerArm_{side}",(sign*.44,-.055,.81),(sign*.49,-.091,.63),f"UpperArm_{side}")
    bone(f"Hand_{side}",(sign*.49,-.091,.63),(sign*.50,-.14,.55),f"LowerArm_{side}")
    bone(f"Ear_{side}",(sign*.366,.01,1.88),(sign*.472,.015,2.067),"Head")
    bone(f"Eye_{side}",(sign*.206,-.467,1.575),(sign*.206,-.57,1.575),"Head")
    bone(f"Lid_{side}",(sign*.206,-.467,1.575),(sign*.206,-.59,1.575),"Head")
bone("PropAnchor_R",(-.49,-.204,.59),(-.49,-.294,.59),"Hand_R",False)
bone("PropAnchor_L",(.49,-.204,.59),(.49,-.294,.59),"Hand_L",False)
bone("PropAnchor_Mouth",(0,-.613,1.235),(0,-.72,1.235),"Head",False)
bpy.ops.object.mode_set(mode="OBJECT")
rig["IK_legs"] = 0.0
rig["IK_arms"] = 0.0
for side, sign in (("L",1),("R",-1)):
    for limb, lower, label, lead, key in (
        ("Leg","LowerLeg","Knee",Vector((0,-.65,.18)),"IK_legs"),
        ("Arm","LowerArm","Elbow",Vector((sign*.58,.56,0)),"IK_arms")):
        endpoint = specs[f"{lower}_{side}"][1]
        target = empty(f"Empty_{limb}_{side}", endpoint, rig)
        pole = empty(f"Empty_{label}_{side}", endpoint + lead, rig)
        c = rig.pose.bones[f"{lower}_{side}"].constraints.new("IK")
        c.name, c.target, c.pole_target, c.chain_count = "Authoring IK", target, pole, 2
        c.use_stretch = False
        c.pole_angle = -PI/2 if limb == "Leg" else PI/2 * sign
        driver = c.driver_add("influence").driver
        var = driver.variables.new()
        var.name, var.type = "solve", "SINGLE_PROP"
        var.targets[0].id, var.targets[0].data_path = rig, f'["{key}"]'
        driver.expression = "solve"

def triangle_nose(detail):
    verts = [(-.103,-.026,.061),(.103,-.026,.061),(0,-.046,-.066),
             (-.094,.042,.05),(.094,.042,.05),(0,.044,-.056)]
    faces = [(2,1,0),(3,4,5),(0,1,4,3),(1,2,5,4),(2,0,3,5)]
    mesh = bpy.data.meshes.new("Rounded triangle")
    mesh.from_pydata(verts, [], faces)
    obj = bpy.data.objects.new("Nose", mesh)
    scene.collection.objects.link(obj)
    obj.location = (0,-.565,1.405)
    obj.data.materials.append(dark)
    active(obj)
    bevel=obj.modifiers.new("Rounded velvet nose","BEVEL")
    bevel.width,bevel.segments=.025, min(5, detail//4)
    bpy.ops.object.modifier_apply(modifier=bevel.name)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(island_margin=.025)
    bpy.ops.object.mode_set(mode="OBJECT")
    for p in mesh.polygons: p.use_smooth=True
    return obj

def bear_mesh(lod, detail):
    parts = []
    def add(name, center, size, mat, weight):
        obj = ellipsoid(name,center,size,mat,detail)
        bind(obj, weight)
        return obj
    def bind(obj, weight):
        parts.append(obj)
        if isinstance(weight,str): weight = ((weight,1),)
        for name, amount in weight:
            obj.vertex_groups.new(name=name).add(list(range(len(obj.data.vertices))), amount, "REPLACE")

    add("Pear belly",(0,.039,.76),(.385,.285,.412),fur,(("Hips",.45),("Spine",.55)))
    add("Biscuit belly patch",(0,-.208,.753),(.279,.117,.317),cream,(("Hips",.45),("Spine",.55)))
    add("Head",(0,-.034,1.55),(.591,.485,.553),fur,"Head")
    add("Muzzle",(0,-.416,1.351),(.304,.183,.209),cream,"Head")
    add("Lower muzzle",(0,-.417,1.252),(.207,.124,.091),cream,"Jaw")
    add("Mouth",(0,-.540,1.255),(.09,.023,.024),dark,"Jaw")
    add("Tail",(0,.407,.643),(.143,.141,.129),fur,"Tail")
    add("Bandana collar",(0,.005,1.067),(.32,.23,.076),collar,"Neck")
    knot=add("Bandana knot",(-.24,-.185,1.056),(.084,.071,.069),collar,"Neck")
    for x,z,angle in ((-.277,1.015,-.52),(-.212,1.012,.35)):
        fold=add("Blueberry cotton fold",(x,-.217,z),(.072,.037,.045),collar,"Neck")
        fold.rotation_euler.y=angle
    add("Round tag",(0,-.231,1.002),(.065,.018,.065),metal,"Neck")
    add("Tag centre",(0,-.248,1.002),(.040,.007,.040),collar,"Neck")
    bind(triangle_nose(detail),"Head")
    for side, sign in (("L",1),("R",-1)):
        add("Ear "+side,(sign*.464,.035,1.994),(.205,.153,.211),fur,"Ear_"+side)
        add("Ear lining "+side,(sign*.477,-.087,1.997),(.127,.051,.134),ear_mat,"Ear_"+side)
        # Eye whites are avoided to preserve the toy-like, glossy face.
        add("Glossy eye "+side,(sign*.214,-.465,1.569),(.126,.089,.147),eye,"Lid_"+side)
        add("Main eye sparkle "+side,(sign*.214-.038,-.546,1.618),(.028,.014,.029),glint,"Lid_"+side)
        add("Tiny eye sparkle "+side,(sign*.214+.035,-.539,1.539),(.012,.008,.014),glint,"Lid_"+side)
        add("Brow "+side,(sign*.197,-.417,1.759),(.084,.025,.023),dark,"Eye_"+side)
        add("Rosy cheek "+side,(sign*.307,-.441,1.372),(.074,.023,.039),pad,"Head")
        for j,(x,y,z) in enumerate(((.153,-.574,1.403),(.181,-.566,1.415),(.200,-.558,1.389))):
            add("Muzzle stitch "+side,(sign*x,y,z),(.009-.001*j,.006,.008-.001*j),ear_mat,"Head")
        smile=add("Stitched smile "+side,(sign*.041,-.564,1.273),(.049,.011,.010),dark,"Jaw")
        smile.rotation_euler.y=-sign*.24
        # A continuous tapered plush shell spans each elbow/knee.
        for limb,fat in (("Arm",.134),("Leg",.145)):
            upper, lower = f"Upper{limb}_{side}",f"Lower{limb}_{side}"
            start,joint=specs[upper]
            end=specs[lower][1]
            axis=(end-start).normalized()
            center=(start+end)*.5
            obj=add(limb+" plush "+side,center,(fat,.132,(end-start).length/2+.102),fur,upper)
            obj.rotation_mode="QUATERNION"
            obj.rotation_quaternion=Vector((0,0,1)).rotation_difference(axis)
            lower_group=obj.vertex_groups.new(name=lower)
            upper_group=obj.vertex_groups[upper]
            lateral=joint-(start+axis*(joint-start).dot(axis))
            local_bend=obj.rotation_quaternion.inverted()@lateral
            for vertex in obj.data.vertices:
                t=(center+axis*vertex.co.z-joint).dot(axis)
                radius=.127 if limb=="Arm" else .100
                blend=max(0,min(1,(t+radius)/(2*radius)))
                blend=blend*blend*(3-2*blend)
                vertex.co+=local_bend*max(0,1-abs(t)/.23)
                vertex.co.x*=1-.09*blend
                if blend>0:
                    lower_group.add([vertex.index],blend,"REPLACE")
                    upper_group.add([vertex.index],1-blend,"REPLACE")
        x=sign*.232
        add("Back paw "+side,(x,-.085,.137),(.178,.222,.137),fur,"Foot_"+side)
        add("Heel pad "+side,(x,-.089,.027),(.115,.132,.026),pad,"Foot_"+side)
        for j in range(3):
            add("Toe pad "+side,(x+(j-1)*.067,-.235,.055),(.034,.051,.029),pad,"Foot_"+side)
        add("Front paw "+side,(sign*.491,-.116,.61),(.149,.132,.163),fur,"Hand_"+side)
        add("Palm pad "+side,(sign*.493,-.241,.604),(.092,.021,.081),pad,"Hand_"+side)
    # One padded tile per part keeps every part's UV island separate after Join.
    grid = math.ceil(math.sqrt(len(parts)))
    for i, part in enumerate(parts):
        for layer in part.data.uv_layers:
            for loop in layer.data:
                loop.uv = ((i%grid+.035+loop.uv.x*.93)/grid,(i//grid+.035+loop.uv.y*.93)/grid)
    active(parts[0])
    for part in parts: part.select_set(True)
    bpy.ops.object.join()
    obj = bpy.context.object
    obj.name = f"Bear_LOD{lod}"
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    obj.parent = rig
    obj["islands"] = len(parts)
    obj["uv_grid"] = grid
    mod = obj.modifiers.new("Teddy deformation","ARMATURE")
    mod.object = rig
    mod.use_deform_preserve_volume = False
    return obj

lods = [bear_mesh(i, detail) for i,detail in enumerate((32,20,12))]

def prop_root(name): return empty(name)
def part(parent, name, center, radii, mat, detail=20):
    obj = ellipsoid(name,center,radii,mat,detail)
    obj.parent = parent
    return obj

ash = material("Soft translucent smoke",(.79,.81,.87),.86,noise=True,emission=.13)
surface=ash.node_tree.nodes.get("Principled BSDF")
surface.inputs["Alpha"].default_value=.79
ash.diffuse_color=(.79,.81,.87,.79)
puff=prop_root("Puff")
part(puff,"Puff cushion",(0,.0,.235),(.82,.66,.29),ash)
for j in range(9):
    a=2*PI*j/9
    part(puff,"Puff lobe",(math.cos(a)*.58,math.sin(a)*.47,.24+.039*math.cos(3*a)),(.315,.30,.228),ash,16)
paper=material("Paper",(.92,.86,.75),.7)
ember=material("Ember",(.97,.15,.035),.5,emission=2)
filter_mat=material("Filter",(.60,.333,.12),.65)
cig=prop_root("Cigarette")
part(cig,"Paper roll",(0,-.096,0),(.022,.095,.023),paper,12)
part(cig,"Filter",(0,-.023,0),(.023,.037,.024),filter_mat,12)
part(cig,"Ember",(0,-.187,0),(.024,.012,.024),ember,12)
lighter=prop_root("Lighter")
part(lighter,"Lighter body",(0,0,.055),(.038,.022,.069),collar,12)
part(lighter,"Lighter cap",(0,0,.115),(.035,.022,.020),metal,12)
table=prop_root("Table")
wood=material("Walnut table",(.285,.116,.053),.54)
part(table,"Table top",(0,0,.47),(.39,.27,.055),wood,24)
for x in (-.23,.23):
    for y in (-.15,.15): part(table,"Table leg",(x,y,.225),(.042,.041,.225),wood,12)
bong=prop_root("Bong")
glass=material("Hazy teal glass",(.16,.58,.58),.17)
glass.node_tree.nodes.get("Principled BSDF").inputs["Alpha"].default_value=.57
water=material("Water",(.19,.62,.65),.23)
part(bong,"Glass chamber",(0,0,.119),(.090,.088,.12),glass)
part(bong,"Waterline",(0,0,.077),(.071,.07,.040),water)
part(bong,"Glass neck",(0,.002,.237),(.038,.038,.113),glass)
part(bong,"Mouth rim",(0,.002,.335),(.054,.054,.018),glass)
part(bong,"Bowl",(.091,-.025,.169),(.043,.043,.039),metal,14)
props = [puff,cig,lighter,bong,table]

def smooth(a,b,f):
    t = max(0,min(1,(f-a)/(b-a)))
    return t*t*(3-2*t)

def pulse(f,a,b,c,d):
    return smooth(a,b,f)*(1-smooth(c,d,f))

def blend_curve(f, points):
    if f<=points[0][0]: return points[0][1]
    for (a,v),(b,w) in zip(points,points[1:]):
        if f<=b: return v+(w-v)*smooth(a,b,f)
    return points[-1][1]

def sine(f,period):
    return math.sin(2*PI*f/period)

def breath(f,period,duration):
    # The window matches value and tangent at the loop seam.
    return .5*(1-math.cos(2*PI*f/period))*pulse(f,0,20,duration-25,duration)

base_clips={
 "Idle":180,"Idle_A":180,"Idle_B":180,"Idle_C":180,"IdleSit":180,"Walk":120,"Run":60,
 "Sleep":240,"Happy":90,"Sit":120,"LookAround":150,"SmokeDragPull":60,"Blink":20,
 "EarTwitch":30,"TailWag":60,"Stretch":90,"SmokeCigarette":360,"SmokeBong":480,
 "DragHold":60,"Falling":60,"Landing":30,"WakeUp":90,"StandFromSit":60,"Confused":90,
 "Sneeze":30,"ScratchNose":45,"ScratchEar":60,"PokeReact":25,"PetReact":40,
 "SitEnter":60,"SleepEnter":60
}
loop_names=set("Idle Idle_A Idle_B Idle_C IdleSit Walk Run Sleep Happy TailWag DragHold Falling".split())
layers={
 "Blink":["Lid_L","Lid_R"],"EarTwitch":["Ear_L"],"TailWag":["Tail"],
 "Sneeze":["Head","Spine","Jaw","Lid_L","Lid_R"],
 "ScratchNose":["Head","UpperArm_R","LowerArm_R","Hand_R"],
 "ScratchEar":["Ear_R","Head","UpperArm_R","LowerArm_R","Hand_R"],
 "PokeReact":["Spine","Head","Ear_L","Ear_R"],"PetReact":["Head","Ear_L","Ear_R","Lid_L","Lid_R"]
}
all_poses = list(rig.pose.bones)
rest = {pb.name:pb.bone.matrix_local.to_quaternion() for pb in all_poses}
axes = [Vector((1,0,0)),Vector((0,1,0)),Vector((0,0,1))]
for pb in all_poses: pb.rotation_mode = "QUATERNION"

def pose(name,f,d):
    angles={}
    shift={}
    scale={}
    hand_targets={}
    seated=0.0
    curl=0.0
    feet={}
    def r(b,x=0,y=0,z=0): angles[b]=(x,y,z)
    def l(b,x=0,y=0,z=0): shift[b]=Vector((x,y,z))
    def sc(b,x=1,y=1,z=1): scale[b]=(x,y,z)
    def lids(amount):
        for side in "LR": sc("Lid_"+side,1,1,amount)
    if name.startswith("Idle"):
        if name=="IdleSit": seated=1
        phase={"Idle_B":22,"Idle_C":45}.get(name,0)
        t=(f+phase)%d
        sc("Spine",1,1+(.025 if seated else .03)*breath(t,120,d)*pulse(f,0,15,d-15,d),1)
        r("Head",x=2*sine(f,150 if seated else 180)*pulse(f,0,18,d-25,d))
        r("Tail",z=(5 if seated else 8)*sine(f,90))
        start=100 if seated else 60+phase
        twitch=6*pulse(f,start,start+6,start+7,start+15)
        r("Ear_L",z=twitch)
        r("Ear_R",z=-twitch)
    elif name in ("Walk","Run"):
        run=name=="Run"
        stride=.23 if run else .135
        lift=.125 if run else .060
        # Both endpoints match the standing pose, including the planted feet.
        stride_weight=pulse(f,0,d*.10,d*.90,d)
        w=2*PI*f/d
        r("Hips",y=(5 if run else 4)*math.sin(w))
        l("Hips",z=.04*math.sin(2*w)*stride_weight if run else .011*(math.cos(2*w)-1)/2)
        r("Spine",x=8*stride_weight if run else 0,y=-2*math.sin(w))
        l("Spine",z=.02*math.sin(2*w))
        r("Head",x=-4*stride_weight if run else 0,y=-2*math.sin(w))
        for idx,side in enumerate("LR"):
            phase=w+idx*PI
            feet[side]=Vector((0,stride*math.sin(phase),lift*max(0,math.cos(phase))**2*stride_weight))
            r("UpperArm_"+side,x=(-37 if run else -24)*math.sin(phase))
            r("LowerArm_"+side,x=-12*max(0,math.sin(phase)))
            r("Ear_"+side,x=(-10+3*math.sin(2*phase))*stride_weight if run else 2*math.sin(phase))
    elif name in {"Sleep","SleepEnter","WakeUp","StandFromSit","Sit","SitEnter","SmokeBong"}:
        seated={"Sit":pulse(f,0,30,90,120),"SitEnter":smooth(0,30,f),"StandFromSit":1-smooth(5,55,f)}.get(name,1)
        curl={"Sleep":1,"SleepEnter":smooth(0,60,f),"WakeUp":1-smooth(6,51,f)}.get(name,0)
        if name in {"Sleep","SleepEnter","WakeUp"}:
            close=1 if name=="Sleep" else smooth(15,35,f) if name=="SleepEnter" else 1-smooth(21,41,f)
            lids(1-.90*close)
            sc("Spine",1,1+.05*breath(f,150,d) if name=="Sleep" else 1,1)
            r("Head",x=-14*curl,y=-20*curl,z=9*curl)
            for s in "LR":
                sign=1 if s=="L" else -1
                r("UpperArm_"+s,x=-92*curl,y=sign*9*curl)
                r("LowerArm_"+s,x=-75*curl,z=sign*7*curl)
            r("Tail",z=3*sine(f,120) if name=="Sleep" else 0)
        if name=="Sit": r("Tail",z=5*sine(f,60)*seated)
        if name=="WakeUp":
            stretch=pulse(f,44,62,69,87)
            r("Jaw",x=20*stretch)
            for s in "LR":
                sign=1 if s=="L" else -1
                r("UpperArm_"+s,x=-92*curl-51*stretch,y=sign*9*curl)
        if name=="SmokeBong":
            reach=pulse(f,60,90,360,420)
            drink=pulse(f,160,182,353,372)
            r("Spine",x=15*reach-5*pulse(f,375,410,435,477))
            r("Head",x=10*drink,z=blend_curve(f,[(0,0),(9,-30),(21,30),(32,0)]))
            lids(1-.50*drink)
            r("Jaw",x=6*drink*(.55+.45*sine(f,60))+5*pulse(f,360,402,430,480))
            hand_targets["R"]=(Vector((-.20,-.77,.82+ .41*drink)),reach)
            hand_targets["L"]=(Vector((-.094,-.62,.93)),pulse(f,90,123,155,182))
    elif name=="Happy":
        jump=.15*math.sin(PI*(f%45)/45)**2
        l("Hips",z=jump)
        r("Head",x=5*sine(f,45))
        for idx,s in enumerate("LR"):
            feet[s]=Vector((0,0,jump))
            r("UpperArm_"+s,x=40*sine(f+idx*22.5,45))
            r("Ear_"+s,x=7*(sine(f-3,45)-sine(-3,45)))
    elif name=="LookAround":
        look=blend_curve(f,[(0,0),(24,-50),(42,-50),(66,50),(88,50),(110,0),(125,0),(133,-55),(141,-55),(150,0)])
        r("Head",x=5*pulse(f,125,133,141,150),z=look)
        r("Hips",z=.20*look)
        lids(1+.1*pulse(f,0,21,140,150))
        for s in "LR": r("Ear_"+s,x=-8*pulse(f,0,17,137,150),z=7*pulse(f,127,132,135,143)*(1 if s=="L" else -1))
    elif name in {"SmokeDragPull","Stretch","Confused"}:
        p=pulse(f,0,23,d-27,d)
        if name=="Confused":
            r("Head",z=19*p, x=-9*p)
            hand_targets["R"]=(Vector((-.49,-.2,1.63+.034*sine(f,11))),p)
        else:
            r("Spine",x=(10 if name=="SmokeDragPull" else -10)*p)
            for s in "LR": r("UpperArm_"+s,x=(-36 if name=="SmokeDragPull" else -60)*p)
            if name=="Stretch": r("Jaw",x=20*p)
    elif name=="Blink":
        lids(1-.95*pulse(f,7,10,10,13))
    elif name=="EarTwitch":
        r("Ear_L",z=blend_curve(f,[(0,0),(9,12),(18,-4),(30,0)]))
    elif name=="TailWag":
        r("Tail",z=-15*math.cos(2*PI*f/d))
    elif name=="SmokeCigarette":
        pocket=pulse(f,0,30,48,75)
        r("UpperArm_R",x=20*pocket)
        r("LowerArm_R",x=40*pocket)
        hand_targets["R"]=(Vector((-.07,-.60,1.22)),pulse(f,59,88,102,146))
        hand_targets["L"]=(Vector((.064,-.746,1.118)),pulse(f,91,129,150,178))
        smoke=pulse(f,180,200,330,355)
        puff_motion=(.5-.5*math.cos(2*PI*(f-180)/45))*smoke
        lids(1-.4*smoke)
        aim=pulse(f,57,84,94,115)
        r("Head",x=3*puff_motion-16*aim,z=-15*aim)
        r("Jaw",x=5*puff_motion)
    elif name in {"DragHold","Falling","Landing"}:
        if name=="Landing":
            p=pulse(f,0,5,9,28)
            r("Spine",x=8*p)
            l("Hips",z=-.05*p)
        else:
            wobble=sine(f,60)
            grip=pulse(f,0,8,d-8,d)
            for idx,s in enumerate("LR"):
                r("Ear_"+s,x=-12*grip+3*wobble)
                r("UpperArm_"+s,x=(8 if name=="DragHold" else -22)*grip+5*wobble*(-1)**idx)
                feet[s]=Vector((0,.03*wobble*(-1)**idx,(.039+.021*wobble)*grip))
            r("Head",x=4*wobble)
    else:
        p=pulse(f,0,15 if name.startswith("Scratch") else 10,d-max(8,d//3),d)
        if name=="Sneeze":
            r("Spine",x=10*p); r("Head",x=18*p); r("Jaw",x=13*p); lids(1-.8*p)
        if name=="ScratchNose":
            r("Head",x=3*p)
            hand_targets["R"]=(Vector((-.14,-.59,1.34+.035*sine(f,12))),p)
        if name=="ScratchEar":
            r("Head",z=-9*p); r("Ear_R",z=7*p*sine(f,12))
            hand_targets["R"]=(Vector((-.43,-.23,1.71+.035*sine(f,12))),p)
        if name=="PokeReact":
            r("Spine",x=-9*p); r("Head",x=-8*p); r("Ear_L",z=7*p); r("Ear_R",z=-7*p)
        if name=="PetReact":
            r("Head",x=-7*p); r("Ear_L",z=8*p); r("Ear_R",z=-8*p); lids(1-.67*p)

    if seated:
        # Counterbalance the forward curl above the centre of the cushion.
        l("Hips",x=.075*curl,y=.285*curl,z=-.25*seated)
        r("Hips",x=45*curl,y=-5*curl)
        if curl:
            r("Spine",x=30*curl,y=-12*curl)
            r("Neck",x=-28*curl,y=8*curl)
        for s in "LR":
            feet[s]=Vector((0,-.19*seated,.115*seated))
    return angles,shift,scale,feet,hand_targets

def update():
    bpy.context.view_layer.update()

def solve_pair(upper, lower, target, bend, stretch_limit=1):
    """Two-bone visual solve; local quaternions are baked into an export Action."""
    a,b=rig.pose.bones[upper],rig.pose.bones[lower]
    bpy.context.view_layer.update()
    start=a.head.copy()
    delta=target-start
    if delta.length < .0001: return
    direction=delta.normalized()
    first,second=a.bone.length,b.bone.length
    extension=max(1,min(stretch_limit,(delta.length+.002)/(first+second)))
    if upper.startswith("UpperLeg"):
        if stretch_limit>1:
            # Ease into extension before full lock. Preserve the rest pose
            # and limit angular speed as the foot passes the planted leg.
            length=first+second
            rest_span=(specs["Foot_"+upper[-1]][0]-specs[upper][0]).length
            extra=max(0,delta.length-rest_span)
            ease=max(.0001,length-rest_span-.010)
            extension=min(stretch_limit,1+(extra-ease*(1-math.exp(-extra/ease)))/length)
        # Translate the joint along the limb without introducing shear into
        # the foot's parent matrices in glTF.
        b.location = b.bone.matrix_local.to_quaternion().inverted() @ (
            a.bone.matrix_local.to_quaternion() @ Vector((0,first*(extension-1),0)))
        foot=rig.pose.bones["Foot_"+upper[-1]]
        foot.location = rest[foot.name].inverted() @ (rest[lower] @ Vector((0,second*(extension-1),0)))
    else:
        a.scale.y=b.scale.y=extension
    update()
    first*=extension
    second*=extension
    length=min(first+second-.00015,max(abs(first-second)+.00015,delta.length))
    along=(first*first-second*second+length*length)/(2*length)
    perpendicular=bend-direction*bend.dot(direction)
    if perpendicular.length < .001:
        perpendicular=direction.cross(Vector((1,0,0)))
    knee=start+direction*along+perpendicular.normalized()*math.sqrt(max(0,first*first-along*along))
    for pb,end in ((a,knee),(b,start+direction*length)):
        q=pb.matrix.to_quaternion()
        aim=(end-pb.head).normalized()
        desired=(q@axes[1]).rotation_difference(aim) @ q
        pb.rotation_quaternion=pb.rotation_quaternion @ q.inverted() @ desired
        bpy.context.view_layer.update()

def apply_pose(name,f,d):
    angles,positions,scales,feet,hands=pose(name,f,d)
    for pb in all_poses:
        r=rest[pb.name].inverted()
        a=angles.get(pb.name,(0,0,0))
        pb.rotation_quaternion = Quaternion(r@axes[2], math.radians(a[2])) @ Quaternion(r@axes[1],math.radians(a[1])) @ Quaternion(r@axes[0],math.radians(a[0]))
        pb.location = r @ positions.get(pb.name,Vector((0,0,0)))
        pb.scale = scales.get(pb.name,(1,1,1))

    update()
    for side in "LR":
        foot=rig.pose.bones["Foot_"+side]
        target=specs[foot.name][0]+feet.get(side,Vector((0,0,0)))
        if name in {"Walk","Run","Happy","Landing","DragHold","Falling","LookAround","IdleSit","Sleep","SleepEnter","WakeUp","StandFromSit","Sit","SitEnter","SmokeBong"}:
            # Keep soles level in world space even when hips tilt forward.
            solve_pair("UpperLeg_"+side,"LowerLeg_"+side,target,Vector((0,-1,0)),stretch_limit=1.22 if name in {"Run","Walk"} else 1)
            q=foot.matrix.to_quaternion()
            foot.rotation_quaternion=foot.rotation_quaternion @ q.inverted() @ rest[foot.name]
        if side in hands:
            goal,weight=hands[side]
            update()
            # Blend the solved pose, not the IK target through the almost
            # straight rest arm. That path can make the pole jump near extension.
            if weight <= 0:
                continue
            upper, lower = "UpperArm_"+side, "LowerArm_"+side
            chain = [rig.pose.bones[upper], rig.pose.bones[lower]]
            initial = [bone.rotation_quaternion.copy() for bone in chain]
            start_location = chain[0].location.copy()
            pole=Vector((.45 if side=="L" else -.45,.38,-.2))
            if name=="SmokeCigarette" and side=="R":
                hand=rig.pose.bones["Hand_R"]
                grip=rig.pose.bones["PropAnchor_R"]
                mouth=rig.pose.bones["PropAnchor_Mouth"].head.copy()
                for _ in range(3):
                    update()
                    target=mouth-(grip.head-hand.head)
                    offset=target-chain[0].head
                    available=(chain[0].bone.length+chain[1].bone.length)*1.24
                    if offset.length>available:
                        shoulder_step=offset.normalized()*min(.045,offset.length-available)
                        parent=chain[0].parent.matrix.to_quaternion()
                        arm_basis=chain[0].parent.bone.matrix_local.to_quaternion().inverted() @ rest[upper]
                        chain[0].location += (parent @ arm_basis).inverted() @ shoulder_step
                    solve_pair(upper,lower,target,pole,stretch_limit=1.27)
            elif name=="SmokeBong" and side=="R":
                draw=pulse(f,157,182,353,375)
                mouth=rig.pose.bones["PropAnchor_Mouth"].head.copy()
                target=goal.lerp(mouth+Vector((-.093,-.055,-.25)),draw)
                offset=target-chain[0].head
                available=(chain[0].bone.length+chain[1].bone.length)*1.20
                if offset.length>available:
                    parent=chain[0].parent.matrix.to_quaternion()
                    aim=chain[0].parent.bone.matrix_local.to_quaternion().inverted() @ rest[upper]
                    shoulder_step=offset.normalized()*min(.07,offset.length-available)
                    chain[0].location+=(parent @ aim).inverted() @ shoulder_step
                solve_pair(upper,lower,target,pole,stretch_limit=1.22)
            else:
                solve_pair(upper,lower,goal,pole)
            chain[0].location=start_location.lerp(chain[0].location,weight)
            for pb, start in zip(chain,initial):
                pb.rotation_quaternion=start.slerp(pb.rotation_quaternion,weight)
                pb.scale.y=1+(pb.scale.y-1)*weight
    update()

rig.animation_data_create()
clips=[]
ground_min={}
# The exported rotations are solved in pose space above. Store rig-space
# targets and poles separately so the IK rig is also editable in Blender.
ik_curves={}
def capture_controls(controls):
    for side,sign in (("L",1),("R",-1)):
        for limb,label in (("Leg","Knee"),("Arm","Elbow")):
            upper=rig.pose.bones[f"Upper{limb}_{side}"]
            lower=rig.pose.bones[f"Lower{limb}_{side}"]
            start, joint, end=upper.head.copy(),lower.head.copy(),lower.tail.copy()
            direction=(end-start).normalized()
            axis=joint-start
            bend=axis-direction*axis.dot(direction)
            if bend.length < 1e-5:
                bend=Vector((0,-1,0)) if limb=="Leg" else Vector((sign,1,0))
            pole=joint+bend.normalized()*.62
            controls.setdefault(f"Empty_{limb}_{side}",[]).append(tuple(end))
            controls.setdefault(f"Empty_{label}_{side}",[]).append(tuple(pole))

for obj in lods: obj.hide_set(True)
bpy.context.preferences.filepaths.save_version = 0

def insert_channel(bag, path, index, values):
    curve = bag.fcurves.new(path, index=index)
    # A full track exists even for a constant property. That gives the runtime
    # a rest value to blend against when the previous Action keyed this bone.
    if max(values)-min(values)<1e-8:
        samples=[(1,values[0]),(len(values),values[-1])]
    else:
        samples=list(enumerate(values,1))
    keys=curve.keyframe_points
    keys.add(len(samples))
    keys.foreach_set("co",[v for sample in samples for v in sample])
    for key in keys: key.interpolation="LINEAR"
    curve.update()

for name,duration in base_clips.items():
    action=bpy.data.actions.new(name)
    action.use_fake_user=True
    action.use_frame_range=True
    action.frame_start,action.frame_end=1,duration+1
    action.use_cyclic=name in loop_names
    slot=action.slots.new(id_type="OBJECT",name=rig.name)
    bag=action.layers.new("Baked 60 fps").strips.new(type="KEYFRAME").channelbags.new(slot)
    minimum=float("inf")
    previous={}
    controls=ik_curves[name]={}
    channels={pb.name:{prop:[] for prop in ("location","rotation_quaternion","scale")} for pb in all_poses}
    for f in range(duration+1):
        phase = 0 if name in loop_names and f==duration else f
        apply_pose(name,phase,duration)
        capture_controls(controls)
        minimum=min(minimum,*[rig.pose.bones["Foot_"+s].head.z-.137 for s in "LR"])
        for pb in all_poses:
            q=pb.rotation_quaternion.copy()
            if pb.name in previous: q.make_compatible(previous[pb.name])
            previous[pb.name]=q
            for prop,values in (("location",tuple(pb.location)),("rotation_quaternion",tuple(q)),("scale",tuple(pb.scale))):
                channels[pb.name][prop].append(values)
    for pb in all_poses:
        for prop,samples in channels[pb.name].items():
            for i,channel in enumerate(zip(*samples)):
                insert_channel(bag,pb.path_from_id(prop),i,channel)
    # Bake visual transforms onto the Action while retaining the authoring
    # constraints. They are inactive during playback to avoid a second solve.
    rig.animation_data.action=action
    rig.animation_data.action_slot=slot
    active(rig)
    result=bpy.ops.nla.bake(frame_start=1,frame_end=duration+1,step=1,
        only_selected=False,visual_keying=True,clear_constraints=False,
        use_current_action=True,bake_types={"POSE"})
    assert result=={"FINISHED"}, (name,result)
    rig.animation_data.action=None
    ground_min[name]=round(minimum,6)
    clips.append((action,slot))
    print("Baked",name,duration,ground_min[name],flush=True)

for action,slot in clips:
    track=rig.animation_data.nla_tracks.new()
    track.name=action.name
    strip=track.strips.new(action.name,1,action)
    strip.action_slot=slot
    track.mute=True

apply_pose("Idle",0,180)
scene.frame_set(1)
def export(filepath, selection, animated):
    bpy.ops.object.select_all(action="DESELECT")
    for obj in selection:
        obj.hide_set(False)
        obj.select_set(True)
    bpy.context.view_layer.objects.active=selection[0]
    bpy.ops.export_scene.gltf(filepath=str(filepath),export_format="GLB",use_selection=True,
                              export_animations=animated,export_animation_mode="ACTIONS",
                              export_anim_single_armature=True,export_force_sampling=True,
                              export_anim_slide_to_zero=True,
                              export_frame_step=1,export_extras=True,export_def_bones=False)

def continuous_rotations(path):
    # A quaternion and its negation encode the same pose. Normalize the
    # representation after exporter reconstruction for engines that nlerp.
    data=bytearray(path.read_bytes())
    doc_len=struct.unpack_from("<I",data,12)[0]
    doc=json.loads(data[20:20+doc_len])
    bin_start=28+doc_len
    visited=set()
    for animation in doc["animations"]:
        for channel in animation["channels"]:
            if channel["target"]["path"]!="rotation": continue
            number=animation["samplers"][channel["sampler"]]["output"]
            if number in visited: continue
            visited.add(number)
            accessor=doc["accessors"][number]
            view=doc["bufferViews"][accessor["bufferView"]]
            start=bin_start+view.get("byteOffset",0)+accessor.get("byteOffset",0)
            previous=None
            for index in range(accessor["count"]):
                offset=start+index*view.get("byteStride",16)
                q=struct.unpack_from("<4f",data,offset)
                if previous and sum(a*b for a,b in zip(previous,q))<0:
                    q=tuple(-value for value in q)
                    struct.pack_into("<4f",data,offset,*q)
                previous=q
    path.write_bytes(data)

assert min(ground_min.values())>=-1e-5,ground_min
assert all(a.frame_start==1 for a,_ in clips)
assert all(t.mute and len(t.strips)==1 for t in rig.animation_data.nla_tracks)
export(OUT/"Bear.glb",[rig,*lods],True)
continuous_rotations(OUT/"Bear.glb")
export(OUT/"Props.glb",props+[c for p in props for c in p.children],False)

# The control Actions stay out of both GLBs. Keyed empties can be edited
# alongside the baked rig by running Preview clip.py and enabling authoring IK.
for name, controls in ik_curves.items():
    duration=base_clips[name]
    for control,values in controls.items():
        obj=bpy.data.objects[control]
        action=bpy.data.actions.new(f"{control} · {name}")
        action.use_frame_range=True
        action.frame_start,action.frame_end=1,duration+1
        action.use_cyclic=name in loop_names
        slot=action.slots.new(id_type="OBJECT",name=control)
        bag=action.layers.new("IK targets 60 fps").strips.new(type="KEYFRAME").channelbags.new(slot)
        for i,col in enumerate(zip(*values)): insert_channel(bag,"location",i,col)
        obj.animation_data_create()
        track=obj.animation_data.nla_tracks.new()
        track.name=name
        strip=track.strips.new(action.name,1,action)
        strip.action_slot=slot
        track.mute=True

# Editable prop tracks. The separate Props.glb remains in its base pose;
# glTF players reproduce these same cue times via demo.js.
fx_collection=bpy.data.collections.new("Smoke · animation tracks")
scene.collection.children.link(fx_collection)
smoke=bpy.data.materials.new("Noisy translucent smoke")
if bpy.app.version < (5,0,0): smoke.use_nodes=True
nodes=smoke.node_tree.nodes
nodes.clear()
out=nodes.new("ShaderNodeOutputMaterial")
# Noise and incidence angle soften the wisps. Avoid tiny volume grids,
# which otherwise dominate acceleration-structure builds even at rest.
transparent=nodes.new("ShaderNodeBsdfTransparent")
wisps=nodes.new("ShaderNodeEmission")
wisps.inputs["Color"].default_value=(.94,.91,1,1)
wisps.inputs["Strength"].default_value=1.6
mix=nodes.new("ShaderNodeMixShader")
texture=nodes.new("ShaderNodeTexCoord")
noise=nodes.new("ShaderNodeTexNoise")
noise.inputs["Scale"].default_value=4.5
noise.inputs["Detail"].default_value=2.2
falloff=nodes.new("ShaderNodeLayerWeight")
falloff.inputs["Blend"].default_value=.31
density=nodes.new("ShaderNodeMath");density.operation="MULTIPLY"
gain=nodes.new("ShaderNodeMath");gain.operation="MULTIPLY";gain.inputs[1].default_value=.48
link=smoke.node_tree.links.new
link(texture.outputs["Generated"],noise.inputs["Vector"])
link(noise.outputs["Fac"],density.inputs[0])
link(falloff.outputs["Facing"],density.inputs[1])
link(density.outputs["Value"],gain.inputs[0])
link(gain.outputs[0],mix.inputs[0])
link(transparent.outputs[0],mix.inputs[1])
link(wisps.outputs[0],mix.inputs[2])
link(mix.outputs[0],out.inputs["Surface"])

def add_prop_track(obj,clip_name,duration,samples):
    action=bpy.data.actions.new(f"{obj.name} · {clip_name}")
    action.use_fake_user=True
    action.use_frame_range=True
    action.frame_start,action.frame_end=1,duration+1
    slot=action.slots.new(id_type="OBJECT",name=obj.name)
    bag=action.layers.new("World anchors").strips.new(type="KEYFRAME").channelbags.new(slot)
    obj.rotation_mode="QUATERNION"
    previous=None
    channels={"location":[], "rotation_quaternion":[], "scale":[]}
    for _,loc,q,size in samples:
        q=q.copy()
        if previous: q.make_compatible(previous)
        previous=q
        channels["location"].append(tuple(loc))
        channels["rotation_quaternion"].append(tuple(q))
        channels["scale"].append((size,size,size))
    for prop,values in channels.items():
        for index,column in enumerate(zip(*values)):
            curve=bag.fcurves.new(prop,index=index)
            curve.keyframe_points.add(len(samples))
            curve.keyframe_points.foreach_set("co",[v for sample,value in zip(samples,column) for v in (sample[0],value)])
            for key in curve.keyframe_points: key.interpolation="LINEAR"
            curve.update()
    obj.animation_data_create()
    track=obj.animation_data.nla_tracks.new()
    track.name=clip_name
    strip=track.strips.new(action.name,1,action)
    strip.action_slot=slot
    track.mute=True

def anchor_pose(name, offset=0):
    pb=rig.pose.bones[name]
    return pb.head.copy(),pb.matrix.to_quaternion() @ Quaternion((1,0,0),offset)

def pose_between(a,b,weight):
    return a[0].lerp(b[0],weight),a[1].slerp(b[1],weight)

def clamped_puff(clip_name,duration,name,start,origin,target,life,radius,phase):
    obj=ellipsoid(name,(0,0,0),(1,1,1),smoke,12)
    for col in list(obj.users_collection): col.objects.unlink(obj)
    fx_collection.objects.link(obj)
    first=start+1
    last=min(duration+1,first+life)
    q=Quaternion((0,0,1),phase)
    keys={1:(origin,0),duration+1:(target,0)}
    if first>1: keys[first-1]=(origin,0)
    keys[first]=(origin,0)
    middle=min(first+life//3,last)
    keys[middle]=(origin.lerp(target,.33),radius)
    tail=min(first+(life*2)//3,last)
    keys[tail]=(origin.lerp(target,.67),radius*1.14)
    keys[last]=(target,0)
    add_prop_track(obj,clip_name,duration,[(f,p,q,scale) for f,(p,scale) in sorted(keys.items())])
    obj.scale=(0,0,0)
    obj["clip"]=clip_name
    obj.visible_shadow=False

def smoke_burst(name,duration,frame,center,life,strength):
    for i in range(12):
        angle=i*2*PI/12
        direction=Vector((math.cos(angle),math.sin(angle),.30+.24*math.cos(3*angle)))
        clamped_puff(name,duration,f"{name} burst {frame} {i:02}",frame,
                     center+direction*.10,center+direction*strength,life,strength*.19,angle)

smoke_burst("PuffAppear",24,0,Vector((0,0,.24)),24,.91)
smoke_burst("PuffVanish",18,0,Vector((0,0,.24)),18,.87)
for at,length in ((30,24),(444,18)):
    smoke_burst("SmokeBong",480,at,Vector((0,-.95,.36)),length,.55)

for clip_name, subjects in (("SmokeCigarette",[cig,lighter]),("SmokeBong",[table,bong,lighter])):
    duration=base_clips[clip_name]
    action=bpy.data.actions[clip_name]
    rig.animation_data.action=action
    rig.animation_data.action_slot=action.slots[0]
    samples={obj.name:[] for obj in subjects}
    volumes=[]
    breath_frames=[192,237,282,327] if clip_name=="SmokeCigarette" else [192,252,312]
    for f in range(duration+1):
        scene.frame_set(f+1)
        right=anchor_pose("PropAnchor_R",PI)
        mouth=anchor_pose("PropAnchor_Mouth",PI)
        left=anchor_pose("PropAnchor_L")
        face=mouth[0]
        if clip_name=="SmokeCigarette":
            cigar_pose=pose_between(right,mouth,smooth(84,90,f))
            cigar_scale=smooth(30,42,f)*(1-smooth(330,345,f))
            lighter_scale=smooth(90,106,f)*(1-smooth(157,179,f))
            samples[cig.name].append((f+1,*cigar_pose,max(.001,cigar_scale)))
            samples[lighter.name].append((f+1,*left,max(.001,lighter_scale)))
            if 150<=f<=330 and (f-150)%9==0:
                tip=cigar_pose[0]+cigar_pose[1]@Vector((0,-.183,0))
                volumes.append((f,tip,tip+Vector((.075,-.09,.39)),46,.072,0))
        else:
            stage_loc=Vector((0,-.95,0))
            show=smooth(30,44,f)*(1-.10*smooth(44,54,f))*(1-smooth(444,462,f))
            tray=(stage_loc+Vector((.085,-.025,.52))*show,Quaternion())
            home_lighter=(stage_loc+Vector((-.14,-.06,.52))*show,Quaternion())
            draw=pulse(f,157,182,353,375)
            face=face+Vector((0,0,.39))
            left=(left[0]+Vector((0,0,.39)),left[1])
            held_pos=(right[0]+Vector((0,-.055,.335))).lerp(face+Vector((0,-.075,-.315)),draw)
            held=(held_pos,Quaternion((1,0,0),.16*draw))
            bong_pose=pose_between(tray,held,smooth(67,90,f)*(1-smooth(372,420,f)))
            lamp_pose=pose_between(home_lighter,left,smooth(96,120,f)*(1-smooth(156,179,f)))
            samples[table.name].append((f+1,stage_loc,Quaternion(),max(.001,show)))
            samples[bong.name].append((f+1,*bong_pose,max(.001,show)))
            samples[lighter.name].append((f+1,*lamp_pose,max(.001,show*(1-smooth(165,180,f)))))
            if 150<=f<=360 and (f-150)%9==0:
                bowl=bong_pose[0]+bong_pose[1]@Vector((.091,-.025,.203))
                volumes.append((f,bowl,bowl+Vector((.10,-.1,.49)),55,.112,0))
        if f in {mark+delta for mark in breath_frames for delta in (0,5,11)}:
            dense=clip_name=="SmokeBong"
            for j in range(5 if dense else 3):
                angle=2*PI*j/(5 if dense else 3)
                offset=Vector((.047*math.cos(angle),-.024,.04*math.sin(angle)))
                target=face+Vector((.17*math.cos(angle),-.47 if dense else -.34,.37+.16*math.sin(angle)))
                volumes.append((f+j,face+offset,target,65 if dense else 54,.16 if dense else .105,angle))
    for obj in subjects:
        add_prop_track(obj,clip_name,duration,samples[obj.name])
    for n,(f,start,end,life,radius,spin) in enumerate(volumes,1):
        clamped_puff(clip_name,duration,f"{clip_name} smoke {n:02}",f,start,end,life,radius,spin)
rig.animation_data.action=None
apply_pose("Idle",0,180)
scene.frame_set(1)
bpy.data.texts.new("Preview clip.py").write(
    '# Set CLIP and choose Run Script. Matching rig, smoke and prop tracks are enabled together.\n'
    'import bpy\nCLIP = "SmokeBong"\n'
    'for obj in bpy.context.scene.objects:\n'
    '    if "clip" in obj:\n'
    '        obj.hide_render = obj["clip"] != CLIP\n'
    '        obj.hide_set(obj.hide_render)\n'
    '        if obj.hide_render: obj.scale=(0,0,0)\n'
    '    ad = obj.animation_data\n'
    '    if ad and ad.nla_tracks:\n'
    '        ad.action = None\n'
    '        for track in ad.nla_tracks:\n'
    '            track.mute = track.name != CLIP\n'
    'scene=bpy.context.scene\n'
    'rig=bpy.data.objects["BearRig"]\n'
        'if CLIP in ("PuffAppear","PuffVanish"):\n'
    '    for bone in rig.pose.bones: bone.matrix_basis.identity()\n'
    'scene.frame_end=int(bpy.data.actions[CLIP].frame_end)\n'
    'seated = CLIP in ("IdleSit","SmokeBong","Sleep","SleepEnter","WakeUp")\n'
    'rig.location.z=.39 if seated else 0\n'
    'with_puff = seated or CLIP in ("PuffAppear","PuffVanish")\n'
    'bpy.data.objects["Puff"].location=(0,0,0) if with_puff else (3,.1,0)\n'
    'if seated: bpy.data.objects["Puff"].scale=(1,1,1)\n'
    'for name in ("Puff","Cigarette","Lighter","Table","Bong"):\n'
    '    obj=bpy.data.objects[name]\n'
    '    visible = with_puff if name=="Puff" else (CLIP=="SmokeBong" and name!="Cigarette") or (CLIP=="SmokeCigarette" and name in ("Cigarette","Lighter"))\n'
    '    for child in obj.children:\n'
    '        child.hide_render=not visible\n'
    '        child.hide_set(not visible)\n'
    'scene.frame_set(1)\n'
)

# Editable scene: source subdivisions are kept separate from the optimized
# tessellation already exported to glTF. Shared skeleton, three detail levels.
for level, obj in enumerate(lods):
    subdivision = obj.modifiers.new("Plush subdivision", "SUBSURF")
    subdivision.levels = subdivision.render_levels = 2-level
    if level:
        obj.hide_set(True)
        obj.hide_render = True

# The isolated Blender prop has its own independent NLA clips. The web
# version uses the same timing and emits pooled sprites around the cushion.
for name,keys in (("PuffAppear",[(1,0),(15,1.2),(25,1)]),
                  ("PuffVanish",[(1,1),(5,1.15),(19,0)])):
    puff.animation_data_create()
    action=bpy.data.actions.new(name)
    action.use_fake_user=True
    action.use_frame_range=True
    action.frame_start,action.frame_end=1,keys[-1][0]
    puff.animation_data.action=action
    for frame,scale in keys:
        puff.scale=(scale,scale,scale)
        puff.keyframe_insert("scale",frame=frame)
    slot=puff.animation_data.action_slot
    puff.animation_data.action=None
    track=puff.animation_data.nla_tracks.new()
    track.name=name
    strip=track.strips.new(name,1,action)
    strip.action_slot=slot
    track.mute=True
puff.scale=(1,1,1)

# Separate props are visible to the modeler and arranged as a palette.
for obj,loc in zip(props,((3.0,.1,0),(3.95,.25,.07),(4.2,.25,0),(4.4,.25,0),(3.95,1.1,0))):
    obj.location=loc
stage=bpy.data.collections.new("Studio · preview only")
scene.collection.children.link(stage)
def studio(obj):
    for col in list(obj.users_collection): col.objects.unlink(obj)
    stage.objects.link(obj)
    return obj

bpy.ops.mesh.primitive_plane_add(size=200, location=(0,0,-.013))
floor=studio(bpy.context.object)
floor.name="Preview floor"
floor.data.materials.append(material("Lilac backdrop",(.41,.34,.54),.86))
world=bpy.data.worlds.new("Lilac studio ambient")
if bpy.app.version < (5,0,0): world.use_nodes=True
world.node_tree.nodes["Background"].inputs["Color"].default_value=(.51,.45,.65,1)
world.node_tree.nodes["Background"].inputs["Strength"].default_value=.35
scene.world=world
def aim(obj,target):
    obj.rotation_euler=(Vector(target)-obj.location).to_track_quat("-Z","Y").to_euler()
for name,loc,power,color,size in [
    ("Softbox key",(2.3,-4.5,4.6),610,(1,.79,.64),3.7),
    ("Lilac rim",(-3.3,1.7,3.8),460,(.72,.68,1),2.6),
    ("Warm fill",(-3.5,-4,2.1),155,(1,.83,.76),3.4),
]:
    data=bpy.data.lights.new(name,"AREA")
    data.energy,data.color,data.shape,data.size=power,color,"DISK",size
    obj=bpy.data.objects.new(name,data);stage.objects.link(obj);obj.location=loc;aim(obj,(0,0,1.04))
camera=bpy.data.objects.new("Portrait camera",bpy.data.cameras.new("Portrait camera"))
stage.objects.link(camera);camera.location=(2.65,-6.8,2.58);camera.data.lens=57
aim(camera,(.095,0,1.05));scene.camera=camera
scene.render.resolution_x,scene.render.resolution_y,scene.render.resolution_percentage=1000,800,100
scene.render.engine="CYCLES"
scene.cycles.samples=24
scene.cycles.use_denoising=True
scene.cycles.device="CPU"
scene.view_settings.view_transform="AgX"
for screen in bpy.data.screens:
    for area in screen.areas:
        if area.type=="VIEW_3D":
            space=area.spaces.active
            space.region_3d.view_distance=5.8
            space.region_3d.view_location=(.22,0,1.06)
            space.region_3d.view_rotation=camera.rotation_euler.to_quaternion()
            space.shading.color_type="MATERIAL"
active(rig)
scene["Units"]="Blender Z-up / glTF Y-up, +Z forward after export"
scene["Timing"]="Frames 1 through N+1 inclusive, duration N / 60 seconds"
scene["Playback"]="Unmute exactly one NLA track. Baked Actions are independent. IK properties enable the optional authoring controls."
bpy.ops.wm.save_as_mainfile(filepath=str(OUT/"Chibi Bear.blend"))
(OUT/"clips.json").write_text(json.dumps({
    "fps":FPS,"durationFrames":base_clips,"loops":sorted(loop_names),"layers":layers,
    "bakedFootClearance":ground_min,
    "transitions":{"SitEnter":"IdleSit","SleepEnter":"Sleep","WakeUp":"IdleSit","StandFromSit":"Idle"},
},indent=2))
