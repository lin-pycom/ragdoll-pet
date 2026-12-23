import AppKit
import SwiftUI

// 面板自测：只截自己的两个窗口（渐变底 + 面板），不碰用户屏幕上的别的东西
@MainActor func check(_ ok: Bool, _ what: String) { print(ok ? "通过" : "失败", what); if !ok { failed += 1 } }
@MainActor var failed = 0

@MainActor func spots() {
    let v = NSRect(x: 0, y: 70, width: 1440, height: 800), w = PanelController.width      // 上面 870...900 是菜单栏
    for (n, r) in [("猫在左下", NSRect(x: 20, y: 70, width: 200, height: 200)), ("猫在右下", NSRect(x: 1200, y: 70, width: 200, height: 200)), ("猫在右上", NSRect(x: 1300, y: 700, width: 200, height: 200)), ("猫在中间", NSRect(x: 620, y: 400, width: 200, height: 200)), ("图标最右", NSRect(x: 1400, y: 873, width: 40, height: 24)), ("图标中间", NSRect(x: 700, y: 873, width: 40, height: 24)), ("图标被藏", .zero)] {
        let s = Spot(near: r, visible: v)
        for h in [280.0, 600, 780] { let f = s.frame(h); check(v.contains(f), "\(n) 高 \(Int(h)) 不出屏幕"); if n.hasPrefix("猫") { check(!f.intersects(r), "\(n) 高 \(Int(h)) 不挡猫") } }
        let a = s.frame(300), b = s.frame(400); check(s.fromTop ? a.maxY == b.maxY : a.minY == b.minY, "\(n) 变高时固定的边不动"); check(a.width == w, "\(n) 宽 340")
    }
}

@MainActor final class Shell: NSObject, NSApplicationDelegate {
    let out = URL(filePath: UserDefaults.standard.string(forKey: "out") ?? "."); var panel: PanelController!, server = Server(), stage: Stage!, back: NSWindow!, timer: Timer?, last = CACurrentMediaTime(), saves = 0
    func applicationDidFinishLaunching(_ n: Notification) {
        UserDefaults.standard.set("fake", forKey: "demo"); spots(); stage = Stage(Bundle.main.resourceURL!.appending(path: "cat")); panel = PanelController(server: server, stage: stage); panel.pinned = true; panel.cursor = { NSPoint(x: 100, y: 100) }; panel.onSettings = { [weak self] in self?.saves += 1 }
        let sc = NSScreen.main!.visibleFrame
        back = NSWindow(contentRect: .init(x: sc.midX - 360, y: sc.minY, width: 720, height: min(720, sc.height - 40)), styleMask: .borderless, backing: .buffered, defer: false)
        back.isReleasedWhenClosed = false; back.contentView = NSHostingView(rootView: Backdrop())
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { guard let self else { return }; let t = CACurrentMediaTime(); autoreleasepool { self.stage.rig.update(dt: Float(min(t - self.last, 0.05))); self.panel.drawCat() }; self.last = t } }
        Task { await run(); print(failed == 0 ? "全部通过" : "有 \(failed) 项失败"); fflush(stdout); exit(failed == 0 ? 0 : 1) }
    }
    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    func open() {
        back.orderFront(nil); let r = back.frame
        panel.show(near: NSRect(x: r.minX - 150, y: r.minY + 40, width: 200, height: 200), on: back.screen); panel.window.level = .normal; panel.window.order(.above, relativeTo: back.windowNumber)
        check(panel.isVisible && server.fast, "打开后变成快速刷新")
    }
    func shot(_ name: String) {
        typealias F = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?      // 新 SDK 把它藏了，只用来截自己的窗口
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { check(false, "没有截图函数"); return }
        var ids: [UnsafeRawPointer?] = ([panel.card, panel.window, back].filter { $0.isVisible } as [NSWindow]).map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }; let list = CFArrayCreate(nil, &ids, ids.count, nil)!
        guard let im = unsafeBitCast(p, to: F.self)(.null, list, 0)?.takeRetainedValue() else { check(false, "截图 \(name)"); return }
        try! NSBitmapImageRep(cgImage: im).representation(using: .png, properties: [:])!.write(to: out.appending(path: name + ".png"))
    }
    /// 带留言和进度的假任务，加上一堆普通的
    func many(_ n: Int) -> Stats {
        var s = Stats.sample("fake"); func r(_ a: String, _ note: String, _ p: Double?, up: Int = 1, sick: Int = 0, paused: Bool = false) -> Job { Job(name: a, up: up, total: 1, sick: sick, paused: paused, note: note, progress: p) }
        s.jobs = [r("整理照片", "正在处理第 1284 张，还剩大约二十分钟，之后会自动上传", 0.42), r("每周备份", "完成", 1), r("下载字幕", "", 0.07), r("weekly-report-job", "网络断了，等一会儿重试", nil, up: 0), r("训练模型", "等显卡空出来", 0.63, paused: true)] + s.jobs
        s.jobs += (0..<max(0, n - s.jobs.count)).map { Job(name: $0 % 4 == 1 ? "a-very-long-service-name-\($0)" : "服务 \($0)", up: $0 % 4 == 1 ? 1 : 2, total: 2, sick: 0, paused: false) }; if n < 10 { s.jobs = Array(s.jobs.prefix(n)) }; return s
    }
    func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    func mouse(_ t: NSEvent.EventType, _ x: CGFloat, _ at: TimeInterval) -> NSEvent { NSEvent.mouseEvent(with: t, location: .init(x: x, y: 300), modifierFlags: [], timestamp: at, windowNumber: panel.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }

    func click(_ x: CGFloat, _ y: CGFloat, _ w: NSWindow, count: Int = 1) async {
        for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { NSApp.postEvent(NSEvent.mouseEvent(with: t, location: .init(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!, atStart: false) }; await wait(0.12) }
    /// 点开小图标：弹出、换一个、收起、跳转
    func cards(_ m: String) async {
        UserDefaults.standard.set("fake", forKey: "demo"); server.stats = .sample("fake"); await wait(0.5); let p = panel.page, w = panel.window, was = w.frame; var y: CGFloat = 60
        while p.open == nil, y < w.frame.height { await click(33, y, w); y += 13 }; y -= 13
        check(p.open == "网站" && panel.card.isVisible, "真的点一下图标，弹出小监控：\(p.open ?? "没有")"); await wait(0.5); shot("\(m)-card"); check(w.frame == was, "面板自己不动")
        check(!panel.card.frame.intersects(w.frame) && w.screen!.visibleFrame.contains(panel.card.frame), "小监控不挡面板、不出屏幕")
        await click(72, y, w); check(p.open == "数据库", "点另一个就换过去"); await wait(0.4); shot("\(m)-card-nolink")
        await click(72, y, w); check(p.open == nil && !panel.card.isVisible, "再点一次收起")
        var went: [String] = []; let real = p.jump; p.jump = { went.append($0.absoluteString) }; await click(33, y, w); await click(33, y, w, count: 2); check(went == ["https://example.com"], "双击直接打开网页"); p.jump = real; await click(33, y, w); check(p.open == nil, "双击后再点一下能收起")
        server.stats = .sample("fake-sweat"); await wait(0.4); p.pick("相册", .init(x: 20, y: 330, width: 300, height: 50)); await wait(0.5); shot("\(m)-card-bad"); w.cancelOperation(nil); check(p.open == nil && panel.isVisible, "按 Esc 先收小监控")
        var s = many(12); s.jobs[0].more = Detail(about: "把手机里的照片按时间和地点分好", links: [Link(name: "相册", url: "https://example.com"), Link(name: "坏的", url: "file:///etc/hosts")], at: .now.addingTimeInterval(-130)); s.jobs.append(Job(name: "说明网页", up: 0, total: 0, sick: 0, paused: false, more: Detail(about: "只有一个网址", links: [Link(name: nil, url: "https://example.com")])))
        server.stats = s; await wait(0.4); p.pick("整理照片", .init(x: 20, y: 330, width: 300, height: 50)); await wait(0.5); shot("\(m)-card-task"); p.pick("说明网页", .init(x: 20, y: 400, width: 30, height: 30)); await wait(0.4); shot("\(m)-card-web")
        check(Link(name: nil, url: "file:///etc/hosts").web == nil && Link(name: nil, url: "javascript:alert(1)").web == nil, "只认 http 和 https")
        p.settings = true; await wait(0.3); check(p.open == nil && !panel.card.isVisible, "进设置页时收起"); p.settings = false; await wait(0.3)
        p.pick("整理照片", .zero); await wait(0.2); panel.hide(); check(!panel.card.isVisible, "面板关掉，小监控也关"); open(); server.stats = .sample("fake"); await wait(0.4)
        await click(33, y, w); await wait(0.3); await click(128, 30, panel.card); check(!panel.isVisible, "点“打开”后面板收起"); open(); await wait(0.2)
    }

    func run() async {
        for dark in [true, false] {
            UserDefaults.standard.set("fake", forKey: "demo"); let m = dark ? "dark" : "light"; NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            server.stats = .sample("fake"); server.error = nil; stage.rig.action = .sit; open(); await wait(1.5); shot("\(m)-main"); let f = panel.window.frame
            panel.page.settings = true; await wait(0.8); shot("\(m)-settings"); check(panel.window.frame == f, "切到设置页窗口不动"); panel.page.settings = false; await wait(0.4)
            UserDefaults.standard.set("fake-sweat", forKey: "demo"); server.stats = .sample("fake-sweat"); server.error = "连不上，看看网络或 VPN 开了没有"; await wait(0.6); shot("\(m)-error"); check(panel.window.frame.minY == f.minY && panel.window.frame.height > f.height, "变高时下边不动")
            server.error = nil; let old = panel.window.frame; server.stats = many(5); await wait(0.6); shot("\(m)-few")
            server.stats = many(22); await wait(0.6); shot("\(m)-many"); let all = panel.window.frame; check(all.height < 760 && all.minY == old.minY, "22 个任务时高度 \(Int(all.height)) 有上限")
            server.stats = many(60); await wait(0.6); check(panel.window.frame == all, "60 个任务时不再变高")
            panel.page.settings = true; await wait(0.8); shot("\(m)-settings-tall"); panel.page.settings = false; await wait(0.5); check(panel.spin.window != nil, "从设置页回来猫还在")
            await cards(m); panel.hide(); check(!panel.isVisible && !server.fast, "关掉后恢复慢速")
        }
        // 转猫：匀速拖 → 惯性 → 停 → 回到 -35°
        UserDefaults.standard.set("fake", forKey: "demo"); open(); await wait(0.3); let s = panel.spin, y0 = s.yaw; var t = ProcessInfo.processInfo.systemUptime, x: CGFloat = 60
        s.mouseDown(with: mouse(.leftMouseDown, x, t)); for _ in 0..<20 { t += 0.016; x += 6; s.mouseDragged(with: mouse(.leftMouseDragged, x, t)); await wait(0.016) }
        let y1 = s.yaw; s.mouseUp(with: mouse(.leftMouseUp, x, t + 0.005)); await wait(0.2); let y2 = s.yaw; await wait(2.6); let y3 = s.yaw; shot("light-spun"); await wait(0.4); let y4 = s.yaw; await wait(4.5); let y5 = s.yaw
        func d(_ r: Float) -> Int { Int((r * 180 / .pi).rounded()) }; print("角度", d(y0), d(y1), d(y2), d(y3), d(y4), d(y5))
        check(y1 > y0 + 1 && y2 > y1 && y3 > y2 && abs(y4 - y3) < 0.05, "拖动、惯性、停下"); check(abs(remainder(y5 - SpinView.rest, 2 * .pi)) < 0.02, "回到 -35°")
        t = ProcessInfo.processInfo.systemUptime; let r = panel.window.frame; panel.toggle(near: r, on: nil); check(!panel.isVisible, "再点一次关掉")
        let yaw = s.yaw; await wait(0.3); check(s.yaw == yaw, "关着时不画")
        // 点外面关掉；同一下点击不会又把它打开
        open(); await wait(0.3); let e = NSEvent.mouseEvent(with: .leftMouseDown, location: .init(x: 5, y: 5), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: back.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        NSApp.postEvent(e, atStart: false); await wait(0.2); check(!panel.isVisible, "点外面关掉"); panel.toggle(near: back.frame, on: back.screen); check(!panel.isVisible, "同一下点击不会又打开"); panel.toggle(near: back.frame, on: back.screen); check(panel.isVisible, "再点能打开"); panel.hide()
        // 没填服务器
        UserDefaults.standard.set("", forKey: "demo"); UserDefaults.standard.set("", forKey: "host"); server.stats = nil; await server.refresh(); open(); await wait(0.6); shot("light-nohost"); panel.page.settings = true; await wait(0.6); shot("light-nohost-settings"); panel.hide()
        var vi = task_vm_info_data_t(), c = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4); _ = withUnsafeMutablePointer(to: &vi) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &c) } }; print("内存 \(vi.phys_footprint >> 20) MB")
    }
}
struct Backdrop: View { var body: some View { LinearGradient(colors: [Color(red: 0.36, green: 0.55, blue: 0.78), Color(red: 0.93, green: 0.80, blue: 0.70)], startPoint: .topLeading, endPoint: .bottomTrailing) } }

MainActor.assumeIsolated { let app = NSApplication.shared, d = Shell(); app.setActivationPolicy(.accessory); app.delegate = d; withExtendedLifetime(d) { app.run() } }
