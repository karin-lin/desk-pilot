// 小窗、菜单栏、快捷键、急停。
import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

func onMain(_ f: @escaping @MainActor () -> Void) { DispatchQueue.main.async { MainActor.assumeIsolated { f() } } }

// 关麦和开麦共用按钮。只拦截从云端问答意外回到普通语音的第二次触发。
struct NativeMicGuard {
  private var until = -Double.infinity
  mutating func ended(at now:Double) {until=now+1000}
  func allowsStart(at now:Double)->Bool { now>=until }
}

@MainActor final class Model: ObservableObject {
  struct Line: Identifiable { let id = UUID(); let text: String; let ok: Bool }
  struct Ask { let text: String; let options: [String]; var image: CGImage? = nil; let answer: (Int) -> Void; let at = Date() } // image：要点的那一小块，给人对着看
  enum Hold: String { case no, soon, yes } // 没暂停 / 等手上这一步做完 / 已经停住
  @Published var sightPrompt: Ask?
  private var sightID = UUID()
  @Published var continuousSight = false
  @Published var sightRunning = false
  @Published var input = ""
  @Published var status = ""
  @Published var lines: [Line] = []
  @Published var result: (String, Bool)?
  @Published var busy = false
  @Published var ask: Ask?
  @Published var missing: [String] = []
  @Published var detail = ""
  @Published var partial = "" // 正在说的那句
  @Published var hold = Hold.no
  @Published var locked = false // Claude Code 那边按了停止
  @Published var talk = Store.talk
  let agent = Agent(), voice = Voice(), speak = Speak(), tasks: Tasks; var front: NSRunningApplication?; weak var panel: Panel?
  var shy = false // 测试时不自己露面，免得打扰人
  private(set) var says: [String: String] = [:] // 这次开着期间做完的事的回答，只在内存里，不进存档
  private var spokenEnd: Double?
  private var correctionTimeout: Task<Void, Never>?
  private var now: String?, last: String?, steps = 0, ending = false, swap = false, aloud = false /* 这件事是在对话里说出来的，也用说的回 */, parked: (id: String, held: Bool)?, origins: [String: VoiceRoute.Ticket] = [:] /* 说出来的、还没开工的那几件，各是哪口气 */, drafted: String? /* 听到第二句，替他放进输入框的 */
  private var root: VoiceRoute.Ticket?, tail: [String] = [] // 这件是哪口气说出来的；同一口气的后几段。停下来退回原话时，一起退
  // 喊停那句的后半句（“停，往回一点，点第二个”）：手上这件还没收完场，先记着，一收完就当新的一件办
  private var chase: (text: String, whole: String, ticket: VoiceRoute.Ticket, halts: Int)?, stoodAt: Int?, returned: String? /* 停下来时替他放回输入框的原话 */
  var mic: Voice.State { reader?.state ?? voice.state } // 不存副本，界面和菜单栏每次都现问

  init(_ dir: URL? = nil) {
    tasks = dir.map { Tasks($0) } ?? Tasks()
    agent.sight.changed = { [weak self] reason in onMain {
      guard let self else { return }
      (self.continuousSight,self.sightRunning) = self.agent.sight.state
      if !self.continuousSight && self.nativeActive { self.endNative() }
      if let reason, !self.continuousSight, self.result == nil { self.tell(reason) }
    } }
    voice.quickEndpoint = true; agent.recheck = Store.recheck ? .init() : nil
    agent.status = { s in onMain { self.status = s } }; agent.answered = { o in onMain { self.early(o) } }
    agent.log = { t, ok in onMain { self.add(t, ok); if ok, let n = self.now { self.steps += 1; self.tasks.set(n, note: "做了 \(self.steps) 步") } } } // 存档里只写步数，不写按钮名和输入的字
    agent.confirm = { q, o, pic in await withCheckedContinuation { c in onMain {
      if self.agent.stopped || self.agent.changedPlan { c.resume(returning: o.count - 1); return }
      self.sightPrompt = nil; Overlay.shared.clear(); let once = Once(); self.ask = Ask(text: q, options: o, image: pic) { i in guard once.first() else { return }; self.ask = nil; self.speak.hush(); c.resume(returning: i) }; self.popUp(); self.say(.ask, q) } } }
    agent.show = { r, t, s in onMain { Overlay.shared.show(r, text: t, hold: s) } }
    agent.reins.who = "你"; agent.pointerBusy = { b in DispatchQueue.main.sync { self.panel?.ignoresMouseEvents = b } }
    agent.holding = { b in onMain { guard self.busy, let n = self.now else { return }; self.hold = b ? .yes : self.agent.onHold ? .soon : .no /* 刚接着做又被停下：这条晚到的通知不能把按钮盖回“暂停”，不然点继续没人理 */; self.tasks.set(n, b ? .paused : .running) } }
    agent.traced = { f in onMain { if let n = self.now { self.tasks.set(n, run: f) } } }
    tasks.changed = { onMain { self.objectWillChange.send() } }
    voice.changed = { onMain { self.objectWillChange.send() } }
    let route = voice.route
    route.connect(agent, speaking: { [speak] in speak.playing }, mine: speak.mine); agent.lost = { onMain { self.pause(lost: true) } }
    route.left = { s in onMain { guard !self.nativeActive else { return }; self.shelve(s, "你说的「\(s)」没算进来，放在输入框里，没有执行。") } }
    route.echoed = { s in onMain { guard !self.nativeActive else { return }; self.maybeMine(s, sure: true) } }
    route.send = { [agent, speak] ticket, event in
      if case .stop = event { agent.stop(heard: ticket.clock.snapshot.onset, said: true); speak.hush() }
      onMain {
        defer { switch event { case .preview, .stop: break; default: route.release(ticket) } } // 话已经交给任务了，才放开。喊停的那句等他真说完
        guard !self.nativeActive else { return }
        if case .again(let rest, let whole) = event {
          if self.stoodAt.map({ $0 == self.agent.halts }) ?? true, route.claimAgain(ticket) { self.follow(rest, whole, ticket) } else { route.missed(ticket, whole) }
          return
        }
        if !route.current(ticket) {
          if case .stop = event { route.stay(); self.stoodAt = self.agent.halts } // 正好收完场：没有可停的了，后半句照样接
          guard case .finalText(let words)=event else { return }
          if route.claimDraft(ticket), self.busy,
             !self.agent.stopped, !self.speak.mine(words), self.hold == .no {
            if Words.isStop(words,settled:true) { self.stop(); return }
            switch Words.route(words,busy:true,paused:false) {
            case .say(let text):
              self.pause()
              if self.input.isEmpty {
                self.input = text; self.drafted = text
                self.add("又听到一句，已暂停。请检查输入框后回车。",false)
              } else {
                self.add("已暂停，保留原输入。另听到「\(text)」，未执行。",false)
              }
            case .pause: self.pause()
            default: break
            }
          } else { route.missed(ticket, words) }
          return
        }
        switch event {
        case .preview(let text, let started):
          self.partial = text
          guard started else { return }
          self.withdrawApproval()
          self.status = "听到你在改口，等你说完…"
          self.correctionTimeout?.cancel()
          self.correctionTimeout = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 10_000_000_000) } catch { return }
            if !Task.isCancelled, let self, self.agent.running { self.resolveCorrection(false, ticket, expired: true) }
          }
        case .finalText(let text): route.acknowledge(ticket); self.hear(text, ticket)
        case .failure(let error): self.clearSpeech(); self.tell(error)
        case .stop: self.add("听到你喊停", true); self.stop(said: true); route.stay(); self.stoodAt = self.agent.halts
        case .again: break // 上面办完了
        }
      }
    }
    voice.partial = { [weak voice] p in onMain { if voice?.state == .off { self.partial = p } } } // 下载进度
    voice.heard = { [agent] text in route.receive(route.ticket(), text, busy: agent.running, final: true) }
    voice.busy = { [agent] in agent.running }
    voice.clean = { [speak] in speak.echo.clean($0) }; voice.talking = { [speak] in speak.human($0) }
  }
  nonisolated static func endsSight(_ t: String) -> Bool {
    Words.isStop(t,settled:true) || ["停止看屏","别看了","停止观察","关闭看屏","关掉看屏"].contains(Words.core(t))
  }
  // 独立语音路由。问答不会复用动作模型，麦克风转写也绝不交给 take()。
  @Published private(set) var nativeStatus = ""
  private var questionID = UUID()
  private var micGuard=NativeMicGuard()
  private var nativeLink: NativeLink?
  private var reviewTask:Task<Void,Never>?
  private var lastStats:String?
  var canShowTiming:Bool {nativeLink != nil || lastStats != nil}
  func showTiming() {
    if let text=nativeLink?.timeline.summary().text ?? lastStats {tell(text);popUp()}
  }
  private func cancelReview(){reviewTask?.cancel();reviewTask=nil}
  func agnes() {
    guard !nativeActive,!busy,ask==nil,sightPrompt==nil,reviewTask==nil,mic == .off,!locked,
          panel?.isVisible==true,sightRunning,let lease=agent.sight.lease() else {
      tell("请先开启单窗连续看屏，结束收音和其他任务后再试。");return
    }
    guard let key=ProcessInfo.processInfo.environment["AGNES_API_KEY"],!key.isEmpty else{tell("当前进程未配置 AGNES_API_KEY。");return}
    let id=UUID();sightID=id
    sightPrompt=Ask(text:"发送一张窗口画面给 Agnes AI？\n"+lease.subject+" · 仅一次，可能产生费用。不发送音频，不代为操作。",options:["发送并分析","取消"]) { [weak self] choice in
      guard let self,self.sightID==id,self.sightPrompt != nil else{return}
      self.sightPrompt=nil
      guard choice==0,!self.busy,!self.nativeActive,self.mic == .off,self.ask==nil,self.panel?.isVisible==true,!Latch.on,
            lease.confirm(),let picture=lease.frame() else {return}
      self.result=nil;self.detail="Agnes 正在分析这一帧"
      self.reviewTask=Task{[weak self] in
        let answer=try? await AgnesReview.review(picture,key:key,valid:{lease.alive() && lease.frame() === picture})
        guard let self,!Task.isCancelled else{return}
        self.reviewTask=nil
        guard self.sightID==id,!self.busy,!self.nativeActive,self.panel?.isVisible==true,lease.alive(),lease.frame() === picture else{return}
        guard let answer else{self.tell("Agnes 未能分析这一帧，请检查模型权限或网络。");return}
        self.result=(answer,true);self.detail="Agnes 3.0 Flash · 单帧只读建议"
      }
    }
  }
  private var reader: Voice?
  private var livePage:PageDecision.Proposal?
  var nativeActive: Bool { nativeLink != nil }
  private func endNative() {
    cancelReview()
    if nativeActive { micGuard.ended(at:mono()); livePage=nil; sightPrompt=nil }
    questionID=UUID()
    let old = reader; reader=nil
    nativeLink?.close(); if let link=nativeLink {lastStats=link.timeline.summary().text};nativeLink=nil
    old?.close(); nativeStatus=""
    if old != nil { partial="" }
  }
  nonisolated static func pagePrompt(_ subject:String,_ dir:PageDirection)->String {
    subject+" · "+dir.title+"？\n仅本次有效。再次开口或画面变化将取消。"
  }
  func askNative(actions:Bool=false,provider:LiveProvider = .gemini,labVoice:Bool=false) {
    if nativeActive { stopSight(); return }
    guard ask == nil, sightPrompt == nil, !busy, mic == .off, !locked,
          panel?.isVisible == true, sightRunning, let lease=agent.sight.lease() else {
      tell("请先结束当前任务和收音，开启单窗连续看屏后再试。"); popUp(); return
    }
    if labVoice && (!lease.isDeskLab || !agent.reins.sees()) {
      tell("语音演练仅限已授权的 DeskLab 测试窗，且必须能够识别手动接管。");return
    }
    guard MicSource.hasInput else { tell(MicSource.missing);return }
    cancelReview()
    guard let key=ProcessInfo.processInfo.environment[provider.keyName], !key.isEmpty else {
      tell("当前进程未配置 "+provider.keyName+"。实时问答没有启动。"); return
    }
    let id=UUID(); sightID=id
    let mode=labVoice ? "DeskLab · GPT-Live 语音翻页" : provider.name+(actions ? " · 确认翻页" : " · 只读问答")
    let detailText=labVoice ? "仅本次 DeskLab 窗口，听到「上一页」或「下一页」且本机和模型一致后自动翻页，最多 3 次，不再逐次询问。会返回动作状态。" : actions ? "仅限明确翻页口令，需本地识别并逐次确认。会返回动作状态。" : "不执行任何操作。"
    let cadence=provider == .gpt ? "变化时最多每秒六帧" : "每秒一帧"
    sightPrompt=Ask(text:mode+"？\n将麦克风原声及授权窗口（"+cadence+"）发给 "+provider.company+"，可能产生费用。最长 19 秒。"+detailText,options:[labVoice ? "发送并允许自动翻页":"开启并发送","取消"]) { [weak self] index in
      guard let self,self.sightID==id,self.sightPrompt != nil else {return}
      self.sightPrompt=nil
      guard index==0,!self.busy,self.mic == .off,self.ask == nil,self.panel?.isVisible == true,lease.alive(),!Latch.on else {return}
      guard MicSource.hasInput else { self.tell(MicSource.missing);return }
      guard lease.confirm() else { self.stopSight();self.tell("窗口已变化或过期，请重新开启看屏。");return }
      self.voice.close(); self.clearSpeech(); self.speak.hush()
      self.questionID=id
      let reader=Voice()
      guard let link=NativeLink(lease:lease,key:key,actions:actions,provider:provider,labVoice:labVoice,emit:{ [weak self] event in onMain {
        guard let self,self.questionID==id else {return}
        switch event {
        case .closed(let reason):
          self.stopSight()
          if self.result == nil { self.tell(reason) }
          else { self.detail="问答已结束"; self.add(reason,false) }
        case .text(let value):
          guard lease.alive() else {self.stopSight();return}
          self.result=value.isEmpty ? nil : (value,true)
          if !value.isEmpty, self.nativeLink?.firstTurn==true,let timing=self.nativeLink?.timing, let first=timing.firstTextMS {
            self.detail="连接至首字 " + String(first) + " ms"
          } else {self.detail=""}
        case .ready:
          guard lease.alive(),let mic=self.reader else {self.stopSight();return}
          if mic.state != .listening { self.nativeStatus="实时问答 · 正在开麦" }
        }
      } }) else { self.tell("实时连接初始化失败"); return }
      if provider == .gpt {link.rtcHost=self.panel?.contentView}
      self.reader=reader; self.nativeLink=link
      self.nativeStatus="正在连接 "+provider.name; self.result=nil; self.detail=""
      if actions {
        let reins=self.agent.reins
        link.ownerCheck={
          let mark=reins.mark(queued:false)
          return {
            let current=reins.mark(queued:false)
            return current.gen==mark.gen && current.keys==mark.keys && current.stops==mark.stops && (!labVoice || (reins.sees() && current.pointer==mark.pointer))
          }
        }
        link.showPage={ [weak self,weak link] page in onMain {
          guard let self,let link,self.questionID==id,lease.alive(),self.ask==nil,self.sightPrompt==nil,
                !self.busy,!self.locked,!Latch.on,self.panel?.isVisible==true,mono()<page.expires,link.presenting(page) else {link?.answer(page,false);return}
          self.livePage=page
          if labVoice {
            self.nativeStatus="核对口令与窗口"
            link.answer(page,lease.isDeskLab && reins.sees())
            return
          }
          self.sightPrompt=Ask(text:Self.pagePrompt(lease.subject,page.call.direction),options:["确认翻页","取消"]) { [weak self,weak link] i in
            guard let self,self.questionID==id,self.livePage === page else {return}
            self.sightPrompt=nil
            link?.answer(page,i==0 && !self.busy && !Latch.on && self.panel?.isVisible==true && lease.alive())
          }
        } }
        link.hidePage={ [weak self] page,status in onMain {
          guard let self,self.questionID==id,self.livePage === page else {return}
          self.sightPrompt=nil;self.livePage=nil
          switch status {
          case "verified":self.nativeStatus="翻页已核实 · 正在听"
          case "at_boundary":self.nativeStatus="已到边界 · 正在听"
          case "unverified":self.nativeStatus="未确认翻页结果 · 不重试"
          default:self.nativeStatus="翻页取消或已过期"
          }
        } }
      }
      reader.onsetObserver={ [weak link] t in link?.began(t) }
      reader.quickEndpoint=true
      // 网络握手和本地识别器准备并行，握手完成前不申请麦克风、不上传数据。
      reader.transcriber={ [weak link] lang,note in
        let r=try await Recognizer.make(lang,note)
        guard let link, await link.waitReady() else { await r.cancel(); throw Fail("连接已结束，未开启麦克风。") }
        return r
      }
      reader.pcmObserver={ [weak link] samples,t in link?.feed(samples,end:t) }
      reader.changed={ [weak self] in onMain {
        guard let self,self.questionID==id,self.reader?.state == .listening else { return }
        self.nativeStatus=mode
      } }
      reader.route.send={ [weak self,weak link] ticket,event in onMain {
        guard let self,self.questionID==id else {return}
        switch event {
        case .stop, .again: self.stopSight()
        case .failure(let reason): self.stopSight(); self.tell(reason)
        case .finalText(let t):
          self.partial=""
          if Self.endsSight(t) {self.stopSight()}
          else if actions,let start=ticket.clock.snapshot.onset {link?.recognized(start,t,reading:ticket.clock.snapshot)}
        case .preview(let t,_):
          if Words.isStop(t,settled:false) { self.stopSight();return }
          self.partial=t
        }
      } }
      link.start()
      Task { @MainActor [weak self,weak reader] in
        guard let reader, self?.questionID==id else { return }
        await reader.start(lang:Store.lang,keep:true)
        if self?.questionID != id {reader.close()}
      }
    }
  }
  private func stopSight() {
    endNative()
    sightPrompt = nil; agent.sight.stop()
  }
  func toggleSight() {
    if sightPrompt != nil || agent.sight.state.0 { stopSight(); return }
    guard ask == nil else { return }
    guard let app = front, SceneFeed.allowed(app), hold == .no, panel?.isVisible == true else {
      tell("请在已授权的非浏览器窗口唤出小窗，再开启连续看屏。"); popUp(); return
    }
    let id = UUID(); sightID = id
    let question = "连续查看「" + (app.localizedName ?? "当前应用") + "」的当前窗口？"
    let disclosure = "最多回看 15 秒。语音提问时，最多两张过往画面和当前截图会发给 Claude，喊停那句话的后半句也算。" + (Store.recheck ? "做事时画面一变，也会把当时那张发给 Claude 核对，每次约慢一两秒，多用些额度，菜单里能关。" : "") + "切窗、暂停、收起或闲置约 20 秒后停止。"
    sightPrompt = Ask(text:question+"\n"+disclosure,options:["开启看屏","取消"]) { [weak self] index in
      guard let self, self.sightPrompt != nil, self.sightID == id else { return }
      self.sightPrompt = nil
      guard index == 0, self.ask == nil, self.panel?.isVisible == true,
            self.hold == .no, self.front == app, SceneFeed.allowed(app) else { return }
      self.agent.sight.start(app)
    }
  }
  func check() { missing = (Perm.ax ? [] : ["辅助功能"]) + (Perm.screen ? [] : ["屏幕录制"]); locked = Latch.on; if !locked { parked = nil } }
  private func add(_ t: String, _ ok: Bool) { lines.append(Line(text: t, ok: ok)); if lines.count > 6 { lines.removeFirst() } }
  private func tell(_ s: String) { if busy { add(s, false) } else { result = (s, false); detail = ""; last = nil } }
  // 没交进任务的话：放进输入框，说一声，不执行。刚出来的结果还留着，这句接在后面
  private func shelve(_ s: String, _ why: String) {
    let was = input; input = [was, s].filter { !$0.isEmpty }.joined(separator: "，"); if was.isEmpty || was == drafted { drafted = input }
    if !busy, let r = result { result = (r.0 + "\n" + why, r.1) } else { tell(why) }; if panel?.isVisible == false { popUp() } }
  // 小窗自己弹出来时只露面，不拿键盘焦点：机主可能正在别的窗口打字
  func popUp() { guard !shy, let p = panel else { return }; if !p.isVisible { p.place() }; p.orderFrontRegardless() }

  func submit(queue: Bool = false) { guard !nativeActive else { return }; let t = input.trimmingCharacters(in: .whitespacesAndNewlines); guard !t.isEmpty else { return }; input = ""; if !busy { aloud = false }; take(t, queue: queue) }
  // 打字和说话都走这里：忙的时候是插话，要排队得明说
  func take(_ t: String, queue: Bool = false, timing: UtteranceTiming? = nil, spoken:VoiceRoute.Ticket? = nil) {
    if queue, busy || !tasks.queue.isEmpty { _ = tasks.add(t); return }
    if busy {
      if agent.stopped, let c = chase, !Words.orders(t) { // 后半句还没开工，他又补了一句不是要做什么的：“算了”“别点第二个”。说不准，先不办
        chase = nil; shelve(c.whole, "「\(c.text)」先不做了，放在输入框里。"); if Words.waved(t) { return } }
      spokenEnd = timing?.lastVoice
      if let s = spoken, s.goneOn, let root, s.same(root) { tail.append(t) }
      agent.interject(t, timing: timing); withdrawApproval()
      if hold == .no { status = agent.running ? "收到改动，正在调整…" : "这件已经收场，等你说完再处理这句" }
      add("你插话：\(t)", true); return }
    begin(tasks.add(t), timing: timing, spoken:spoken) }
  // 只在连续对话里、而且真的在听的时候出声。静音了多半是不方便，也不出声
  private func say(_ k: Phrases.Kind, _ s: String = "") { if Store.speak, aloud, voice.keep, mic == .listening { speak.say(k, s) } }
  func runQueue() { guard !nativeActive else {return}; aloud = false; tasks.hold(false); if !busy, let n = tasks.next { begin(n) } }
  // 所有开工的路都经过这里：打字、说话、排队轮到
  private func begin(_ j: Job, automatic: Bool = false, timing: UtteranceTiming? = nil, spoken:VoiceRoute.Ticket? = nil, follow: Bool = false) {
    guard !nativeActive,!busy, let t = j.text else { return }
    if Latch.on { locked = true; if let spoken { origins[j.id] = spoken }; if !tasks.queue.contains(where: { $0.id == parked?.id }) { parked = (j.id, tasks.held) }; tasks.hold(true); return }
    locked = false; parked = nil // 锁已经解开了（可能是在别处解的）：停放记录作废。unlock 叫到这里以前已经取走了
    let from = origins.removeValue(forKey: j.id)
    guard voice.route.beginTask(automatic: automatic, spoken:spoken, { agent.arm(timing: timing) }) else {
      if spoken != nil {
        tasks.drop(j.id)
        status = "语音任务已取消，没有执行"
        if follow { shelve(t, "「\(t)」没有执行，放在输入框里。") }
        return
      }
      tasks.hold(true)
      status = "已停止，队列等你继续"
      return
    }
    cancelReview(); sightPrompt = nil; spokenEnd = timing?.lastVoice; root = spoken ?? from; tail = []; drafted = nil
    stoodAt = nil; returned = nil; busy = true; hold = .no; lines = []; result = nil; status = "开始…"; detail = ""; steps = 0; now = j.id; partial = ""; tasks.set(j.id, .running); say(.ack); let f = front
    Task.detached { let o = await self.agent.run(t, front: f, follow: follow); await self.agent.heardOut(over: true) /* 没做成而收场的也一样：他正说着的那句要接住 */; await MainActor.run { self.finish(j.id, t, o) } } }
  // 停已经停了，这里只把后半句当一件新的事开工。前一件不接着做，排着的别的任务也还等他点
  private func follow(_ s: String, _ whole: String, _ ticket: VoiceRoute.Ticket) {
    guard !Latch.on, !locked, !busy || agent.stopped else { shelve(whole, "你说的「\(whole)」没有执行，放在输入框里。"); return }
    chase = (s, whole, ticket, agent.halts)
    if busy { status = "停了，马上按你说的做…"; add("停下后接着做：\(s)", true) } else { carryOn() }
  }
  private func carryOn() {
    guard let c = chase, !busy else { return }; chase = nil
    if let r = returned, input == r { input = "" } // 放回来的是前一件的原话，他已经说了新的
    aloud = voice.keep; tasks.hold(true); begin(tasks.add(c.text), automatic: true, timing: c.ticket.clock.snapshot, spoken: c.ticket, follow: true)
  }
  // 还没开工又被叫停：不做，也不悄悄丢
  private func dropChase() { guard let c = chase else { return }; chase = nil; shelve(c.whole, "「\(c.text)」也停下了，没有执行，放在输入框里。") }
  // 只有人点了“继续”才解锁，说话不算
  func unlock() { Latch.clear(); locked = Latch.on; guard !locked, let p = parked else { return }; parked = nil; guard let j = tasks.queue.first(where: { $0.id == p.id }) else { tasks.hold(true); return } /* 停放的那件已经叉掉了：后面的照旧等他点“开始” */; tasks.hold(p.held); begin(j) }
  // 查到答案了，还在等他停手好送他回原来的窗口：先把答案给他看、念给他听
  private var earlyID = "" // 哪一件的答案已经先给了
  private func early(_ o: Outcome) { guard busy, let n = now, hold == .no, !ending, !agent.stopped else { return }; earlyID = n; result = (o.say, o.ok); if panel?.isVisible == false { popUp() }; say(.done(o.ok), o.say) }
  private func finish(_ id: String, _ t: String, _ o: Outcome) {
    // Agent 已返回但主线程还没收尾时，人仍能按暂停，或说出最后一句改动。
    locked = Latch.on
    let speech = voice.route.finishTask(), stuck = agent.floor.state() == .stuck; if stuck { agent.floor.drop() } /* 为它停过、也说过了，下一件不用再为同一句停一次 */; defer { voice.route.settled() }
    partial = ""; correctionTimeout?.cancel(); correctionTimeout = nil
    let finalHold = hold
    var blocked = o.cut || speech.pending || agent.stopped || stuck // stuck：他最后那句断在半路，不知道说了什么，后面的先不自动开
    var late = agent.leftover(), again = chase != nil && !speech.pending && !stuck && finalHold == .no && !locked && chase?.halts == agent.halts
    for text in speech.finals where !speak.mine(text) {
      switch Words.route(text, busy: true, paused: false) {
      case .stop, .pause: blocked = true; again = false
      case .say(let change):
        if case .resume = Words.route(change, busy: true, paused: true) { continue }
        blocked = true; if again, Words.orders(change) { chase?.text += "，" + change; chase?.whole += "，" + change } else { late.append(change); again = false }
      default: break
      }
    }
    sightPrompt = nil; busy = false; hold = .no; status = ""; ask = nil; now = nil; last = id
    tasks.set(id, o.ok ? .done : o.cut ? .cut : .failed, note: String(format: "%.1f 秒 · %d 轮", o.seconds, o.rounds), run: o.run)
    if ending || swap { agent.reset(); swap = false }
    if ending { ending = false; chase = nil; tasks.hold(true); lines = []; return }
    if !blocked && finalHold == .no, earlyID != id { say(.done(o.ok), o.say) }; says[id] = o.say; result = (o.say + (stuck ? "\n你最后那句没听完，没算进来" + (tasks.queue.isEmpty ? "" : "，后面排着的先停着") : ""), o.ok); detail = String(format: "%.1f 秒 · %d 轮", o.seconds, o.rounds)
    if let end = spokenEnd { detail = String(format: "说完后 %.2f 秒 · %d 轮", max(0,mono()-end)/1000, o.rounds) }
    spokenEnd = nil
    if again { // 前一件的原话不放回输入框：他已经说了新的。没来得及算进去的插话还是退给他
      input = ([input] + late).filter { !$0.isEmpty }.joined(separator: "，"); carryOn(); return }
    dropChase()
    if let draft = Self.stoppedDraft(input, original: t, tail: tail, late: late, hold: finalHold, blocked: blocked, success: o.ok, told: o.told) {
      let blank = input.isEmpty; input = !o.ok && !blank && draft == input && input == drafted ? ([t] + tail + [input]).joined(separator: "，") : draft
      if late.isEmpty, blank { returned = input } // 框里本来就有他打的字，那不是替他放回来的
      tasks.hold(true)
      if panel?.isVisible == false { popUp() }
      return
    }
    if o.told, blocked || finalHold != .no { tasks.hold(true); if earlyID != id || stuck, panel?.isVisible == false { popUp() }; return }
    if o.ok, !late.isEmpty { begin(tasks.add(late.joined(separator: "，")), automatic: true); return } // 刚好做完才插进来的话不能丢，当下一件事做
    // 做成了才自动接下一件。没做成或被叫停就先等着：后面的事多半指望前一件
    if o.ok, let n = tasks.next { aloud = false; begin(n, automatic: true); return }
    tasks.hold(true); if earlyID != id || stuck /* 答案先看过、他自己关掉的，不再弹一回 */, panel?.isVisible == false { popUp() } }

  nonisolated static func stoppedDraft(_ typed: String, original: String, tail: [String] = [], late: [String], hold: Hold, blocked: Bool, success: Bool = true, told: Bool = false) -> String? {
    let whole = ([original] + tail).joined(separator: "，") // 一口气说的几段算一整句
    if !success && !late.isEmpty {
      var rest = late; for x in tail { if let i = rest.firstIndex(of: x) { rest.remove(at: i) } }
      return ([typed, whole] + rest).filter { !$0.isEmpty }.joined(separator: "，")
    }
    guard blocked || hold != .no else { return nil }
    let draft = ([typed] + late).filter { !$0.isEmpty }.joined(separator: "，")
    return draft.isEmpty ? (told ? nil : whole) : draft // told：答案早就给他了，停的只是送他回去，不把做完的原话又放回来
  }

  // 停这一件：会话和授权还在，连续对话也接着听
  // said：是说话喊停的。单次说话也先别关麦：他多半还在往下说，说完自己会关，最多等十秒
  func stop(said: Bool = false) { dropChase(); stopSight(); speak.hush(); if busy { agent.stop(said: said) }; clearSpeech(); Overlay.shared.clear(); if let a = ask { a.answer(a.options.count - 1) }; if !voice.keep { if said, let t = voice.route.unfinished { Task { [weak self] in try? await Task.sleep(nanoseconds: 10_000_000_000); if let self, !self.voice.keep, self.voice.route.hears(t) { self.hush() } } } else { hush() } } }
  private func withdrawApproval() { if let a = ask { a.answer(a.options.count - 1) } }
  func pause(lost: Bool = false /* 那边已经自己停了：按钮还没来得及变回来，也照样把该收的收了 */) { guard busy, hold == .no || lost else { return }; dropChase(); sightPrompt = nil; if hold == .no { hold = .soon }; voice.route.markPause(); agent.pause(); withdrawApproval() }
  // 锁屏、合盖、切换用户：人不在跟前，不能还在录；手上的任务做完这一步也停住，回来点“继续”才接着做
  func away() { if busy { agent.pause() }; hush(); if busy { halfway("screen_locked") }; if busy, hold == .no { add("你离开了，先停在这里，回来点“继续”接着做", false); pause() } }
  // 正用着真鼠标真键盘就当场松手；没在用就只作废旧图、旧编号
  func halfway(_ why: String) { if agent.reins.now != .none { agent.reins.halt(why, stale: true) } else { agent.reins.stir() } }
  func resume() { guard busy, hold != .no else { return }; if hold == .soon { hold = .no }; agent.resume() }
  func hush() { stopSight(); voice.close(); clearSpeech(); speak.hush() }
  func toggleMute() { if nativeActive {stopSight();return}; if mic == .muted { Task { await voice.unmute() } } else { stopSight(); voice.mute(); clearSpeech(); speak.hush() } }
  // 结束会话：不录了、手里的活停掉、Claude 会话关掉、“只这次”的授权清掉。排着的留着，等人点才开始
  func endSession() { chase = nil; let working = busy; if busy { agent.stop() }; hush(); // 先停再关麦：不然会当成话没听完，又去暂停
    lines = []; result = nil; detail = ""; says = [:]; parked = nil; tasks.hold(true); if working { ending = true; stop() } /* 手上那件还没收完场：收完那一刻再清，现在清会和它抢同一份东西 */ else { agent.reset() } }
  func leave() { endSession(); input = ""; panel?.orderOut(nil) }
  func bye() { agent.stop(); endNative(); voice.close(); speak.hush(); if let n = now { tasks.set(n, .cut, note: "退出程序时还没做完") }; if !busy { agent.reset() } }
  func newModel() { if busy { swap = true } else { agent.reset() } }

  func toggleVoice() {
    if nativeActive { stopSight(); return }
    if mic == .off && !micGuard.allowsStart(at:mono()) {return}
    sightPrompt=nil
    switch mic {
    case .listening: if voice.keep { speak.hush() }; voice.finish() // 说完了：正说着的这句认完，麦克风马上关
    case .muted: toggleMute()
    case .off:
      #if !TESTING
      guard MicSource.hasInput else {tell(MicSource.missing);return}
      #endif
      if !busy { result = nil }; clearSpeech(); if talk { speak.warm(Store.lang) }
      let before=questionID
      Task { [talk] in
        guard !nativeActive,questionID==before,micGuard.allowsStart(at:mono()) else {return}
        await voice.start(lang: Store.lang, keep: talk)
      } } }
  private func clearSpeech() {
    let paused = voice.route.discardSpeech { agent.finishCorrection(confirmed: false) }
    partial = ""; correctionTimeout?.cancel(); correctionTimeout = nil
    if paused && !agent.stopped { showSpeechPause() }
  }
  private func showSpeechPause() {
    guard busy else { return }
    voice.route.markPause()
    if hold == .no { hold = .soon }
    add("改口没听完整，已请求暂停。确认后再继续。", false)
  }
  private func resolveCorrection(_ confirmed: Bool, _ ticket: VoiceRoute.Ticket, expired: Bool = false) {
    var resolved = false
    voice.route.resolve(ticket, expired: expired) { resolved = agent.finishCorrection(confirmed: confirmed) }
    guard resolved else { return }
    correctionTimeout?.cancel(); correctionTimeout = nil
    if !confirmed { partial = ""; showSpeechPause() }
  }
  // 和小窗刚念的一样，可刚念的是在问他要哪个：放进输入框让他定。sure：前面那声停确实是他喊的
  private func maybeMine(_ t: String, sure: Bool = false) {
    if !busy, input.isEmpty, let q = last.flatMap({ says[$0] }), q.contains("？") || q.contains("?"), sure || Words.core(t).count * 2 <= Words.core(q).count { shelve(t, "听到「\(t)」，像是我刚念的，没有执行。是你说的就回车。") } }
  private func hear(_ t: String, _ ticket: VoiceRoute.Ticket) {
    var accepted = false
    defer { resolveCorrection(accepted, ticket) }
    partial = ""; if speak.mine(t) { // 听着是自己念的，不执行。可刚问完他要哪个，他照着选项答也是这样：放进输入框让他定
      maybeMine(t); return }
    if (agent.sight.state.0 || sightPrompt != nil), Self.endsSight(t) {
      accepted = true; stopSight()
      if !busy, Words.core(t).count > 6, !t.contains("看") { shelve(t, "已停止看屏。「\(t)」没有执行，放在输入框里。") } // “停车场那几张是哪天拍的”：宁可关掉看屏，话不能丢
      if busy && Words.isStop(t,settled:true) { stop() }
      return
    } // 自己念的又被听回来了
    switch Words.route(t, busy: busy, paused: hold != .no) {
    case .ignore: if !voice.keep, !ticket.goesOn, !(ticket.goneOn && (busy || parked != nil)) { tell(t.isEmpty ? "没听到声音。" : "没听清，再说一次。") }
    case .stop: stop()
    case .pause: accepted = true; pause()
    case .resume: guard voice.route.mayResume(ticket) else { return }; accepted = true; resume()
    case .say(let s): accepted = true
      // 刚停下、还没收完场，他接着说了要做什么：和同一句里说的一样，收完就办。说不准的照旧退回输入框
      if busy, hold == .no, agent.stopped, !Latch.on, !ticket.goesOn, !ticket.goneOn, Words.orders(s) {
        if let c = chase { chase = (c.text + "，" + s, c.whole + "，" + s, ticket, agent.halts) } else { chase = (s, s, ticket, agent.halts) }
        status = "停了，马上按你说的做…"; add("停下后接着做：\(s)", true); return }
      if !busy, Latch.on || locked, Words.route(t, busy: true, paused: true) == .resume { check() /* 锁可能在那边已经放开了，按钮还是旧的 */; tell(locked ? "Claude Code 那边按着停，说话解不开。要接着做，请点“继续”。" : tasks.queue.isEmpty ? "Claude Code 那边已经放开了，要做什么直接说。" : "Claude Code 那边已经放开了。要接着做停放的那件，请点“开始”。"); return }
      if ticket.goneOn, let id = origins.first(where: { ticket.same($0.value) })?.key { // Claude Code 那边按着停：前半句停放着，后半句接上去，不另起一件，也不算给别的任务的话
        if !tasks.extend(id, s) { shelve(s, "前半句那件已经删了，后半句「\(s)」放在输入框里，没有执行。") }
        else if busy { add("后半句接到排着的那件后面了", true) }
        return }
      if !busy { aloud = voice.keep }; take(s,timing:ticket.clock.snapshot,spoken:voice.keep || ticket.goesOn || ticket.goneOn ? ticket:nil) } }
  // 忙的时候只列这次开着期间做完的；空着的时候列最近几条
  var recents: [Job] { Array(tasks.recent.filter { busy ? says[$0.id] != nil : result == nil || ($0.id != last && says[$0.id] != nil) }.prefix(3)) }
}

// 确认框。“不”永远在最右边那个位置，选项多一个少一个都不挪，手快也不会点错。第一行说要做什么，下面小字说在哪、有什么后果，再附要点的那一小块截图：名字可能读不准，图不会
struct AskView: View { let ask: Model.Ask; @State private var ready = false // 框刚跳出来的一秒里只有“不”能点：连着问两样的时候，点上一个框点了两下，第二下不能落在这一个的“做”上
  var body: some View { let l = ask.text.split(separator: "\n", maxSplits: 1).map(String.init), k = ask.image.map { min(1, 280 / CGFloat($0.width), 110 / CGFloat($0.height)) } ?? 1
    VStack(alignment: .leading, spacing: 9) { VStack(alignment: .leading, spacing: 3) { Text(l.first ?? "").font(.system(size: 14, weight: .medium)); if l.count > 1 { Text(l[1]).font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(2) } }.fixedSize(horizontal: false, vertical: true)
      if let i = ask.image { Image(decorative: i, scale: 1).resizable().frame(width: CGFloat(i.width) * k, height: CGFloat(i.height) * k).clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.15))) }
      HStack { ForEach(Array(ask.options.dropLast().enumerated()), id: \.offset) { i, o in Button(o) { ask.answer(i) }.disabled(!ready) }; Spacer(minLength: 16); if let no = ask.options.last { Button(no) { ask.answer(ask.options.count - 1) } } } }
      .task(id: ask.at) { ready = false; try? await Task.sleep(nanoseconds: 1_000_000_000); if !Task.isCancelled { ready = true } } } }

struct PanelView: View {
  @ObservedObject var m: Model; @FocusState var focus: Bool
  @State private var open = false // 他点开了“详情”
  @State private var tucked = false // 长回答自己展开以后，他又收起来了
  @State private var fresh = false // 任务刚结束的一秒：胶囊缩短、按钮换位，原来想点“停”“暂停”的那一下不能落在“开始”“连续看屏”上
  @State private var key = false // 小窗真的拿着键盘。蓝边只在这时候亮：亮着就说明打字会进这里

  // MARK: 要显示什么

  private var hint: String {
    if !m.partial.isEmpty { return tail(m.partial) }
    return m.mic == .listening ? "请说…" : m.busy ? "可以随时插话改主意" : "想让我做什么？" }
  private func tail(_ s: String) -> String { s.count > 26 ? "…" + String(s.suffix(25)) : s }
  // 一行放得下的回答就写在小胶囊里，放不下的才往下展开
  private var long: Bool { m.result.map { $0.0.contains("\n") || $0.0.count > 22 } ?? false }
  private var full: Bool { open && more }
  private var more: Bool { m.busy || m.mic != .off || m.result != nil || !m.lines.isEmpty || !m.missing.isEmpty || !m.tasks.queue.isEmpty || !m.recents.isEmpty }
  // 要他点头的、存档出毛病的，不管“详情”开没开都露出来
  private var forced: Bool { (m.nativeActive && m.result != nil) || m.sightPrompt != nil || m.ask != nil || m.tasks.trouble != nil || (long && !tucked) || alarm != nil }
  // 最新一条是没成的：“你离开了，先停在这里”“改口没听完整”、看屏为什么没开成，都在这里
  private var alarm: Model.Line? { m.busy && !full ? m.lines.last.flatMap { $0.ok ? nil : $0 } : nil }
  private func line(_ l: Model.Line) -> some View { HStack(spacing: 8) {
    Image(systemName: l.ok ? "checkmark" : "exclamationmark.triangle").font(.system(size: 10, weight: .semibold)).foregroundStyle(l.ok ? Color.secondary : .orange).frame(width: 14)
    Text(l.text).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2) } }

  private struct Say { var icon = "", tint = Color.secondary, text = "", spin = false, newest = false /* 放不下时留住最后几个字 */ }
  // 只说真的：在看屏只认 sightRunning，在听只认 mic，开关开着不算
  private var say: Say {
    if m.nativeActive { return Say(icon:"waveform",tint:.red,text:m.nativeStatus) }
    if m.ask != nil || m.sightPrompt != nil { return Say(icon: "hand.raised.fill", tint: .orange, text: "等你确认") }
    if m.locked { return Say(icon: "lock.fill", tint: .orange, text: "Claude Code 按了停止") }
    if !m.partial.isEmpty, !m.input.isEmpty { return Say(icon: "waveform", tint: m.mic == .listening ? .red : .secondary, text: tail(m.partial), newest: true) } // 输入框里有字的时候，灰字看不见，改在这里显示
    if m.busy, m.hold != .no || m.result == nil { // 答案已经先给了、只是在等着送他回去的：显示答案
      switch m.hold {
      case .yes: return Say(icon: "pause.fill", text: "已暂停")
      case .soon: return Say(text: "做完这一步就停住…", spin: true)
      case .no: return Say(text: m.status.isEmpty ? "进行中…" : m.status, spin: true) } }
    // 回答排在“正在听”前面：连续对话时一直在听，不然短回答就没地方看了。在不在听，右边话筒的红色一直在说
    if let r = m.result { return Say(icon: r.1 ? "checkmark.circle.fill" : "exclamationmark.circle", tint: r.1 ? .green : .orange, text: long ? (r.1 ? "做完了" : "看下面的说明") : r.0) }
    if m.mic == .listening { return Say(icon: "circle.fill", tint: .red, text: m.sightRunning ? "正在听，也在看屏" : "正在听") }
    if m.mic == .muted { return Say(icon: "mic.slash.fill", text: "已静音，没在录") }
    if !m.missing.isEmpty { return Say(icon: "exclamationmark.triangle.fill", tint: .orange, text: "还缺权限：" + m.missing.joined(separator: "、")) }
    if waiting { return Say(icon: "clock", text: "排着 \(m.tasks.queue.count) 件，你点才开始") }
    if m.sightRunning { return Say(icon: "circle.fill", tint: .red, text: "正在看屏") }
    if m.continuousSight { return Say(text: "正在开启看屏…", spin: true) }
    return Say(icon: "gauge.with.dots.needle.33percent", text: "待命") }
  private var waiting: Bool { m.tasks.held && !m.busy && !m.locked && !m.tasks.queue.isEmpty }

  // MARK: 小零件

  private func small(_ t: String, _ tip: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { Text(t).font(.system(size: 12)).foregroundStyle(.secondary).contentShape(Rectangle()) }.buttonStyle(.plain).help(tip) }
  private func tag(_ t: String, icon: String? = nil, dot: Color? = nil, fill: Color = .primary.opacity(0.1), ink: Color = .primary, _ tip: String, _ f: @escaping () -> Void) -> some View {
    Button(action: f) {
      HStack(spacing: 3) {
        if let icon { Image(systemName: icon).font(.system(size: 9, weight: .semibold)).foregroundStyle(dot ?? ink) }
        Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(ink) }
        .fixedSize().padding(.horizontal, 9).frame(height: 20).background { Capsule().fill(fill) }.drawingGroup().contentShape(Capsule())
    }.buttonStyle(.plain).help(tip) }
  private func row(_ icon: String, _ c: Color, _ t: String, _ r: String, _ x: (() -> Void)? = nil) -> some View { HStack(spacing: 8) {
    Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(c).frame(width: 14)
    Text(t).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).help(t); Spacer(minLength: 8); Text(r).font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize()
    if let x { Button(action: x) { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary).frame(width: 16, height: 16).contentShape(Rectangle()) }.buttonStyle(.plain).help("不做了").accessibilityLabel("不做了：\(t)") } } }
  private func when(_ j: Job) -> String { let d = j.ended ?? j.at, f = DateFormatter(); f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "M月d日"; return (j.state == .done ? "" : j.state.rawValue + " ") + f.string(from: d) }

  // MARK: 长条

  private var focusedRing: Bool {
    #if TESTING
    if m.shy && CommandLine.arguments.contains("--preview") { return true }
    #endif
    return key && focus
  }
  private var bar: some View {
    let on = m.mic == .listening
    return HStack(spacing: 6) {
      TextField(hint, text: $m.input).disabled(m.nativeActive).textFieldStyle(.plain).font(.system(size: 13,weight:.regular)).focused($focus).onSubmit { m.submit() }.help(m.busy ? "回车是插话，⌘回车排到后面做" : "")
      if m.mic != .off { Button { m.toggleMute() } label: { Image(systemName: on ? "mic.slash" : "mic.badge.plus").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).frame(width: 24, height: 28).contentShape(Rectangle()) }.buttonStyle(.plain).help(on ? "静音：停止录音，任务照做；话没说完会先暂停" : "取消静音，接着听").accessibilityLabel(on ? "静音" : "取消静音") }
      Button { m.toggleVoice() } label: { Image(systemName: on ? "mic.fill" : m.mic == .muted ? "mic.slash" : "mic").font(.system(size: 15, weight: .medium)).foregroundStyle(on ? Color.red : .primary.opacity(0.7)).frame(width: 28, height: 28).contentShape(Rectangle()) }
        .buttonStyle(.plain).help(m.nativeActive ? "停止实时问答并关麦" : m.mic == .muted ? "取消静音" : on ? "正在听。点一下：说完了" : "说话").accessibilityLabel(m.nativeActive ? "停止实时问答并关麦" : on ? "正在听，点一下说完" : m.mic == .muted ? "已静音，点一下接着听" : "说话")
    }
    .padding(.leading, 16).padding(.trailing, 6).frame(width: HUD.width, height: HUD.height)
    .modifier(Glass(shape: RoundedRectangle(cornerRadius: HUD.height/2, style:.circular).inset(by: HUD.ring), veil: HUD.veil))
    .overlay(RoundedRectangle(cornerRadius: HUD.height/2, style:.circular).strokeBorder(Color(red:0.14,green:0.31,blue:0.67).opacity(focusedRing ? 0.94 : 0), lineWidth: HUD.ring).allowsHitTesting(false))
    .overlay(alignment: .topLeading) { close.offset(x: -3, y: -3) }
  }
  private var close: some View {
    Button { m.fold() } label: {
      Image(systemName: "xmark").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.primary.opacity(0.75)).frame(width: HUD.close, height: HUD.close)
        .background(.regularMaterial, in: Circle()).overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 0.75)).contentShape(Circle())
    }.buttonStyle(.plain).help(m.ask != nil ? "不做这一步" : m.busy ? "收起小窗，不再听和看屏，任务照做；话没说完会先暂停。要停下任务点“停”，或者连按两次 Esc" : "关掉，并结束这次会话").accessibilityLabel(m.ask != nil ? "不做这一步" : m.busy ? "收起小窗，任务照做" : "关掉并结束会话") }

  // MARK: 小胶囊

  private var pill: some View {
    let s = say, fold = full || (long && !tucked)
    return HStack(spacing: 6) {
      HStack(spacing: 6) {
        if s.spin { ProgressView().controlSize(.mini).frame(width: 14) } else { Image(systemName: s.icon).font(.system(size: 11, weight: .medium)).foregroundStyle(s.tint).frame(width: 14) }
        Text(s.text).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(s.newest ? .head : .tail).help(s.text)
      }.accessibilityElement(children: .combine)
        .frame(width: m.busy ? 186 : nil, alignment: .leading) // 干活的时候宽度定死：状态的字一直在变，“停”不能跟着左右跑
      if m.locked { tag("继续", fill: HUD.blue, ink: .white, "解除 Claude Code 那边按的停止") { m.unlock() } }
      if m.busy {
        if !m.locked { tag(m.hold == .no ? "暂停" : "继续", m.hold == .no ? "做完这一步就停住" : "重新看一遍界面再接着做") { if m.hold == .no { m.pause() } else { m.resume() } } } // 锁住时这个位置让给上面的“继续”，免得两个“继续”
        tag("停", icon: "stop.fill", fill: Color(red:0.9,green:0.15,blue:0.18), ink: .white, "也可以连按两次 Esc，或者直接说“停”") { m.stop() }
      } else if waiting { tag("开始", fill: HUD.blue, ink: .white, "按顺序一件件做") { m.runQueue() }.allowsHitTesting(!fresh) }
      else if !m.missing.isEmpty, !m.locked, !open { tag("去开启", fill: HUD.blue, ink: .white, "看缺哪几项，一项项开") { open = true } }
      sight
      if more { Button { if fold { open = false; tucked = true } else { open = true; tucked = false } } label: { Image(systemName: fold ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).frame(width: 18, height: 20).contentShape(Rectangle()) }.buttonStyle(.plain).help(fold ? "收起详情" : "详情").accessibilityLabel(fold ? "收起详情" : "展开详情") }
    }
    .padding(.leading, 8).padding(.trailing, 4).frame(height: HUD.pill)
    .modifier(Glass(shape: RoundedRectangle(cornerRadius:HUD.pill/2,style:.circular), veil: HUD.solid))
    .frame(maxWidth: HUD.width)
  }
  // 字写的是点下去会怎样，眼睛图标说的是现在怎样：红的实心就是真的在看
  private var sight: some View {
    let on = m.continuousSight, live = m.sightRunning, blue = !on && !live && !m.busy && !m.locked && !waiting && m.missing.isEmpty
    return tag(on ? "停止看屏" : live ? "正在停…" : "连续看屏", icon: live ? "eye.fill" : "eye", dot: live ? .red : nil, fill: blue ? HUD.blue : .primary.opacity(0.1), ink: blue ? .white : .primary,
               on ? (live ? "正在连续看你的屏幕，点一下停止" : "正在开启，还没看到画面。点一下取消") : live ? "正在停止看屏" : "仅查看当前授权窗口，闲置约 20 秒后停止") { m.toggleSight() }
      .disabled(!on && (live || m.ask != nil || m.hold != .no || m.locked)) // 已经在停了，再点会变成又打开
      .allowsHitTesting(on || !fresh)
      .accessibilityLabel(on ? "停止连续看屏" : "连续看屏").accessibilityValue(live ? "正在看" : on ? "正在开启" : "关着") }

  // MARK: 往下展开的那一块

  private var card: some View {
    let q = m.tasks.queue, old = m.recents, on = m.mic == .listening
    return VStack(alignment: .leading, spacing: 11) {
      // 确认框永远在最上面：下面的记录再怎么变多，“做”和“不”都不挪位置
      if let a = m.ask ?? m.sightPrompt { AskView(ask: a).id(a.at).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10)) }
      if let w = m.tasks.trouble { Text(w).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
      if let l = alarm { line(l) }
      if let r = m.result, m.nativeActive || full || (long && !tucked) { HStack(alignment: .firstTextBaseline, spacing: 8) {
        Image(systemName: r.1 ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(r.1 ? Color.green : .orange)
        Text(r.0).font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 8); Text(m.detail).font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize() } }
      if full {
        if !m.missing.isEmpty { HStack(spacing: 8) { Text("还缺权限：").font(.system(size: 12)).foregroundStyle(.secondary)
          ForEach(m.missing, id: \.self) { p in Button(p) { Perm.ask(p == "辅助功能" ? .ax : .screen) }.controlSize(.small) }; small("这些是干什么的", "看每项权限的用途，和不给会怎样") { Guide.shared.open() } } }
        if !m.lines.isEmpty { VStack(alignment: .leading, spacing: 5) { ForEach(m.lines) { line($0) } } }
        if !q.isEmpty || !old.isEmpty { VStack(alignment: .leading, spacing: 6) {
          ForEach(q.prefix(3)) { j in row("clock", .secondary, j.title, "排队") { m.tasks.drop(j.id) } }
          if q.count > 3 { Text("一共排着 \(q.count) 件").font(.system(size: 11)).foregroundStyle(.tertiary).padding(.leading, 22) }
          ForEach(old) { j in row(j.state == .done ? "checkmark" : j.state == .cut ? "minus" : "exclamationmark.triangle", j.state == .failed ? .orange : .secondary, m.says[j.id].map { "\(j.title)：\($0)" } ?? j.title, when(j)) } } }
        if m.mic != .off || m.busy { HStack(spacing: 14) {
          if m.mic != .off { HStack(spacing: 6) { Circle().fill(on ? Color.red : Color.secondary.opacity(0.4)).frame(width: 6, height: 6); Text(on ? "正在听" : "已静音，没在录") }.font(.system(size: 12)).foregroundStyle(.secondary) }
          Spacer(); small("结束", "不录了、任务停掉、这次的授权清掉") { m.leave() } } }
      }
    }
    .padding(14).frame(width: HUD.width - 2 * HUD.ring, alignment: .leading)
    .modifier(Glass(shape: RoundedRectangle(cornerRadius: 18), veil: HUD.solid)) // 要读的字多，也可能是确认框，底要实一点
  }

  var body: some View {
    VStack(spacing: HUD.gap) { bar; pill; if forced || full { card } }
      .frame(width: HUD.width).padding(HUD.margin)
      .onAppear { focus = true; key = m.panel?.isKeyWindow ?? false }
      .onChange(of: m.busy) { _, b in fresh = !b; if !b { focus = true } }
      .task(id: m.busy) { try? await Task.sleep(nanoseconds: 1_000_000_000); if !Task.isCancelled { fresh = false } }
      .onChange(of: m.result?.0) { _, _ in tucked = false }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { n in if let w = n.object as? NSWindow, w === m.panel { key = true } }
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { n in if let w = n.object as? NSWindow, w === m.panel, !w.isVisible { open = false; tucked = false; m.agent.sight.stop() } } // 收起来了，下次打开从细长条开始
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { n in if let w = n.object as? NSWindow, w === m.panel { key = false } }
  }
}

// 尺寸从参考图量的（2 倍图除以 2，单位是点）：长条外沿 433×40、蓝边 2、小胶囊高 28、离长条 4、叉 20、蓝按钮高 20
private enum HUD {
  static let width: CGFloat = 430, height: CGFloat = 40, ring: CGFloat = 2, pill: CGFloat = 28, gap: CGFloat = 4, close: CGFloat = 20
  static let margin: CGFloat = 12 // 给玻璃自己的影子留的边。别加大：窗口的空白处也可能挡住下面的点击
  static let blue = Color(red:0.0,green:0.45,blue:1.0)
  static let veil = 0.59, solid = 0.73 // 玻璃上再盖多少白（深色外观是黑）。没在真屏上比过，要对着参考图调就调这两个
}
private struct Glass<S: Shape>: ViewModifier {
  let shape: S, veil: Double; @Environment(\.colorScheme) private var scheme
  func body(content: Content) -> some View { content.background((scheme == .dark ? Color.black : .white).opacity(veil), in: shape).glassEffect(.regular, in: shape).overlay(shape.stroke(Color.white.opacity(0.43),lineWidth:0.8).allowsHitTesting(false)) }
}

extension Model {
  // 叉、Esc、菜单里的“收起”走同一条：一定真的停止录音和看屏。没活在干就顺便结束会话，有活在干只收窗口
  func fold() {
    // 确认框开着时点叉只当“不”：不做这一步多半整件事就停了，小窗得留着让他看到结果
    if let a = ask { a.answer(a.options.count - 1); hush(); if busy { return } }
    stopSight()
    guard busy else { leave(); return }
    let was = hold; hush()
    // 改口说到一半点了叉，任务会因此转成暂停。窗口先留着，让他看到为什么停；已经停着的再点才收
    // 话没说完就收的，任务也会暂停，那条消息排在这一拍后面：晚一拍再看。这一拍里正好做完了的，也留着给他看结果
    onMain { guard self.busy, was != .no || self.hold == .no else { return }; self.panel?.orderOut(nil) }
  }
}

final class Panel: NSPanel {
  override var canBecomeKey: Bool { true }
  init(_ m: Model) {
    super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let v = NSHostingController(rootView: PanelView(m: m)); v.sizingOptions = [.preferredContentSize]; contentViewController = v
    isOpaque = false; backgroundColor = .clear; hasShadow = false /* 玻璃自己带影子；窗口影子会照半透明里的字描出重影 */; appearance = NSAppearance(named: .aqua) /* 照参考图固定灰白，压在深色窗口上也是。想跟系统深浅走就删掉这一句 */; level = Overlay.above; isMovableByWindowBackground = true; hidesOnDeactivate = false; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
  }
  func place() { guard let s = NSScreen.main?.visibleFrame else { return }; layoutIfNeeded(); let z = contentViewController!.view.fittingSize; setFrame(NSRect(x: s.midX - z.width / 2, y: s.maxY - z.height - 60, width: z.width, height: z.height), display: true) }
  // 内容变高时上边缘不动，往下长
  override func setFrame(_ r: NSRect, display: Bool) { var n = r; if isVisible, frame.height > 0 { n.origin.y = frame.maxY - r.height }; super.setFrame(n, display: display) }
}

@MainActor final class Main: NSObject, NSApplicationDelegate, NSMenuDelegate {
  let m: Model; var tap: Tap!, panel: Panel!, item: NSStatusItem!, hot: EventHotKeyRef?, lastEsc = Date.distantPast, halted = Date.distantPast, screens = Screen.sig, auto: String?, quietly = false, ready: () -> Void = {}; private var watch: AnyCancellable?
  init(_ dir: URL? = nil) { m = Model(dir); super.init() }; private let escs = Esc()
  func applicationDidFinishLaunching(_ n: Notification) {
    panel = Panel(m); m.panel = panel
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength); let menu = NSMenu(); menu.delegate = self; item.menu = menu; paint()
    watch = m.objectWillChange.sink { [weak self] _ in onMain { self?.paint() } } // 通知在变化之前发，下一拍再去问
    for n in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] { NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { self.m.away() } } }
    DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in MainActor.assumeIsolated { self.m.away() } }
    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in MainActor.assumeIsolated { self.key(e) } ? nil : e }
    if quietly { ready(); return }
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in MainActor.assumeIsolated { (NSApp.delegate as! Main).hotkey() }; return noErr }, 1, &spec, nil, nil)
    let r = RegisterEventHotKey(UInt32(kVK_Space), UInt32(shiftKey | optionKey), EventHotKeyID(signature: 0x4450, id: 1), GetApplicationEventTarget(), 0, &hot)
    if r != noErr { m.result = ("快捷键 ⇧⌥空格 被别的 App 占了，请从菜单栏图标打开。", false) }
    // 他一动就在监听线程上当场让开，不等主线程。让开的只是手上这一步，整件事等他停手以后重新看过再接着做；要整件停就连按两次 Esc。
    // 连按两次也在监听线程上就停：主线程卡住的时候最需要它。小窗自己拿着键盘的时候由小窗那条路数，不在这里数，免得一下当两下
    let ear = Tap { [ag = m.agent, esc = escs, route = m.voice.route] e in if e.key == 53, esc.hit() { Self.brake(ag, route) }; if e.switches { Front.shared.hinted() }; ag.reins.human(e.scope, e.by, at: e.at); if e.key == 53 { Task { @MainActor in if !self.panel.isKeyWindow { _ = self.esc(local: false) } } } }; tap = ear; ear.missed = { [r = m.agent.reins] in r.blind($0) }; m.agent.reins.sees = { ear.clear }; _ = ear.start()
    escs.arm(!panel.isKeyWindow); for (n, on) in [(NSWindow.didBecomeKeyNotification, false), (NSWindow.didResignKeyNotification, true)] { NotificationCenter.default.addObserver(forName: n, object: panel, queue: nil) { [escs] _ in escs.arm(on) } }
    // 显示器配置真变了（接上、拔掉、改分辨率、转方向）：旧坐标全不算数。正用着真鼠标真键盘就当场停；没在用就只作废旧图旧编号，不把正在读界面的整件事也停掉。别的 App 一启动系统也会发这个通知，那种不理
    NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { let now = Screen.sig; if now != self.screens { self.screens = now; self.m.halfway("display_changed"); Overlay.shared.layout() } } }
    Guide.shared.busy = { [m] in m.busy }; Guide.shared.forget = { [m] in m.tasks.forget() }
    if auto == nil, Guide.due { Guide.shared.open(focus: false) { self.show() } } else { show(focus: false) }; if let a = auto { m.input = a; m.submit() }
  }
  // 连按两次 Esc。任务刚停下、他那句话还没说完时也管用：没有任务可停，可后半句不能再接着办
  nonisolated static func brake(_ ag: Agent, _ route: VoiceRoute) { route.revoke(); if ag.running { ag.stop() } else { ag.overrule(); ag.sight.stop() } }
  func applicationWillTerminate(_ n: Notification) { m.bye() }

  // 菜单栏图标和小窗问的是同一个 m.mic、同一个 m.sightRunning：只要真的在录音或看屏，这里就是红的，小窗收没收起来都一样
  private func paint() {
    let ear = m.mic == .listening, eye = m.sightRunning, on = ear || eye, (s, t) = ear ? ("mic.fill", eye ? "DeskPilot 正在听、正在看屏" : "DeskPilot 正在听") : eye ? ("eye.fill", "DeskPilot 正在看屏") : m.mic == .muted ? ("mic.slash", "DeskPilot 已静音") : m.hold == .yes ? ("pause.circle", "DeskPilot 任务已暂停") : ("cursorarrow.rays", "DeskPilot")
    guard let b = item.button, b.toolTip != t else { return }
    let i = NSImage(systemSymbolName: s, accessibilityDescription: t), c = on ? i?.withSymbolConfiguration(.init(paletteColors: [.systemRed])) : i
    c?.isTemplate = !on; b.image = c; b.toolTip = t; b.setAccessibilityLabel(t) }

  // 小窗自己的按键。输入法正在选字时不插手，不然 Esc 会把整个小窗收掉
  private func key(_ e: NSEvent) -> Bool {
    if e.window is Guide.Sheet { return false } // 说明页的 Esc 只关它自己，不能把会话也结束掉
    if (panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
    if e.keyCode == 53 { return e.isARepeat ? true : esc(local: true) } // 按住不放的连发不算又按了一次
    if [36, 76].contains(e.keyCode), e.modifierFlags.contains(.command) { m.submit(queue: true); return true }
    return false }
  func esc(local: Bool) -> Bool { let twice = Date().timeIntervalSince(lastEsc) < 1; lastEsc = Date() // 一秒内两次，和监听那边一样
    if m.busy { if twice { m.stop(); halted = Date() }; return true }
    if m.nativeActive || (m.mic == .listening && !m.voice.keep) { m.hush(); return true }
    if local { if Date().timeIntervalSince(halted) >= 1 { hide() }; return true }; return false } // 停下后一秒内多按的 Esc 不算：原话刚退回输入框，收起会把它清掉
  func hotkey() { if !panel.isVisible { show() } else { panel.makeKeyAndOrderFront(nil); m.toggleVoice() } }
  // 只有机主按快捷键或从菜单打开才拿键盘焦点；程序刚启动、自己弹出来都不拿
  func show(focus: Bool = true) {
    m.check(); if !m.busy, let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != getpid() { m.front = f }
    Task.detached { [a = m.agent] in a.warm() }
    if focus { panel.place(); panel.makeKeyAndOrderFront(nil) } else { m.popUp() }
  }
  // 和小窗左上角的叉是同一条路，见 Model.fold
  func hide() { m.fold() }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    func add(_ t: String, _ to: NSMenu, on: Bool = false, _ f: @escaping () -> Void) { let i = BlockItem(t, f); i.state = on ? .on : .off; to.addItem(i) }
    func sub(_ t: String) -> NSMenu { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""); let s = NSMenu(); i.submenu = s; menu.addItem(i); return s }
    add("打开小窗（⇧⌥空格，再按一次说话）", menu) { self.show() }
    if m.busy, panel.isVisible, m.ask == nil { add("收起小窗，任务照做", menu) { self.hide() } }
    if m.mic != .off { add(m.mic == .muted ? "取消静音" : "静音", menu) { self.m.toggleMute() } }
    if m.busy { add(m.hold == .no ? "暂停任务" : "继续任务", menu) { if self.m.hold == .no { self.m.pause() } else { self.m.resume() } }; add("停下任务", menu) { self.m.stop() } }
    add(m.nativeActive ? "结束实时问答" : "原生音视频问答 · Gemini Live",menu,on:m.nativeActive) { self.m.askNative() }
    if !m.nativeActive {
      add("Gemini Live · 确认翻页",menu) {self.m.askNative(actions:true)}
      add("GPT-Live 1.2 · 只读问答",menu) {self.m.askNative(provider:.gpt)}
      add("GPT-Live 1.2 · 确认翻页",menu) {self.m.askNative(actions:true,provider:.gpt)}
      add("仅 DeskLab · GPT-Live 语音翻页",menu) {self.m.askNative(actions:true,provider:.gpt,labVoice:true)}
      add("Agnes 3.0 Flash · 分析一帧",menu) {self.m.agnes()}
    }
    if m.canShowTiming {add("最近一次实时动作计时",menu){self.m.showTiming()}}
    add("连续看屏", menu, on: m.continuousSight) { self.m.toggleSight() }
    add("看屏时边做边核对", menu, on: Store.recheck) { Store.recheck.toggle(); self.m.agent.recheck = Store.recheck ? .init() : nil }
    if m.busy || m.nativeActive || m.mic != .off { add("结束会话", menu) { self.m.leave() } }
    menu.addItem(.separator())
    add("连续对话：说完一句接着听", menu, on: m.talk) { self.m.talk.toggle(); Store.talk = self.m.talk; if !self.m.talk, self.m.voice.keep { self.m.hush() } }
    add("连续对话时用说的回", menu, on: Store.speak) { Store.speak.toggle(); if !Store.speak { self.m.speak.hush() } }
    let mo = sub("模型"); for (k, t) in [("sonnet", "Sonnet（默认）"), ("haiku", "Haiku（省额度，容易错）"), ("opus", "Opus（慢，最稳）")] { add(t, mo, on: Store.model == k) { Store.model = k; self.m.newModel() } }
    let sp = sub("动作速度"); for p in Pace.allCases { add(p.said, sp, on: Store.pace == p) { Store.pace = p } }
    let la = sub("说话的语言"); for (k, t) in [("zh-CN", "中文"), ("ja-JP", "日本語"), ("en-US", "English")] { add(t, la, on: Store.lang == k) { Store.lang = k } }
    let ap = sub("总是允许的 App（点一下取消）"); if Store.apps.isEmpty { ap.addItem(NSMenuItem(title: "还没有", action: nil, keyEquivalent: "")) }
    for (id, n) in Store.apps.sorted(by: { $0.value < $1.value }) { add(n, ap, on: true) { Store.apps[id] = nil } }
    if Overlay.shared.count > 0 { add(Overlay.editing ? "批注整理好了" : "整理屏幕上的批注", menu) { Overlay.shared.edit(!Overlay.editing) }; add("清掉批注", menu) { Overlay.shared.clear() } }
    add("权限和数据去向", menu) { Guide.shared.open() }
    add("查看操作记录", menu) { try? FileManager.default.createDirectory(at: Trace.dir, withIntermediateDirectories: true); NSWorkspace.shared.open(Trace.dir) }
    menu.addItem(.separator()); add("退出", menu) { NSApp.terminate(nil) }
  }
}
final class BlockItem: NSMenuItem { let f: () -> Void
  init(_ t: String, _ f: @escaping () -> Void) { self.f = f; super.init(title: t, action: #selector(go), keyEquivalent: ""); target = self }
  required init(coder: NSCoder) { fatalError() }
  @objc func go() { f() } }
