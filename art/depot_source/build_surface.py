"""Generate the original depot's small, shared materials and signs."""
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import numpy as np
import random
from os import environ
from pathlib import Path

root = Path(__file__).resolve().parent.parent
rng = np.random.default_rng(137)
r = random.Random(137)
n=256
atlas=Image.new("RGB",(4*n,4*n))
def put(i, im):
    atlas.paste(im.convert("RGB").resize((n,n),Image.Resampling.LANCZOS),((i%4)*n,(i//4)*n))
def paper(base=238, amount=19):
    noise=np.zeros((n,n))
    for step,strength in [(5,.38),(16,.35),(49,.18),(256,.22)]:
        im=Image.fromarray(rng.integers(0,256,(step,step),dtype=np.uint8)).resize((n,n),Image.Resampling.BICUBIC)
        noise+=(np.asarray(im).astype(float)-127)*strength/64
    return Image.fromarray(np.clip(base+noise*amount,0,255).astype(np.uint8)).convert("RGB")
def gray(v): return (int(v),)*3

def weather(im, pigment, spread, strength):
    mask = Image.new("L", im.size)
    brush = ImageDraw.Draw(mask)
    for _ in range(34):
        x, y = r.randrange(n), r.randrange(n)
        dx, dy = r.uniform(spread * .15, spread), r.uniform(spread * .4, spread * 1.7)
        brush.ellipse((x - dx, y - dy, x + dx, y + dy), fill=r.randint(15, strength))
    return Image.composite(Image.new("RGB", im.size, pigment), im, mask.filter(ImageFilter.GaussianBlur(7)))

def chipped(im,amount=180):
    d=ImageDraw.Draw(im)
    for _ in range(amount):
        x,y=r.randrange(n),r.randrange(n)
        ln=r.choice([1,1,2,3,5])
        if _%13==0: ln+=5
        shade=int(r.uniform(112,199))
        d.line((x,y,x+ln,y+r.choice([0,0,1,-1])),fill=(shade,shade-9,shade-19),width=r.choice([1,1,2]))
        if ln>5: d.line((x+2,y+1,x+ln-2,y+1),fill=(251,248,237))
    return im
put(0,chipped(weather(paper(238,26), (135,116,88), 31, 111), 320))
plaster=weather(paper(232,24), (123,110,86), 36, 91)
d=ImageDraw.Draw(plaster)
for _ in range(1100):
    x,y=r.randrange(n),r.randrange(n)
    d.point((x,y),gray(r.randrange(202,245)))
put(1,chipped(plaster, 170))
concrete=weather(paper(233,23), (149,128,103), 48, 86)
d=ImageDraw.Draw(concrete)
for i in range(1230):
    x,y=r.randrange(n),r.randrange(n)
    length=r.choice((2,3,4,6)) if i%8==0 else 1
    value=r.randrange(151,239)
    d.line((x,y,x+length,y+r.choice((0,1))),fill=(value,value-4,value-9))
for start in [(30,1),(250,236)]:
    x,y=start
    for _ in range(11):
        nx,ny=x+r.randint(-8,4),y+r.randint(1,6)
        d.line((x,y,nx,ny),fill=gray(170))
        x,y=nx,ny
put(2,concrete)
wood=paper(231,31)
d=ImageDraw.Draw(wood)
for _ in range(360):
    x,y=r.randrange(n),r.randrange(n)
    d.line((x,y,x+r.randrange(4,44),y+r.choice([-1,0,0,1])),fill=gray(r.randrange(140,231)))
for y in range(0,n,36):
    d.line((0,y,n,y),gray(121),2)
    d.line((0,y+2,n,y+2),gray(252),1)
put(3,weather(wood, (107,91,73), 30, 91))
glass=Image.new("RGB",(n,n)); d=ImageDraw.Draw(glass)
for y in range(n):
    t=y/n
    d.line((0,y,n,y),fill=(int(146-53*t),int(182-63*t),int(183-54*t)))
d.polygon([(0,12),(114,0),(194,0),(0,173)],fill=(151,177,171))
d.polygon([(80,256),(221,95),(245,100),(126,256)],fill=(115,147,150))
for _ in range(38):
    x,y=r.randrange(n),r.randrange(27)
    d.line((x,y,x,y+r.randrange(5,80)),fill=(153,168,159))
put(4,glass)
slats=paper(143,16);d=ImageDraw.Draw(slats)
for y in range(2,n,18):
    d.rectangle((0,y,n,y+4),fill=(51,56,54))
    d.rectangle((0,y+5,n,y+6),fill=(92,90,79))
    d.line((0,y+8,n,y+8),fill=gray(205))
put(5,chipped(weather(slats, (151,112,77), 18, 116), 290))
tread=paper(205,16); d=ImageDraw.Draw(tread)
for j,y in enumerate(range(-8,n,13)):
    for i,x in enumerate(range(-10,n,17)):
        dx=5 if i%2==j%2 else -5
        d.line((x,y,x+dx,y+7),gray(130),3)
        d.line((x+1,y,x+1+dx,y+7),gray(234),1)
put(6,tread)
put(7,chipped(weather(paper(236,25), (135,108,83), 34, 101), 410))
system_font = (Path(environ["WINDIR"]) / "Fonts" / "arialbd.ttf" if "WINDIR" in environ
               else Path("/usr/share/fonts/liberation/LiberationSans-Bold.ttf"))
font = Path(environ.get("SWITCHYARD_ART_FONT", system_font))
def sign(idx, size, bg, border, text_parts, lines=()):
    s=Image.new("RGB",size,bg); d=ImageDraw.Draw(s)
    d.rounded_rectangle((4,4,size[0]-5,size[1]-5),radius=8,outline=border,width=3)
    for box,color in lines:d.rectangle(box,fill=color)
    for x,y,sz,text,col in text_parts:
        d.text((x,y),text,fill=col,font=ImageFont.truetype(font,sz),anchor="lm",stroke_width=0)
    for _ in range(400):
        x,y=r.randrange(size[0]),r.randrange(size[1])
        if x<9 or y<8 or x>size[0]-10 or y>size[1]-8:
            d.line((x,y,x+r.randrange(2,6),y),fill=(104,94,74))
    put(idx,s)
ivory=(239,224,184); teal=(28,70,72); amber=(230,172,74)
sign(8,(700,150),teal,ivory,[(22,80,91,"17",ivory),(177,64,57,"EAST LOOP",ivory),(179,113,23,"MUNICIPAL TRANSIT",ivory)], [((145,21,149,128),amber)])
sign(9,(660,180),(28,72,75),ivory,[(25,84,75,"CAR WORKS",ivory),(477,90,95,"04",amber),(28,145,20,"DEPOT DIVISION",ivory)])
s=Image.new("RGB",(256,256),(36,98,100));d=ImageDraw.Draw(s)
for t in [8,23]:
    d.polygon([(36+t,157),(119,66+t),(149+t,66+t),(67+t,157)],fill=ivory)
d.rectangle((47,168,208,177),fill=amber); d.text((64,204),"TRANSIT",fill=ivory,font=ImageFont.truetype(font,31),anchor="lm")
put(10,s)
sign(11,(378,220),(213,168,69),(53,54,46),[(23,62,55,"CAUTION",(48,48,40)),(25,132,29,"LIVE ELECTRIC",(47,47,39)),(24,171,23,"MAINTENANCE",(52,53,46))])
brick=weather(paper(220,19), (148,117,95), 32, 86);d=ImageDraw.Draw(brick)
for j in range(9):
    y=j*30
    d.line((0,y,n,y),(108,100,89),3)
    d.line((0,y+3,n,y+3),(183,169,147),1)
    for x in range(-43+(j%2)*42,n,85):
        d.line((x,y,x,y+30),(115,105,91),2)
put(12,brick)
put(13,weather(paper(210,18), (125,115,100), 14, 64))
ballast = paper(117,15)
stone = ImageDraw.Draw(ballast)
for _ in range(1170):
    x, y = r.randrange(n), r.randrange(n)
    radius = r.triangular(1.2, 8.7, 3.5)
    corners = [(x-radius, y), (x-radius*.38, y-radius*.73), (x+radius*.51, y-radius*.63),
               (x+radius, y+radius*.09), (x+radius*.35, y+radius*.67), (x-radius*.47, y+radius*.58)]
    value = r.randint(132,223)
    stone.polygon([(px+.7,py+1.3) for px,py in corners], fill=(87,79,66))
    stone.polygon(corners, fill=(value,value-5,value-13))
    stone.line(corners[0:3], fill=(min(value+17,250),value+6,value-2), width=1)
put(14, ballast)
haz=paper(240,12);d=ImageDraw.Draw(haz)
for x in range(-n,n*2,75):
    d.polygon([(x,0),(x+31,0),(x+31-n//2,n),(x-n//2,n)],fill=(60,67,65))
put(15,chipped(haz,100))
atlas.save(root/"depot_surface.jpg",quality=89,subsampling=0,optimize=True)
