import json,sys,subprocess,time
HDC=r"D:/ProgramFiles/Code/Tool/DevEco Studio/sdk/default/openharmony/toolchains/hdc.exe"
def sh(args):
    r=subprocess.run([HDC]+args,capture_output=True,text=True,encoding='utf-8',errors='ignore',env={**__import__('os').environ,'MSYS_NO_PATHCONV':'1'})
    return r.stdout
def dump():
    sh(['shell','uitest','dumpLayout','-p','/data/local/tmp/layout.json'])
    out=sh(['shell','cat','/data/local/tmp/layout.json'])
    return json.loads(out)
def find(j,kw):
    res=[]
    def walk(n):
        a=n.get('attributes',{})
        t=a.get('text','')
        b=a.get('bounds','')
        if t and b: res.append((t,b))
        for c in n.get('children',[]): walk(c)
    walk(j)
    return [(t,b) for t,b in res if kw in t]
if __name__=='__main__':
    kw=sys.argv[1]
    idx=int(sys.argv[2]) if len(sys.argv)>2 else 0
    j=dump()
    hits=find(j,kw)
    if kw.startswith('='):
        hits=[h for h in hits if h[0]==kw[1:]]
    else:
        ex=[h for h in hits if h[0]==kw]
        if ex: hits=ex
    if not hits:
        print('NOTFOUND',kw); sys.exit(1)
    t,b=hits[idx]
    x1,y1,x2,y2=map(int,b.strip('[]').replace('][',',').split(','))
    cx,cy=(x1+x2)//2,(y1+y2)//2
    print('click',t,(x1,y1,x2,y2),'->',cx,cy)
    sh(['shell','uitest','uiInput','click',str(cx),str(cy)])
