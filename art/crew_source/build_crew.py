"""Build the three depot character GLBs. Run with Python 3, NumPy and Pillow."""
from pathlib import Path
from PIL import Image
import json
import struct
from dataclasses import dataclass

import numpy as np

from build_face_details import (COMPLEXIONS, EYE_CENTERS, EYE_HEIGHTS, MOUTH_HEIGHTS, MOUTH_WIDTHS,
                                NOSE_BASES, NOSE_WINGS, X_SPAN, Y_BOTTOM, Y_TOP,
                                brow_arch, eye_lids, write_atlas)

V = np.array
OUT = Path(__file__).resolve().parent.parent / "depot_crew.glb"
BONES = {}
BATCHES = {}


def bone(name, parent, center):
    BONES[name] = (parent, V(center, dtype=float))
    return name


def unit(v):
    return v / max(np.linalg.norm(v), 1e-9)


def palette(hex_value):
    return V([int(hex_value[i:i + 2], 16) for i in range(0, 6, 2)]) / 255


# Landmarks of the shared cutting pattern and its finished adult fit. The same
# tailoring transform is applied to bind joints, skin and attachment sockets.
PATTERN_HEIGHTS = [-.1, 0, .103, .413, .719, .81, 1.216, 1.331, 1.65]
EQUIPMENT_HEIGHTS = [-.1, 0, .097, .475, .875, .978, 1.407, 1.523, 1.820]
GIRTH_HEIGHTS = [.103, .34, .415, .60, .74, .86, .94, 1.07, 1.216, 1.27, 1.33]

@dataclass(frozen=True)
class Build:
    asset: str
    heights: tuple
    breadth: tuple
    depth: tuple
    grip_offset: tuple
    back_pleat: float

# Body widths and depths are measured separately at the calf, knee, thigh,
# hip, waist, lower ribs and shoulder. Faces, boots and tools retain their cut.
BUILDS = (
    Build("depot_crew", (-.1,0,.097,.453,.842,.942,1.362,1.480,1.777),
          (1.00,1.06,1.00,1.07,1.04,1.00,.96,1.06,1.07,1.05,1.0),
          (1.00,1.07,1.00,1.09,1.00,1.00,.97,1.08,1.06,1.03,1.0), (.003,-.009), .002),
    Build("depot_crew_broad", (-.1,0,.097,.476,.880,.984,1.422,1.536,1.833),
          (1.00,1.14,1.04,1.17,1.13,1.10,1.06,1.20,1.24,1.17,1.0),
          (1.00,1.14,1.04,1.16,1.08,1.08,1.05,1.23,1.21,1.08,1.0), (.017,-.030), .017),
    Build("depot_crew_tall", (-.1,0,.097,.496,.919,1.031,1.464,1.583,1.880),
          (1.00,1.10,1.04,1.13,1.15,1.23,1.25,1.14,1.12,1.08,1.0),
          (1.00,1.13,1.04,1.12,1.10,1.22,1.27,1.17,1.12,1.04,1.0), (.010,-.021), .006),
)
GRIP_BONES = {"Stock", "Muzzle", "PalmL", "Foregrip"}

def fitted(points, build, held=0.0):
    points = np.array(points, dtype=float, copy=True)
    height = points[..., 1].copy()
    head = np.clip((height - 1.30) / .065, 0, 1)
    points[..., 0] *= 1 - .132 * head
    points[..., 2] *= 1 - .105 * head
    body = points.copy()
    body[...,0] *= np.interp(height, GIRTH_HEIGHTS, build.breadth)
    body[...,2] *= np.interp(height, GIRTH_HEIGHTS, build.depth)
    # Pull the back coat skirt flat over the pelvis. Include its stitched
    # pockets and satchel so a change of build keeps the layers together.
    hem = np.interp(height, [.61,.67,.76,.86,.92], [0,.019,.024,.012,0], left=0, right=0)
    body[...,2] -= hem * np.clip((points[...,2]-.055)/.085,0,1)
    body[...,1] = np.interp(height, PATTERN_HEIGHTS, build.heights)
    body[...,1] -= .116 * np.maximum(height - 1.335, 0)
    # The gloves and carbine move as one rigid assembly from the original
    # equipment pattern. Its translation also applies to every grip socket.
    if np.any(held):
        dy = np.interp(1.07, PATTERN_HEIGHTS, build.heights) - np.interp(1.07, PATTERN_HEIGHTS, EQUIPMENT_HEIGHTS)
        points[...,1] = np.interp(height, PATTERN_HEIGHTS, EQUIPMENT_HEIGHTS)
        points += [build.grip_offset[0], dy, build.grip_offset[1]]
        body += (points-body) * np.asarray(held)[...,None]
    return body


def vertex_normals(points, faces):
    triangles = points[faces]
    areas = np.cross(triangles[:, 1] - triangles[:, 0], triangles[:, 2] - triangles[:, 0])
    areas /= np.maximum(np.linalg.norm(areas, axis=1, keepdims=True), 1e-15)
    normals = np.zeros_like(points)
    for col in range(3):
        np.add.at(normals, faces[:, col], areas)
    return normals / np.maximum(np.linalg.norm(normals, axis=1, keepdims=True), 1e-15)


# UV.x encodes a surface family and dye selection. UV.y supplies roughness.
CLOTH, HIDE, METAL, SKIN, HAIR, FACE = range(6)
class Sculpt:
    def __init__(self, mesh, joint):
        self.data = BATCHES.setdefault(mesh, {k: [] for k in ("p", "n", "c", "uv", "j", "w", "i")})
        self.joint = list(BONES).index(joint)
        self.skinning = None

    def loft(self, center, rings, paint, sides=16, squareness=1, orient=None, dye=0, rough=.82, sculpt=None, blend=None, surface=CLOTH, pigment=None, skinning=None):
        # The last two ring parameters offset each section along Z and X.
        points, faces = [], []
        for y, rx, rz, *offset in rings:
            z = offset[0] if offset else 0
            x = offset[1] if len(offset) > 1 else 0
            for angle in np.arange(sides) * (2 * np.pi / sides):
                c, s = np.cos(angle), np.sin(angle)
                points.append([x + np.sign(c) * abs(c)**squareness * rx, y, z + np.sign(s) * abs(s)**squareness * rz])
        for row in range(len(rings) - 1):
            for col in range(sides):
                i = row * sides + col
                j = row * sides + (col + 1) % sides
                faces.extend(((i, i + sides, j), (j, i + sides, j + sides)))
        for col in range(1, sides - 1):
            top = (len(rings) - 1) * sides
            faces.extend(((0, col, col + 1), (top, top + col + 1, top + col)))
        points, faces = V(points), V(faces)
        if orient is not None:
            points = points @ orient.T
        points += center
        if sculpt is not None:
            points = sculpt(points)
        normals = vertex_normals(points, faces)
        color = np.tile(palette(paint), (len(points), 1))
        if pigment:
            color = pigment(points, color)
        color = np.clip(color, 0, 1)
        base = sum(len(group) for group in self.data["p"])
        joints = np.zeros((len(points), 4), dtype=np.uint16)
        weights = np.zeros((len(points), 4), dtype=np.uint8)
        joints[:, 0], weights[:, 0] = self.joint, 255
        if blend:
            neighbor, pivot, direction, width = blend
            distance = np.abs((points - pivot) @ unit(direction)) / width
            amount = np.clip(1 - distance, 0, 1)
            joints[:, 1] = list(BONES).index(neighbor)
            weights[:, 1] = np.rint(127 * amount**2)
            weights[:, 0] -= weights[:, 1]
        skin = skinning or self.skinning
        if skin:
            skin(points, joints, weights)
        for key, value in (("p", points), ("n", normals), ("c", color), ("uv", np.tile((surface * 2 + dye, rough), (len(points), 1))),
                           ("j", joints), ("w", weights), ("i", faces.ravel() + base)):
            self.data[key].append(value)

    def orb(self, p, dims, paint, **kw):
        rx, ry, rz = dims
        rings = [(ry * np.sin(t), rx * max(.012, np.cos(t)), rz * max(.012, np.cos(t))) for t in np.linspace(-np.pi/2, np.pi/2, 8)]
        self.loft(p, rings, paint, **kw)

    def tin(self, p, dims, paint, **kw):
        x, y, z = V(dims) * .5
        self.loft(p, [(-y, x*.84, z*.83), (-y*.82, x, z), (y*.79, x, z), (y, x*.86, z*.86)], paint, squareness=.34, **kw)

    def shaft(self, a, b, profile, paint, **kw):
        a, b = V(a), V(b)
        d = unit(b - a)
        horizontal = unit(np.cross(d, [0, 0, 1] if abs(d[2]) < .94 else [0, 1, 0]))
        rot = np.column_stack((horizontal, d, np.cross(horizontal, d)))
        length = np.linalg.norm(b - a)
        self.loft(a, [(t * length, rx, rz) for t, rx, rz in profile], paint, orient=rot, **kw)

    def cord(self, a, b, width, paint, depth=None, **kw):
        depth = width if depth is None else depth
        self.shaft(a, b, [(0, width*.85, depth*.85), (.08, width, depth), (.93, width, depth), (1, width*.85, depth*.85)], paint, sides=8, **kw)


steel, graphite, web, leather = "87928c", "2c3336", "4e5143", "4a3e34"
khaki, stitch, pants = "93836c", "ab9c83", "4f524d"
cloth, stripe = dict(dye=.5, rough=.94), dict(dye=1, rough=.66)


def trouser_wear(p, color):
    x, y, z = p.T
    front = np.clip((-z + .03) / .12, 0, 1)
    mud = (.16 * np.exp(-((y - .18 - .018 * np.sin(x * 56)) / .055)**2)
           + .15 * front * np.exp(-((y - .415 - .015 * np.cos(x * 33)) / .069)**2))
    return color * (1 - mud[:, None]) + palette("8a816f") * mud[:, None]


def jacket_wear(p, color):
    x, y, z = p.T
    folds = .018 * np.sin(x * 46 + y * 15 + z * 11) + .015 * np.cos(z * 43 - x * 27)
    hem = np.clip(1 - (y - .66 - .024 * np.sin(40 * x)) / .18, 0, 1)
    rubbed = np.exp(-((y-.83)/.15)**2)*(.6+.4*np.sin(31*x+24*z))
    seam=np.exp(-((np.abs(x)-.098)/.032)**2-((y-1.205)/.080)**2)
    dusty=np.exp(-((y-.77-.030*np.sin(24*x+17*z))/.065)**2)
    return color*(1+folds[:,None]-.14*hem[:,None]-.075*seam[:,None])+.052*rubbed[:,None]+.028*dusty[:,None]


joint = bone("Hips", None, (0, .72, 0))
spine = bone("Spine", joint, (0, .81, .005))
chest = bone("Chest", spine, (0, .997, .001))
neck = bone("Head", chest, (0, 1.326, -.022))
for tag, side in [("L", -1), ("R", 1)]:
    bone("Thigh"+tag, joint, (side*.092, .719, .004))
    bone("Shin"+tag, "Thigh"+tag, (side*.103, .413, -.008))
    bone("Foot"+tag, "Shin"+tag, (side*.112, .103, .006))
    clavicle = bone("Clavicle"+tag, chest, (side*.042, 1.235, -.006))
    bone("Arm"+tag, clavicle, (side*.19, 1.216, .0))
    bone("Fore"+tag, "Arm"+tag, (side*.219, .989, -.074 if side == 1 else -.122))

body = Sculpt("FieldUniform", joint)
# A high, rounded trouser seat lies inside the upper legs and continues up
# into the waist. Each trouser leg has continuous topology across the knee.
body.loft((0,.72,0),[(-.055,.033,.042,-.004),(-.026,.080,.072,-.001),
    (.011,.128,.099,.003),(.045,.146,.101,.005),(.089,.148,.096,.002),
    (.124,.137,.089)],pants,sides=26)
for tag, s in [("L", -1), ("R", 1)]:
    hip,knee,ankle=(BONES[part+tag][1] for part in ["Thigh","Shin","Foot"])
    thigh,foot=(Sculpt("FieldUniform",part+tag) for part in ["Thigh","Foot"])
    def leg_weights(points,joints,weights):
        height=points[:,1]
        def ease(start,end):
            t=np.clip((height-start)/(end-start),0,1)
            return t*t*(3-2*t)
        shin_weight=np.rint(255*(1-ease(.358,.481))).astype(np.uint8)
        hip_weight=np.rint(255*ease(.646,.805)).astype(np.uint8)
        joints[:,0]=list(BONES).index("Thigh"+tag)
        joints[:,1]=list(BONES).index("Shin"+tag)
        joints[:,2]=list(BONES).index("Hips")
        weights[:,0]=255-shin_weight-hip_weight
        weights[:,1]=shin_weight
        weights[:,2]=hip_weight
    def pant_drape(points):
        x,y,z=points.T.copy()
        cx=s*np.interp(y,[.13,.413,.67,.81],[.112,.103,.090,.064])
        cz=np.interp(y,[.13,.30,.413,.59,.81],[.008,.019,-.006,-.004,.005])
        angle=np.arctan2((z-cz)*.90, x-cx)
        # A single angled break rests on the instep. Above it the cloth
        # hangs from the thigh, with compression confined to the knee pit.
        side_angle=s*np.cos(angle)
        front=np.maximum(-np.sin(angle),0)
        points[:,1]+=(.004*np.sin(angle)-.009*front)*np.clip((.25-y)/.10,0,1)
        instep=front**1.7
        ridge=.006*instep*np.exp(-((y-.186-.026*side_angle)/.016)**2)
        ridge-=.004*instep*np.exp(-((y-.206-.026*side_angle)/.016)**2)
        knee_back=np.maximum(np.sin(angle),0)**1.5
        ridge+=knee_back*.007*np.sin(83*y+s*2.9*np.cos(angle-.45))*np.exp(-((y-.405)/.047)**2)
        # Two long bias folds define the outer thigh and the unloaded calf.
        ridge+=.004*np.cos(3*angle+5*y)*np.exp(-((y-.58)/.14)**2)
        ridge+=.003*np.cos(2*angle-.4*s)*np.exp(-((y-.30)/.11)**2)
        points[:,0]+=ridge*np.cos(angle)
        points[:,2]+=ridge*np.sin(angle)
        return points
    pattern=np.array([ # height, width, depth, depth offset, center line
        [.153,.057,.064,-.003,.112],[.160,.059,.067,-.003,.112],
        [.185,.054,.063,.003,.111],[.219,.052,.062,.011,.111],
        [.276,.059,.069,.020,.109],[.324,.065,.077,.015,.107],
        [.370,.059,.069,.006,.104],[.390,.055,.060,-.003,.103],
        [.416,.059,.066,-.008,.103],[.455,.063,.072,-.009,.101],
        [.519,.073,.088,-.010,.099],[.585,.085,.101,-.007,.095],
        [.652,.092,.109,-.002,.090],[.704,.093,.107,.003,.084],
        [.753,.087,.101,.006,.073],[.806,.066,.079,.004,.064]])
    heights=np.unique(np.r_[pattern[:,0],np.linspace(pattern[0,0],pattern[-1,0],55)])
    rings=np.column_stack((heights,*[np.interp(heights,pattern[:,0],pattern[:,k]) for k in range(1,5)]))
    rings[:,4]*=s
    thigh.loft((0,0,0),rings,pants,sides=24,squareness=.92,
               pigment=trouser_wear,sculpt=pant_drape,skinning=leg_weights)
    if s == -1:
        thigh.loft((-.175,.577,-.008), [(-.050,.006,.031),(-.043,.013,.048),
            (.005,.021,.049),(.052,.014,.047)],"6c6d5f",squareness=.62)
        thigh.loft((-.179,.619,-.007), [(-.014,.014,.040),(.006,.018,.048),(.012,.014,.048)],"83816f")
    def lasted_boot(points):
        # Narrow shank behind the ball, flatter inside edge at the toe.
        x,y,z=points.T.copy()
        forward=np.clip((-z-.035)/.113,0,1)
        width=1-.15*np.exp(-((z+.002)/.039)**2)-.11*forward**2
        points[:,0]=ankle[0]+(x-ankle[0])*width-s*.008*forward**2
        points[:,1]+=.009*forward**4
        return points
    def boot_weights(points,joints,weights):
        # The upper shaft moves inside the trouser cuff while the vamp and
        # sole turn with the foot through heel strike, crouch and toe-off.
        shin=np.clip((points[:,1]-ankle[1]-.010)/.059,0,1)
        joints[:,1]=list(BONES).index("Shin"+tag)
        weights[:,1]=np.rint(255*shin*shin*(3-2*shin))
        weights[:,0]=255-weights[:,1]
    foot.loft(ankle,[(-.080,.055,.109,-.040),(-.071,.058,.114,-.040),(-.048,.057,.111,-.038),
        (-.034,.054,.100,-.030),(-.012,.049,.080,-.016),(.019,.046,.061,.001),
        (.056,.045,.050,.008),(.086,.044,.049,.008)],
        "564840",sides=24,squareness=.70,rough=.60,surface=HIDE,sculpt=lasted_boot,skinning=boot_weights)
    # A leather welt, a rubber fore-sole and a separate stacked heel leave
    # daylight under the arch, visible in profile throughout heel recovery.
    foot.loft(ankle,[(-.083,.058,.114,-.040),(-.079,.059,.116,-.040),(-.072,.058,.115,-.040)],
              "71624e",sides=24,squareness=.68,rough=.68,surface=HIDE,sculpt=lasted_boot)
    foot.loft(ankle,[(-.098,.054,.071,-.077),(-.094,.059,.076,-.077),(-.081,.059,.077,-.077)],
              "333936",sides=24,squareness=.68,rough=.87,sculpt=lasted_boot)
    foot.loft(ankle,[(-.098,.046,.034,.038),(-.094,.049,.036,.038),(-.081,.050,.037,.037)],
              "343934",sides=20,squareness=.44,rough=.88)
    foot.loft(ankle,[(.052,.046,.052,.008),(.055,.047,.052,.008),(.077,.046,.051,.008)],
              "3e3c34",sides=20,rough=.69,surface=HIDE,skinning=boot_weights)
    # Waxed laces cross the pitched tongue below the trouser hem.
    for level in range(3):
        y=.069+level*.014
        z=-.119+level*.014
        for edge in (-1,1):
            foot.cord((ankle[0]+edge*.026,y,z),(ankle[0]-edge*.025,y+.016,z+.010),
                      .0024,"827862",surface=HIDE,rough=.85)

# The watch wear an oilskin shell with a reinforced canvas chest.
guard = Sculpt("GuardJacket", chest)

def cloth_drape(points):
    x,y,z = points.T.copy()
    angle = np.arctan2(z / .118, x / .18)
    loose = np.clip((1.19-y)/.43, 0, 1)
    hanging = .005*np.cos(4*angle+2*y)+.003*np.cos(7*angle-3*y)
    tension = .004*np.sin(67*y+2.7*np.cos(angle*2+.4))*np.exp(-((y-.907)/.042)**2)
    armpit=np.exp(-((y-1.105)/.067)**2)*(np.abs(np.cos(angle))**2)
    tension+=.0045*armpit*np.sin(85*y+.9*np.sin(3*angle))
    billow = hanging*(.42+loose) + tension
    points[:,0] += np.cos(angle)*billow
    points[:,2] += np.sin(angle)*billow
    points[:,1] += loose*(.007*np.cos(angle+1.1)+.004*np.sin(4*angle))
    return points

def ease(value):
    t=np.clip(value,0,1)
    return t*t*(3-2*t)

def coat_weights(points,joints,weights):
    # Each section of the pattern spans two consecutive articulations.
    # Pocket flaps, seams and facings use the same map as their backing.
    x,y,z=points.T
    ids=list(BONES).index
    tail=ease((.842-y)/.150)*(1-.52*ease((z+.025)/.125))*.48
    lower=ease((.984-y)/.170)
    upper=ease((y-.965)/.132)
    shoulder=ease((y-1.14)/.107)*ease((np.abs(x)-.046)/.115)*upper
    blend=np.column_stack((tail, lower-tail, 1-lower-upper, upper-shoulder, shoulder))
    # A skinned vertex has at most three nonzero contributions, apart from
    # the narrow transition at the waist. Keep four slots for glTF.
    ids_by_row=np.column_stack((np.where(x<0,ids("ThighL"),ids("ThighR")),
        np.full(len(y),ids("Hips")),np.full(len(y),ids("Spine")),np.full(len(y),ids("Chest")),
        np.where(x<0,ids("ClavicleL"),ids("ClavicleR"))))
    keep=np.argsort(-blend,axis=1,kind="stable")[:,:4]
    joints[:]=np.take_along_axis(ids_by_row,keep,axis=1)
    amounts=np.take_along_axis(blend,keep,axis=1)
    weights[:,1:]=np.rint(255*amounts[:,1:])
    weights[:,0]=255-weights[:,1:].sum(axis=1)

guard.skinning=coat_weights

def garment(sculpt, sections, paint, squareness=.88, **materials):
    knots=np.array([list(r)+[0.]*(4-len(r)) for r in sections])
    heights=np.unique(np.concatenate((knots[:,0],np.linspace(knots[0,0],knots[-1,0],43))))
    rings=np.column_stack((heights,*[np.interp(heights,knots[:,0],knots[:,i]) for i in (1,2,3)]))
    sculpt.loft((0,0,0), rings, paint, sides=36, squareness=squareness,
                sculpt=cloth_drape, pigment=jacket_wear, skinning=coat_weights, **materials)

    # Sample this cut of fabric for the placket and pockets. Their edges
    # follow the folds and rib cage instead of hovering at one depth.
    indices=sculpt.data["i"][-1].reshape(-1,3)
    shell=sculpt.data["p"][-1][indices-indices.min()]
    a,b,c=shell[:,0],shell[:,1]-shell[:,0],shell[:,2]-shell[:,0]
    det=b[:,0]*c[:,1]-b[:,1]*c[:,0]
    front=det < -1e-9
    a,b,c,det=a[front],b[front],c[front],det[front]
    def attach_to_front(points):
        for point in points:
            dx,dy=(point[:2]-a[:,:2]).T
            u=(dx*c[:,1]-dy*c[:,0])/det
            v=(b[:,0]*dy-b[:,1]*dx)/det
            within=(u>=0)&(v>=0)&(u+v<=1)
            if np.any(within):
                point[2]+=np.min((a[:,2]+u*b[:,2]+v*c[:,2])[within])
        return points
    return attach_to_front

def cloth_panel(part, rows, paint, **materials):
    # Each row is a flattened horizontal section, offset in depth and across
    # the body. Its convex face catches a broad highlight as the chest turns.
    part.loft((0,0,0), rows, paint, sides=16, squareness=.72, **materials)

def strap(sculpt, waypoints, width, color):
    for start,end in zip(waypoints,waypoints[1:]):
        sculpt.cord(start, end, width, color, depth=.005, surface=HIDE, rough=.71,skinning=coat_weights)

CREW_COAT_PROFILES = (
    # Mira: a cropped, fitted dispatch jacket with an angled zip and stand collar.
    ((.802,.136,.098),(.817,.145,.111),(.850,.152,.114),(.915,.145,.105),
     (.976,.145,.112),(1.055,.171,.129),(1.114,.179,.135),(1.184,.188,.114),
     (1.218,.198,.100),(1.243,.171,.094),(1.274,.082,.065),(1.319,.065,.058)),
    # Vale: a heavy work coat, cut straight through the waist, with a broad shoulder.
    ((.626,.180,.128,.015),(.658,.194,.141,.015),(.755,.191,.142,.011),
     (.868,.173,.130),(.995,.177,.129),(1.090,.192,.136),(1.163,.202,.124),
     (1.216,.207,.109),(1.244,.181,.102),(1.268,.111,.082),(1.286,.067,.056)),
    # Ivo: a narrow waxed storm shell with a long split skirt and rolled rear collar.
    ((.687,.166,.123,.022),(.730,.172,.142,.023),(.819,.161,.125,.016),
     (.935,.145,.107),(1.038,.159,.119),(1.135,.179,.129),(1.201,.193,.106),
     (1.237,.162,.098),(1.268,.112,.080),(1.308,.078,.073),(1.322,.063,.063)),
)


def make_crew_jacket(role):
    BATCHES.pop("CrewJacket", None)
    coat = Sculpt("CrewJacket", chest)
    coat.skinning = coat_weights
    attach = garment(coat, CREW_COAT_PROFILES[role], ("c9c8ba", "b8b6a7", "b8c1bb")[role],
                     squareness=(.89, .72, .83)[role], **cloth)

    def patch(rows, paint, **material):
        cloth_panel(coat, rows, paint, sculpt=attach, skinning=coat_weights, **material)

    def pocket(x, bottom, width, height):
        top = bottom+height
        patch([(bottom,width*.72,.004,-.005,x),(bottom+.017,width,.009,-.009,x),
               (top-.015,width,.010,-.009,x),(top,width*.97,.005,-.009,x)],
              "aaa99a", **cloth)
        patch([(top-.028,width*.98,.004,-.017,x),(top-.011,width*1.02,.006,-.018,x),
               (top+.006,width,.003,-.016,x)], "c4c0ab", **cloth)

    if role == 0:
        patch([(.827,.009,.003,-.005,-.039),(.954,.008,.003,-.006,-.013),
               (1.096,.008,.003,-.006,.013),(1.243,.011,.005,-.008,.050),
               (1.299,.014,.005,-.008,.041)], "6b6255", surface=HIDE)
        pocket(-.093,1.010,.043,.115)
        pocket(.098,.848,.043,.094)
        patch([(1.257,.026,.004,-.006,-.046),(1.292,.030,.006,-.008,-.038),
               (1.314,.031,.007,-.010,-.034)], "9c8d79")
    elif role == 1:
        for x in (-.106,.103):
            pocket(x,.770,.058,.138)
        patch([(.647,.013,.006,-.006,-.024),(.854,.015,.007,-.009,-.022),
               (1.057,.017,.008,-.010,-.020),(1.216,.019,.006,-.008,-.016)],
              "8c8877", **cloth)
        for side in (-1,1):
            patch([(1.157,.020,.009,-.011,side*.035),(1.210,.033,.009,-.014,side*.077),
                   (1.260,.029,.007,-.010,side*.070)], "5a564b", surface=HIDE)
        for level in (.914, 1.084, 1.177):
            coat.orb((.017,level,-.010),(.006,.006,.004),"807763",
                     surface=METAL,rough=.85,sculpt=attach,skinning=coat_weights)
    else:
        patch([(.708,.018,.003,-.007,.021),(.862,.022,.004,-.008,.021),
               (1.075,.023,.006,-.010,.021),(1.244,.026,.005,-.013,.021),
               (1.315,.025,.006,-.012,.019)], "7f8982", **cloth)
        pocket(.100,.836,.040,.141)
        patch([(1.039,.021,.004,-.011,-.103),(1.124,.037,.005,-.012,-.100),
               (1.155,.037,.006,-.014,-.094)], "63736e", surface=HIDE)
        cloth_panel(coat,[(1.239,.102,.025,.058),(1.268,.093,.031,.081),
                          (1.295,.074,.031,.086),(1.315,.054,.020,.077)],
                    "646e64", **cloth)

    for tag, side in (("L",-1), ("R",1)):
        wrist = V([.112,1.035,-.226]) if side==1 else V([-.035,1.057,-.38])
        cut_sleeve(tag, side, wrist, False, role)

guard_front=garment(guard,[(.824,.181,.131,.007),(.832,.183,.135,.006),(.861,.183,.133,.005),
    (.893,.178,.130,.002),(.941,.167,.123),(1.025,.180,.130),(1.110,.195,.136,-.003),
    (1.159,.204,.134,-.003),(1.181,.208,.125),(1.188,.196,.116)],
    "b7aea0",squareness=.72,dye=.5,rough=.78,surface=HIDE)

def bib_surface(points):
    # The chest pieces curve away around the ribs. Keeping the center almost
    # flush leaves the jacket opening and its fasteners visible in profile.
    x,y,z=points.T.copy()
    points[:,2]+=.048*(np.abs(x)/.16)**2
    points[:,1]+=.015*(np.abs(x)/.16) + .004*np.sin(25*x)
    return points

for side in (-1,1):
    cloth_panel(guard,[(1.001,.040,.006,-.137,side*.071),
        (1.021,.062,.007,-.140,side*.078),(1.070,.070,.008,-.144,side*.079),
        (1.113,.072,.008,-.146,side*.080),(1.170,.061,.008,-.139,side*.080),
        (1.193,.028,.006,-.128,side*.083)],"605c50",surface=HIDE,rough=.77,sculpt=bib_surface)
    for level,width in ((1.080,.049),(1.135,.052)):
        cloth_panel(guard,[(level-.017,width*.73,.004,-.148,side*.084),
            (level-.009,width,.004,-.151,side*.081),
            (level+.017,width*.98,.004,-.150,side*.081),
            (level+.023,width*.92,.003,-.147,side*.080)], "73766a",
            surface=METAL,rough=.70,sculpt=bib_surface)
    strap(guard,[(side*.113,1.257,.068),(side*.121,1.261,-.047),
        (side*.126,1.19,-.112),(side*.131,1.040,-.118)],.012,leather)
for level in (.855,.979,1.037,1.102,1.173):
    guard.orb((-.008,level,-.004),(.006,.006,.003),"968f7b",surface=METAL,rough=.61,sculpt=guard_front)
# This shoulder yoke replaces the upper part of the jerkin. Its broad hem
# overhangs the last leather section, then rolls in to the stand collar.
def yoke_fold(points):
    x,y,z=points.T.copy()
    angle=np.arctan2(z/.126, x/.198)
    hem=np.clip((1.23-y)/.056,0,1)
    neck=np.clip((y-1.227)/.078,0,1)
    points[:,1]+=hem*.005*np.sin(2*angle+.6)+neck*.007*np.sin(angle+.4)
    return points
guard.loft((0,0,0),[(1.154,.197,.139,-.003),(1.163,.208,.142,-.003),
    (1.173,.210,.140,-.002),(1.195,.216,.130),(1.218,.230,.116),
    (1.237,.226,.108),(1.246,.206,.101),(1.252,.163,.092),(1.268,.127,.084),
    (1.280,.101,.075),(1.288,.094,.075),(1.299,.091,.072),
    (1.309,.076,.063)],"626e69",sides=40,squareness=.72,sculpt=yoke_fold,rough=.86)
guard.loft((0,.930,0),[(-.021,.176,.132),(-.017,.178,.133),(.015,.178,.133),(.021,.172,.127)],
           leather,squareness=.70,surface=HIDE,rough=.65)
guard.tin((.004,.930,-.134),(.044,.030,.010),"988f78",surface=METAL,rough=.56)
for side in (-1,1):
    guard.tin((side*.174,.895,.020),(.048,.080,.064),"62574a",surface=HIDE,rough=.72)
    guard.tin((side*.177,.916,.020),(.049,.035,.071),"776956",surface=HIDE,rough=.67)

# Each sleeve is a single sweep from cuff to shoulder. Rings turn through
# the bent elbow and share both joint weights across the compression folds.
def cut_sleeve(tag, side, wrist, security, role=0):
    shoulder,elbow=(BONES[p+tag][1] for p in ("Arm","Fore"))
    fore=elbow-wrist
    arm=shoulder-elbow
    def center(t):
        if t < -.26:
            return elbow+t*fore
        if t > .26:
            p=elbow+t*arm
            cap=ease((t-.72)/.52)
            p[0]-=side*.080*cap
            p[1]-=.017*cap
            return p
        u=(t+.26)/.52
        return elbow-(1-u)**2*.26*fore+u**2*.26*arm
    # Progress is zero at the elbow. The cloth cap closes inside the torso.
    pattern=np.array([(-1,.033,.035),(-.976,.036,.038),(-.83,.038,.041),
        (-.77,.040,.044),(-.62,.042,.047),(-.43,.049,.053),(-.25,.052,.056),
        (-.10,.050,.055),(0,.049,.056),(.18,.049,.054),(.36,.054,.058),
        (.62,.058,.061),(.81,.056,.059),(.94,.053,.054),(1.05,.043,.048),
        (1.15,.032,.036),(1.22,.018,.026)])
    if security:
        pattern[:,1]+=np.interp(pattern[:,0],[-1,0,.55,.82,.97,1.12,1.22],[0,.002,.003,.009,.012,.010,.003])
        pattern[:,2]+=np.interp(pattern[:,0],[-1,.55,.88,1.05,1.22],[0,0,.008,.008,0])
    levels=np.unique(np.r_[pattern[:,0],np.linspace(-1,1.22,54)])
    sides=24
    centers=np.array([center(t) for t in levels])
    axes=np.array([unit(center(t+.001)-center(t-.001)) for t in levels])
    lateral=np.array([unit([1,0,0]-axis*axis[0]) for axis in axes])
    depth=np.cross(lateral,axes)
    t=np.repeat(levels,sides)
    angles=np.tile(np.arange(sides)*2*np.pi/sides,len(levels))
    seam=.83+.13*side*np.cos(angles)-.06*np.sin(angles)
    cuff=-.78+.018*side*np.cos(angles)
    def tailor(points):
        ring=np.repeat(np.arange(len(levels)),sides)
        # Fabric collects inside the crook; the outside pulls smooth across
        # the elbow. Two diagonal breaks gather near the fitted cuff.
        crook=(1+.8*np.sin(angles))*np.exp(-((t-.005)/.30)**2)
        fold=.0032*crook*np.sin(23*t+side*2*np.cos(angles))
        fold+=.002*np.sin(29*t-2.2*side*np.cos(angles))*np.exp(-((t+.63)/.14)**2)
        fold-=.0014*np.exp(-((t-seam)/.032)**2)
        fold+=.0018*np.exp(-((t-cuff)/.022)**2)
        x=points[:,0]+fold*np.cos(angles)
        z=points[:,2]+fold*np.sin(angles)
        p=centers[ring]+lateral[ring]*x[:,None]+depth[ring]*z[:,None]
        # Keep the acromion below the slope of the shoulder. A round cap
        # protruding above that line reads like a separate ball joint.
        ceiling=1.301-.48*np.maximum(np.abs(p[:,0])-.050,0)-.045*np.abs(p[:,2])
        p[:,1]-=np.maximum(p[:,1]-ceiling,0)*(.66 if security else .90)
        return p
    band = (t > seam - .115) & (t < seam - .019) if tag == "R" else np.zeros_like(t, dtype=bool)
    def sleeve_dye(points,color):
        seam_line=np.exp(-((t-seam)/.025)**2)
        cuff_line=np.exp(-((t-cuff)/.027)**2)
        color*=1-.19*seam_line[:,None]-.22*cuff_line[:,None]
        color[t<cuff]*=.72
        if not security and role==1:
            color[(t>cuff) & (t<cuff+.12)]*=.66
        if not security and role==2:
            color*=.88
        if security:
            # The squared double-cloth cap continues the guard's storm yoke.
            color[t>seam]=palette("535751")
            color[band]=palette("dfcbb7")
        return color
    def sleeve_skin(points,joints,weights):
        fore_weight=np.clip((.29-t)/.57,0,1)
        fore_weight=fore_weight**2*(3-2*fore_weight)
        clavicle_weight=.96*ease((t-.55)/.64)
        joints[:,:3]=[list(BONES).index(b) for b in ("Arm"+tag,"Fore"+tag,"Clavicle"+tag)]
        weights[:,1]=np.rint(255*fore_weight)
        weights[:,2]=np.rint(255*clavicle_weight)
        weights[:,0]=255-weights[:,1]-weights[:,2]
    part=Sculpt("GuardJacket" if security else "CrewJacket","Arm"+tag)
    rings=np.column_stack((levels,np.interp(levels,pattern[:,0],pattern[:,1]),
                            np.interp(levels,pattern[:,0],pattern[:,2])))
    part.loft((0,0,0),rings,"c7ccc2" if security else "cbd0c4",sides=sides,
              squareness=.87 if security else .96,dye=.5,rough=.86 if security else .97,
              sculpt=tailor,pigment=sleeve_dye,skinning=sleeve_skin)
    if security:
        part.data["uv"][-1][t>seam,0]=CLOTH*2
        part.data["uv"][-1][band,0]=CLOTH*2+1

def working_glove(tag,side,wrist):
    part=Sculpt("FieldUniform","Fore"+tag)
    elbow=BONES["Fore"+tag][1]
    forward=unit(wrist-elbow)
    # Short leather gauntlet over the shirt cuff. A flat palm continues
    # from the wrist, then the four padded fingers curl around the handle.
    part.shaft(wrist-.025*forward,wrist+.026*forward,
        [(0,.031,.029),(.12,.035,.032),(.34,.030,.028),(.85,.034,.026),(1,.028,.022)],
        "584b3e",sides=18,squareness=.71,surface=HIDE,rough=.66)
    part.shaft(wrist-.025*forward,wrist-.013*forward,
        [(0,.032,.030),(.25,.035,.032),(1,.033,.031)],"3e4039",
        sides=16,squareness=.70,surface=HIDE,rough=.78)
    along=unit(V([-.243,0.,-.439]))
    across=unit(np.cross(along,[0.,1.,0.]))*side
    rear=V([.148,1.078,-.106]); delta=V([-.243,.031,-.439])
    center=rear+delta*((wrist[2]-rear[2])/delta[2])
    # Give each bent finger one continuously skinned surface. The line at
    # the first knuckle and the wider palm pad read even on the small outfit.
    def digit(curve,widths,thickness,pigment):
        curve=np.asarray(curve)
        tangent=np.gradient(curve,axis=0)
        tangent/=np.linalg.norm(tangent,axis=1,keepdims=True)
        lateral=along-(tangent@along)[:,None]*tangent
        lateral/=np.linalg.norm(lateral,axis=1,keepdims=True)
        normal=np.cross(lateral,tangent)
        def sweep(points):
            i=np.rint(points[:,1]).astype(int)
            return curve[i]+lateral[i]*points[:,0:1]+normal[i]*points[:,2:3]
        part.loft((0,0,0),[(i,w,thickness*(w/max(widths))) for i,w in enumerate(widths)],
            pigment,sides=10,squareness=.83,sculpt=sweep,surface=HIDE,rough=.70)
    up=V([0.,1.,0.])
    for i,(offset,scale) in enumerate([(-.024,.85),(-.009,.96),(.008,1.),(.024,.94)]):
        base=center+along*offset
        curve=[base+across*x+up*y for x,y in [(.032,-.016),(.032,-.029),(.014,-.037),
            (-.009,-.036),(-.025,-.026),(-.025,-.019)]]
        digit(curve,np.array([.005,.0085,.0085,.008,.007,.003])*scale,.008,
              "615345" if i%2 else "605244")
    digit([center+across*.029+up*y+along*z for y,z in [(-.019,-.023),(-.006,-.019),
           (.002,-.008),(.004,.008),(.003,.019)]],[.005,.010,.010,.008,.003],.008,"6c5a49")

for tag,s in [("L",-1),("R",1)]:
    wrist=V([.112,1.035,-.226]) if s==1 else V([-.035,1.057,-.38])
    cut_sleeve(tag,s,wrist,True)
    working_glove(tag,s,wrist)

# Fictional survey carbine, carried diagonally across the chest.
gear = Sculpt("FieldUniform","ForeR")
rear, nose = V([.148,1.078,-.106]),V([-.095,1.109,-.545])
axis = nose-rear
def implement(t0,t1,rx,rz,color):
    gear.shaft(rear+t0*axis,rear+t1*axis,[(0,rx*.85,rz*.85),(.1,rx,rz),(.9,rx,rz),(1,rx*.85,rz*.85)],color,squareness=.47,rough=.62,surface=METAL)
implement(0,.27,.028,.040,"786854")
implement(.23,.62,.028,.041,"414641")
implement(.58,.83,.030,.030,"766950")
implement(.81,1.06,.011,.012,graphite)
implement(1.0,1.07,.014,.015,"77827a")
gear.tin((.053,1.134,-.274),(.044,.041,.062),graphite)
for t in (.63,.70,.77):
    implement(t,t+.014,.031,.032,"595647")
# Model-space landmarks stay aligned with the rendered meshes after refitting.
bone("Stock", "ForeR", rear)
bone("Muzzle", "ForeR", rear + 1.07*axis)
bone("PalmL", "ForeL", [-.035,1.057,-.38])
bone("Foregrip", "ForeR", [-.035,1.057,-.38])
bone("Carrier", chest, [0,1.12,-.08])
# Sculpt the face rather than painting it onto a sphere. The jaw, bridge and
# cheekbones form the silhouette even under a small helmet at a distance.
def anatomical_curve(t, landmarks, values):
    """A monotone cubic through the measured profile, with continuous normals."""
    landmarks, values = np.asarray(landmarks), np.asarray(values)
    gaps = np.diff(landmarks)
    slopes = np.diff(values)/gaps
    tangent = np.zeros_like(values, dtype=float)
    tangent[0], tangent[-1] = slopes[0], slopes[-1]
    # The two adjacent secants bound the tangent; a peak has a flat tangent.
    same_sign = slopes[:-1]*slopes[1:] > 0
    left = gaps[1:]*2 + gaps[:-1]
    right = gaps[1:] + gaps[:-1]*2
    tangent[1:-1][same_sign] = (left+right)[same_sign] / (
        left[same_sign]/slopes[:-1][same_sign] + right[same_sign]/slopes[1:][same_sign])
    cell = np.clip(np.searchsorted(landmarks,t)-1,0,len(gaps)-1)
    u = np.clip((t-landmarks[cell])/gaps[cell],0,1)
    return ((2*u+1)*(1-u)**2*values[cell] + u*(1-u)**2*gaps[cell]*tangent[cell]
            + u*u*(3-2*u)*values[cell+1] + u*u*(u-1)*gaps[cell]*tangent[cell+1])


for variant,(skin,shade,blush,hair,iris) in enumerate(COMPLEXIONS):
    face = Sculpt("Face"+str(variant),neck)
    temple_gray = (0.0, 0.03, .74)[variant]
    eyes, mouth, nose = EYE_HEIGHTS[variant], MOUTH_HEIGHTS[variant], NOSE_BASES[variant]
    eye_x, nose_wing = EYE_CENTERS[variant], NOSE_WINGS[variant]

    def tendons(points):
        x, y, z = points.T.copy()
        front = np.clip((-z+.012)/.050, 0, 1)
        # The sternomastoid runs from behind the jaw to the collarbone.
        axis = .015 + .31*(y-1.263)
        ridge = np.exp(-((np.abs(x)-axis)/.009)**2 - ((y-1.306)/.061)**2)
        throat = np.exp(-(x/.011)**2 - ((y-1.308)/.011)**2)
        points[:,2] -= front * (.0055*ridge + (.0015,.003,.0055)[variant]*throat)
        return points

    def neck_weights(points, joints, weights):
        follow = np.clip((points[:,1]-1.263)/.087,0,1)
        follow *= follow*(3-2*follow)
        joints[:,1] = list(BONES).index(chest)
        weights[:,0] = np.rint(255*follow).astype(np.uint8)
        weights[:,1] = 255-weights[:,0]

    neck_width = (.93, 1.02, 1.09)[variant]
    collar = np.array([(0,.117,.077,.012),(.018,.100,.070,.013),(.034,.078,.060,.014),
        (.049,.062,.054,.013),(.065,.054,.051,.009),(.086,.050,.050,.005),
        (.105,.052,.048,.003),(.126,.055,.048,.003),(.142,.053,.047,.005),
        (.159,.053,.047,.006),(.175,.049,.044,.007),(.189,.039,.035,.006)])
    collar[:,1] *= neck_width
    face.loft((0,1.240,-.004),collar,skin,sides=36,sculpt=tendons,skinning=neck_weights,
              surface=SKIN,rough=.73)

    # Each head has its own mandibular angle, width under the ear, cheekbone
    # and forehead. The rear of the jaw rises to meet the ear above the throat.
    chin = (.026,.035,.044)[variant]
    jaw = (.062,.074,.081)[variant]
    cheek = (.083,.091,.085)[variant]
    key_sections = np.array([
        [0,chin*.50,.018,-.046], [.009,chin,.037,-.042],
        [.023,chin+.014,.052,-.035], [.039,jaw*.83,.067,-.025],
        [.056,jaw,.073,-.014], [.076,jaw*.48+cheek*.52,.079,-.006],
        [.103,cheek,.083,-.004], [.125,cheek*.98,.084,-.002],
        [.148,(.082,.087,.081)[variant],.086,0],
        [.183,.085,.089,.005], [.213,.078,.081,.008],
        [.233,.061,.064,.009], [.247,.036,.039,.010], [.252,.014,.017,.010]])

    def facial_planes(points):
        x, y, z = points.T.copy()
        # The deformation fades continuously into the temples and occiput.
        front = np.clip((-z-.018)/.067,0,1)
        front *= front*(3-2*front)
        def bell(cx, cy, rx, ry):
            return np.exp(-((x-cx)/rx)**2-((y-cy)/ry)**2)
        cheek_y = (1.436,1.426,1.431)[variant]
        # Glabella, nasion, dorsum, tip, alae and columella remain one
        # watertight surface. Ivo's long convex bridge bends to his left.
        tip = nose+.0052
        top = eyes+.014
        height = np.clip((y-tip)/(top-tip),0,1)
        bend = (.0005, -.0008, .0038)[variant]*np.sin(height*np.pi)
        width = (.0103, .0142, .0130)[variant] + .0040*(1-height)
        profile = anatomical_curve(y,
            [nose-.010,nose-.004,tip,tip+.010,(tip+top)*.5,eyes,top,top+.015],
            [[0,.006,.022,.023,.020,.012,.010,0],
             [0,.006,.021,.021,.017,.009,.008,0],
             [0,.009,.028,.032,.026,.016,.013,0]][variant])
        relief = profile*np.exp(-((x-bend)/width)**2)
        relief += (.007,.009,.008)[variant]*bell(0,tip,(.012,.015,.013)[variant],.0078)
        relief += .005*bell(0,nose-.003,.005,.0055)
        for side in (-1,1):
            relief += (.008,.015,.011)[variant]*bell(side*nose_wing,nose,.007,.0063)
            relief -= .0045*bell(side*nose_wing,nose-.0032,.0035,.0024)
            # The zygomatic arch climbs toward the temple, with a softer
            # malar pad beneath the inner eye and a hollow above the jaw.
            arch = cheek_y + .24*(side*x-.053)
            relief += (.009,.011,.010)[variant]*bell(side*.055,arch,.024,.016)
            relief += .0038*bell(side*.041,cheek_y-.010,.022,.020)
            relief -= (.0045,.0035,.0065)[variant]*bell(side*.053,arch-.026,.022,.025)
            relief -= (.003,.002,.005)[variant]*bell(side*.073,eyes+.002,.014,.018)
            brow_mask,brow = brow_arch(variant,side,x)
            relief += (.009,.010,.016)[variant]*np.exp(-((y-brow)/.0085)**2)*brow_mask**.8
            relief -= (.009,.010,.014)[variant]*bell(side*eye_x,eyes+.001,.023,.011)
            # The globe sits inside the bony orbit. Lids turn over its edge;
            # their creases follow exactly the contours registered in the atlas.
            opening,upper,lower = eye_lids(variant,side,x)
            relief += .0060*bell(side*eye_x,eyes,.012,.0075)
            relief += .0036*np.exp(-((y-upper-.0018)/.0033)**2)*opening**.7
            relief += .0025*np.exp(-((y-lower+.0018)/.0029)**2)*opening**.7
            relief -= .0020*np.exp(-((y-upper-.006)/.0021)**2)*opening
            relief += (.0034,.0045,.0060)[variant]*bell(side*eye_x,eyes-.012,.018,.006)
            # The nasolabial mound tapers from the wing of the nose to the
            # mouth corner, leaving a soft crease between it and the cheek.
            crease = nose_wing+.004+.34*(nose-y)
            relief -= (.002,.0025,.0044)[variant]*np.exp(-((side*x-crease)/.0039)**2-((y-(nose+mouth)*.5)/.020)**2)
            relief += .0021*bell(side*.006,mouth+.014,.0038,.009)

        lip_width = MOUTH_WIDTHS[variant]
        u=x/lip_width
        span=np.clip(1-u*u,0,1)
        seam=mouth-.0018*span+.0013*np.exp(-(u/.30)**2)-.0007*u
        relief += (.005,.010,.004)[variant]*bell(0,mouth+.002,.034,.018)
        upper=seam+.0023+.0024*np.exp(-((np.abs(u)-.29)/.22)**2)
        relief += (.0032,.0050,.0031)[variant]*np.exp(-((y-upper)/.0037)**2)*span
        relief += (.0044,.0078,.0040)[variant]*np.exp(-((y-seam+.0040)/.0037)**2)*span
        relief -= .0021*np.exp(-((y-seam)/.0017)**2)*span
        relief -= .0032*bell(0,mouth-.012,.019,.004)
        relief += (.007,.007,.012)[variant]*bell(0,1.349,(.023,.030,.035)[variant],.013)
        points[:,2] -= relief*front
        underside = np.clip((1.410-y)/.079,0,1)
        # Raise the rear mandibular edge without shearing the lips or nose.
        behind = np.clip((z+.073)/.090,0,1)
        points[:,1] += (.045,.041,.032)[variant]*behind*underside**1.3
        return points

    def hair_border(angle):
        front=-np.sin(angle)
        peaks=(.003,.002,.008)[variant]*np.sin(4*angle+.8)
        return 1.467+.041*front+peaks+.0035*np.sin(9*angle+variant)

    def undercut(points,color):
        x,y,z=points.T
        angle=np.arctan2(z+.025,x)
        border=hair_border(angle)
        side=np.abs(np.cos(angle))
        sideburn=side**10*np.exp(-((z+.022)/.029)**2)
        border-= (.014,.010,.024)[variant]*sideburn
        cover=np.clip((y-border+.005)/.008,0,1)
        gray=temple_gray*side**4*np.exp(-((y-1.477)/.055)**2)
        base=palette(hair)*(1-gray[:,None])+palette("c7bbab")*gray[:,None]
        return color*(1-cover[:,None])+base*cover[:,None]
    # Register the painted iris, lash line and mouth directly on this continuous
    # surface so there are no small intersecting meshes at portrait distance.
    # Sample tightly through lips and orbit so the crease and eyeball share a
    # continuous silhouette even when the outfit camera is turned in profile.
    heights = np.linspace(0,.252,141)
    y = 1.331+heights
    features = (np.abs(y-eyes)<.021) | (np.abs(y-mouth)<.013) | (np.abs(y-nose)<.014)
    heights = heights[features | (np.arange(141)%2 == 0)]
    sections=np.column_stack((heights,*[anatomical_curve(heights,key_sections[:,0],key_sections[:,k]) for k in (1,2,3)]))
    face.loft((0,1.331,-.025),sections,skin,sides=112,squareness=.87,
              sculpt=facial_planes,surface=FACE,rough=.69,pigment=undercut)
    for side in (-1,1):
        ear_center=np.array([side*.082,1.443,-.007])
        def pinna(points):
            # Fold the rim back toward the ear cup, enlarge the superior helix
            # and taper the earlobe into the side of the head.
            local_y=points[:,1]-ear_center[1]
            points[:,2]+= .18*local_y
            points[:,2]=ear_center[2]+(points[:,2]-ear_center[2])*(1+.13*np.clip(local_y/.028,-1,1))
            points[:,0]+=side*.10*local_y
            return points
        def pinna_color(points,color):
            hollow=np.exp(-((points[:,1]-1.443)/.016)**2-((points[:,2]+.008)/.009)**2)
            return color*(1-.31*hollow[:,None])+palette(blush)*.12*hollow[:,None]
        ear_axes=np.array([[0,side,0],[1,0,0],[0,0,-side]])
        face.loft(ear_center,[(-.006,.023,.011),(.002,.030,.017),
            (.008,.029,.018),(.013,.025,.014),(.0135,.022,.012),
            (.008,.017,.009),(.006,.010,.006),(.005,.004,.003)],
            skin,sides=24,orient=ear_axes,sculpt=pinna,pigment=pinna_color,surface=SKIN,rough=.73)
        face.cord((side*.092,1.430,-.007),(side*.093,1.449,-.002),.0027,skin,surface=SKIN)
        face.cord((side*.093,1.449,-.002),(side*.093,1.456,-.007),.0021,skin,surface=SKIN)
        face.orb((side*.093,1.442,-.018),(.003,.006,.004),blush,sides=12,surface=SKIN)
    cap = Sculpt("Hair"+str(variant),neck)
    def hair_shell(points):
        # Sample the actual skull profile at each hairline position. The
        # silhouette can recede at the temples without exposing the crown.
        angle=np.arctan2(points[:,2],points[:,0])
        t=points[:,1]
        front=-np.sin(angle)
        hairline=hair_border(angle)
        if variant==2:
            hairline+=.006*np.clip(front,0,1)**2
        crown=(1.590,1.588,1.588)[variant]
        y=hairline+(crown-hairline)*t
        # Shift the scalp profile outward normal to its surface so the top
        # follows the skull's dome without a pinched point.
        h=np.minimum(y-1.331-.0038,.252)
        rx,rz,dz=(anatomical_curve(h,key_sections[:,0],key_sections[:,i]) for i in (1,2,3))
        tip=np.sqrt(np.clip((crown-y)/.006,0,1))
        if variant==1:
            a=angle+1.1
            locks=.0016*np.sin(34*a+158*y)*np.sin(183*y+3*np.cos(13*a))
            locks+=.0013*np.cos(23*a-117*y+2*np.sin(37*a))
        else:
            locks=.0016*np.cos(16*angle-43*y+variant)
        size=(.0038+locks)*(.55+.45*np.minimum(t*20,1))
        cx=np.sign(np.cos(angle))*np.abs(np.cos(angle))**.87
        cz=np.sign(np.sin(angle))*np.abs(np.sin(angle))**.87
        return np.column_stack((cx*(rx+size)*(.07+.93*tip),y,
            -.025+dz+cz*(rz+size)*(.07+.93*tip)))
    def hair_pigment(points,color):
        x,y,z=points.T
        angle=np.arctan2(z+.025,x)
        strands=np.cos(30*angle-56*y+.8*np.sin(10*angle))
        if variant==1:
            short=np.sin(37*angle+160*y)*np.sin(217*y+2*np.cos(11*angle))
            short+=.37*np.cos(17*angle-203*y)
            color*=1.08+.24*short[:,None]
        else:
            color*=1.03+.105*strands[:,None]
        if variant==2:
            gray=np.exp(-((np.abs(x)-.078)/.015)**2-((y-1.495)/.036)**2)
            color[:]=color*(1-.62*gray[:,None])+palette("b3ab9c")*.62*gray[:,None]
        return color
    cap.loft((0,0,0),[(t,1,1) for t in np.linspace(0,1,48)],hair,sides=112,
             sculpt=hair_shell,pigment=hair_pigment,surface=HAIR,rough=.83)
    if variant==0:
        cap.orb((.010,1.464,.060),(.047,.046,.042),"5e473c",surface=HAIR)
        cap.cord((-.019,1.481,.083),(.042,1.476,.086),.005,"686153")
helmet = Sculpt("HardShell",neck)
def helmet_brim(points):
    x,y,z=points.T.copy()
    angle=np.arctan2(z+.016,x)
    edge=np.clip((1.542-y)/.06,0,1)
    front=np.clip((-z-.024)/.10,0,1)
    points[:,2]-=.025*edge*front**2
    points[:,1]-=.014*edge*np.sin(angle)+.004*edge*np.cos(2*angle)
    points[:,0]*=1-.017*np.cos(3*angle+y*52)
    return points

helmet.loft((0,1.486,-.011),[(-.009,.102,.116),(-.004,.109,.123),
    (.003,.108,.123),(.009,.095,.109),(.051,.093,.102,.003),
    (.082,.079,.085,.006),(.099,.056,.065,.009),(.108,.030,.041,.009),
    (.111,.014,.024,.010)],"828278",sides=32,squareness=.91,
    sculpt=helmet_brim,rough=.69,surface=METAL)
helmet.loft((0,1.488,-.011),[(-.011,.103,.117),(-.007,.111,.124),
    (-.003,.110,.124),(.001,.103,.116)],"62685d",sides=32,squareness=.92,
    sculpt=helmet_brim,surface=METAL,rough=.74)
helmet.loft((0,1.511,-.010),[(-.014,.096,.104),(-.010,.098,.106),
    (.000,.096,.105),(.003,.094,.103)],"5b614e",sides=32,rough=.89,sculpt=helmet_brim)
helmet.tin((-.068,1.517,-.080),(.028,.025,.013),"777564",surface=METAL,rough=.67)
for side in (-1,1):
    helmet.cord((side*.091,1.503,.021),(side*.081,1.444,.032),.006,"625748",surface=HIDE)
    helmet.cord((side*.081,1.444,.032),(side*.030,1.419,.064),.005,"6a604e",surface=HIDE)
    helmet.tin((side*.090,1.521,-.002),(.009,.022,.041),"d4d2bc",**stripe)
    for z in (-.042,.035):
        helmet.orb((side*.088,1.517,z),(.004,.004,.004),steel,sides=8,surface=METAL)
hat = Sculpt("SoftCap",neck)
def cap_crease(points):
    x,y,z=points.T.copy()
    angle=np.arctan2(z+.024,x)
    height=np.clip((y-1.497)/.101,0,1)
    points[:,1]+=.0038*height*np.sin(angle+.7)-.004*height*np.sin(angle)**2
    points[:,0]+=.006*height
    return points

hat.loft((0,1.496,-.025),[(-.012,.090,.095),(.003,.094,.101),(.012,.094,.103),
    (.022,.097,.101,.003),(.040,.094,.098,.005),(.058,.085,.088,.007),
    (.073,.072,.075,.009),(.087,.052,.057,.009),(.095,.028,.032,.010),
    (.098,.011,.016,.010)],
    "c9cabe",sides=32,dye=.5,sculpt=cap_crease)
hat.loft((0,1.493,-.025),[(-.007,.091,.096),(-.003,.096,.101),(.008,.096,.103),
    (.011,.093,.101)],"a4aa9d",sides=32,dye=.5)
hat.loft((0,1.489,-.075),[(-.006,.079,.082,-.005),(.003,.088,.09),(.012,.082,.086)],"686d5b",squareness=.7)
hat.tin((0,1.521,-.102),(.037,.024,.008),"e9dfc7",**stripe)

def radio_webbing(kit, side):
    # Follow the outer profiles of both jackets around the shoulder. A single
    # woven strip bends into the pack anchors without gaps between segments.
    profile=np.array([
        (.103,1.009,.162),(.130,.990,.130),(.151,.979,.098),
        (.167,.963,.056),(.174,.954,.009),(.172,.953,-.032),
        (.158,.959,-.068),(.137,.960,-.107),(.131,1.010,-.117),
        (.125,1.045,-.133),(.120,1.078,-.140),(.114,1.110,-.141),
        (.111,1.140,-.144),(.111,1.171,-.144),(.111,1.198,-.131),
        (.111,1.225,-.117),(.111,1.251,-.100),(.111,1.269,-.075),
        (.111,1.283,-.047),(.111,1.294,-.016),(.111,1.294,.016),
        (.111,1.288,.048),(.111,1.272,.076),(.111,1.252,.101),
        (.111,1.225,.117),(.106,1.204,.145),(.096,1.202,.164)])
    profile[:,0]*=side
    tangent=np.gradient(profile,axis=0)
    tangent/=np.linalg.norm(tangent,axis=1,keepdims=True)
    outward=np.column_stack((profile[:,0]*3.8,
        np.maximum(profile[:,1]-1.18,0)*13,profile[:,2]*8))
    width_axis=np.cross(tangent,outward)
    width_axis/=np.linalg.norm(width_axis,axis=1,keepdims=True)
    normal=np.cross(width_axis,tangent)
    def bend(points):
        i=points[:,1].astype(int)
        return profile[i]+width_axis[i]*points[:,0:1]+normal[i]*points[:,2:3]
    kit.loft((0,0,0),[(i,.013,.0034) for i in range(len(profile))],
             "777260",sides=8,squareness=.37,sculpt=bend,rough=.89,skinning=coat_weights)


for idx in range(3):
    kit = Sculpt("Pack"+str(idx),chest)
    if idx == 0:
        # A slung tool bag hangs behind the non-trigger hip. Its strap cuts a
        # visible diagonal across the chest even at the normal tactical zoom.
        strap(kit,[(-.135,.849,.146),(-.078,1.008,.146),(.063,1.23,.092),
            (.098,1.267,.031),(.099,1.265,-.034),(.073,1.210,-.102),
            (.024,1.123,-.143),(-.064,.997,-.121),(-.135,.89,-.072),
            (-.161,.857,.022)],.018,"69513c")
        kit=Sculpt("Pack0",joint)
        kit.loft((-.124,.84,.124),[(-.09,.070,.037),(-.077,.097,.058),
            (.015,.106,.061),(.083,.087,.053),(.095,.076,.040)],
            "877659",sides=20,squareness=.70)
        kit.loft((-.13,.872,.155),[(-.042,.077,.025),(-.029,.09,.034),
            (.016,.10,.037),(.055,.088,.027)],"a59372",sides=18,squareness=.68)
        kit.tin((-.139,.841,.192),(.024,.024,.009),"817664",surface=METAL)
    elif idx == 1:
        for side in (-1,1):
            radio_webbing(kit,side)
        kit.tin((0,1.129,.154),(.239,.345,.138),"46514b")
        kit.tin((0,1.145,.229),(.184,.194,.019),"697262")
        kit.tin((0,1.214,.243),(.130,.033,.015),graphite)
        for n in range(6):
            kit.tin((-.069+n*.027,1.139,.244),(.010,.067,.007),"424b45")
        for s in (-1,1):
            kit.cord((s*.112,.969,.189),(s*.112,1.278,.189),.010,steel)
        kit.cord((.083,1.277,.176),(.129,1.555,.207),.007,graphite)
        kit.orb((.129,1.555,.207),(.009,.009,.009),steel)
    else:
        strap(kit,[(.110,1.050,.163),(.118,1.246,.072),(.107,1.260,-.031),
            (.077,1.195,-.116),(-.057,1.023,-.125),(-.145,.93,-.057)],.017,"73624f")
        kit.tin((0,1.079,.157),(.222,.235,.145),"766e54")
        a,b=V([-.153,1.211,.169]),V([.153,1.211,.169])
        kit.shaft(a,b,[(0,.055,.055),(.06,.060,.062),(.3,.056,.06),(.49,.059,.062),(.85,.057,.059),(1,.054,.055)],"9c9b7d")
        for t in (.21,.79):
            kit.shaft(a+(b-a)*(t-.029),a+(b-a)*(t+.029),[(0,.059,.063),(1,.059,.063)],web)
        kit.tin((0,1.035,.232),(.142,.099,.042),"8b886b")
        kit.tin((0,1.057,.249),(.149,.045,.022),"a39b7b")

# glTF uses a single indexed surface per piece and one shared skin.
# All poses and equipment variants reuse these vertices and this skeleton.
def ambient_shading(name, p, n, occupancies):
    """Bake short-range soft contact into paint at each vertex of the rest pose."""
    voxel = .009
    minimum = np.array([-.44, -.09, -.75])
    occupied = occupancies["FieldUniform"] | occupancies[name]
    if name.startswith("Pack"):
        occupied |= occupancies["CrewJacket"]
    if name.startswith("Hair"):
        occupied |= occupancies["Face"+name[-1]]
    elif name in ("HardShell","SoftCap"):
        occupied |= occupancies["Face0"]
    # The actor is approximately upright. A small normal offset avoids sampling
    # the voxel belonging to its own painted surface.
    start = (p - minimum + n*.012) / voxel
    side = np.cross(n, np.where(np.abs(n[:,1:2]) < .96, [0,1,0], [0,0,1]))
    side /= np.maximum(np.linalg.norm(side,axis=1,keepdims=True),1e-8)
    other = np.cross(n,side)
    shadow = np.zeros(len(p))
    for k in range(18):
        h = (k+.5)/18
        a = k*2.39996323
        direction = n*np.sqrt(1-h) + np.sqrt(h)*(side*np.cos(a)+other*np.sin(a))
        occlusion = np.zeros(len(p))
        for distance, weight in ((.015,1),(.025,.94),(.038,.83),(.056,.65),(.079,.43),(.11,.25)):
            loc = np.clip((start + direction*(distance/voxel)).astype(np.int32),0,np.array(occupied.shape)-1)
            occlusion = np.maximum(occlusion,occupied[tuple(loc.T)]*weight)
        shadow += occlusion
    return np.clip(1 - .71*shadow/18 - .055*(1-n[:,1])*.5,.38,1)


def voxel_surfaces():
    result = {}
    for name,g in BATCHES.items():
        grid = np.zeros((104,204,139),dtype=bool)
        p = np.concatenate(g["p"])
        triangles = p[np.concatenate(g["i"]).reshape(-1,3)]
        for a in range(8):
            for b in range(8-a):
                pts = (a*triangles[:,0]+b*triangles[:,1]+(7-a-b)*triangles[:,2])/7
                vox = ((pts-[-.44,-.09,-.75])/.009).astype(np.int32)
                grid[tuple(vox.T)] = True
        result[name]=grid
    return result


def paint_grain():
    # Independent scales for textile weave, leather grain and worn patina.
    rng = np.random.default_rng(99)
    y,x=np.indices((256,256))
    def field(samples):
        noise=rng.integers(0,256,(samples,samples),dtype=np.uint8)
        return np.asarray(Image.fromarray(noise).resize((256,256),Image.Resampling.BICUBIC))/255-.5
    weave=.5+.12*np.sin(x*np.pi/2)+.08*np.sin(y*np.pi/2)+.30*field(64)
    grain=.5+.46*field(96)+.15*rng.normal(0,.45,(256,256))
    patina=.5+.74*field(8)+.28*field(24)+.12*field(64)
    channels=np.stack((weave,grain,patina),axis=-1)
    Image.fromarray(np.rint(np.clip(channels,0,1)*255).astype(np.uint8)).save(OUT.with_name("uniform_grain.png"))


def tailor_jacket(p, pattern, build, guard, sleeve):
    x,y,z=pattern.T
    if not guard:
        split=ease((.785-y)/.094)*np.exp(-(x/.033)**2)*(1-sleeve)
        if build==BUILDS[2]:
            p[:,1]+=.086*split*ease((z+.014)/.075)
        if build==BUILDS[1]:
            p[:,1]+=.119*split*ease((np.abs(z)-.014)/.072)
            shoulder=ease((y-1.10)/.124)*ease((np.abs(x)-.060)/.116)*(1-sleeve)
            p[:,0]+=np.sign(x)*.019*shoulder
            p[:,2]+=np.sign(z)*.009*shoulder
    back=ease((z-.040)/.055)*(1-sleeve)
    pleats=np.exp(-((np.abs(x)-.090+.16*(1.12-y))/.016)**2)
    p[:,2]+=build.back_pleat*pleats*back*np.exp(-((y-1.118)/.114)**2)
    return p

def write_model(build, occupancies):
    binary = bytearray()
    doc = {"asset":{"version":"2.0","generator":"Switchyard character workshop"},
           "scene":0, "scenes":[{"name":"DepotCrew","nodes":[]}], "nodes":[],
           "meshes":[], "skins":[], "accessors":[], "bufferViews":[],
           "materials":[{"name":"DepotWorkwear","doubleSided":False,
                "pbrMetallicRoughness":{"metallicFactor":0,"roughnessFactor":.84}}]}

    def access(values,fmt,component,shape,**fields):
        data = np.ascontiguousarray(values,dtype=fmt)
        while len(binary)%4:
            binary.append(0)
        offset=len(binary)
        binary.extend(data.tobytes())
        view=len(doc["bufferViews"])
        doc["bufferViews"].append({"buffer":0,"byteOffset":offset,"byteLength":data.nbytes})
        doc["accessors"].append({"bufferView":view,"componentType":component,"count":len(data),"type":shape,**fields})
        return len(doc["accessors"])-1

    order = list(BONES)
    inverses = []
    for i,(name,(parent,p)) in enumerate(BONES.items()):
        p = fitted(p, build, name in GRIP_BONES)
        local = p if parent is None else p-fitted(BONES[parent][1], build, parent in GRIP_BONES)
        node = {"name":name,"translation":local.tolist()}
        doc["nodes"].append(node)
        if parent is not None:
            doc["nodes"][order.index(parent)].setdefault("children",[]).append(i)
        else:
            doc["scenes"][0]["nodes"].append(i)
        inv=np.identity(4)
        inv[:3,3]=-p
        inverses.append(inv.T.flatten())
    doc["skins"].append({"name":"FieldRig","joints":list(range(len(BONES))),
                         "skeleton":0,"inverseBindMatrices":access(inverses,"<f4",5126,"MAT4")})
    for name,groups in BATCHES.items():
        p,n,c,uv,joints,weights,indices=(np.concatenate(groups[k]) for k in ("p","n","c","uv","j","w","i"))
        c *= ambient_shading(name,p,n,occupancies)[:,None]
        pattern = p
        # Uniform and jacket sleeves share one fit up to the forearm. Fade
        # it into the rigid glove assembly over the last section of sleeve.
        forearms = np.isin(joints,[order.index("ForeL"),order.index("ForeR")])
        fore_weight = np.sum(forearms*weights,axis=1)/255
        if name == "FieldUniform":
            held = fore_weight
        else:
            t = np.clip((-.125-p[:,2])/.080,0,1)
            held = fore_weight*t*t*(3-2*t)
        p = fitted(p, build, held)
        if name=="FieldUniform" and build==BUILDS[1]:
            sole=ease((.13-pattern[:,1])/.10)
            p[:,0]*=1+.05*sole
            p[:,2]*=1+.08*sole
        if name in ("CrewJacket","GuardJacket"):
            arms=np.isin(joints,[order.index("ArmL"),order.index("ArmR"),
                order.index("ForeL"),order.index("ForeR")])
            sleeve=np.sum(arms*weights,axis=1)/255
            p=tailor_jacket(p,pattern,build,name=="GuardJacket",sleeve)
            if name=="CrewJacket" and build==BUILDS[0]:
                # Mira's short utility jacket closes with a knitted welt.
                # Taper the shell there so the shirt and pockets sit over it.
                n_shell=len(groups["p"][0])
                x,y,z=pattern[:n_shell].T
                welt=ease((.828-y)/.019)
                p[:n_shell,0]*=1-.04*welt
                p[:n_shell,2]*=1-.05*welt
                c[:n_shell]*=(1-.36*welt)[:,None]
            if name=="CrewJacket" and build==BUILDS[2]:
                # A dark waxed facing runs along Ivo's longer hem.
                facing=ease((.790-pattern[:,1])/.094)*(1-sleeve)
                c*=(1-.23*facing)[:,None]
        n = vertex_normals(p, indices.reshape(-1,3))
        paint_uv=np.column_stack(((p[:,0]+.39*p[:,2])*3.6,(p[:,1]+.55*p[:,2])*3.6))
        mask=np.ones(len(c))
        if name.startswith("Face"):
            front=uv[:,0]==FACE*2
            idx=int(name[-1])
            paint_uv[front,0]=(idx+.5+pattern[front,0]/X_SPAN)/3
            paint_uv[front,1]=(Y_TOP-pattern[front,1])/(Y_TOP-Y_BOTTOM)
            mask[front]=np.clip((-.025-pattern[front,2])/.046,0,1)

        attrib={"POSITION":access(p,"<f4",5126,"VEC3",min=p.min(0).tolist(),max=p.max(0).tolist()),
                "NORMAL":access(n,"<f4",5126,"VEC3"),
                "COLOR_0":access(np.column_stack((np.rint(c*255),np.rint(mask*255))),"u1",5121,"VEC4",normalized=True),
                "TEXCOORD_0":access(uv,"<f4",5126,"VEC2"),
                "TEXCOORD_1":access(paint_uv,"<f4",5126,"VEC2"),
                "JOINTS_0":access(joints,"<u2",5123,"VEC4"),
                "WEIGHTS_0":access(weights,"u1",5121,"VEC4",normalized=True)}
        primitive={"attributes":attrib,"material":0,"indices":access(indices,"<u2",5123,"SCALAR")}
        assert len(joints)<65536 and np.all(weights.sum(axis=1)==255)
        mesh=len(doc["meshes"])
        doc["meshes"].append({"name":name,"primitives":[primitive]})
        doc["scenes"][0]["nodes"].append(len(doc["nodes"]))
        doc["nodes"].append({"name":name,"mesh":mesh,"skin":0})
    doc["buffers"]=[{"byteLength":len(binary)}]
    encoded=json.dumps(doc,separators=(",",":")).encode()
    encoded+=b" "*((-len(encoded))%4)
    binary+=b"\0"*((-len(binary))%4)
    asset = OUT.with_name(build.asset+".glb")
    asset.write_bytes(struct.pack("<4sII",b"glTF",2,28+len(encoded)+len(binary))
        +struct.pack("<I4s",len(encoded),b"JSON")+encoded+struct.pack("<I4s",len(binary),b"BIN\0")+binary)
    print(f"{asset.name}: {len(BONES)} shared bones, {len(BATCHES)} selectable meshes, {len(binary):,} bytes")

if __name__=="__main__":
    paint_grain()
    write_atlas()
    for role, build in enumerate(BUILDS):
        make_crew_jacket(role)
        write_model(build, voxel_surfaces())
