import sys, math
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import bpy as b
from mathutils import Vector, Matrix
import pet_studio as ps
from pet_studio import setup, bone, oval, sides, face, finish, sin, cos, pi

setup('Chestnut', dict(
    BodyCoat='8A4B2F',
    Ink='2B1D17',
    Nose='261914',
    Glint='FFFFFF',
))

# Extra spine/quill/leaf bones for rolling up and subtle secondary sway.
bone('quill_cap', (0, .14, 1.48), 'chest')
bone('leaf', (.14, .18, 2.08), 'head')

def quill_cone(parent, key, loc, direction, radius, length, n=7, group='Quills'):
    """Tapered dual-tone quill pointing along direction."""
    b.ops.mesh.primitive_cone_add(vertices=n, radius1=radius, radius2=radius * .08, depth=length, location=(0, 0, 0))
    ob = b.context.object
    wash = ob.data.color_attributes.new(name='Wash', type='BYTE_COLOR', domain='POINT')
    for v in ob.data.vertices:
        # Brighter sandy tip toward +Z in cone local space
        t = max(0.0, min(1.0, (v.co.z / length) + .5))
        # Dark chestnut base -> warm cream/beige tip
        r = .52 + .48 * (t ** 1.35)
        g = .42 + .54 * (t ** 1.25)
        bl = .36 + .52 * (t ** 1.15)
        wash.data[v.index].color = (r, g, bl, 1.0)
    d = Vector(direction).normalized()
    ob.rotation_mode = 'QUATERNION'
    ob.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(d)
    ob.location = Vector(loc) + d * (length * .36)
    ob.data.materials.append(ps.material(key))
    ob.vertex_groups.new(name=parent).add(list(range(len(ob.data.vertices))), 1, 'REPLACE')
    ps.parts.setdefault(group, []).append(ob)

# --- Core chubby hedgehog body ---
oval('spine', 'BodyCoat', (0, .06, .78), (.68, .66, .66), n=30, taper=.14)
# Soft cream belly front patch
oval('spine', 'F3E3CF', (0, -.30, .70), (.50, .38, .50), n=32)

# --- Rounded head with cozy cream face mask ---
oval('head', 'BodyCoat', (0, -.04, 1.48), (.66, .62, .56), n=32, power=.92)
# Heart-like cream face cheeks / forehead mask
oval('head', 'F3E3CF', (0, -.36, 1.41), (.50, .36, .39), n=30, power=.88)
# Cute tapered hedgehog snout
oval('head', 'F3E3CF', (0, -.64, 1.34), (.25, .28, .20), n=24, power=.84, taper=.28)
# Slight darker muzzle bridge
oval('head', 'D9B48F', (0, -.60, 1.43), (.17, .19, .09), n=18, taper=.22)
# Glossy little dark button nose
oval('head', 'Nose', (0, -.90, 1.38), (.092, .062, .068), n=18, power=.78)
# Tiny specular highlight on nose
oval('head', 'Glint', (-.03, -.956, 1.415), (.024, .009, .018), n=10)
# Nostril hints
for s, k in sides:
    oval('head', 'Ink', (s * .042, -.948, 1.352), (.014, .008, .010), n=8)

# Tiny stubby tail
oval('tail', 'D9B48F', (0, .64, .46), (.11, .14, .10), n=14)

# --- Expressive eyes & sweet smile ---
face(.33, -.59, 1.50, .096, -.858, 1.252)

# Rosy cheeks, tiny eyebrows, whiskers dots
for s, k in sides:
    # Soft rosy cheek blush
    oval('head', 'E69B84', (s * .38, -.55, 1.34), (.085, .028, .048), s * .14, n=14)
    # Cute rounded eyebrows
    oval('head', '6E3820', (s * .33, -.55, 1.67), (.082, .022, .024), s * .19, n=12)
    # Round furry ears with soft pink inside
    oval('ear_' + k, '8A4B2F', (s * .52, -.02, 1.88), (.145, .085, .155), s * .34, n=18)
    oval('ear_' + k, 'E6A58F', (s * .525, -.072, 1.875), (.092, .046, .102), s * .34, n=14)
    # Whisker freckles
    for i in range(3):
        oval('head', 'B98B66', (s * (.16 + i * .036), -.79 + i * .026, 1.32 - (i % 2) * .022), (.012, .010, .012), n=8)

# --- Chubby paws & toes ---
for s, k in sides:
    # Front little arms tucked near chest
    oval('arm_' + k, 'D9B48F', (s * .48, -.32, .78), (.145, .145, .285), s * .25, n=18)
    oval('arm_' + k, 'F3E3CF', (s * .47, -.43, .62), (.11, .095, .095), s * .15, n=14)
    for i in range(3):
        oval('arm_' + k, 'B98B66', (s * (.42 + i * .048), -.51, .59 - (i % 2) * .01), (.020, .028, .036), s * .18, n=8)
    # Rounded back feet
    oval('foot_' + k, 'A66742', (s * .30, -.16, .165), (.195, .275, .155), n=18)
    for i in range(3):
        oval('foot_' + k, 'E6C9AA', (s * .30 + (i - 1) * .068, -.41, .128), (.033, .038, .028), n=8)

# --- Layered hedgehog quill mantle (Fibonacci-inspired tidy rows) ---
# Wrap around crown, sides, and back while keeping the cream face & belly clean!
def add_quill_rows():
    # Head crown quills (follow 'head' bone)
    head_center = Vector((0, -.01, 1.48))
    for ring_i, (elev_deg, count, length, rad) in enumerate([
        (68, 7, .33, .082),
        (50, 12, .38, .088),
        (32, 16, .42, .092),
        (14, 18, .44, .094),
        (-4, 14, .41, .088),
    ]):
        elev = math.radians(elev_deg)
        for i in range(count):
            az = (i + .5 * (ring_i % 2)) * (2 * pi / count)
            dx = cos(elev) * sin(az)
            dy = cos(elev) * cos(az)
            dz = sin(elev)
            # Keep front face & forehead clear so eyes/ears shine
            if dy < -.36 and elev_deg < 48:
                continue
            if dy < -.18 and abs(dx) < .46 and elev_deg < 28:
                continue
            if abs(dx) > .62 and -.35 < dy < .15 and 18 < elev_deg < 52:
                # Give space for ears
                continue
            pos = head_center + Vector((dx * .61, dy * .57, dz * .51))
            # Slightly rake quills backward for cozy hedgehog flow
            quill_dir = Vector((dx * .92, dy + .58, dz * .72 + .18)).normalized()
            key = 'D9B48F' if (ring_i + i) % 3 == 0 else ('8A4B2F' if (ring_i + i) % 2 == 0 else '6E3820')
            quill_cone('head', key, pos, quill_dir, rad, length * .92, n=10, group='QuillsHead')

    # Back / body quill cloak (follow 'quill_cap' bone)
    body_center = Vector((0, .10, .82))
    for ring_i, (elev_deg, count, length, rad) in enumerate([
        (46, 12, .42, .096),
        (26, 16, .45, .098),
        (6, 18, .46, .098),
        (-14, 16, .42, .094),
        (-32, 12, .38, .088),
    ]):
        elev = math.radians(elev_deg)
        for i in range(count):
            az = (i + .5 * (ring_i % 2)) * (2 * pi / count)
            dx = cos(elev) * sin(az)
            dy = cos(elev) * cos(az)
            dz = sin(elev)
            # Keep front belly clean
            if dy < -.15:
                continue
            pos = body_center + Vector((dx * .63, dy * .60, dz * .58))
            quill_dir = Vector((dx * .95, dy + .48, dz * .65 + .15)).normalized()
            key = 'D9B48F' if (ring_i + i) % 3 == 0 else ('8A4B2F' if (ring_i + i) % 2 == 0 else '6E3820')
            quill_cone('quill_cap', key, pos, quill_dir, rad, length * .95, n=10, group='QuillsBody')

add_quill_rows()

# --- Cute autumn leaf & bright berry/acorn accent tucked on the crown ---
oval('leaf', '7FA35B', (.18, .12, 2.13), (.11, .065, .22), .92, n=16, taper=.42)
oval('leaf', 'B9D47C', (.17, .072, 2.13), (.016, .012, .16), .92, n=8)
oval('leaf', '688B47', (.03, .14, 2.10), (.075, .052, .16), -.55, n=14, taper=.45)
# Mini red autumn berry trio beside leaf
oval('leaf', 'C8503C', (.06, .02, 2.09), (.068, .068, .066), n=16)
oval('leaf', 'E06C52', (.14, .01, 2.06), (.052, .052, .050), n=14)
oval('leaf', '5C3422', (.06, .02, 2.16), (.022, .018, .035), .2, n=8)
# Tiny chest acorn/berry & leaf bow charm (clearly visible beneath snout)
oval('chest', '7FA35B', (-.15, -.58, 1.00), (.072, .038, .155), -1.04, n=14, taper=.46)
oval('chest', 'B9D47C', (-.145, -.615, 1.00), (.012, .010, .11), -1.04, n=8)
oval('chest', '7FA35B', (.15, -.58, 1.00), (.072, .038, .155), 1.04, n=14, taper=.46)
oval('chest', 'B9D47C', (.145, -.615, 1.00), (.012, .010, .11), 1.04, n=8)
oval('chest', 'C8503C', (0, -.645, .97), (.056, .042, .056), n=16)
oval('chest', 'Glint', (-.018, -.683, .988), (.014, .006, .012), n=8)

def animate(j, name, a, u):
    # Subtle leaf sway in Idle & Happy_Jump
    if name == 'Idle':
        j['leaf'].rotation_euler.y = .09 * sin(a)
        j['quill_cap'].scale = (1 + .018 * u, 1 + .018 * u, 1 + .014 * u)
    elif name == 'Curl_Ball':
        # Tightly curl forward into a cute spiky hedgehog ball
        j['hips'].location.z = -.26 * u
        j['spine'].rotation_euler.x = .92 * u
        j['head'].rotation_euler.x = 1.05 * u
        j['head'].location.y = .14 * u
        j['head'].location.z = -.18 * u
        j['quill_cap'].scale = (1 + .14 * u, 1 + .12 * u, 1 + .10 * u)
        for s, k in sides:
            j['arm_' + k].rotation_euler.x = -1.25 * u
            j['arm_' + k].rotation_euler.y = s * .35 * u
            j['foot_' + k].rotation_euler.x = -1.15 * u
            j['eye_' + k].scale.z = 1 - .92 * u
    elif name == 'Unroll':
        # Unroll with a lively little quill shake
        r = (1 - u)
        shake = sin(6 * a) * u * .14
        j['hips'].location.z = -.20 * r
        j['spine'].rotation_euler.x = .72 * r
        j['head'].rotation_euler.x = .82 * r
        j['spine'].rotation_euler.y = shake
        j['quill_cap'].rotation_euler.z = shake * 1.4
        j['leaf'].rotation_euler.y = shake * 2.2
    elif name == 'Sleep':
        # Curled cozy ball sleeping
        j['spine'].rotation_euler.x = .58
        j['spine'].rotation_euler.z = .28
        j['head'].rotation_euler.x = .68
        j['hips'].location.z = -.20
        j['quill_cap'].scale = (1 + .06 * u, 1 + .06 * u, 1 + .05 * u)
    elif name == 'Walk':
        j['leaf'].rotation_euler.y = .14 * sin(a)
        j['quill_cap'].rotation_euler.y = .05 * sin(a)
    elif name == 'Happy_Jump':
        j['leaf'].rotation_euler.x = -.32 * u
        j['quill_cap'].scale = (1 + .08 * u, 1 + .08 * u, 1 + .08 * u)

finish(dict(Curl_Ball=114, Unroll=96), animate)
