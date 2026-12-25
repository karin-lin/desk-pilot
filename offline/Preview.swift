import SwiftUI
import AppKit

// 只渲染本程序自己的视图。不显示窗口，不读取桌面。
@MainActor func previewPanel() throws {
  _ = NSApplication.shared.setActivationPolicy(.prohibited)
  let dir = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("build/simulated/"+UUID().uuidString)
  try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
  Place.use(dir); Trace.out = dir; Turn.at = dir
  for mode in ["idle","busy","approve","sight","page"] {
    let model = Model(dir.appendingPathComponent(mode))
    model.shy = true
    model.input = mode == "idle" ? "算一下 12 加 30" : ""
    model.busy = mode == "busy" || mode == "approve"
    model.continuousSight = model.busy
    model.sightRunning = model.busy
    model.status = "正在核对画面…"
    if mode == "page" {
      model.continuousSight=true;model.sightRunning=true
      model.sightPrompt=Model.Ask(text:Model.pagePrompt("DeskLab · 窗口 21",.down),options:["确认翻页","取消"],answer:{_ in})
    }
    if mode == "approve" { model.ask = Model.Ask(text:"要点这个按钮吗？\nDeskLab · 确认后继续",options:["允许一次","取消"],answer:{ _ in }) }
    if mode == "sight" { model.sightPrompt = Model.Ask(text:"连续查看「DeskLab」的当前窗口？\n最多回看 15 秒。语音提问时，最多两张过往画面和当前截图会发给 Claude。切窗、暂停、收起或闲置约 20 秒后停止。",options:["开启看屏","取消"],answer:{ _ in }) }
    let root = PanelView(m:model).environment(\.colorScheme,.light)
      .background(LinearGradient(colors:[Color(red:0.10,green:0.14,blue:0.18),Color(red:0.27,green:0.31,blue:0.36),Color.white],startPoint:.top,endPoint:.bottom))
    let host = NSHostingView(rootView:root)
    let size = host.fittingSize
    let rect = CGRect(origin:.zero,size:size)
    let window = NSWindow(contentRect:rect,styleMask:.borderless,backing:.buffered,defer:false)
    window.appearance = NSAppearance(named:.aqua)
    window.contentView = host; host.frame = rect
    host.layoutSubtreeIfNeeded()
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(size.width*2),pixelsHigh:Int(size.height*2),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0) else { throw Fail("bitmap") }
    bitmap.size = size
    host.cacheDisplay(in:rect,to:bitmap)
    guard let png = bitmap.representation(using:.png,properties:[:]) else { throw Fail("png") }
    try png.write(to:URL(fileURLWithPath:"build/preview-"+mode+".png"))
    print(mode,size)
    window.contentView = nil
  }
}
