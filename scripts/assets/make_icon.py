"""Generates the app icon set (run from the repo root: python3 scripts/assets/make_icon.py)."""
from PIL import Image, ImageDraw, ImageFilter
import json, os
S=1024; SS=4; N=S*SS
pad=100*SS; r=185*SS
mask=Image.new("L",(N,N),0)
ImageDraw.Draw(mask).rounded_rectangle([pad,pad,N-pad,N-pad],radius=r,fill=255)
grad=Image.new("RGBA",(N,N)); gd=ImageDraw.Draw(grad)
for y in range(N):
    t=y/N; gd.line([(0,y),(N,y)],fill=(int(28-16*t),int(30-16*t),int(48-22*t),255))
img=Image.new("RGBA",(N,N),(0,0,0,0)); img.paste(grad,(0,0),mask)
nw=520*SS; nh=190*SS; x0=(N-nw)//2; y0=pad
glow=Image.new("RGBA",(N,N),(0,0,0,0))
ImageDraw.Draw(glow).rounded_rectangle([x0-30*SS,y0,x0+nw+30*SS,y0+nh+40*SS],radius=110*SS,fill=(90,160,255,110))
img=Image.alpha_composite(img,glow.filter(ImageFilter.GaussianBlur(40*SS)))
d=ImageDraw.Draw(img)
d.rounded_rectangle([x0,y0-120*SS,x0+nw,y0+nh],radius=95*SS,fill=(6,7,12,255),outline=(150,190,255,170),width=6*SS)
clipped=Image.new("RGBA",(N,N),(0,0,0,0)); clipped.paste(img,(0,0),mask); img=clipped
d=ImageDraw.Draw(img)
cy=y0+nh//2+10*SS
for i,c in enumerate([(90,160,255),(80,220,150),(255,120,180)]):
    cx=N//2+(i-1)*120*SS; rr=34*SS
    d.ellipse([cx-rr,cy-rr,cx+rr,cy+rr],fill=c+(255,))
# Goble (the pet) gobbling a file that flies in from the right
px=30*SS; bx=N//2-7*px; by=500*SS
pet=["...XXXXXX...","..XXXXXXXX..",".XXHXXXXXXX.",".XXXXXXXXXX.","XXXOXXXXOXXX","XXXXXXXXXXXX",
     "XXXXMMMMXXXX","XXXXMMMMXXXX","XXXXXPPXXXXX",".XXXXXXXXXX.","..XXXXXXXX.."]
cols={'X':(255,206,90,255),'O':(30,24,20,255),'H':(255,240,190,255),'M':(70,30,30,255),'P':(240,120,110,255)}
for j,row in enumerate(pet):
    for i,ch in enumerate(row):
        if ch in cols: d.rectangle([bx+i*px,by+j*px,bx+(i+1)*px-1,by+(j+1)*px-1],fill=cols[ch])
# the file: white page with a folded corner and two text lines, tilted, about to be eaten
dw,dh=150*SS,190*SS
doc=Image.new("RGBA",(dw,dh),(0,0,0,0)); dd=ImageDraw.Draw(doc)
fold=46*SS
dd.polygon([(0,0),(dw-fold,0),(dw,fold),(dw,dh),(0,dh)],fill=(245,247,255,255))
dd.polygon([(dw-fold,0),(dw-fold,fold),(dw,fold)],fill=(190,200,225,255))
for k,w in enumerate([0.7,0.55,0.62]):
    y=70*SS+k*36*SS; dd.rounded_rectangle([22*SS,y,22*SS+int((dw-44*SS)*w),y+14*SS],radius=7*SS,fill=(90,160,255,255))
doc=doc.rotate(28,resample=Image.BICUBIC,expand=True)
img.alpha_composite(doc,(bx+12*px-10*SS,by+2*px))
# motion lines behind the file
for k in range(3):
    y=by+3*px+k*40*SS
    d.rounded_rectangle([bx+17*px+20*SS,y,bx+17*px+20*SS+(70-k*15)*SS,y+10*SS],radius=5*SS,fill=(150,190,255,140))
img=img.resize((S,S),Image.LANCZOS)
out="GobleNotch/Resources/Assets.xcassets/AppIcon.appiconset"; os.makedirs(out,exist_ok=True)
images=[]
for pt in [16,32,128,256,512]:
    for sc in [1,2]:
        fn=f"icon_{pt}x{pt}{'@2x' if sc==2 else ''}.png"
        img.resize((pt*sc,pt*sc),Image.LANCZOS).save(os.path.join(out,fn))
        images.append({"idiom":"mac","size":f"{pt}x{pt}","scale":f"{sc}x","filename":fn})
json.dump({"images":images,"info":{"version":1,"author":"xcode"}},open(os.path.join(out,"Contents.json"),"w"),indent=2)
json.dump({"info":{"version":1,"author":"xcode"}},open("GobleNotch/Resources/Assets.xcassets/Contents.json","w"),indent=2)
