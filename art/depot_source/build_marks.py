from PIL import Image,ImageDraw,ImageFont,ImageFilter
import numpy as np
import random
from os import environ
from pathlib import Path
r=random.Random(203)
rng=np.random.default_rng(203)
n=256
sheet=Image.new("RGBA",(4*n,4*n))
system_font = (Path(environ["WINDIR"]) / "Fonts" / "arialbd.ttf" if "WINDIR" in environ
               else Path("/usr/share/fonts/liberation/LiberationSans-Bold.ttf"))
font = Path(environ.get("SWITCHYARD_ART_FONT", system_font))
def put(idx,im):
    im=im.resize((n-8,n-8),Image.Resampling.LANCZOS)
    sheet.paste(im,((idx%4)*n+4,(idx//4)*n+4))
def weather(im, power=.4):
    pix=np.asarray(im).copy();mask=rng.integers(0,100,pix.shape[:2]); alpha=pix[:,:,3].astype(float)
    pix[:,:,3]=np.uint8(np.where(mask<power*35,alpha*.25,alpha)*rng.uniform(.65,1,alpha.shape))
    return Image.fromarray(pix)
def label(i,text):
    im=Image.new('RGBA',(650,190)); d=ImageDraw.Draw(im)
    f=ImageFont.truetype(font,152 if len(text)<7 else 103)
    d.text((325,99),text,anchor='mm',font=f,fill=(234,214,164,208))
    # Break a few paint strokes with narrow stencil bridges.
    for x in [192,352,466]:d.rectangle((x,35,x+2,158),fill=(0,0,0,0))
    put(i,weather(im,.7))
label(0,"17");label(1,"SERVICE");label(2,"04")
im=Image.new('RGBA',(320,190)); d=ImageDraw.Draw(im)
d.polygon([(4,77),(210,77),(210,28),(310,94),(210,161),(210,113),(4,113)],fill=(226,206,155,190));put(3,weather(im,.8))
for k in range(4):
    im=Image.new('RGBA',(n,n))
    d=ImageDraw.Draw(im)
    for _ in range(380):
        x=r.gauss(128,39);y=r.gauss(128,39)
        if x<12 or x>244 or y<12 or y>244:continue
        rad=r.uniform(.6,8.2)
        d.ellipse((x-rad,y-rad*.64,x+rad,y+rad*.64), fill=(49,47,39,r.randint(13,61)))
    put(4+k,im.filter(ImageFilter.GaussianBlur(.8)))
for k in range(2):
    im=Image.new('RGBA',(n,n)); d=ImageDraw.Draw(im)
    for i in range(95):
        x=r.randint(53,70) if i%2 else r.randint(173,190)
        y=r.randint(18,222);y1=y+r.randint(3,32)
        d.line((x+int((y-120)**2/3200),y,x+int((y1-120)**2/3200),y1),fill=(64,64,54,r.randint(18,64)),width=r.randint(1,3))
    put(8+k,im.filter(ImageFilter.GaussianBlur(.3)))
im=Image.new('RGBA',(n,n));d=ImageDraw.Draw(im)
for k in range(7): 
    x=30+k*28
    d.polygon([(x,2),(x+13,2),(x-15,254),(x-28,254)],fill=(213,162,68,180))
put(10,weather(im))
# Fine cracks branch naturally into the aggregate and fade toward the ends.
for k in range(3):
    im=Image.new('RGBA',(n,n));d=ImageDraw.Draw(im)
    def crack(x,y,dx,dy,count,split=True):
        for j in range(count):
            nx=x+dx+r.uniform(-4,4);ny=y+dy+r.uniform(-3,3)
            a=int(98*(1-.90*j/count))
            d.line((x+1,y+1,nx+1,ny+1),fill=(228,224,202,a//2),width=2)
            d.line((x,y,nx,ny),fill=(52,55,50,a),width=2 if j<count*.65 else 1)
            x,y=nx,ny
            if j==count//2 and split:crack(x,y,dx-3,dy+3,max(3,count//2),False)
    crack(22,34,5,3,38);put(11+k,im)
for k, color in enumerate(((61,56,44), (145,117,77)), 14):
    alpha=Image.new("L",(n,n))
    brush=ImageDraw.Draw(alpha)
    for _ in range(420):
        x,y=r.gauss(128,38),r.gauss(128,25)
        if x<20 or x>236 or y<22 or y>234:
            continue
        dx,dy=r.uniform(1,25),r.uniform(1,14)
        brush.ellipse((x-dx,y-dy,x+dx,y+dy),fill=r.randrange(26,155))
    stain=Image.new("RGBA",(n,n),color+(0,))
    stain.putalpha(alpha.filter(ImageFilter.GaussianBlur(3.3)))
    put(k,stain)
sheet.save(Path(__file__).resolve().parent.parent / "depot_marks.png",optimize=True)
