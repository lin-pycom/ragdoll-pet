import AppKit
import QuartzCore

/// 自测：-selftest 输出目录。用假鼠标把拖、甩、摸、点都走一遍，记日志、存画面，然后退出
@MainActor enum SelfTest {
    static func run(_ app: App, _ dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); let pet = app.pet!; var log = "", mouse = NSPoint(x: 300, y: 500), shot = 0; pet.cursor = { mouse }; pet.idleTime = { 0 }
        func note(_ s: String) { log += s + "\n"; try? log.write(to: dir.appending(path: "log.txt"), atomically: true, encoding: .utf8) }
        var since = CACurrentMediaTime()
        func snap(_ n: String) { let g = CACurrentMediaTime() - since, q = pet.frames; note(String(format: "   %.1f 秒 %d 帧 画图平均 %.1f 最慢 %.0f 毫秒，看不见 %d 帧，跳过 %d 帧", g, q.n, q.draw / Double(max(q.n, 1)) * 1000, q.worst * 1000, q.hidden, pet.stage.skipped)); pet.stage.skipped = 0; pet.frames = (0, 0, 0, 0); since = CACurrentMediaTime(); pet.stage.snapshot(pet.place, 640, dir.appending(path: String(format: "%02d-%@.png", shot, n))); shot += 1; note("\(n): \(pet.state)") }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func ease(_ to: NSPoint, _ s: Double, _ every: () -> Void = {}) async { let a = mouse, n = Int(s * 60); for i in 1...max(n, 1) { let k = CGFloat(i) / CGFloat(max(n, 1)); mouse = NSPoint(x: a.x + (to.x - a.x) * k, y: a.y + (to.y - a.y) * k); every(); await wait(1 / 60) } }
        func ok(_ n: String, _ c: Bool) { note((c ? "通过 " : "失败 ") + n) }
        Task {
            await wait(1.5); snap("开场"); let floor = pet.foot.y, b = pet.body
            ok("鼠标在远处时点击能穿过去", pet.window.ignoresMouseEvents); mouse = NSPoint(x: b.midX, y: b.minY + b.height * 0.45); await wait(0.3); ok("鼠标在猫身上时能点到", !pet.window.ignoresMouseEvents)
            var good = 0, others = app.panel.outsides; for _ in 0..<10 { pet.press(); pet.release(); let a = app.panel.isVisible; await wait(0.12); if a, app.panel.isVisible || app.panel.outsides > others { good += 1 }; others = app.panel.outsides; app.panel.hide(); await wait(0.05) }; ok("点一下打开面板，10 次成 \(good) 次（期间用户点了别处 \(others) 次）", good == 10); app.panel.show(near: pet.body, on: nil); app.panel.hide(); await wait(0.3); ok("面板能关", !app.panel.isVisible)
            for _ in 0..<8 { await ease(NSPoint(x: b.midX + 40, y: b.minY + b.height * 0.5), 0.14); await ease(NSPoint(x: b.midX - 40, y: b.minY + b.height * 0.5), 0.14) }; ok("来回摸会享受", pet.state.contains("摸true")); snap("摸"); await wait(2)
            mouse = NSPoint(x: pet.body.midX, y: pet.body.minY + pet.body.height * 0.5); pet.press(); await ease(NSPoint(x: 700, y: 620), 0.9) { pet.drag() }; await wait(0.7); snap("拎起来"); ok("拎起来", pet.mode == .held && pet.action == .lifted)
            for _ in 0..<30 { pet.drag(); await wait(1 / 60) }; pet.release(); await wait(0.25); snap("下落"); await wait(1.8); ok("松手落回底边", pet.mode == .ground && abs(pet.foot.y - floor) < 2); snap("落地")
            mouse = NSPoint(x: pet.body.midX, y: pet.body.minY + pet.body.height * 0.5); pet.press(); await ease(NSPoint(x: 500, y: 450), 0.5) { pet.drag() }; await ease(NSPoint(x: 720, y: 640), 0.12) { pet.drag() }; pet.release(); await wait(0.2); snap("甩出去"); ok("甩出去会飞", pet.mode == .air)
            var lo = CGFloat.infinity, hi = -CGFloat.infinity; for _ in 0..<200 { lo = min(lo, pet.foot.x); hi = max(hi, pet.foot.x); await wait(0.02) }; let v = pet.window.screen!.visibleFrame; ok("没飞出屏幕", lo > v.minX && hi < v.maxX && pet.mode == .ground); snap("甩完")
            mouse = NSPoint(x: 900, y: 300); await wait(5); pet.come(); await wait(1.2); snap("走过来"); let x0 = pet.foot.x; await wait(1); ok("会走过来", abs(pet.foot.x - x0) > 20); await wait(4)
            app.abilities.open(URL(string: "ragdoll://say?text=%E4%BD%A0%E5%A5%BD")!); await wait(0.5); ok("口令能让它说话", pet.bubble.isVisible); await wait(4)
            app.abilities.open(URL(string: "ragdoll://do?action=groom&seconds=2")!); await wait(0.8); ok("口令能让它做动作", pet.action == .groom)
            app.abilities.open(URL(string: "ragdoll://do?action=lifted")!); app.abilities.open(URL(string: "ragdoll://rm?x=1")!); ok("乱写的口令没反应", pet.action == .groom)
            app.abilities.open(URL(string: "ragdoll://hide")!); await wait(0.5); ok("能收起来", !pet.window.isVisible && !pet.bubble.isVisible)
            app.panel.show(near: NSRect(x: 900, y: 920, width: 30, height: 30), on: nil); await wait(0.5); ok("收起后面板还能开", app.panel.isVisible); app.panel.hide()
            app.abilities.open(URL(string: "ragdoll://show")!); await wait(0.6); ok("能放出来", pet.window.isVisible)
            let was = pet.height; for v in [80, 330, 9999, 1] as [CGFloat] { pet.resize(v); await wait(0.5); let w = pet.window.frame, sc = pet.window.screen!.visibleFrame; ok("调到 \(Int(v)) 实际 \(Int(pet.height))", CatSize.range.contains(pet.height) && abs(w.width - pet.height * 2.12) < 2 && pet.body.minX >= sc.minX - 1 && pet.body.maxX <= sc.maxX + 1 && abs(pet.foot.y - sc.minY) < 2); if v == 80 || v == 330 { snap("大小\(Int(v))") } }; pet.resize(was)
            app.abilities.open(URL(string: "ragdoll://focus?minutes=0.03")!); await wait(3.5); ok("专注时间到会提醒", pet.bubble.isVisible); await wait(6)
            pet.alert("相册停了"); await wait(3.5); snap("提醒"); ok("提醒有气泡", pet.bubble.isVisible)
            UserDefaults.standard.setVolatileDomain(["nap": true], forName: UserDefaults.argumentDomain); pet.settings(); await wait(12); snap("睡觉"); ok("一直睡觉", pet.action == .sleep)
            var u = rusage(); getrusage(RUSAGE_SELF, &u); let c0 = Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6; await wait(6); getrusage(RUSAGE_SELF, &u); let c1 = Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
            var vi = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4); _ = withUnsafeMutablePointer(to: &vi) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
            note(String(format: "睡觉时 CPU %.1f%%，内存 %d MB", (c1 - c0) / 6 * 100, vi.phys_footprint >> 20)); note("完"); NSApp.terminate(nil)
        }
    }

    /// 拍宣传图：-shots 输出目录 -wall 墙纸，配合 tools/shots.sh。先铺一张墙纸盖住这块屏幕，图里只有演示数据
    static func shots(_ app: App, _ dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); let pet = app.pet!, sc = NSScreen.screens[0], v = sc.visibleFrame, r = NSRect(x: v.maxX - 1180, y: v.minY, width: 1180, height: 760); var mouse = NSPoint(x: r.midX - 200, y: r.minY + 330); pet.cursor = { mouse }; pet.idleTime = { 0 }
        let w = NSWindow(contentRect: r, styleMask: .borderless, backing: .buffered, defer: false), im = NSImageView(frame: .init(origin: .zero, size: r.size)); im.imageScaling = .scaleAxesIndependently; im.image = NSImage(contentsOfFile: UserDefaults.standard.string(forKey: "wall") ?? ""); w.contentView = im; w.level = .init(2); w.isReleasedWhenClosed = false; w.orderFrontRegardless()
        func grab(_ n: String) { let q = "\(Int(r.minX)),\(Int(sc.frame.height - r.maxY)),\(Int(r.width)),\(Int(r.height))"; try? q.write(to: dir.appending(path: n + ".ask"), atomically: true, encoding: .utf8); for _ in 0..<40 where !FileManager.default.fileExists(atPath: dir.appending(path: n + ".png").path) { RunLoop.current.run(until: .now + 0.05) } }      // 外面的脚本看到 .ask 就按快门
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        Task {
            var s = Stats.sample("fake"); let busy = Job(name: "整理照片", up: 1, total: 1, sick: 0, paused: false, note: "第 1284 张，还要二十分钟", progress: 0.42)
            for dark in [true, false] { NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                s.jobs = [busy] + Stats.sample("fake").jobs; app.server.stats = s; pet.drop(at: r.minX + 420, up: 60); await wait(1.2); mouse = NSPoint(x: r.minX + 800, y: r.minY + 420); await wait(1.2); app.panel.show(near: pet.body, on: sc); await wait(1.6); grab(dark ? "dark" : "light"); app.panel.hide(); await wait(0.3) }
            mouse = NSPoint(x: r.minX + 760, y: r.minY + 130); pet.alert("相册停了，已经 2 分钟"); for i in 0..<10 { await wait(0.8); grab("alert\(i)") }
            NSApp.terminate(nil)
        }
    }
}
