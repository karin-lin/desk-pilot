# -*- coding: utf-8 -*-
# 测试 App 用的源码：先照 offline/freeze/prep.py 把碰系统的调用全换成假的，再做下面几处。只改抄出来的那份，src/ 一个字不动
#   1 时间改回真的（测试台里等待是跳过去的，给人用不行）  2 麦克风放开，但要他在窗口里点了才开
#   3 弹权限框、录屏、联网、起别的程序：改成当场拦下并记一笔  4 记下每口气的计时，好算“说完到点中”
import sys,os,re,glob,subprocess
src,out=sys.argv[1:3]; H=os.path.dirname(os.path.abspath(__file__))
subprocess.run([sys.executable,'-I',H+'/../offline/freeze/prep.py',src,out],check=True)
def edit(f,pairs):
    p=out+'/'+f; s=open(p,encoding='utf-8').read()
    for a,b,n in pairs: assert s.count(a)==n,(f,a[:70],s.count(a)); s=s.replace(a,b)
    open(p,'w',encoding='utf-8').write(s)
edit('zz_fake.swift',[('Int32 { Seam.hit("睡"); VT.add(Double(us) / 1000); sched_yield(); return 0 }','Int32 { Darwin.usleep(us) }',1),
 ('async throws { Seam.hit("睡"); VT.add(Double(ns) / 1e6); await Task.yield(); if Task.isCancelled { throw CancellationError() } }','async throws { try await Task.sleep(nanoseconds: ns) }',1)])
p=out+'/zz_fake.swift'; s=open(p,encoding='utf-8').read()
s,n=re.subn(r'  static func hit\(_ s: String\) \{ if side .*\n','  static func hit(_ s: String) {}\n',s); assert n==1
a='seq += 1; lands_.append('; assert s.count(a)==1; s=s.replace(a,'seq += 1; if lands_.count > 2000 { lands_.removeFirst(1000) }; Lab.landed(s, clean); lands_.append(')
a='static func leak(_ s: String) { '; assert s.count(a)==1; s=s.replace(a,a+'Lab.leaked(s); '); open(p,'w',encoding='utf-8').write(s)
edit('Voice.swift',[('    throw Fail("测试版不开真麦克风") // 一开就会弹系统权限框\n','    guard Lab.mic else { throw Fail("麦克风没开：要在窗口里点“打开麦克风”") }\n    guard Self.hasInput else { throw Fail(Self.missing) }\n    guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Fail("还没有“麦克风”权限") }\n',1),
 ('      currentUtterance = t\n','      currentUtterance = t; Lab.breath = t\n',1)])
edit('Perm.swift',[('_ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)','Seam.leak("弹辅助功能授权框")',1),('CGRequestScreenCaptureAccess()','Seam.leak("弹录屏授权框")',1),('AVCaptureDevice.requestAccess(for: .audio) { _ in }','Seam.leak("弹麦克风授权框")',1)])
total={'SCShareableContent.excludingDesktopWindows(':0,'URLSession(configuration':0,'Process()':0}
for f in glob.glob(out+'/*.swift'):
    s0=s=open(f,encoding='utf-8').read()
    if os.path.basename(f).startswith('zz_'): continue
    for a,b in (('SCShareableContent.excludingDesktopWindows(','Fenced.screen('),('URLSession(configuration','Fenced.net(configuration'),('Process()','Fenced.program()')): total[a]+=s.count(a); s=s.replace(a,b)
    if s!=s0: open(f,'w',encoding='utf-8').write(s)
assert all(total.values()),total; print('拦下的真调用点',total)