import AppKit
import ServiceManagement
import SwiftUI

func bytes(_ b: Double) -> String {
    let g = b / 1e9; if g >= 1 { return g >= 10 ? String(format: "%.0f GB", g) : String(format: "%.1f GB", g) }
    return String(format: "%.0f MB", b / 1e6)
}
func rate(_ b: Double?) -> String {
    guard let b else { return "–" }
    return b >= 1e6 ? String(format: "%.1f MB/s", b / 1e6) : String(format: "%.0f KB/s", b / 1e3)
}

// MARK: - 窗口

/// 面板：贴在猫或菜单栏图标旁边，点外面就关
@MainActor final class PanelController {
    nonisolated static let width: CGFloat = 340
    let server: Server, stage: Stage, spin: SpinView, window = GlassPanel(contentRect: .init(x: 0, y: 0, width: width, height: 560), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    var onSettings: () -> Void = {}
    var isVisible: Bool { window.isVisible }
    let page = PageState(); private let glass = NSVisualEffectView(); private var host: NSHostingView<PanelView>!
    private var topEdge: NSLayoutConstraint!, bottomEdge: NSLayoutConstraint!, spot: Spot?, watch: [Any] = [], look: NSKeyValueObservation?
    var pinned = false, cursor: () -> NSPoint = { NSEvent.mouseLocation }      // 自测用：不理会别的应用里的点击；假鼠标
    private let side = SidePanel()
    private var dismissed: (at: TimeInterval, where: NSPoint)?

    init(server: Server, stage: Stage) {
        self.server = server; self.stage = stage; spin = SpinView(stage.device)
        host = NSHostingView(rootView: PanelView(server: server, page: page, spin: spin, close: { [weak self] in self?.hide() }, changed: { [weak self] in self?.onSettings() },
                                                 resized: { [weak self] z in DispatchQueue.main.async { self?.fit(z.height) } }))
        page.pick = { [weak self] j, r in self?.pick(j, r) }; page.jump = { [weak self] u in guard let self else { return }; if !server.isDemo { NSWorkspace.shared.open(u) }; hide() }
        side.setup(server, page) { [weak self] in self?.page.open = nil; self?.side.hide() }
        host.sizingOptions = [.intrinsicContentSize]; host.translatesAutoresizingMaskIntoConstraints = false
        window.isOpaque = false; window.backgroundColor = .clear; window.level = .popUpMenu; window.hasShadow = true; window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; window.hidesOnDeactivate = false; window.isReleasedWhenClosed = false
        window.onEscape = { [weak self] in if self?.page.open != nil { self?.page.open = nil; self?.side.hide() } else { self?.hide() } }
        glass.state = .active; glass.blendingMode = .behindWindow
        let mask = NSImage(size: .init(width: 45, height: 45), flipped: false) { NSBezierPath(roundedRect: $0, xRadius: 22, yRadius: 22).fill(); return true }
        mask.capInsets = .init(top: 22, left: 22, bottom: 22, right: 22); mask.resizingMode = .stretch; glass.maskImage = mask
        glass.addSubview(host); window.contentView = glass
        topEdge = host.topAnchor.constraint(equalTo: glass.topAnchor); bottomEdge = host.bottomAnchor.constraint(equalTo: glass.bottomAnchor)
        NSLayoutConstraint.activate([topEdge, host.leadingAnchor.constraint(equalTo: glass.leadingAnchor), host.trailingAnchor.constraint(equalTo: glass.trailingAnchor)])
        look = window.observe(\.effectiveAppearance, options: [.initial]) { [weak self] _, _ in MainActor.assumeIsolated { self?.tone() } }
    }
    /// 浅色时底要更实一点，字才清楚
    private func tone() { glass.material = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .hudWindow : .popover }

    func toggle(near: NSRect, on screen: NSScreen?) {
        if isVisible { hide(); return }
        // 点猫或图标时，按下那一刻已经当作“点外面”关掉了，松手时别又打开
        if let d = dismissed { dismissed = nil; let p = cursor(); if ProcessInfo.processInfo.systemUptime - d.at < 1, hypot(p.x - d.where.x, p.y - d.where.y) < 6 { return } }
        show(near: near, on: screen)
    }
    func show(near: NSRect, on screen: NSScreen?) {
        guard let sc = screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: near.midX, y: near.midY)) }) ?? NSScreen.main else { return }
        dismissed = nil; if !isVisible { page.settings = false; spin.home() }
        let s = Spot(near: near, visible: sc.visibleFrame); spot = s; page.room = max(90, min(250, sc.visibleFrame.height - 560))
        (s.fromTop ? bottomEdge : topEdge).isActive = false; (s.fromTop ? topEdge : bottomEdge).isActive = true      // 内容钉在不动的那条边上
        window.layoutIfNeeded(); window.setFrame(s.frame(host.fittingSize.height), display: true)
        window.makeKeyAndOrderFront(nil); window.invalidateShadow(); server.fast = true
        guard watch.isEmpty else { return }
        let kinds: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] _ in MainActor.assumeIsolated { if let self, !self.pinned { self.outside() } } }) { watch.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] e in MainActor.assumeIsolated { if let self, e.window !== self.window, e.window !== self.side.window { self.outside() } }; return e }) { watch.append(l) }
    }
    /// 点了一个小图标：旁边弹出它的小监控；再点一次收起；双击或按住 ⌘ 点直接打开网页
    private func pick(_ name: String, _ r: CGRect) {
        let j = server.stats?.jobs.first { $0.name == name }, e = NSApp.currentEvent
        if let u = j?.more.links.first?.web, e?.modifierFlags.contains(.command) == true || (e?.type == .leftMouseUp && e?.clickCount == 2) { page.jump(u); return }
        if page.open == name { page.open = nil; side.hide(); return }
        page.open = name; side.show(beside: window, at: window.frame.maxY - r.midY, away: spot)
    }
    var card: NSWindow { side.window }      // 自测用
    func hide() { page.open = nil; side.hide(); window.makeFirstResponder(nil); window.orderOut(nil); server.fast = false; watch.forEach { NSEvent.removeMonitor($0) }; watch = [] }
    var outsides = 0      // 自测用：点别处关掉过几次
    private func outside() { outsides += 1; dismissed = (ProcessInfo.processInfo.systemUptime, cursor()); hide() }
    /// 窗口跟着内容变高变矮
    private func fit(_ h: CGFloat) { guard let s = spot, isVisible, abs(window.frame.height - h) > 0.5 else { return }; window.setFrame(s.frame(h), display: true); window.invalidateShadow() }

    /// 每帧调用一次；面板关着，或这一页没有猫时不画
    func drawCat() {
        guard isVisible, spin.window != nil else { return }
        spin.step(); stage.draw(spin.cat.metal, Stage.place(yaw: spin.yaw, swing: 0))
    }
}

/// 面板放哪儿。打开时定好，之后只有高度会变：菜单栏下面的上边不动，猫旁边的靠近猫脚（或猫头）那条边不动
struct Spot {
    let x: CGFloat, y: CGFloat, fromTop: Bool, visible: NSRect, near: NSRect
    init(near: NSRect, visible v: NSRect) {
        let w = PanelController.width, m: CGFloat = 8, lo = v.minX + m, hi = v.maxX - m - w; visible = v; self.near = near
        if near.isEmpty || !v.insetBy(dx: -1, dy: -60).intersects(near) { x = hi; y = v.maxY - m; fromTop = true; return }      // 图标被系统藏起来了：靠右上角
        if near.height < 45, near.midY > v.maxY - 45 { x = min(max(near.midX - w / 2, lo), hi); y = min(near.minY - 6, v.maxY - 2); fromTop = true; return }      // 菜单栏图标
        let gap: CGFloat = 10, left = near.minX - gap - w, right = near.maxX + gap
        x = min(max(near.midX > v.midX ? left : right, lo), hi)      // 放在空地方多的那一侧
        fromTop = near.midY > v.midY; y = fromTop ? min(near.maxY, v.maxY - m) : max(near.minY, v.minY + m)
    }
    func frame(_ h: CGFloat) -> NSRect {
        let top = min(fromTop ? y : y + h, visible.maxY - 2), bottom = max(top - h, visible.minY + 8); return NSRect(x: x, y: bottom, width: PanelController.width, height: h).integral
    }
}

final class GlassPanel: NSPanel {
    var onEscape: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

// MARK: - 能转着看的猫

/// 占 170 见方。猫在画面里只有约一半高，所以图层放大、四周透明的部分伸到外面，猫正好填满这一格
final class SpinView: NSView {
    static let side: CGFloat = 170, big: CGFloat = 276, rest: Float = -35 * .pi / 180
    let cat: CatLayerView; private(set) var yaw = SpinView.rest
    private var speed: Float = 0, held = false, last: CGFloat = 0, trail: [(t: TimeInterval, x: CGFloat)] = [], freed = 0.0, before = 0.0
    init(_ d: MTLDevice) {
        cat = CatLayerView(d, Self.big); super.init(frame: .init(x: 0, y: 0, width: Self.side, height: Self.side)); addSubview(cat)
        cat.setFrameOrigin(.init(x: (Self.side - Self.big) / 2, y: 14 - Self.big * (1.06 - 0.60) / 2.12)); toolTip = "按住左右拖，可以转着看"      // 脚下离底边 14
        setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel("布偶猫，按住左右拖可以转着看")
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize { .init(width: Self.side, height: Self.side) }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with e: NSEvent) { held = true; speed = 0; last = e.locationInWindow.x; trail = [(e.timestamp, last)]; NSCursor.closedHand.set() }
    override func mouseDragged(with e: NSEvent) { let x = e.locationInWindow.x; yaw += Self.turn(x - last); last = x; trail.append((e.timestamp, x)); trail.removeAll { e.timestamp - $0.t > 0.1 } }
    override func mouseUp(with e: NSEvent) {
        held = false; freed = CACurrentMediaTime(); NSCursor.openHand.set(); trail.removeAll { e.timestamp - $0.t > 0.1 }      // 停住再松手就没有惯性
        if let a = trail.first, e.timestamp - a.t > 0.008 { speed = max(-14, min(14, Self.turn(e.locationInWindow.x - a.x) / Float(e.timestamp - a.t))) }
    }
    private static func turn(_ dx: CGFloat) -> Float { Float(dx) * 0.0115 }      // 拖过整格约转 110°
    func home() { yaw = Self.rest; speed = 0; held = false; freed = 0; before = 0 }
    /// 每帧走一步：先靠惯性滑，慢慢停下；松手 4 秒后走近路回到好看的角度
    func step(_ now: TimeInterval = CACurrentMediaTime()) {
        let dt = Float(before == 0 ? 0 : min(now - before, 0.05)); before = now; guard !held else { return }
        if now - freed < 4 { yaw += speed * dt; speed *= exp(-2.4 * dt); return }
        let goal = Self.rest + 2 * .pi * ((yaw - Self.rest) / (2 * .pi)).rounded(), k: Float = 2.6      // 临界阻尼，不会晃过头
        speed += (k * k * (goal - yaw) - 2 * k * speed) * dt; yaw += speed * dt
    }
}
private struct SpinBox: NSViewRepresentable {
    let view: SpinView      // 主页和设置页共用一只，谁在显示就挂到谁下面
    func makeNSView(context: Context) -> NSView { let v = NSView(frame: view.frame); v.addSubview(view); return v }
    func updateNSView(_ v: NSView, context: Context) {}
}

// MARK: - 内容

@MainActor @Observable final class PageState {
    var settings = false { didSet { if settings, let o = open { pick(o, .zero) } } }
    var open: String?            // 正在看哪个小任务的细节
    @ObservationIgnored var pick: (String, CGRect) -> Void = { _, _ in }
    @ObservationIgnored var jump: (URL) -> Void = { _ in }
    var room: CGFloat = 220      // “小任务”最多占多高，矮屏幕会小一些
}

@MainActor extension Server {
    var isDemo: Bool { (UserDefaults.standard.string(forKey: "demo") ?? "").hasPrefix("fake") }
    /// 演示时不露出真名字
    var shownHost: String { isDemo ? "my-server" : host }
}

struct PanelView: View {
    let server: Server, page: PageState, spin: SpinView
    let close: () -> Void, changed: () -> Void, resized: (CGSize) -> Void
    @AppStorage("nap") private var nap = false
    @State private var tall: CGFloat = 0      // 设置页至少和主页一样高，来回切换时窗口不跳

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if page.settings { SettingsPage(server: server, spin: spin, tall: tall, changed: changed) { page.settings = false }.frame(minHeight: tall, alignment: .top) }
            else { VStack(alignment: .leading, spacing: 0) { main }.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 } }
        }
        .font(.system(size: 13)).monospacedDigit().padding(.init(top: 15, leading: 18, bottom: 13, trailing: 18)).frame(width: PanelController.width)
        .fixedSize(horizontal: false, vertical: true).onGeometryChange(for: CGSize.self) { $0.size } action: { resized($0) }
    }

    @ViewBuilder private var main: some View {
        let s = server.stats, name = server.shownHost
        HStack(alignment: .firstTextBaseline) {
            Text(name.isEmpty ? "布偶猫" : name).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle); Spacer()
            if let s { Text(upFor(s)).foregroundStyle(.secondary).fixedSize().help("上次重启：" + Date.now.addingTimeInterval(-s.days * 86400).formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN")))) }
        }
        HStack(spacing: 18) {
            SpinBox(view: spin).frame(width: SpinView.side, height: SpinView.side)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(s?.cpu.map { "\(Int(($0 * 100).rounded()))" } ?? "–").font(.system(size: 46, weight: .semibold)).tracking(-1.5).contentTransition(.numericText())
                    if s?.cpu != nil { Text("%").font(.system(size: 22, weight: .semibold)) }
                }
                Text(s.map { "CPU，\($0.cores) 核" } ?? "CPU").foregroundStyle(.secondary).padding(.bottom, 9)
                Text("↓ \(rate(s?.down))"); Text("↑ \(rate(s?.up))")
            }.lineLimit(1).fixedSize()
        }.padding(.leading, -8).padding(.top, 4).padding(.bottom, 12)
        if name.isEmpty { Text("还没填服务器，点设置填一个").fontWeight(.medium) }
        else if let e = server.error {
            VStack(alignment: .leading, spacing: 2) { Text(e).fontWeight(.medium).fixedSize(horizontal: false, vertical: true); if s != nil { Text("下面是上次的数据").foregroundStyle(.secondary) } }.padding(.bottom, s == nil ? 0 : 10)
        } else if s == nil { Text("正在连接…").foregroundStyle(.secondary) }
        if let s, !name.isEmpty {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 7) {
                meter("内存", s.mem, "\(String(format: "%.1f", s.memUsed / 1e9)) / \(String(format: "%.1f", s.memTotal / 1e9)) GB")
                meter("硬盘", s.disk, "\(String(format: "%.0f", s.diskUsed / 1e9)) / \(String(format: "%.0f", s.diskTotal / 1e9)) GB")
            }
            if !s.jobs.isEmpty { line; JobList(jobs: s.jobs, room: page.room, page: page) }
            if !s.eaters.isEmpty { line; title("最占内存")
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) { ForEach(s.eaters) { e in meter(e.name.count > 16 ? e.name.prefix(15) + "…" : e.name, e.mb / max(s.eaters[0].mb, 1), bytes(e.mb * 1048576), 0.4) } } }
        }
        line
        HStack {
            FootButton("打开终端") { if !server.isDemo, let u = URL(string: "ssh://\(server.host)") { NSWorkspace.shared.open(u) }; close() }.disabled(name.isEmpty)
            Spacer(); FootButton(nap ? "叫醒它" : "让它睡觉") { nap.toggle(); changed() }
            Spacer(); FootButton(server.loading ? "刷新中" : "刷新") { Task { await server.refresh() } }.disabled(name.isEmpty)
            Spacer(); FootButton("设置") { page.settings = true }
        }
    }
    private var line: some View { Hairline().padding(.top, 12).padding(.bottom, 10) }
    private func title(_ t: String) -> some View { Text(t).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.bottom, 7) }
    private func meter(_ n: String, _ v: Double, _ t: String, _ ink: Double = 0.75) -> some View {
        GridRow { Text(n).lineLimit(1).fixedSize()
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(.primary.opacity(0.13)); Capsule().fill(.primary.opacity(ink)).frame(width: max(5, g.size.width * min(v, 1))) } }.frame(height: 5)
            Text(t).fixedSize().gridColumnAlignment(.trailing) }.accessibilityElement(children: .combine)
    }
}

/// 小任务：正在做的、出问题的各占一张小卡片讲清楚；正常的收成图标，指到哪个就说哪个。太多时在里面滚动
private struct JobList: View {
    let jobs: [Job], room: CGFloat, page: PageState
    @State private var spots: [String: CGRect] = [:]      // 每个图标在窗口里的位置，小卡片要对着它弹
    private static let dim = Color.primary.opacity(0.68)      // 有遮罩时 .secondary 在深色下会看不见
    @State private var tall: CGFloat = 0
    @State private var more = false      // 下面还有没看到的
    @State private var at: String?       // 鼠标指着的图标
    var body: some View {
        let hot = jobs.filter(\.bad) + jobs.filter(\.busy), calm = jobs.filter { !$0.bad && !$0.busy && !$0.paused }, off = jobs.filter(\.paused)
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(hot.enumerated()), id: \.offset) { card($0.element) }
                if !(calm + off).isEmpty {
                    headline(calm, off, alone: hot.isEmpty).padding(.top, hot.isEmpty ? 0 : 2)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 8), spacing: 3) { ForEach(Array((calm + off).enumerated()), id: \.offset) { icon($0.element) } }.padding(.horizontal, -5)
                }
            }.padding(.horizontal, 5)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .scrollView).maxY } action: { more = $0 > room + 3 }
        }
        .scrollBounceBehavior(.basedOnSize).frame(maxHeight: room)
        .mask { VStack(spacing: 0) { Rectangle(); LinearGradient(colors: [.black, .black.opacity(more ? 0.1 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 24) } }.padding(.horizontal, -5)      // 左右各让 5，最边上的图标底色才不会被切掉
    }
    /// 平时说总的情况；鼠标指到图标上，就换成那一个的名字和状态
    private func headline(_ calm: [Job], _ off: [Job], alone: Bool) -> some View {
        let j = (calm + off).first { $0.name == at ?? page.open }, live = calm.filter { $0.total > 0 }.count
        return HStack(spacing: 8) {
            Text(j?.name ?? (calm.isEmpty ? "都暂停了" : alone ? "\(live) 个任务都正常" : "其余 \(live) 个都正常")).fontWeight(.semibold).lineLimit(1); Spacer(minLength: 4)
            Text(j.map(Self.say) ?? (off.isEmpty ? "" : off.count == 1 ? "\(off[0].name) 暂停中" : "\(off.count) 个暂停中")).font(.system(size: 12)).foregroundStyle(Self.dim).lineLimit(1)
        }.frame(height: 17)
    }
    private static func say(_ j: Job) -> String { !j.note.isEmpty ? (j.paused ? "已暂停，\(j.note)" : j.note) : j.name == "定时任务" ? "\(j.total) 个都按时" : j.state }
    private func icon(_ j: Job) -> some View {
        Image(systemName: Icons.pick(j.name, j.icon)).font(.system(size: 14.5)).foregroundStyle(.primary.opacity(j.paused ? 0.38 : 0.88)).frame(maxWidth: .infinity).frame(height: 29)
            .background(.primary.opacity(page.open == j.name ? 0.24 : at == j.name ? 0.14 : 0), in: .rect(cornerRadius: 8)).contentShape(.rect).modifier(Tap(j: j, page: page, spots: $spots))
            .onHover { if $0 { at = j.name } else if at == j.name { at = nil } }.accessibilityLabel("\(j.name)，\(Self.say(j))")
    }
    private func card(_ j: Job) -> some View {
        let gone = j.since.map { Int(-$0.timeIntervalSinceNow / 60) } ?? 0, ago = gone < 1 ? "" : gone < 60 ? "，已经 \(gone) 分钟" : "，已经 \(gone / 60) 小时"
        let say = j.bad ? (j.note.isEmpty ? j.state : j.note) + ago : j.note
        return HStack(spacing: 11) {
            ZStack { Circle().fill(.primary.opacity(j.bad ? 0.92 : 0.13)); Image(systemName: Icons.pick(j.name, j.icon)).font(.system(size: 14, weight: .medium)).foregroundStyle(j.bad ? AnyShapeStyle(.background) : AnyShapeStyle(.primary.opacity(0.9))) }.frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: j.progress == nil ? 1 : 5) {
                HStack { Text(j.name).fontWeight(.semibold).lineLimit(1); Spacer(minLength: 6)
                    if j.bad { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)) } else if let p = j.progress { Text("\(Int((p * 100).rounded(.down)))%").foregroundStyle(Self.dim).fixedSize() } }
                if let p = j.progress { GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(.primary.opacity(0.15)); Capsule().fill(.primary.opacity(0.8)).frame(width: max(4, g.size.width * max(0, min(p, 1)))) } }.frame(height: 4) }
                if !say.isEmpty { Text(say).font(.system(size: 12)).foregroundStyle(j.bad ? AnyShapeStyle(.primary) : AnyShapeStyle(Self.dim)).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
            }
        }.padding(10).background(.primary.opacity(page.open == j.name ? 0.16 : 0.08), in: .rect(cornerRadius: 13)).contentShape(.rect).modifier(Tap(j: j, page: page, spots: $spots)).help("\(j.name)：\(say)").accessibilityElement(children: .combine)
    }
}

/// 能点开看细节
private struct Tap: ViewModifier {
    let j: Job, page: PageState; @Binding var spots: [String: CGRect]
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { spots[j.name] = $0 }.onTapGesture { page.pick(j.name, spots[j.name] ?? .zero) }
            .accessibilityAddTraits(.isButton).accessibilityAction { page.pick(j.name, spots[j.name] ?? .zero) }
    }
}

struct Hairline: View { var body: some View { Rectangle().fill(.primary.opacity(0.12)).frame(height: 1) } }

struct FootButton: View {
    let t: String, act: () -> Void; @State private var on = false; @Environment(\.isEnabled) private var ready
    init(_ t: String, _ act: @escaping () -> Void) { self.t = t; self.act = act }
    var body: some View {
        Button(action: act) { Text(t).fontWeight(.medium).padding(.horizontal, 9).padding(.vertical, 5).background(.primary.opacity(on && ready ? 0.12 : 0), in: .rect(cornerRadius: 7)).contentShape(.rect) }
            .buttonStyle(.plain).opacity(ready ? 1 : 0.4).onHover { on = $0 }.padding(.horizontal, -9).padding(.vertical, -5)
    }
}

// MARK: - 设置

/// 开机多久（从上次重启算）、启用多久（从系统装好算）
func upFor(_ s: Stats) -> String {
    let up = s.days >= 1 ? "开机 \(Int(s.days)) 天" : s.days * 24 >= 1 ? "开机 \(Int(s.days * 24)) 小时" : "刚开机"
    return s.age.map { $0 >= s.days + 1 ? "\(up)，启用 \(Int($0)) 天" : up } ?? up
}

struct SettingsPage: View {
    let server: Server, spin: SpinView, tall: CGFloat, changed: () -> Void, back: () -> Void
    @AppStorage("size") private var size = 200.0
    @AppStorage("stay") private var stay = false
    @AppStorage("quiet") private var quiet = false
    @AppStorage("hide") private var hide = false
    @State private var host = ""
    @State private var login = false
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { FootButton("‹ 返回", back); Spacer(); Text("设置").font(.system(size: 15, weight: .semibold)); Spacer(); Text("‹ 返回").fontWeight(.medium).hidden() }
            HStack { Text("猫的大小"); Spacer()
                Slider(value: $size, in: Double(CatSize.range.lowerBound)...Double(CatSize.fit(CatSize.range.upperBound))) { Text("猫的大小") } minimumValueLabel: { Image(systemName: "cat.fill").font(.system(size: 9)) } maximumValueLabel: { Image(systemName: "cat.fill").font(.system(size: 16)) }.labelsHidden().controlSize(.small).tint(.primary.opacity(0.75)).frame(width: 190).help("也可以在猫身上双指捏合，或按住 Option 滚动") }
            Hairline()
            row("放哪儿停哪儿", "关着时，松手会落到屏幕底边", $stay)
            row("不弹提醒", "服务出问题时，猫不冒气泡", $quiet)
            row("收起猫", "只留菜单栏图标", $hide)
            row("开机时自动打开", note, $login)
            Hairline()
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text("服务器"); Spacer(); TextField("my-server", text: $host).textFieldStyle(.roundedBorder).frame(width: 150).onSubmit(save); Button("保存", action: save).disabled(trimmed.isEmpty || trimmed == server.shownHost) }
                Text("填 ~/.ssh/config 里的名字，要能免密码登录").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if tall >= 530 { SpinBox(view: spin).frame(width: SpinView.side, height: SpinView.side).frame(height: 150, alignment: .bottom).offset(y: 11).frame(maxWidth: .infinity, maxHeight: .infinity) } else { Spacer(minLength: 0) }      // 有空地方就让猫陪着
            Hairline()
            FootButton("退出布偶猫") { NSApp.terminate(nil) }
        }
        .onAppear { host = server.shownHost; login = SMAppService.mainApp.status == .enabled }
        .onChange(of: size) { changed() }.onChange(of: stay) { changed() }.onChange(of: quiet) { changed() }.onChange(of: hide) { changed() }
        .onChange(of: login) { _, on in setLogin(on) }
    }
    private func row(_ t: String, _ sub: String, _ on: Binding<Bool>) -> some View {
        HStack { VStack(alignment: .leading, spacing: 2) { Text(t); if !sub.isEmpty { Text(sub).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
            Spacer(); Toggle(t, isOn: on).toggleStyle(.switch).controlSize(.small).labelsHidden() }
    }
    private func setLogin(_ on: Bool) {
        let app = SMAppService.mainApp; guard on != (app.status == .enabled) else { return }      // 改回原位时不再走一遍
        do { if on { try app.register() } else { try app.unregister() }; note = app.status == .requiresApproval ? "还要在“系统设置 › 登录项”里允许一下" : ""; changed() }
        catch { note = "没设置成功，请先把应用放进“应用程序”文件夹"; login = app.status == .enabled }
    }
    private var trimmed: String { host.trimmingCharacters(in: .whitespaces) }
    private func save() { let h = trimmed; guard !h.isEmpty else { return }; if !server.isDemo, h != server.host { server.host = h; changed() }; back() }
}
