import json,hashlib,subprocess,re,sys
def get(u): return subprocess.run(['curl','-sL',u],capture_output=True,text=True).stdout
def pre(n): h=hashlib.md5(n.encode()).hexdigest(); return h[0],h[1],h[2]
def versions(n):
    a,b,c=pre(n); t=get(f"https://cdn.cocoapods.org/all_pods_versions_{a}_{b}_{c}.txt")
    for l in t.splitlines():
        p=l.split('/')
        if p[0]==n: return p[1:]
    return []
def vt(v): return tuple(int(x) if x.isdigit() else 0 for x in re.split(r'[.]',v.split('-')[0]))
def ok(v,reqs):
    if '-' in v: return False
    for r in reqs:
        r=r.strip(); m=re.match(r'(~>|>=|<=|<|>|=)?\s*(\S+)',r); op,rv=m.group(1) or '=',m.group(2)
        a,b=vt(v),vt(rv)
        if op=='~>':
            parts=rv.split('.'); up=list(vt(rv)[:max(1,len(parts)-1)]); up[-1]+=1
            if not(a>=b and a<tuple(up)): return False
        elif op=='>=' and not a>=b: return False
        elif op=='<' and not a<b: return False
        elif op=='>' and not a>b: return False
        elif op=='<=' and not a<=b: return False
        elif op=='=' and not a==b: return False
    return True
reqs={}; specs={}
queue=[('MLKitTranslate',['4.0.0']),('MLKitLanguageID',['~> 4.0'])]
order=[]
while queue:
    n,r=queue.pop(0); root=n.split('/')[0]
    reqs.setdefault(root,[]).extend(r if isinstance(r,list) else [r])
    vs=[v for v in versions(root) if ok(v,reqs[root])]
    if not vs: print("NO VERSION",root,reqs[root]); continue
    v=max(vs,key=vt)
    if specs.get(root,{}).get('version')==v and n in specs[root].get('_subs',set()): continue
    a,b,c=pre(root)
    if specs.get(root,{}).get('version')!=v:
        s=json.loads(get(f"https://cdn.cocoapods.org/Specs/{a}/{b}/{c}/{root}/{v}/{root}.podspec.json")); s['_subs']=set(); specs[root]=s
        json.dump({k:x for k,x in s.items() if k!='_subs'},open(f"spec_{root}.json",'w'),indent=1)
    s=specs[root]; s['_subs'].add(n)
    deps=dict(s.get('dependencies',{}))
    subs=[n.split('/',1)[1]] if '/' in n else ([s['default_subspecs']] if isinstance(s.get('default_subspecs'),str) else s.get('default_subspecs',[]) or [x['name'] for x in s.get('subspecs',[])][:0])
    for ss in s.get('subspecs',[]):
        if ss['name'] in subs: deps.update(ss.get('dependencies',{})); 
    for d,dr in deps.items():
        if d.startswith(root+'/') : queue.append((d,dr)); continue
        queue.append((d,dr))
for k,s in specs.items(): print(k,s['version'],sorted(s['_subs']),'src:',s.get('source',{}).get('http') or s.get('source',{}).get('git'),'vend:',bool(s.get('vendored_frameworks')))
