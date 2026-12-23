import AppKit
import SwiftUI

@MainActor final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let server = Server(), alerts = Alerts(); var item: NSStatusItem!, pet: Pet!, panel: PanelController!, abilities: Abilities!, urls: [URL] = []
    func applicationDidFinishLaunching(_ n: Notification) {
        let stage = Stage(Bundle.main.resourceURL!.appending(path: "cat")); pet = Pet(stage: stage); panel = PanelController(server: server, stage: stage)
        Fold.seat(Fold.catSpot, 330); item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); item.autosaveName = Fold.catSpot; Fold.cat = item; let b = item.button!
        let face = NSImage(contentsOf: Bundle.main.resourceURL!.appending(path: "bar.png")) ?? NSImage(systemSymbolName: "cat.fill", accessibilityDescription: nil)!; face.size = NSSize(width: 22, height: 22); b.image = face; b.imagePosition = .imageLeft; b.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .medium); b.title = "–"; b.target = self; b.action = #selector(icon); b.sendAction(on: [.leftMouseUp, .rightMouseUp]); b.toolTip = "布偶猫"
        pet.click = { [weak self] in guard let self else { return }; panel.toggle(near: pet.body, on: pet.window.screen) }
        pet.menu = { [weak self] in self?.menu() }; pet.frameDone = { [weak self] in self?.panel.drawCat() }; pet.panelOpen = { [weak self] in self?.panel.isVisible ?? false }
        abilities = Abilities(pet); pet.sensed = { [weak self] in self?.abilities.tick($0) }; urls.forEach(abilities.open); urls = []
        panel.onSettings = { [weak self] in self?.pet.settings() }
        server.onUpdate = { [weak self] in self?.update() }; server.onEvent = { [weak self] t in self?.pet.notice(t) }; server.restart()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        if let d = UserDefaults.standard.string(forKey: "shots") { SelfTest.shots(self, URL(filePath: d)) }
        if let d = UserDefaults.standard.string(forKey: "selftest") { SelfTest.run(self, URL(filePath: d)) }
    }
    func application(_ a: NSApplication, open u: [URL]) { if abilities == nil { urls += u } else { u.forEach(abilities.open) } }
    func applicationWillTerminate(_ n: Notification) { server.stop() }
    @objc func woke() { server.restart() }
    func update() { if let s = server.stats, server.error == nil { abilities.server(s) }
         if let t = alerts.check(stats: server.stats, error: server.error, now: ProcessInfo.processInfo.systemUptime) { pet.alert(t) }; let cpu = server.stats?.cpu; item.button?.title = server.error != nil ? "断开" : cpu.map { "\(Int(($0 * 100).rounded()))%" } ?? "–"; item.button?.setAccessibilityLabel("服务器 CPU \(item.button?.title ?? "")")
        item.button?.toolTip = server.error ?? server.stats?.cpu.map { "CPU \(Int($0 * 100))%" } ?? "布偶猫" }
    /// 再次双击应用：把猫叫出来并打开面板（菜单栏图标被挤没了也能用）
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows f: Bool) -> Bool { UserDefaults.standard.set(false, forKey: "hide"); pet.settings(); panel.show(near: pet.body, on: pet.window.screen); return false }
    @objc func icon() {
        guard let b = item.button, let w = b.window else { return }
        if NSApp.currentEvent?.type == .rightMouseUp { menu().popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.maxY + 6), in: b) } else { panel.toggle(near: w.frame, on: w.screen) }
    }
    func menu() -> NSMenu {
        let m = NSMenu(), d = UserDefaults.standard, hid = d.bool(forKey: "hide")
        func add(_ t: String, _ on: Bool = false, to: NSMenu? = nil, _ f: @escaping () -> Void) { let i = Item(t, f); i.state = on ? .on : .off; (to ?? m).addItem(i) }
        func flip(_ k: String) { d.set(!d.bool(forKey: k), forKey: k); pet.settings() }
        if !hid { add(d.bool(forKey: "nap") ? "叫醒它" : "让它睡觉") { flip("nap") }; if !d.bool(forKey: "nap") { add("叫它过来") { [pet] in pet!.come() } }; for (t, f) in abilities.menu { add(t) { f() } } }
        add(hid ? "把猫放出来" : "收起猫") { flip("hide") }; m.addItem(.separator())
        let s = NSMenu(), now = d.double(forKey: "size"); for (t, v) in [("小", 140.0), ("中", 200), ("大", 280), ("特大", 400)] { add(t, abs((now <= 0 ? 200 : now) - v) < 1, to: s) { [pet] in d.set(v, forKey: "size"); pet!.settings() } }
        let z = NSMenuItem(title: "大小", action: nil, keyEquivalent: ""); z.submenu = s; m.addItem(z)
        add("放哪儿停哪儿", d.bool(forKey: "stay")) { flip("stay") }; m.addItem(.separator())
        let more = NSMenu(); for a in abilities.list { add(a.title, abilities.enabled(a), to: more) { [self] in abilities.flip(a) } }; let y = NSMenuItem(title: "功能", action: nil, keyEquivalent: ""); y.submenu = more; m.addItem(y)
        add("服务器面板") { [self] in panel.show(near: hid ? (item.button?.window?.frame ?? .zero) : pet.body, on: pet.window.screen) }; add("退出") { NSApp.terminate(nil) }; return m
    }
}
final class Item: NSMenuItem { private let f: () -> Void
    init(_ t: String, _ f: @escaping () -> Void) { self.f = f; super.init(title: t, action: #selector(go), keyEquivalent: ""); target = self }
    required init(coder: NSCoder) { fatalError() }
    @objc func go() { f() } }

// 省内存的分配方式要在进程启动前设好；直接从终端运行时自己补上再重启一次
if getenv("MallocLargeCache") == nil { setenv("MallocLargeCache", "0", 1); var a = CommandLine.arguments.map { strdup($0) } + [nil]; execv(Bundle.main.executablePath!, &a) }
MainActor.assumeIsolated { let app = NSApplication.shared, d = App(); app.setActivationPolicy(.accessory); app.delegate = d; withExtendedLifetime(d) { app.run() } }
