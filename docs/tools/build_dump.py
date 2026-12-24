import json,sys
p=r'D:/Atomic/Desktop/HarmonyOS/docs/layout.json'
j=json.loads(open(p,encoding='utf-8',errors='ignore').read())
res=[]
def walk(n):
    a=n.get('attributes',{})
    t=a.get('text','')
    b=a.get('bounds','')
    if t and b:
        res.append((t,b))
    for c in n.get('children',[]):
        walk(c)
walk(j)
kw=sys.argv[1] if len(sys.argv)>1 else ''
for t,b in res:
    if kw in t:
        print(t,'|',b)
