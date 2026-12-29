import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from pet_studio import setup, bone, oval, sides, face, finish, sin, cos

setup('Neya',dict(BodyCoat='FF83A4',Ink='2B2430',Glint='FFFFFF',Fin='FFD0B6'))
oval('spine','BodyCoat',(0,0,.8),(.61,.55,.72),n=32,taper=.13)
oval('spine','FFD0B6',(0,-.27,.77),(.47,.33,.57),n=28)
oval('head','BodyCoat',(0,-.1,1.58),(.9,.65,.585),n=40,power=.91)
face(.424,-.665,1.59,.138,-.758,1.443)
for s,k in sides:
    for i in range(4):
        oval('head','D95880',(s*(.485+.046*i),-.627+.028*i,1.388+.018*(i%2)),(.014,.019,.027),.37,10)
    oval('head','B82761',(s*.427,-.622,1.846),(.082,.017,.022),s*.22)
    for i in range(3):
        oval('head','FFEFCA',(s*(.085+.113*i),-.617+.013*i,1.943-.031*i),(.026,.019,.048),s*.32,12,taper=-.5)
    for i in range(5):
        oval('spine','FFDBBA',(s*(.19+.051*i),-.515+.019*i,1.048-.049*i),(.021,.017,.021),n=8)
    for i in range(3):
        oval('head','FFE6DA',(s*(.17+.065*i),-.743+.015*i,1.64+.044*(i%2)),(.017,.014,.017),n=8)
    oval('arm_'+k,'BodyCoat',(s*.52,-.213,.78),(.137,.157,.29),-s*.42,16)
    oval('foot_'+k,'BodyCoat',(s*.32,-.1,.19),(.201,.268,.156),n=16)
    for i in range(3):
        oval('foot_'+k,'FFD0B6',(s*.32+(i-1)*.094,-.3,.145),(.06,.143,.065),n=10)
        oval('arm_'+k,'FFD0B6',(s*.63+(i-1)*.064,-.293,.544),(.043,.061,.099),-s*.29)
    for i in range(3):
        parent='ear_'+k if i==0 else 'gill'+str(i)+k
        base=(s*.684,.036,1.89-i*.239)
        if i: bone(parent,base,'head')
        angle=s*(.53+i*.78)
        def plume(d,w):
            return (base[0]+sin(angle)*d+cos(angle)*w,.036,base[2]+cos(angle)*d-sin(angle)*w)
        oval(parent,'E81A68',plume(.219,0),(.061,.074,.333),angle,14,taper=.29)
        for t in [-1,1]:
            for f in range(5):
                oval(parent,'FF498A' if f%2 else 'E81A68',plume(.14+.083*f,.067*t),
                    (.047,.041,.174-.011*f),angle+t*(.84-.087*f),10,taper=.58)
                if f%2==0:
                    oval(parent,'FFAB86',plume(.222+.082*f,.118*t),(.025,.038,.058),angle+t*.67,8,taper=.55)
bone('tail2',(.23,.82,.39),'tail')
bone('tail3',(.68,1.07,.42),'tail2')
for i,p in enumerate([(.13,.684,.39),(.463,.951,.393),(.84,1.05,.45)]):
    joint=['tail','tail2','tail3'][i]
    oval(joint,'BodyCoat',p,(.35,.253-.043*i,.22-.04*i),n=20)
    oval(joint,'Fin',(p[0],p[1],p[2]+.086),(.47,.069,.334-.035*i),-.32,20)

# Opalescent gill shafts and a fan of gold dots along the caudal fin.
for side,k in sides:
    for i in range(3):
        parent='ear_'+k if not i else 'gill'+str(i)+k
        a=side*(.53+i*.78)
        for t in range(5):
            d=.204+.069*t
            r=.026-.002*t
            oval(parent,'FFF0A3',(side*.684+sin(a)*d,-.04+.006*t,1.89-i*.239+cos(a)*d),(r,.014,r),n=8)
for j in range(9):
    a=(j-4)*.31
    oval('tail3','FFF2AB',(.84+.398*sin(a),1,.528+.211*cos(a)+.11*sin(a)),(.021,.017,.024),n=8)

def animate(j,name,a,u):
    swim=name in ['Walk','Run']
    if name=='Idle': j['hips'].location.z=.066*u
    if name=='Run': j['hips'].rotation_euler.x=.49
    for i,key in enumerate(['tail','tail2','tail3']):
        j[key].rotation_euler.z=-.66 if name=='Sleep' else (.36 if swim else .1)*sin(a-i*.64)
    for s,k in sides:
        for i,key in enumerate(['ear_'+k,'gill1'+k,'gill2'+k]):
            j[key].rotation_euler.y=s*(.31 if name=='Sleep' else (.55*(i-1)*u if name=='Gill_Flare' else .093*sin(a+i)))
finish(dict(Gill_Flare=96),animate)
