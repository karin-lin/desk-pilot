# -*- coding: utf-8 -*-
# 故意改坏一处，看测试抓不抓得到。改的是抄出来的副本，不碰 src。先跑过 run.sh（要用它编好的笼子对照），再跑这个
#   python3 -I offline/freeze/mutate.py            全跑，约二十分钟
#   python3 -I offline/freeze/mutate.py 名字,名字    只跑这几处；JOBS=4 改并行数
# 抓到 = 有断言没过。超时、崩溃单独报，不算抓到（没改坏的程序在机器忙的时候也会超时，12-24 栽过一次）
import json,os,shutil,subprocess,sys,tempfile
from concurrent.futures import ThreadPoolExecutor
H=os.path.dirname(os.path.realpath(__file__)); V=os.path.realpath(H+'/../..'); SRC=os.path.realpath(os.environ.get('SRC',V+'/src')); OUT=os.path.realpath(os.environ.get('OUT',V+'/build/freeze')); LIVE=os.path.realpath(H+'/../live-turn')
F=['-swift-version','5','-target','arm64-apple-macos26.0','-module-cache-path',OUT+'/mc','-Onone']; M=json.load(open(H+'/mutants.json',encoding='utf-8'))
if os.path.exists(SRC+'/Recheck.swift'): M+=json.load(open(H+'/mutants-画面.json',encoding='utf-8')) # 第七层的
NEXT=os.path.exists(SRC+'/Reflex.swift')
if NEXT: M+=json.load(open(H+'/mutants-合并.json',encoding='utf-8'))+json.load(open(H+'/mutants-稳定.json',encoding='utf-8')) # “停，往回一点，点第二个”、本机快速通道、翻页
KNOWN={m['name']:m['why'] for m in M if m.get('why')} # 早查明抓不到、或者表现就是空转的，写着原因
def run(c,to=150):
    try: return subprocess.run(c,capture_output=True,text=True,errors='replace',timeout=to)
    except subprocess.TimeoutExpired: return None
def build(d,kind):
    b,o=d+'/src',d+'/'+kind; os.makedirs(o,exist_ok=True); sw=lambda *a:run(['swiftc',*F,*a,'-o',o+'/t'],300); py=lambda s,*a:run([sys.executable,'-I',H+'/'+s,*a])
    al=lambda p:sorted(p+'/'+x for x in os.listdir(p) if x.endswith('.swift'))
    if kind=='live': r=sw('-D','LIVE_TURN_TEST',d+'/LiveTurn.swift',LIVE+'/main.swift')
    elif kind=='logic': py('slice.py',b,o+'/agent.swift'); r=sw('-D','WATCH_TEST','-parse-as-library',*[f'{b}/{x}.swift' for x in('Voice','Utterance','CaptureStamp','Stream','Live','Recheck') if os.path.exists(f'{b}/{x}.swift')],o+'/agent.swift',H+'/stub.swift',H+'/logic.swift')
    elif kind=='world': py('copy.py',b,o+'/src'); r=sw('-D','TESTING','-wmo','-parse-as-library',*al(o+'/src'),*[f'{H}/{x}.swift' for x in('fake','world','extra')])
    else: py('prep.py',b,o+'/src'); r=sw('-D','TESTING','-wmo','-parse-as-library',*al(o+'/src'),H+'/panel.swift',H+'/sweep.swift',H+('/vision.swift' if os.path.exists(b+'/Recheck.swift') else '/novision.swift'),*[H+'/'+x for x in(('follow.swift','page.swift','target.swift','soak.swift','steady.swift') if NEXT else('nofollow.swift',))])
    return r is not None and r.returncode==0
def cage(d,kind,n,*a): return ['bash',H+'/cage.sh',f'{d}/{kind}/t',n,*[x.replace('@',f'{os.path.realpath(d)}/{kind}/run/{n}/run') for x in a]]
def shots(d,test): # 一种测试要起哪几个进程
    if test=='逻辑': return 'logic',[cage(d,'logic','a','200')]
    if test=='长句': return 'logic',[cage(d,'logic','b','0')]
    if test=='接线': return 'panel',[cage(d,'panel',f'p{i}','@','panel',str(i),'8') for i in range(8)]
    if test=='画面': return 'panel',[cage(d,'panel',f'v{i}','@','vision',str(i),'8') for i in range(8)]
    if test in('后半句','快速','翻页'): return 'panel',[cage(d,'panel',f'{test}{i}','@',{'后半句':'follow','快速':'reflex','翻页':'page'}[test],str(i),'8') for i in range(8)]
    if test=='稳': return 'panel',[cage(d,'panel',f'稳{i}','@','steady',str(i),'6') for i in range(6)]
    if test=='单项': return 'world',[cage(d,'world','x','@','extra','all')]
    if test=='状态机': return 'live',[cage(d,'live','l','4000','9')]
    return 'world',[cage(d,'world',f'g{e}','@','each',test,e,'0','1') for e in('noise','words')]
def one(m):
    d=tempfile.mkdtemp(prefix='mut-',dir=OUT); odd=[]
    try:
        if m['file']=='LiveTurn': shutil.copy(LIVE+'/LiveTurn.swift',d); p=d+'/LiveTurn.swift'
        else: shutil.copytree(SRC,d+'/src'); p=f"{d}/src/{m['file']}.swift"
        s=open(p,encoding='utf-8').read()
        for a,b in m['edits']:
            if s.count(a)!=1: return m['name'],'锚点不对 %d 处'%s.count(a)
            s=s.replace(a,b)
        open(p,'w',encoding='utf-8').write(s); built=set()
        for t in m['tests']:
            kind,cmds=shots(d,t)
            if kind not in built:
                if not build(d,kind): return m['name'],'编不过'
                built.add(kind)
            with ThreadPoolExecutor(4) as ex: rs=list(ex.map(run,cmds))
            bad=[x.strip() for r in rs if r for x in r.stdout.splitlines() if x.strip().startswith(('✗','没过'))]
            if bad: return m['name'],f'抓到 {len(bad)} 条：{bad[0][:110]}'
            odd+=[f'{t} '+('超时' if r is None else f'退出 {r.returncode}') for r in rs if r is None or r.returncode]
        return m['name'],'只有'+'、'.join(odd)+'，不算抓到' if odd else '漏掉'
    finally: shutil.rmtree(d,ignore_errors=True)
pick=sys.argv[1].split(',') if len(sys.argv)>1 else None; todo=[m for m in M if not pick or m['name'] in pick]; left=[]
with ThreadPoolExecutor(int(os.environ.get('JOBS','4'))) as ex:
    for n,r in ex.map(one,todo):
        if not r.startswith('抓到'): left.append(n); r+=('（早查明：'+KNOWN[n]+'）') if n in KNOWN else ''
        print(n,'—',r,flush=True)
new=[n for n in left if n not in KNOWN]; print(f'共 {len(todo)} 处，抓到 {len(todo)-len(left)}，早查明的 {len(left)-len(new)}，新的没抓到 {len(new)} {new}'); sys.exit(bool(new))
