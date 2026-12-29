import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from pet_studio import setup, bone, oval, sides, face, finish, sin, cos

from pet_studio import b, material, pi

def sail(joint,side):
    from pet_studio import parts
    # Scalloped trailing edge, camber and a warm gradient into the wing tips.
    verts,colors,quads=[],[],[]
    for i in range(37):
        t=i/36
        for j in range(11):
            v=j/10
            x=.52+.57*t+v*(.045+.32*t)
            top=1.05+.61*t+.103*sin(pi*t)
            bottom=.708+.49*t+.128*abs(sin(3*pi*t))**.61
            verts.append((side*x,.28-.095*sin(pi*v)*abs(sin(3*pi*t)),top*(1-v)+bottom*v))
            colors.append((.29+.71*v,.12+.84*v*v,.26+.5*v,1))
            a=i*11+j
            if i*j: quads.append((a-12,a-11,a,a-1))
    mesh=b.data.meshes.new('Wing membrane')
    mesh.from_pydata(verts,[],quads)
    wash=mesh.color_attributes.new(name='Wash',type='BYTE_COLOR',domain='POINT')
    for d,c in zip(wash.data,colors): d.color=c
    obj=b.data.objects.new('Sail',mesh)
    b.context.collection.objects.link(obj)
    mesh.materials.append(material('FF5918'))
    obj.vertex_groups.new(name=joint).add(list(range(len(verts))),1,'REPLACE')
    parts['Coat'].append(obj)
    for i in range(4):
        t=i/3
        dx=.045+.32*t
        dz=.342+.12*t+.103*sin(pi*t)
        import math
        oval(joint,'514459',(side*(.52+.57*t+dx/2),.251,.879+.55*t+.052*sin(pi*t)),
             (.034,.04,.034+math.hypot(dx,dz)/2),-side*math.atan2(dx,dz),12,taper=-.44)
    oval(joint,'63527B',(side*.807,.26,1.393),(.068,.073,.486),side*.75,18,taper=.32)
    oval(joint,'FFCB7A',(side*1.092,.262,1.669),(.054,.058,.127),side*.337,14,taper=.66)

setup('Ember',dict(BodyCoat='393457',Ink='211B24',Glint='FFFFFF',Fire='FF5008'))
oval('spine','BodyCoat',(0,0,.8),(.65,.555,.724),n=32,taper=.13)
for i in range(5):
    oval('spine','FFC273',(0,-.356-.048*sin(i*.88),.403+.157*i),(.471-.028*(i-2)**2,.22,.181),n=20)
oval('head','BodyCoat',(0,-.09,1.58),(.76,.603,.606),n=36)
oval('head','63527B',(0,-.57,1.382),(.407,.254,.223),n=24,power=.84)
face(.382,-.63,1.662,.143,-.821,1.324)
for s,k in sides:
    oval('ear_'+k,'FFC273',(s*.443,-.023,2.117),(.133,.123,.304),s*.39,18,taper=.6)
    oval('head','Ink',(s*.143,-.806,1.462),(.038,.024,.027))
    oval('arm_'+k,'BodyCoat',(s*.574,-.251,.786),(.135,.184,.307),s*.18,16)
    oval('foot_'+k,'BodyCoat',(s*.347,-.126,.19),(.231,.34,.19),n=18)
    for i in range(3):
        oval('foot_'+k,'FFC273',(s*.347+(i-1)*.106,-.446,.147),(.046,.036,.088),n=10,pitch=1.3,taper=.39)
        oval('head','63527B',(s*(.12+i*.068),-.599+.019*i,1.904-.032*i),(.036,.024,.042),n=10)
    wing='wing'+k
    tip='tip'+k
    bone(wing,(s*.4,.26,1),'chest')
    bone(tip,(s*.916,.26,1.363),wing)
    sail(tip,s)
    oval('head','645468',(s*.392,-.536,1.891),(.158,.046,.048),s*.32,n=16)
    for i in range(3):
        oval('head','FFB959',(s*(.45+.054*i),-.576+.042*i,1.488+.032*(i%2)),(.018,.022,.021),n=8)
        oval('ear_'+k,'99735B',(s*(.402+.023*i),-.024,2.035+.058*i),(.181-.018*i,.167-.018*i,.024),s*.39,n=14)
    oval('head','52485E',(s*.654,-.07,1.853),(.115,.087,.266),s*1.02,16,taper=.56)
    oval('head','E85A31',(s*.704,-.136,1.88),(.054,.033,.179),s*1.02,14,taper=.5)
for i in range(4):
    oval('head','DB3920' if i else 'FF7400',(0,-.459+.165*i,2.037+.042*i),(.098,.132,.157+.018*i),n=16,taper=.63,pitch=-.49)
bone('tail2',(.352,.715,.374),'tail')
bone('tail3',(.819,.739,.443),'tail2')
for i,p in enumerate([(.192,.566,.384),(.573,.733,.394),(.979,.74,.513)]):
    joint=['tail','tail2','tail3'][i]
    oval(joint,'BodyCoat',p,(.34,.235-.046*i,.208-.033*i),-.18*i,18)
    oval(joint,'63527B',(p[0],p[1],p[2]+.187),(.093,.066,.132),.28,taper=.6)
oval('tail3','Fire',(1.211,.734,.748),(.133,.124,.247),.43,18,taper=.55)
oval('tail3','FFDA38',(1.24,.636,.758),(.075,.054,.143),.26,taper=.54)

# Veins track the curvature of each scallop, attached to its wing tip.
for side,k in sides:
    for i in range(3):
        t=(i+.5)/3
        top=1.05+.61*t+.103*sin(pi*t)
        bottom=.836+.49*t
        for j in range(5):
            v=.29+.122*j
            pos=(side*(.52+.57*t+v*(.045+.32*t)),.267-.095*sin(pi*v),top*(1-v)+bottom*v)
            r=.017-.002*j
            oval('tip'+k,'Fire',pos,(r,.014,r*1.53),-side*.5,8)
    for i in range(3):
        oval('arm_'+k,'FFB44B',(side*(.52+.065*i),-.403,.653+.013*i),(.026,.029,.071),side*.17,10,taper=-.44)
    for i in range(3):
        oval('head','E97628',(side*(.067+.091*i),-.568+.019*i,1.96-.034*i),(.029,.025,.05),side*.46,10,taper=.49)

def animate(j,name,a,u):
    for s,k in sides:
        j['wing'+k].rotation_euler.y=s*(-.64*u if name=='Wing_Stretch' else (.35 if name=='Sleep' else sin(2*a)*(.358 if name=='Run' else .064)))
        j['tip'+k].rotation_euler.z=s*(.45*u if name=='Wing_Stretch' else .061*sin(a))
    for i,key in enumerate(['tail','tail2','tail3']):
        j[key].rotation_euler.z=-.92 if name=='Sleep' else .126*sin(a+.7*i)
    if name=='Sneeze_Spark':
        j['head'].rotation_euler.x=-.29*u+.89*u**14
        j['jaw'].scale.z=1+2*u**9
        j['hips'].location.y=.141*u**12
finish(dict(Wing_Stretch=126,Sneeze_Spark=81),animate)
