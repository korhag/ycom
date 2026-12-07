"""Paint the registered facial albedo for Switchyard's three character heads."""
from pathlib import Path
import numpy as np
from PIL import Image

COMPLEXIONS = [
    ("c89c82","9b7162","bd8177","58493d","576b63"),
    ("986b54","795340","965e50","302b28","544536"),
    ("ad8976","796358","a67669","756f63","596361"),
]
EYE_HEIGHTS = (1.460, 1.455, 1.459)
EYE_CENTERS = (.0345, .0375, .0335)
EYE_WIDTHS = (.0148, .0163, .0140)
NOSE_BASES = (1.417, 1.424, 1.410)
NOSE_WINGS = (.0115, .0168, .0138)
MOUTH_HEIGHTS = (1.384, 1.388, 1.379)
MOUTH_WIDTHS = (.0255, .0295, .0265)
X_SPAN = .218
Y_BOTTOM, Y_TOP = 1.316, 1.599

def rgb(hex_color):
    return np.array([int(hex_color[i:i+2],16) for i in (0,2,4)])/255

def eye_lids(index, side, x):
    u = (x - side * EYE_CENTERS[index]) / EYE_WIDTHS[index]
    opening = np.clip(1 - u*u, 0, 1)
    axis = EYE_HEIGHTS[index] + (.0019, .0007, -.0011)[index] * side*u + side*.0006
    upper = axis + (.0044, .0051, .0031)[index] * opening**.76
    lower = axis - (.0034, .0041, .0027)[index] * opening**.79
    return opening, upper, lower

def brow_arch(index, side, x):
    u = (x - side * EYE_CENTERS[index]) / (.024, .025, .026)[index]
    shape = np.clip(1 - u*u, 0, 1)
    ridge = EYE_HEIGHTS[index] + (.0141, .0120, .0103)[index]
    ridge += (.0063, .0023, .0033)[index] * shape - (.0008, .0022, .0034)[index] * side*u
    return shape, ridge

def paint_face(index):
    h,w=640,480
    y,x=np.mgrid[0:h,0:w]
    x=((x+.5)/w-.5)*X_SPAN
    y=Y_TOP-(y+.5)/h*(Y_TOP-Y_BOTTOM)
    skin,shade,blush,hair,iris=map(rgb,COMPLEXIONS[index])
    tone=np.broadcast_to(skin,(h,w,3)).copy()
    rng=np.random.default_rng(78+index)
    def glaze(color,alpha):
        mask=np.clip(alpha,0,1)[...,None]
        tone[:]=tone*(1-mask)+np.asarray(color)*mask
    def spot(cx,cy,rx,ry):
        return np.exp(-((x-cx)/rx)**2-((y-cy)/ry)**2)
    def noise(size):
        pixels=rng.integers(0,256,(size,size),dtype=np.uint8)
        return np.asarray(Image.fromarray(pixels).resize((w,h),Image.Resampling.BICUBIC))/255-.5
    fine=rng.normal(0,1,(h,w))
    tone*=1+.045*noise(18)[...,None]+.037*noise(63)[...,None]+.009*fine[...,None]
    eye_y=EYE_HEIGHTS[index]
    lip_width=MOUTH_WIDTHS[index]
    mouth=MOUTH_HEIGHTS[index]
    nose=NOSE_BASES[index]
    for side in (-1,1):
        glaze(shade,.34*spot(side*.077,1.47,.022,.042))
        cheek_y=(1.436,1.426,1.431)[index]
        glaze(blush,.36*spot(side*.056,cheek_y,.026,.017))
        glaze(shade,.26*spot(side*.057,cheek_y-.022,.016,.016))
        glaze(shade,.53*spot(side*EYE_CENTERS[index],eye_y+.003,.025,.011))
        glaze(blush*.81,.19*spot(side*.042,eye_y-.009,.024,.009))
        # The sides of the nostrils and the crease between cheek and mouth.
        glaze(shade*.46,.90*spot(side*NOSE_WINGS[index],nose-.0032,(.0034,.0044,.0039)[index],.0019))
        glaze(shade,(.27,.34,.31)[index]*spot(side*(NOSE_WINGS[index]+.004),nose+.001,.005,.0065))
        nasolabial=NOSE_WINGS[index]+.004+.34*(nose-y)
        glaze(shade,(.12,.15,.50)[index]*spot(side*.024,1.400,.017,.024)*np.exp(-((side*x-nasolabial)/.0023)**2))
        if index==2:
            glaze(shade,.23*spot(side*.045,eye_y-.012,.026,.006))
            glaze(shade,.37*spot(side*.028,mouth-.008,.005,.013)*np.exp(-((side*x-.026-.17*(mouth-y))/.002)**2))
            glaze(skin*1.13,.40*spot(side*.05,1.421,.011,.015))

    glaze(blush,.31*spot(0,nose+.005,.014,.009))
    glaze(np.minimum(skin*1.09,1),.64*spot(-.002,1.447,.007,.020))
    glaze(skin*.70,.16*spot(0,1.401,.003,.009))
    age=(.24,.08,.82)[index]
    # Broken forehead creases and fine warm freckles stay below eyelid contrast.
    for crease in (1.493,1.504,1.514):
        line=crease+.0022*np.cos(x*73)+.0015*np.sin(111*x+index)
        glaze(shade,age*np.exp(-((y-line)/.0011)**2-(x/.059)**4)*(.65+.35*np.sin(x*208+crease*69)))
    if index==2:
        lower=np.clip((1.409 + .003*np.cos(x*70) -y)/.033,0,1)
        sides=np.clip((np.abs(x)-.014)/.043,0,1)
        stubble=lower*(.64+.36*sides)*(.52+.22*np.clip(fine,-1,1))
        glaze(rgb("665e55"),stubble)
        glaze(rgb("ada598"),.17*lower*(fine>1.25))
        glaze(rgb("7a6859"),.28*np.exp(-((y-mouth-.007)/.0048)**2-(x/.027)**4))
    freckles=(noise(96)>.31)*(.3+.7*rng.random((h,w)))
    zone=np.exp(-((np.abs(x)-.044)/.042)**2-((y-1.432)/.019)**2)
    glaze(shade,freckles*zone*(.22,.07,.12)[index])
    for side in (-1,1):
        eye_x=side*EYE_CENTERS[index]
        inside,upper,lower=eye_lids(index,side,x)
        def stroke(curve,width):
            return np.exp(-((y-curve)/width)**2)*inside**.48
        glaze(shade,.64*stroke(upper+(.0045,.0057,.0038)[index]*inside,.0017))
        if index==2:
            glaze(shade,.51*stroke(lower-.0065*inside,.0014))
            glaze(skin*1.09,.50*stroke(lower-.0047*inside,.0015))
        glaze(blush,.38*stroke(lower-.002,.002))
        # Sclera stays a warm, dim grey beneath the upper lid.
        aperture=np.clip((upper-y)/.00065,0,1)*np.clip((y-lower)/.00060,0,1)*np.clip(inside*16,0,1)
        sclera=rgb("d4c8b7")
        lid_shade=.84+.16*np.clip((upper-y)/.004,0,1)
        glaze(sclera*lid_shade[...,None],aperture)
        r=np.sqrt((x-eye_x+.0012)**2+(y-eye_y-.0002)**2)
        iris_mask=np.clip((.0058-r)/.0006,0,1)*aperture
        glaze(iris*.58,iris_mask)
        angle=np.arctan2(y-eye_y,x-eye_x)
        glaze(iris*(1.10+.14*np.cos(15*angle)[...,None]),np.clip((.0051-r)/.0011,0,1)*aperture)
        glaze(rgb("282521"),np.clip((.0027-r)/.0005,0,1)*aperture)
        glaze(rgb("e1d7c4"),.86*spot(eye_x-.0023,eye_y+.0018,.0012,.0010)*aperture)
        glaze(hair*.68,.80*stroke(upper,.00095))
        glaze(blush*.76,.59*stroke(lower,.0008))
        glaze(np.minimum(skin*1.1,1),.56*stroke(lower-.0015,.0010))
        tapered,brow=brow_arch(index,side,x)
        hairlines=.77+.16*np.sin(x*2350 +y*810)+.10*noise(92)
        thickness=(.0022,.0035,.0033)[index]
        brow_hair=hair*(.74,.87,.63)[index]
        glaze(brow_hair,.88*hairlines*np.exp(-((y-brow)/(.0012+thickness*tapered))**2)*tapered**.4)
        if index!=1:
            for delta in (-.003,.0008,.004):
                crow=eye_y-.003+delta+.17*(np.abs(x)-.057)
                glaze(shade,age*.52*np.exp(-((y-crow)/.00085)**2-((x-side*.060)/.008)**2))
    # A single lip surface preserves the cupid's bow under successive mip levels.
    u=x/lip_width
    width=np.clip(1-u*u,0,1)
    seam=mouth-.0018*width+.0013*np.exp(-(u/.30)**2)-.0007*u
    bow=(.0041,.0057,.0034)[index]+.0026*np.exp(-((np.abs(u)-.29)/.18)**2)
    upper=seam+bow*width**.72
    lower=seam-(.0058,.0078,.0046)[index]*width**.68
    def fill_lip(a,b):
        return np.clip((a-y)/.0008,0,1)*np.clip((y-b)/.0008,0,1)*np.clip(width*12,0,1)
    glaze(blush*.76,.88*fill_lip(upper,seam-.0002))
    glaze(blush*1.05,.91*fill_lip(seam+.0002,lower))
    glaze(shade*.65,.83*np.exp(-((y-seam)/.0010)**2)*width**.43)
    glaze(np.minimum(blush*1.23,1),.43*np.exp(-((y-seam+.0035)/.0011)**2-(u/.57)**4))
    glaze(shade,.27*spot(0,mouth-.010,.017,.0032))
    # Texture encodes the ratio to the mesh pigment and preserves its baked AO.
    return np.uint8(np.rint(255*np.clip(tone/(2*skin[None,None,:]),0,1)))

def write_atlas():
    output=np.concatenate([paint_face(i) for i in range(3)],axis=1)
    Image.fromarray(output).save(Path(__file__).resolve().parents[1]/"face_details.png")

if __name__=="__main__":
    write_atlas()
