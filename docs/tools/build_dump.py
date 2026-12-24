import json, os, sys

# layout.json 为 uitest dumpLayout 生成的临时文件（已被 .gitignore 忽略）
# 用法：python docs/tools/build_dump.py [关键词] [layout.json 路径]
p = sys.argv[2] if len(sys.argv) > 2 else os.path.join(
    os.path.dirname(os.path.abspath(__file__)), '..', 'layout.json')
j = json.loads(open(p, encoding='utf-8', errors='ignore').read())
res = []


def walk(n):
    a = n.get('attributes', {})
    t = a.get('text', '')
    b = a.get('bounds', '')
    if t and b:
        res.append((t, b))
    for c in n.get('children', []):
        walk(c)


walk(j)
kw = sys.argv[1] if len(sys.argv) > 1 else ''
for t, b in res:
    if kw in t:
        print(t, '|', b)
