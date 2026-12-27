"""Blender background audit of all deformation frames, IK controls and UV triangles."""
import json
from pathlib import Path
import bpy
import numpy as np

def verify_uv(obj):
    """Reject positive-area intersections, but allow shared edges and vertices."""
    mesh=obj.data
    mesh.calc_loop_triangles()
    uv=np.empty(len(mesh.loops)*2,np.float32)
    mesh.uv_layers.active.data.foreach_get("uv",uv)
    uv=uv.reshape(-1,2).astype(np.float64)
    assert np.isfinite(uv).all() and uv.min()>=0 and uv.max()<=1
    indices=np.empty(len(mesh.loop_triangles)*3,np.int32)
    mesh.loop_triangles.foreach_get("loops",indices)
    tris=uv[indices.reshape(-1,3)]
    grid=obj["uv_grid"]
    tiles=np.floor(tris*grid).astype(int)
    assert (tiles==tiles[:,:1,:]).all(), obj.name
    assert len(np.unique(tiles[:,0,:],axis=0))==obj["islands"]
    edges=np.roll(tris,1,1)-tris
    normals=np.stack((-edges[:,:,1],edges[:,:,0]),axis=-1)
    lengths=np.linalg.norm(normals,axis=-1,keepdims=True)
    assert (lengths>1e-10).all(),obj.name
    normals/=lengths
    lower,upper=tris.min(axis=1),tris.max(axis=1)
    buckets={}
    for i,(lo,hi) in enumerate(zip((lower*160).astype(int),(upper*160).astype(int))):
        for x in range(lo[0],hi[0]+1):
            for y in range(lo[1],hi[1]+1):
                buckets.setdefault((x,y),[]).append(i)
    tests=set()
    for bucket in buckets.values():
        for j,b in enumerate(bucket):
            for a in bucket[:j]:
                tests.add((a,b))
    tests=list(tests)
    for k in range(0,len(tests),16384):
        a,b=np.array(tests[k:k+16384]).T
        keep=(np.minimum(upper[a],upper[b])-np.maximum(lower[a],lower[b])>1e-8).all(axis=1)
        a,b=a[keep],b[keep]
        axes=np.concatenate((normals[a],normals[b]),axis=1)
        pa=axes@tris[a].transpose(0,2,1)
        pb=axes@tris[b].transpose(0,2,1)
        overlap=(np.minimum(pa.max(2),pb.max(2))-np.maximum(pa.min(2),pb.min(2))>1e-8).all(1)
        assert not overlap.any(),(obj.name,a[overlap][:6],b[overlap][:6])
    print("UV",obj.name,len(tris),"triangles,",obj["islands"],"padded tiles",flush=True)

scene=bpy.context.scene
manifest=json.loads(Path(bpy.data.filepath).with_name("clips.json").read_text())
rig=bpy.data.objects["BearRig"]
assert scene.render.fps==60 and scene.render.fps_base==1
expected=manifest["durationFrames"]
assert all(a.frame_range[0]==1 for a in bpy.data.actions)
for obj in scene.objects:
    if obj.animation_data:
        assert all(t.mute and len(t.strips)==1 and t.strips[0].frame_start==1
                   for t in obj.animation_data.nla_tracks),obj.name
assert {t.name for t in rig.animation_data.nla_tracks}==set(expected)
assert all(bpy.data.actions[n].frame_range[:]==(1,1+d) for n,d in expected.items())
for side in "LR":
    for limb,pole in (("Leg","Knee"),("Arm","Elbow")):
        bone=rig.pose.bones[f"Lower{limb}_{side}"]
        ik,=[c for c in bone.constraints if c.type=="IK" and c.chain_count==2]
        assert ik.target.name==f"Empty_{limb}_{side}" and ik.pole_target.name==f"Empty_{pole}_{side}"
        for target in (ik.target,ik.pole_target):
            assert set(t.name for t in target.animation_data.nla_tracks)==set(expected)
lods=[bpy.data.objects[f"Bear_LOD{i}"] for i in range(3)]
buffers=[]
for i,obj in enumerate(lods):
    subdivision=obj.modifiers["Plush subdivision"]
    assert subdivision.levels==subdivision.render_levels==2-i
    assert all(abs(sum(g.weight for g in vertex.groups)-1)<1e-4 for vertex in obj.data.vertices)
    assert any(len(v.groups)>1 for v in obj.data.vertices)
    verify_uv(obj)
    # Inspect the exact topology exported to glTF. Additional subdivisions
    # are kept for the Blender artist and never written by this test.
    subdivision.show_viewport=False
    obj.hide_set(False)
    buffers.append(np.empty(len(obj.data.vertices)*3,np.float32))
for name in "Puff Cigarette Lighter Bong Table".split():
    assert bpy.data.objects[name].parent is None
for name,length in (("PuffAppear",24),("PuffVanish",18)):
    assert bpy.data.actions[name].frame_range[:]==(1,length+1)

clearance={}
max_distance=0
min_foot=99
for name,frames in expected.items():
    action=bpy.data.actions[name]
    rig.animation_data.action=action
    rig.animation_data.action_slot=action.slots[0]
    minimum=np.full(3,np.inf)
    for frame in range(1,frames+2):
        scene.frame_set(frame)
        depsgraph=bpy.context.evaluated_depsgraph_get()
        min_foot=min(min_foot,*(rig.pose.bones["Foot_"+s].head.z for s in "LR"))
        for i,(obj,values) in enumerate(zip(lods,buffers)):
            obj.evaluated_get(depsgraph).data.vertices.foreach_get("co",values)
            assert np.isfinite(values).all(), (name,i,frame)
            minimum[i]=min(minimum[i],values[2::3].min())
            max_distance=max(max_distance,abs(values).max())
    clearance[name]=np.round(minimum,6).tolist()
report={"vertices":[len(l.data.vertices) for l in lods],"poseSamples":sum(expected.values())+len(expected),
        "minMeshZ":clearance,"minFoot":min_foot,"maxCoordinate":float(max_distance)}
print(json.dumps(report,indent=2))
assert max_distance < 2.7
assert min_foot>=.137
assert all(min(v)>=-1e-5 for v in clearance.values()), {n:v for n,v in clearance.items() if min(v)<-1e-5}
print("PASS: Blender rig, weights, disjoint UVs, all LODs, isolated muted NLA, every deformation frame")
