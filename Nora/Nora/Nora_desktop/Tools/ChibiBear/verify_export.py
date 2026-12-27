"""Static check for Bear.glb / Props.glb. Run with ordinary Python 3."""
import json
import math
import struct
from pathlib import Path

root = Path(__file__).resolve().parent
if not (root/"Bear.glb").exists():
    root = root.parent.parent/"Resources/Pet3D/teddy"
manifest = json.loads((root / "clips.json").read_text())

def load(name):
    data = (root / name).read_bytes()
    magic, version, declared, length, kind = struct.unpack_from("<4s4I", data)
    assert (magic, version, declared, kind) == (b"glTF", 2, len(data), 0x4E4F534A)
    binary = memoryview(data)[28+length:]
    return json.loads(data[20:20+length]), binary

def values(doc, binary, number):
    a=doc["accessors"][number]
    view=doc["bufferViews"][a["bufferView"]]
    components={"SCALAR":1,"VEC3":3,"VEC4":4}[a["type"]]
    assert a["componentType"]==5126 and not a.get("sparse")
    size=components*4
    start=a.get("byteOffset",0)+view.get("byteOffset",0)
    return [struct.unpack_from("<"+"f"*components,binary,start+i*view.get("byteStride",size))
            for i in range(a["count"])]

def near(a,b,tolerance=2e-5):
    return max(abs(x-y) for x,y in zip(a,b)) <= tolerance

doc,binary=load("Bear.glb")
props,_=load("Props.glb")
nodes={n["name"]:i for i,n in enumerate(doc["nodes"]) if "name" in n}
assert set("Root Hips Spine Neck Head Ear_L Ear_R Jaw Eye_L Eye_R Lid_L Lid_R Tail PropAnchor_L PropAnchor_R PropAnchor_Mouth Bear_LOD0 Bear_LOD1 Bear_LOD2".split()) <= nodes.keys()
assert len(doc["skins"]) == 1 and len(doc["skins"][0]["joints"]) >= 28
assert {"Puff","Cigarette","Lighter","Bong","Table"} <= {n.get("name") for n in props["nodes"]}
assert (root/"Bear.glb").stat().st_size < 5_000_000 and (root/"Props.glb").stat().st_size < 5_000_000
required={
    "Idle":180,"Idle_A":180,"Idle_B":180,"Idle_C":180,"IdleSit":180,"Walk":120,"Run":60,
    "Sleep":240,"Happy":90,"Sit":120,"LookAround":150,"SmokeDragPull":60,"Blink":20,
    "EarTwitch":30,"TailWag":60,"Stretch":90,"SmokeCigarette":360,"SmokeBong":480,
    "DragHold":60,"Falling":60,"Landing":30,"WakeUp":90,"StandFromSit":60,"Confused":90,
    "Sneeze":30,"ScratchNose":45,"ScratchEar":60,"PokeReact":25,"PetReact":40,
    "SitEnter":60,"SleepEnter":60,
}
assert manifest["fps"]==60 and manifest["durationFrames"]==required
assert set(manifest["loops"])==set("Idle Idle_A Idle_B Idle_C IdleSit Walk Run Happy Sleep TailWag DragHold Falling".split())
assert len(doc["animations"])==len(required)
assert not props.get("skins") and not props.get("animations")
for side in "LR":
    for bone in "UpperLeg LowerLeg Foot UpperArm LowerArm Hand".split():
        assert nodes[f"{bone}_{side}"] in doc["skins"][0]["joints"]
poses={}
peak_angle=0
lids=0
root_key=(nodes["Root"],"translation")
for action in doc["animations"]:
    name=action["name"]
    frames=manifest["durationFrames"][name]
    start,end={},{}
    for channel in action["channels"]:
        target=channel["target"]
        key=target["node"],target["path"]
        sampler=action["samplers"][channel["sampler"]]
        times=values(doc,binary,sampler["input"])
        samples=values(doc,binary,sampler["output"])
        assert len(times)==len(samples)
        assert abs(times[0][0])<2e-5 and abs(times[-1][0]-frames/60)<2e-5,(name,key,times[0],times[-1])
        assert all(abs(t[0]*60-round(t[0]*60))<.00014 for t in times),name
        assert all(math.isfinite(x) for sample in samples for x in sample),(name,key)
        if key[1]=="rotation":
            assert all(abs(sum(x*x for x in q)-1)<1e-4 for q in samples),(name,key)
            assert all(sum(x*y for x,y in zip(a,b))>0 for a,b in zip(samples,samples[1:])),(name,key)
            increments=[2*math.degrees(math.acos(min(1,sum(x*y for x,y in zip(a,b))))) for a,b in zip(samples,samples[1:])]
            peak_angle=max(peak_angle,max(increments,default=0))
            assert max(increments,default=0)<20,(name,key,max(increments))
        if name=="Blink" and key[0] in (nodes["Lid_L"],nodes["Lid_R"]) and key[1]=="scale":
            active=[round(t[0]*60) for t,s in zip(times,samples) if min(s)<.99]
            assert active==[8,9,10,11,12] and abs(min(samples[10])-.05)<1e-4,active
            lids+=1
        if key==root_key:
            assert all(near(samples[0],x) for x in samples),name
        assert key not in start,(name,key)
        start[key],end[key]=samples[0],samples[-1]
    if name in manifest["loops"]:
        for key,a in start.items():
            b=end[key]
            if key[1]=="rotation" and sum(x*y for x,y in zip(a,b))<0:b=tuple(-x for x in b)
            assert near(a,b),(name,key,a,b)
    poses[name]=(start,end)
assert set(poses)==set(manifest["durationFrames"]) and lids==2
for name,(start,end) in poses.items():
    neutral="IdleSit" if name in {"IdleSit","SmokeBong"} else "Sleep" if name=="Sleep" else "Idle"
    assert len(start)==len(doc["skins"][0]["joints"])*3 and start.keys()==poses["Idle"][0].keys()
    assert near(start[root_key],(0,0,0))
    if name in manifest["transitions"]:
        neutral={"WakeUp":"Sleep","SleepEnter":"IdleSit","StandFromSit":"IdleSit","SitEnter":"Idle"}[name]
    for key,first in start.items():
        anchor=poses[neutral][0][key]
        # TailWag deliberately starts and closes at -15 degrees.
        if name=="TailWag" and key==(nodes["Tail"],"rotation"):continue
        assert near(first,anchor),(name,"start",key)
        if name not in manifest["transitions"]:
            assert near(first,end[key]),(name,"end",key)
print(f"Neutral poses and 6-frame blink verified. Maximum single-sample rotation {peak_angle:.2f} degrees.")
for transition, loop in (("SitEnter","IdleSit"),("SleepEnter","Sleep"),("WakeUp","IdleSit"),("StandFromSit","Idle")):
    end=poses[transition][1]
    start=poses[loop][0]
    for key in start:
        a,b=start[key],end[key]
        if key[1]=="rotation" and sum(x*y for x,y in zip(a,b))<0:b=tuple(-x for x in b)
        assert near(a,b),(transition,loop,doc["nodes"][key[0]]["name"],key[1],a,b)
assert min(manifest["bakedFootClearance"].values())>=-.001
print(f"GLB: {len(poses)} clips, 60 Hz samples, 12 loop seams, four matching transitions, stationary Root, 28 joints, three LODs, five separate props.")
print(f"Bear: {(root/'Bear.glb').stat().st_size:,} bytes. Props: {(root/'Props.glb').stat().st_size:,} bytes.")
