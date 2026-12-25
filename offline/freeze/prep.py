# -*- coding: utf-8 -*-
# 接线测试用的源码：先照 copy.py 换掉系统调用，再把小窗里两个等待时间换成可调的；World 改成能接真小窗的 Agent 和 VoiceRoute
import sys,os,subprocess,re
src,out=sys.argv[1:3]; F=os.path.dirname(os.path.abspath(__file__))+'/'
subprocess.run([sys.executable,'-I',F+'copy.py',src,out],check=True)
def edit(p,pairs):
    s=open(p,encoding='utf-8').read()
    for a,b in pairs: assert s.count(a)==1,(p,a[:60],s.count(a)); s=s.replace(a,b)
    open(p,'w',encoding='utf-8').write(s)
edit(out+'/Panel.swift',[('try await Task.sleep(nanoseconds: 10_000_000_000) } catch','try await Task.sleep(nanoseconds: Knob.fix) } catch'),('try? await Task.sleep(nanoseconds: 10_000_000_000)','try? await Task.sleep(nanoseconds: Knob.more)')])
edit(out+'/Speak.swift',[('  private func voice(_ l: String) -> AVSpeechSynthesisVoice? { if known[l] == nil','  private func voice(_ l: String) -> AVSpeechSynthesisVoice? { return nil; if known[l] == nil'), # 笼子里查不到音色，系统组件会反复查、白占处理器
  ('  func mine(_ t: String) -> Bool {\n','  func pretend(_ s: String) { lock.withLock { last = s; until = mono() + 1000 } } // 测试用：假装刚念完这句\n  func mine(_ t: String) -> Bool {\n')])
edit(out+'/Agent.swift',[('NSWorkspace.shared.urlForApplication(toOpen: u)','Optional(URL(fileURLWithPath: "/假的/假浏览器.app"))'),('let id = Bundle(url: url)?.bundleIdentifier ?? "", name','let id = Bundle(url: url)?.bundleIdentifier ?? "com.example.fake", name'), # 不问系统默认浏览器是谁
  ('if Safety.appDenied(id: r.bundleIdentifier, name: r.localizedName ?? "") || r.bundleIdentifier != id {','if let f = fakeID { if f != id { throw Fail("假的也对不上") } } else if Safety.appDenied(id: r.bundleIdentifier, name: r.localizedName ?? "") || r.bundleIdentifier != id {'),('let created = Reply(b, msg, img)','Asked.mark(); let created = Reply(b, msg, img)')])
edit(out+'/Controller.swift',[('NSWorkspace.shared.openApplication(at: ','fakeOpenApp('), # 接口那边打开 App 也只走假的
  ('if Safety.appDenied(id: r.bundleIdentifier, name: r.localizedName ?? "") || r.bundleIdentifier != id {','if let f = fakeID { if f != id { throw Err("denied_app", "假的也对不上") } } else if Safety.appDenied(id: r.bundleIdentifier, name: r.localizedName ?? "") || r.bundleIdentifier != id {')])
edit(out+'/SceneFeed.swift',[('  func stop() { if let s = lock.withLock({ session }) { retire(s) } }\n','  func stop() { if let s = lock.withLock({ session }) { retire(s) } }\n  func pretend() { lock.withLock { session = Session() } } // 测试用：假装看屏开着\n  func rig(_ check: @escaping (Hand?) -> Bool) -> Live { let s = Session(); s.check = check; s.fits = { check($0) }; s.window = 1; s.app = .current; s.active = true; lock.withLock { session = s }; return s.live } // 测试用：会话是真的，窗口认不认得由测试说了算\n')])
s=open(F+'fake.swift',encoding='utf-8').read(); open(out+'/zz_fake.swift','w',encoding='utf-8').write(s)
s=open(F+'world.swift',encoding='utf-8').read()
def one(a,b):
    global s; assert s.count(a)==1,(a[:60],s.count(a)); s=s.replace(a,b)
one('let agent = Agent(), route = VoiceRoute(), d = Hand.Desk()','let agent: Agent, route: VoiceRoute, wired: Bool, d = Hand.Desk()')
one('init(front: Bool = true) {','init(front: Bool = true, wire: (Agent, VoiceRoute)? = nil) { agent = wire?.0 ?? Agent(); route = wire?.1 ?? VoiceRoute(); wired = wire != nil')
one('    agent.log = { [unowned self] s, _ in l.withLock { logs.append(s) } }; agent.status = { [unowned self] s in l.withLock { stats.append(s) } }; agent.confirm','    if wired { let a = agent.log, b = agent.status; agent.log = { [unowned self] s, k in a(s, k); l.withLock { logs.append(s) } }; agent.status = { [unowned self] s in b(s); l.withLock { stats.append(s) } } }\n    else { agent.log = { [unowned self] s, _ in l.withLock { logs.append(s) } }; agent.status = { [unowned self] s in l.withLock { stats.append(s) } } }\n    if !wired { agent.confirm')
one('return 0 }\n    route.connect','return 0 } }\n    if !wired { route.connect')
one('    _ = route.beginTask { agent.arm() }\n    agent.pretend','    _ = route.beginTask { agent.arm() } }\n    agent.pretend')
i=s.index('@main enum Boundary'); s=s[:i]
open(out+'/zz_world.swift','w',encoding='utf-8').write(s)
s=open(F+'extra.swift',encoding='utf-8').read()
s=s.replace('final class Script: Thinker { let f:','final class Script: Thinker { var swap: ((Int, String, World) async -> String)?; let f:').replace('let s = await f(n, t, w); piece(s)','let s = await (swap ?? f)(n, t, w); piece(s)'); assert 'swap ?? f' in s and 'var swap' in s
if 'func lastly' not in open(out+'/Input.swift',encoding='utf-8').read(): s=s.replace('I.lastly(q); ','') # 底版没有这个口子
open(out+'/zz_extra.swift','w',encoding='utf-8').write(s)
