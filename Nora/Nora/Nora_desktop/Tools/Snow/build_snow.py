import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from pet_studio import setup, bone, oval, sides, face, finish, sin, cos

setup('Snow',dict(BodyCoat='193D85',Ink='1C1B29',Glint='FFFFFF',Knit='EC1839'))
oval('spine','BodyCoat',(0,0,.81),(.686,.586,.779),n=36,taper=.174)
oval('spine','F4F7FB',(0,-.309,.714),(.562,.348,.636),n=32)
oval('head','BodyCoat',(0,-.045,1.688),(.73,.65,.685),n=40)
oval('tail','BodyCoat',(0,.514,.43),(.215,.284,.154),pitch=.26)
for s,k in sides:
    oval('head','F4F7FB',(s*.23,-.396,1.683),(.398,.329,.474),s*.17,32)
    oval('arm_'+k,'BodyCoat',(s*.655,-.026,.86),(.154,.226,.474),-s*.405,20,taper=-.22)
    oval('foot_'+k,'FF8B09',(s*.326,-.214,.125),(.262,.363,.102),n=20)
    for i in range(3):
        oval('foot_'+k,'FF8B09',(s*.326+(i-1)*.142,-.412,.124),(.124,.211,.098),n=14)
    for i in range(3):
        oval('head','EE9695',(s*(.372+i*.042),-.704+.021*i,1.581+.013*(i%2)),(.014,.019,.032),.43,n=8)
    oval('head','384460',(s*.289,-.668,1.999),(.076,.021,.022),s*.26)
    oval('head','2953A4',(s*.076,-.026,2.351),(.065,.083,.158),s*.63,16,taper=.42,pitch=-.56)
face(.305,-.71,1.791,.105,-.836,1.548)
oval('head','FF8B09',(0,-.71,1.615),(.17,.17,.086),n=20)
oval('jaw','F05F0A',(0,-.704,1.514),(.139,.141,.06),n=18)
oval('neck','Knit',(0,0,1.25),(.705,.679,.174),n=40,power=.72)
# Fair Isle diamonds wrap around the collar.
from pet_studio import pi,parts
for i in range(36):
    a=2*pi*i/36
    for side in (-1,1):
        for row in (-1,1):
            t=a+.034*side
            radius=1.006/(abs(sin(t))**(2/.72)+abs(cos(t))**(2/.72))**.36
            oval('neck','FCEBD0' if i%2 else 'FFCD19',(.705*sin(t)*radius,-.68*cos(t)*radius,1.25+row*.031),
                 (.014,.019,.046),-side*row*.663,n=6)
            parts['Coat'][-1].rotation_euler.z=t
bone('scarf',(.339,-.556,1.242),'neck')
oval('scarf','Knit',(.357,-.602,.97),(.136,.102,.382),-.138,20,power=.63)
for i in range(2):
    oval('scarf','F2E8DA',(.386,-.678,.712+i*.071),(.14,.038,.019),n=16)
for i in range(6):
    a=i*1.0472
    oval('scarf','FFF4E0',(.348+.047*sin(a),-.707,1.005+.047*cos(a)),(.012,.012,.05),a,n=8)
    oval('scarf','FFF4E0',(.348+.086*sin(a),-.707,1.005+.086*cos(a)),(.015,.012,.015),n=8)
for i in range(6):
    oval('scarf','Knit',(.296+i*.043,-.602,.576),(.021,.038,.087),n=8)

# Padded winter ear warmers with a contrasting embroidered star.
for side,k in sides:
    parent='ear_'+k
    oval(parent,'Knit',(side*.691,-.06,1.731),(.144,.237,.245),n=18)
    oval(parent,'FFCB2D',(side*.806,-.06,1.731),(.046,.167,.172),n=16)
    oval(parent,'E51D38',(side*.838,-.06,1.731),(.032,.137,.144),n=14)
    for i in range(6):
        a=i*pi/3
        oval(parent,'FFF7D6',(side*.867,-.06+.05*sin(a),1.731+.05*cos(a)),(.01,.014,.059),pitch=-a,n=8)
    for i in range(3):
        oval('scarf','FFCC52',(.35+.046*side,-.706,.835+i*.019),(.012,.008,.01),n=8)

def animate(j,name,a,u):
    j['scarf'].rotation_euler.y=.114*sin(a)
    if name in ['Run','Walk']: j['hips'].rotation_euler.y=.157*sin(a)
    if name=='Wave_Flipper':
        j['arm_L'].rotation_euler.y=-u*(2.18+.363*sin(4*a))
        j['head'].rotation_euler.y=-.17*u
    if name=='Happy_Jump':
        for s,k in sides: j['arm_'+k].rotation_euler.y=-s*u*(1.74+.37*sin(3*a))
finish(dict(Wave_Flipper=138),animate)
