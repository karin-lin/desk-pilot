# -*- coding: utf-8 -*-
# 把补过的源码抄一份测试用的：去掉自检和入口，把真正碰系统的那几下换成假的。只换调用，不改判断
import sys,os,glob,re
src,out=sys.argv[1:3]; os.makedirs(out,exist_ok=True)
skip=('SelfTest','Render.swift','main.swift')
def sub(name,s):
    def one(a,b,n=1):
        nonlocal s
        assert s.count(a)==n,(name,a,s.count(a)); s=s.replace(a,b)
    if name=='Voice.swift':
        one('  func stamp() -> UInt64? { lock.withLock { open.isEmpty ? taken : nil } }','  func stamp() -> UInt64? { Seam.hit("领号前"); defer { Seam.hit("领号后") }; return lock.withLock { open.isEmpty ? taken : nil } }')
        one('  func holds(_ n: UInt64) -> Bool { lock.withLock { open.isEmpty && taken == n } }','  func holds(_ n: UInt64) -> Bool { Seam.hit("认号前"); let ok = lock.withLock { () -> Bool in let ok = open.isEmpty && taken == n; if ok { Seam.held() }; return ok }; Seam.hit(ok ? "认号后" : "认号没过"); return ok }')
    if name=='Voice.swift': one('  func state(_ now: Double = mono()) -> State { lock.withLock {','  func state(_ now: Double = mono()) -> State { defer { Seam.hit("看门后") }; return lock.withLock {')
    if name=='Input.swift':
        for h in ('func mouse(_ t: CGEventType, _ p: CGPoint, clicks: Int = 1, flags: CGEventFlags = []) -> Bool {','func key(_ c: CGKeyCode, _ down: Bool, _ f: CGEventFlags = [], to pid: pid_t = 0) -> Bool {','func wheel(_ dy: Int32, _ dx: Int32 = 0) -> Bool {','func unicode(_ s: String, to pid: pid_t = 0) -> Bool {'): one(h+' ',h+' Seam.hit("到发出口"); '+('return ' if 'wheel' in h else ''))
        one('if pid == 0 { e?.post(tap: .cghidEventTap) } else { e?.postToPid(pid) }','Seam.leak("真发事件")')
    if name=='Hand.swift':
        one('func mayFocus(bringing: Bool = false) throws { ','func mayFocus(bringing: Bool = false) throws { defer { Seam.hit("看前台后") }; ')
        one('    if let d = Self.desk { d.pressed += 1; return d.answer }\n','')
        one('    if let d = Self.desk { return d.acts }\n','')
        one('running.activate(options: [])','Seam.leak("真切前台")')
        one('func raise(_ p: pid_t) { front = p;','func raise(_ p: pid_t) { Seam.land(p == NSRunningApplication.current.processIdentifier ? "切到前台" : "还前台", clean: p != NSRunningApplication.current.processIdentifier); front = p;')
    if name in('Agent.swift','Gate.swift'):
        s=s.replace('Task.sleep(nanoseconds:','vsleep(')
        s=s.replace('NSWorkspace.shared.open(','fakeOpen(').replace('NSWorkspace.shared.openApplication(at:','fakeOpenApp(')
    if name=='NativeDecision.swift': # 正式源码里测试版一律不许翻页；这一份的滚动条是假的，才放开来测
        one('    #if TESTING\n    throw CancellationError()\n    #else\n    guard valid(),let w=window','    guard valid(),let w=window'); one('    return "unverified"\n    #endif\n','    return "unverified"\n')
    if name=='Geometry.swift': one('/ 1e6 + monoAhead }','/ 1e6 + VT.ahead }')
    s=re.sub(r'NSPasteboard\.general\b','FakePaste.general',s); s=s.replace('CGEvent.tapCreate(','fakeTap(')
    s=re.sub(r'(\w+\??)\.post\(tap: \.cghidEventTap\)',r'Seam.leak("真发事件")',s)
    assert '.post(tap' not in s and 'postToPid' not in s.replace('postToPid: 是','') or name!='Input.swift',name
    return s
for f in glob.glob(src+'/*.swift'):
    b=os.path.basename(f)
    if b.startswith(skip[0]) or b in skip[1:]: continue
    s=sub(b,open(f,encoding='utf-8').read()); open(out+'/'+b,'w',encoding='utf-8').write(s)
