"""Draws the app icon: a reel, a drawer for each drive and a magnifier, in the app's materials.
Run from design/icon (needs rsvg-convert and iconutil), then copy AppIcon.icns and AppIcon.png to Resources/."""
import math,subprocess,sys
def cont(x,y,w,r):
    # rounded rect with a continuous corner, like the system's own icon outline
    k=r*1.28; a=.36; e=x+w; f=y+w; q=k*a
    return (f"M{x+k} {y}H{e-k}C{e-q} {y} {e} {y+q} {e} {y+k}V{f-k}C{e} {f-q} {e-q} {f} {e-k} {f}H{x+k}C{x+q} {f} {x} {f-q} {x} {f-k}V{y+k}C{x} {y+q} {x+q} {y} {x+k} {y}Z")
TILE=cont(100,100,824,185)
DEFS='''<defs>
<linearGradient id="body" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3b3b3f"/><stop offset=".5" stop-color="#29292c"/><stop offset="1" stop-color="#1d1d20"/></linearGradient>
<linearGradient id="rim" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".42"/><stop offset=".25" stop-color="#fff" stop-opacity=".07"/><stop offset="1" stop-color="#000" stop-opacity=".5"/></linearGradient>
<linearGradient id="key" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#57575c"/><stop offset=".1" stop-color="#48484d"/><stop offset="1" stop-color="#2e2e31"/></linearGradient>
<linearGradient id="reel" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffffff"/><stop offset="1" stop-color="#cfd1cd"/></linearGradient>
<linearGradient id="or" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ff8c57"/><stop offset=".5" stop-color="#ff6a2b"/><stop offset="1" stop-color="#e04e12"/></linearGradient>
<linearGradient id="glass" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#1b1d1f"/><stop offset="1" stop-color="#08090a"/></linearGradient>
<filter id="sh" x="-30%" y="-30%" width="160%" height="170%"><feGaussianBlur stdDeviation="14"/></filter>
<filter id="sh2" x="-30%" y="-30%" width="160%" height="170%"><feGaussianBlur stdDeviation="9"/></filter>
<filter id="glow" x="-100%" y="-100%" width="300%" height="300%"><feGaussianBlur stdDeviation="16"/></filter>
<clipPath id="tile"><path d="@T"/></clipPath></defs>'''.replace('@T',TILE)
def base():
    return f'<path d="{TILE}" fill="#000" opacity=".45" transform="translate(0 12)" filter="url(#sh)"/><path d="{TILE}" fill="url(#body)"/><path d="{TILE}" fill="none" stroke="url(#rim)" stroke-width="8" clip-path="url(#tile)"/>'
def rr(x,y,w,h,r,fill,ex=""): return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" {ex}/>'
def screen(x,y,w,h,r,id="s"):
    return (rr(x,y+5,w,h,r,"#fff",'opacity=".16"')+rr(x,y,w,h,r,"#0b0c0d")+
      f'<clipPath id="{id}"><rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}"/></clipPath><g clip-path="url(#{id})"><path d="M{x-60} {y-60}h{w+120}v{h+120}h{-w-120}z M{x} {y+16}v{h}h{w}v{-h}z" fill-rule="evenodd" fill="#000" filter="url(#sh2)"/></g>')
def drawer(x,y,w,h,r,slot=True,lit=True):
    o=rr(x,y-6,w,h+18,r,"#000",'opacity=".6" filter="url(#sh2)"')+rr(x-7,y-7,w+14,h+14,r+7,"#0e0e0f")+rr(x,y,w,h,r,"url(#key)")+f'<rect x="{x+2}" y="{y+2}" width="{w-4}" height="{h-4}" rx="{r-2}" fill="none" stroke="#fff" stroke-opacity=".2" stroke-width="4"/>'
    if slot:
        sw,sh=184,46; sx,sy=x+w/2-sw/2,y+h/2-sh/2
        o+=rr(sx,sy+4,sw,sh,sh/2,"#fff",'opacity=".2"')+rr(sx,sy,sw,sh,sh/2,"#0b0c0d")
        if lit: o+=rr(sx+14,sy+14,sw-28,sh-28,9,"#ff6a2b",'opacity=".8" filter="url(#glow)"')+rr(sx+14,sy+14,sw-28,sh-28,9,"url(#or)")
    return o
def ringwin(cx,cy,r1,r2,n,open_,rot=-90,rad=14,fill="#0b0c0d"):
    """n windows between r1 and r2, straight-sided spokes, rounded with a stroke."""
    o=""
    for k in range(n):
        a=math.radians(rot+k*360/n); d1=open_*.5
        r1i,r2i=r1+rad,r2-rad; 
        h1=r1i*math.tan(math.radians(d1)) ; A=math.radians(d1)
        pts=[(r1i,-A*.93),(r2i,-A),(r2i,A),(r1i,A*.93)]
        P=[(cx+r*math.cos(a+t),cy+r*math.sin(a+t)) for r,t in pts]
        o+=f'<path d="M{P[0][0]:.1f} {P[0][1]:.1f}L{P[1][0]:.1f} {P[1][1]:.1f}A{r2i} {r2i} 0 0 1 {P[2][0]:.1f} {P[2][1]:.1f}L{P[3][0]:.1f} {P[3][1]:.1f}A{r1i} {r1i} 0 0 0 {P[0][0]:.1f} {P[0][1]:.1f}Z" fill="{fill}" stroke="{fill}" stroke-width="{2*rad}" stroke-linejoin="round"/>'
    return o
def c(cx,cy,r,fill,ex=""): return f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="{fill}" {ex}/>'
def reel(cx,cy,R,n=6,hub=True):
    o=c(cx,cy+10,R,"#000",'opacity=".7" filter="url(#sh2)"')+c(cx,cy,R+11,"#0b0c0d")+c(cx,cy,R,"url(#reel)")
    o+=ringwin(cx,cy,R*.40,R*.84,n,36)
    if hub: o+=c(cx,cy,R*.25,"#0b0c0d")+c(cx,cy,R*.15,"#ff6a2b",'opacity=".9" filter="url(#glow)"')+c(cx,cy,R*.15,"url(#or)")
    return o
def loupe(cx,cy,R,w,hx,hy,hw,inner,gap="#0b0c0d",col="url(#or)"):
    a=math.atan2(hy-cy,hx-cx); sx,sy=cx+(R-2)*math.cos(a),cy+(R-2)*math.sin(a)
    ln=lambda wd,cl,ex="":f'<line x1="{sx:.1f}" y1="{sy:.1f}" x2="{hx}" y2="{hy}" stroke="{cl}" stroke-width="{wd}" stroke-linecap="round" {ex}/>'
    o=c(cx,cy+12,R+w/2+6,"#000",'opacity=".7" filter="url(#sh2)"')+ln(hw+30,gap)+c(cx,cy,R+w/2+15,gap)
    o+=ln(hw,"#e4571b")+c(cx,cy,R,"url(#glass)",f'stroke="{col}" stroke-width="{w}"')+inner
    return o
DOT=lambda x,y:c(x,y,34,"#f6f7f4",'opacity=".55" filter="url(#glow)"')+c(x,y,34,"#f6f7f4")
def slot(x,y,w,h,col,g=12):
    return rr(x,y+4,w,h,h/2,"#fff",'opacity=".2"')+rr(x,y,w,h,h/2,"#0b0c0d")+(rr(x+g,y+g,w-2*g,h-2*g,(h-2*g)/2,col,'opacity=".8" filter="url(#glow)"')+rr(x+g,y+g,w-2*g,h-2*g,(h-2*g)/2,col) if col else "")
def B():
    s=base()+screen(212,204,556,590,48)+reel(474,430,202)
    s+=drawer(184,566,612,118,30,slot=False)+drawer(184,706,612,118,30,slot=False)
    s+=slot(384,599,212,52,"#4d86ff",13)+slot(384,739,212,52,"#ffcb2e",13)
    return s+loupe(706,300,112,40,842,450,48,DOT(706,300))
def S(px):
    """The smallest sizes: bigger shapes, fewer of them, edges on whole pixels."""
    u=1024/px; s=base(); n=lambda v:v*u
    if px==32:
        s+=screen(n(6),n(6),n(19),n(14),30)
        s+=c(440,410,186,"#f3f4f1")+ringwin(440,410,72,158,5,40,rad=8)+c(440,410,40,"#ff6a2b")
        rows=[(18,"#4d86ff"),(23,"#ffcb2e")]; h=4; x,w=5,19; sx,sw=12,5; sh=2; off=1
        L=loupe(n(22),n(9.5),n(3.6),n(1.7),n(26.5),n(14.5),n(1.9),c(n(22),n(9.5),n(1.1),"#f6f7f4"))
    else:
        s+=screen(n(3),n(3),n(9),n(7),20)+c(n(7),n(6.5),n(3.4),"#f3f4f1")+c(n(7),n(6.5),n(1.9),"#0b0c0d")+c(n(7),n(6.5),n(1),"#ff6a2b")
        rows=[(9,"#4d86ff"),(11.5,"#ffcb2e")]; h=2; x,w=3,9; sx,sw=6,3; sh=1; off=.5
        L=c(n(11.3),n(4.7),n(2.9),"#0b0c0d")+loupe(n(11.3),n(4.7),n(1.7),n(1),n(13.4),n(7.2),n(1.1),"")
    for y,col in rows: s+=rr(n(x)-10,n(y)-10,n(w)+20,n(h)+20,30,"#0e0e0f")+rr(n(x),n(y),n(w),n(h),24,"#4a4a4f")+rr(n(sx),n(y+off),n(sw),n(sh),10,col)
    return s+L
def write(name,body,w):
    open(name+".svg","w").write(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">{DEFS}{body}</svg>')
    subprocess.run(["rsvg-convert","-w",str(w),"-h",str(w),name+".svg","-o",name+".png"],check=True)
if __name__=="__main__":
    import os
    os.makedirs("AppIcon.iconset",exist_ok=True)
    write("AppIcon",B(),1024); write("AppIcon-small",S(32),32); write("AppIcon-tiny",S(16),16)
    for pt,k in [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)]:
        px=pt*k; src="AppIcon-tiny" if px==16 else "AppIcon-small" if px==32 else "AppIcon"
        subprocess.run(["rsvg-convert","-w",str(px),"-h",str(px),src+".svg","-o",f"AppIcon.iconset/icon_{pt}x{pt}{'@2x' if k==2 else ''}.png"],check=True)
    subprocess.run(["iconutil","-c","icns","AppIcon.iconset","-o","AppIcon.icns"],check=True)
