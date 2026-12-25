#!/usr/bin/env python3
# MCP 接口的压力测试。只发握手、ping、工具清单、status、坏消息和不存在的工具：一个动作都不发，不看屏，不开窗。
# 用法：python3 -I offline/mcp_soak.py build/DeskPilot.app/Contents/MacOS/DeskPilot
import json,os,select,signal,subprocess,sys,threading,time
B=os.path.abspath(sys.argv[1]); bad=[]
class C:
    def __init__(s): s.p=subprocess.Popen([B,'--mcp'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,bufsize=0); s.got=[]; s.l=threading.Condition(); s.run=True; s.gate=threading.Event(); s.gate.set(); s.t=threading.Thread(target=s.pump,daemon=True); s.t.start()
    def pump(s):
        b=b''
        while True:
            s.gate.wait(); d=os.read(s.p.stdout.fileno(),1<<16)
            if not d: break
            b+=d; *ls,b=b.split(b'\n')
            with s.l: s.got+=[json.loads(x) for x in ls if x]; s.l.notify_all()
        with s.l: s.run=False; s.l.notify_all()
    def raw(s,b): s.p.stdin.write(b)
    def send(s,i,m,p=None): s.raw((json.dumps({"jsonrpc":"2.0",**({} if i is None else {"id":i}),"method":m,**({} if p is None else {"params":p})})+'\n').encode())
    def wait(s,f,t=10):
        e=time.time()+t
        with s.l:
            while True:
                r=[x for x in s.got if f(x)]
                if r: return r[0]
                if not s.run or time.time()>e: return None
                s.l.wait(max(0.01,e-time.time()))
    def ask(s,i,m,p=None,t=10): s.send(i,m,p); return s.wait(lambda x:x.get('id')==i,t)
    def hello(s): return s.ask('h','initialize',{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"soak","version":"1"}})
    def bye(s,t=4):
        t0=time.time(); s.p.stdin.close()
        try: s.p.wait(t); return time.time()-t0
        except subprocess.TimeoutExpired: s.p.terminate(); return None
def no(n,x=''): bad.append(n); print('✗',n,str(x)[:300])
def ok(n,c,x=''): print('过',n,x) if c else no(n,x)
def size(pid): o=subprocess.run(['ps','-o','rss=,time=','-p',str(pid)],capture_output=True,text=True).stdout.split(); return int(o[0])/1024 if o else 0
def files(pid): return subprocess.run(['lsof','-p',str(pid)],capture_output=True,text=True).stdout.count('\n')
def kids(): return subprocess.run(['pgrep','-f',B+' --guard'],capture_output=True,text=True).stdout.split()
# 一、反复开关：关管道、直接杀客户端那头、叫它退，都要在几秒内退干净
def cycles():
    slow=0; before=len(kids())
    for i in range(24):
        c=C(); h=c.hello()
        if not h or h['result']['serverInfo']['name']!='deskpilot': no('第 %d 次没握上手'%i,h); c.p.terminate(); continue
        if i%3==0: d=c.bye()
        elif i%3==1:
            t0=time.time(); c.raw(b'{"jsonrpc":"2.0","id":9,"meth'); d=c.bye(); d=None if d is None else time.time()-t0 # 半行就断
        else:
            t0=time.time(); c.p.send_signal(signal.SIGTERM)
            try: c.p.wait(4); d=time.time()-t0
            except subprocess.TimeoutExpired: c.p.kill(); d=None
        if d is None: no('第 %d 次关不掉'%i)
        else: slow=max(slow,d)
    time.sleep(1); ok('开关 24 次都退干净',len(kids())<=before,'最慢 %.2f 秒，多出来的守护 %d'%(slow,len(kids())-before))
# 二、坏消息：每条之后还答得上话
def dirty():
    c=C(); c.hello(); J=lambda **k:(json.dumps({"jsonrpc":"2.0",**k})+'\n').encode(); n=0
    L=[('坏 JSON',b'{"a":\n'),('空行',b'\n\n  \n'),('不是 UTF-8',b'\xff\xfe{"id":1}\xc3\x28\n'),('零字节',b'\x00\x00\n'),('批量数组',b'[{"jsonrpc":"2.0","id":1,"method":"ping"}]\n'),('一个数',b'42\n'),('一个字符串',b'"x"\n'),('空值',b'null\n'),
       ('嵌套很深',b'['*20000+b'\n'),('嵌套很深但合法',b'{"a":'*400+b'1'+b'}'*400+b'\n'),('超大数',b'{"jsonrpc":"2.0","id":1e999,"method":"ping"}\n'),('负零 id',b'{"jsonrpc":"2.0","id":-0.0,"method":"ping"}\n'),('缺 method',J(id=5)),('method 是数',J(id=6,method=7)),('params 是数组',J(id=7,method='tools/call',params=[1])),
       ('params 是空',J(id=8,method='tools/call')),('没这个工具',J(id=9,method='tools/call',params={"name":"没有的","arguments":{}})),('name 是数',J(id=10,method='tools/call',params={"name":3})),('参数是数组',J(id=11,method='tools/call',params={"name":"没有的","arguments":[1]})),
       ('没这个方法',J(id=12,method='x/y')),('id 是对象',J(id={"a":1},method='ping')),('id 是数组',J(id=[1],method='ping')),('id 是真假',J(id=True,method='ping')),('取消没有的',J(method='notifications/cancelled',params={"requestId":"没有"})),('取消不带编号',J(method='notifications/cancelled')),('没 id 的方法',J(method='ping')),
       ('重复键',b'{"jsonrpc":"2.0","id":13,"id":14,"method":"ping"}\n'),('表情和孤立代理',b'{"jsonrpc":"2.0","id":"\\ud800","method":"ping"}\n'),('很长的 id',J(id='x'*200000,method='ping')),('9 MB 一行',b'{"x":"'+b'a'*9_000_000+b'"}\n'),('7 MB 合法',J(id=15,method='ping',params={"x":'a'*7_000_000})),('status 乱参数',J(id=16,method='tools/call',params={"name":"status","arguments":{"a":[1e308,-1e308]}}))]
    for name,b in L:
        try: c.raw(b)
        except BrokenPipeError: no('坏消息：'+name,'管道断了'); break
        n+=1; r=c.ask('k%d'%n,'ping')
        if r is None or r.get('result')!={}: no('坏消息「%s」以后答不上话'%name,(r,c.p.poll())); break
    ok('坏消息 %d 种，每种以后都还答得上话'%n,n==len(L)); err=[x for x in c.got if 'error' in x]; ok('坏消息有明白的报错',len(err)>=8,'报错 %d 条'%len(err)); ok('收得了场',c.bye() is not None)
# 三、同一个进程连发几万条，看答得全不全、内存和句柄涨不涨
def flood():
    c=C(); c.hello(); N=30000; t0=time.time(); marks=[]; pid=c.p.pid
    for k in range(N):
        i=k+100
        if k%150==7: c.send(i,'tools/call',{"name":"status","arguments":{}})
        elif k%50==3: c.send(i,'tools/list')
        elif k%50==9: c.send(i,'x/y')
        else: c.send(i,'ping')
        if k%1000==999:
            if not c.wait(lambda x:x.get('id')==i,20): no('连发到第 %d 条没人答'%k); break
            with c.l: ids=[x.get('id') for x in c.got if x.get('id')!='h']; c.got=[]
            if sorted(ids)!=list(range(i-999,i+1)): no('第 %d 条前后答得不全或重复'%k,(len(ids),len(set(ids))))
            if k in(4999,N-1): marks.append((size(pid),files(pid)))
    ms=(time.time()-t0)*1000/N; ok('连发 %d 条一条不少'%N,len(marks)==2,'平均 %.2f 毫秒一条'%ms)
    if len(marks)==2: ok('内存、句柄不涨',marks[1][0]-marks[0][0]<12 and marks[1][1]<=marks[0][1]+3,'%.1f 到 %.1f MB，句柄 %d 到 %d'%(marks[0][0],marks[1][0],marks[0][1],marks[1][1]))
    ok('收得了场',c.bye() is not None)
# 四、对方很久不读回复：不能卡死、不能丢着不退
def deaf():
    c=C(); c.hello(); c.gate.clear(); c.send('z','ping'); time.sleep(.2); done=threading.Event()
    def pour():
        try:
            for k in range(4000): c.send(k,'tools/list')
        except (BrokenPipeError,ValueError): pass
        done.set()
    threading.Thread(target=pour,daemon=True).start(); ok('对方不读回复，收消息不堵',done.wait(15)); c.gate.set(); r=c.ask('after','ping',t=20); ok('重新读了以后还答得上',r is not None); got=len([x for x in c.got if isinstance(x.get('id'),int)]); print('  堵着的时候攒下的 4000 条答了',got,'条'); d=c.bye(); ok('收得了场',d is not None)
    c=C(); c.hello(); c.gate.clear(); c.send('z','ping')
    for k in range(600): c.send(k,'tools/list')
    d=c.bye(6); ok('对方不读回复就断开，也退得掉',d is not None,d)
# 五、几个会话各起一个
def many():
    cs=[C() for _ in range(6)]; hs=[c.hello() for c in cs]; ok('六个会话同时握手',all(hs)); rs=[c.ask(i,'tools/call',{"name":"status","arguments":{}}) for i,c in enumerate(cs)]; ok('六个都答 status',all(r and not r['result'].get('isError') for r in rs)); cs[0].p.kill(); rs=[c.ask(99,'tools/call',{"name":"status","arguments":{}}) for c in cs[1:]]; ok('杀掉一个，别的照常',all(rs)); ok('都收得了场',all(c.bye() is not None for c in cs[1:]))
for f in (dirty,cycles,flood,deaf,many): f()
print('没过 %d 项'%len(bad) if bad else '全过'); sys.exit(1 if bad else 0)
