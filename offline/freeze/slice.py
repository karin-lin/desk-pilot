# -*- coding: utf-8 -*-
# 从补过的源码里原样抠出 Agent 的停手、收话、逐步执行几段，拼成一个不含真鼠标、真界面的小 Agent
import sys
root,out=sys.argv[1:3]
a=open(root+'/Agent.swift',encoding='utf-8').read(); sc=open(root+'/Scope.swift',encoding='utf-8').read()
def cut(s,x,y):
    assert s.count(x)==1,(x,s.count(x)); i=s.index(x); j=s.index(y,i); return s[i:j]
p=[cut(a,'  private var latestSpeech','  let reins = Reins()'),
   cut(a,'  private let lock = NSLock(); private var _stop','  func reset() {'),
   cut(a,'  var changedPlan: Bool','  private func allow('),
   cut(a,'  func openOnce<T>','  private func use('),
   cut(a,'  // 只在尚未产生副作用的地方打断。','  // 返回 (给人看的描述'),
   cut(a,'  static func hedge','  // 暂停：放开全机控制权'),
   cut(a,'  struct Round {','  // 让给他以后等他用完')]
if '  private var onlyPaused' in a: p.append(cut(a,'  private var onlyPaused','\n')) # 第五层加的，旧版没有
wire=cut(a,'    h.beforeInput = {','    h.calm = {')+cut(a,'    h.ask = {','    hand = h }')
s='import Foundation\nimport CoreGraphics\n'+cut(sc,'final class Did {','\n// 动作快慢')+'''
final class Agent {
  var status: (String) -> Void = { _ in }, log: (String, Bool) -> Void = { _, _ in }
  var confirm: (String, [String], CGImage?) async -> Int = { _, o, _ in o.count - 1 }
  let sight = Sight(), reins = Reins(), grants = Grants()
'''+('  var recheck: Recheck.Limits?\n' if 'Recheck' in a else '')+'''  private var hand: Hand?, modelSession: Thinker?
  private struct Shot { var human = 0 }; private var shot: Shot?
  private func detachBrain() -> Thinker? { nil }
  private func veil(_ h: Hand?) -> Bool { false }
  var told: [String] { lock.withLock { words } }
  var rev: UInt64 { lock.withLock { revision } }
  var paused: Bool { lock.withLock { _pause } }
  func over() { lock.withLock { _on = false } }
  func attach(_ h: Hand) { h.stopped = { [weak self] in self?.halted ?? true }
'''+wire+'    hand = h }\n'+'\n'.join(p)+'\n}\n'
open(out,'w',encoding='utf-8').write(s)
