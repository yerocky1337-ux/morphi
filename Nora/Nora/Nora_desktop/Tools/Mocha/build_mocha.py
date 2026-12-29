import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from pet_studio import setup, bone, oval, sides, face, finish, sin, cos

setup('Mocha',dict(BodyCoat='D88139',Ink='33211D',Nose='3B2B22',Glint='FFFFFF'))
oval('spine','BodyCoat',(0,0,.79),(.7,.57,.72),n=32,taper=.19)
oval('spine','FFE2A3',(0,-.28,.68),(.52,.36,.53),n=40)
oval('head','BodyCoat',(0,-.09,1.58),(.74,.59,.56),n=40,power=.83)
oval('head','F3B464',(0,-.58,1.43),(.414,.276,.296),n=24,power=.68)
oval('head','Nose',(0,-.838,1.53),(.196,.055,.091),n=20,power=.74)
oval('tail','BodyCoat',(0,.55,.49),(.13,.129,.124))
face(.406,-.635,1.636,.094,-.859,1.335)
for s,k in sides:
    oval('ear_'+k,'885439',(s*.52,-.08,2),(.151,.097,.18),s*.39,18)
    oval('ear_'+k,'E5A58B',(s*.526,-.144,2),(.099,.051,.117),s*.39)
    oval('arm_'+k,'BodyCoat',(s*.56,-.334,.79),(.174,.169,.347),s*.27,18)
    oval('foot_'+k,'A74F20',(s*.33,-.18,.169),(.23,.323,.17),n=18)
    oval('head','79442C',(s*.421,-.564,1.81),(.086,.023,.023),s*.17)
    for i in range(3):
        oval('head','CB7352',(s*(.477+.044*i),-.566+.036*i,1.481+.016*(i%2)),(.016,.017,.031),.41,n=8)
        oval('arm_'+k,'E8BD94',(s*(.478+.062*i),-.467,.604-.018*i),(.026,.037,.054),s*.24,n=10)
        oval('head','FFB658',(s*(.13+.095*i),-.555+.019*i,1.938-.046*i),(.036,.024,.062),s*.34,n=10,taper=-.45)
    oval('head','241915',(s*.102,-.891,1.546),(.034,.009,.019))
    for i in range(3):
        oval('head','855338',(s*(.226+i*.044),-.846+i*.009,1.446-.035*(i%2)),(.014,.012,.014),n=8)
        oval('foot_'+k,'C89068',(s*.33+(i-1)*.081,-.472,.126),(.038,.044,.032),n=8)
bone('fruit',(0,-.1,2.1),'head')
# Cut mandarin with a pith border, radial pulp and two leaves.
oval('fruit','FF6300',(0,-.116,2.218),(.317,.197,.191),n=32,taper=-.34)
oval('fruit','FFF2BC',(0,-.281,2.233),(.277,.054,.152),n=32,taper=-.26)
for i in range(7):
    a=(i-3)*.417
    oval('fruit','FF7E00' if i%2 else 'FFB62E',(.158*sin(a),-.35+.004*abs(i-3),2.355-.129*cos(a)),(.031,.024,.077),-a,n=16,taper=.49)
    oval('fruit','FFDF81',(.185*sin(a),-.373+.004*abs(i-3),2.355-.15*cos(a)),(.009,.007,.024),-a,n=8)
for i in range(2):
    oval('fruit',['288342','8DD426'][i],(.177+.118*i,-.135,2.422-.06*i),(.059,.073,.152),1.01+.64*i,n=16,taper=.55)


# Orange blossom and two overlapping leaves pinned beneath the chin.
from pet_studio import pi
for side in [-1,1]:
    oval('chest','3D9336',(side*.179,-.556,1.016),(.081,.043,.194),side*1.12,18,taper=.49)
    oval('chest','ACD649',(side*.173,-.599,1.012),(.011,.009,.134),side*1.12,10)
for i in range(5):
    a=2*pi*i/5
    oval('chest','FFF5DA',(.084*sin(a),-.63,.97+.084*cos(a)),(.052,.031,.087),a,16,taper=-.24)
oval('chest','FF9500',(0,-.669,.97),(.059,.034,.059),n=18)
for i in range(8):
    a=i*pi/4
    oval('chest','FFDC45',(.035*sin(a),-.699,.97+.035*cos(a)),(.011,.009,.011),n=8)
for side in [-1,1]:
    for j in range(4):
        oval('ear_'+('L' if side>0 else 'R'),'FFE5AA',(side*(.446+j*.037),-.18,1.953+.038*sin(j)),(.017,.015,.039),side*.37,10,taper=.6)

def animate(j,name,a,u):
    if name=='Munch':
        j['fruit'].location=(0,-.93*u,-.81*u)
        j['jaw'].location.z=-.071*abs(sin(4*a))*u
        j['head'].rotation_euler.x=.09*sin(4*a)*u
    if name=='Stretch':
        j['chest'].scale.z=1+.14*u
        for s,k in sides: j['arm_'+k].rotation_euler.x=-2.4*u
    if name=='Yawn':
        j['head'].rotation_euler.x=-.35*u
        j['jaw'].scale.z=1+3*u
        for s,k in sides: j['eye_'+k].scale.z=1-.92*u
    if name=='Sleep': j['spine'].rotation_euler.z=.43
finish(dict(Stretch=126,Yawn=144,Munch=156),animate)
