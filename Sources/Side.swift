import AppKit
import SwiftUI

/// 小监控：点开一个小图标后，贴在面板旁边的小窗口
@MainActor final class SidePanel {
    static let width: CGFloat = 256
    let window = GlassPanel(contentRect: .init(x: 0, y: 0, width: width, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let glass = NSVisualEffectView(); private var host: FirstClick<SideView>!, top: CGFloat = 0, x: CGFloat = 0, visible = NSRect.zero, look: NSKeyValueObservation?
    func setup(_ server: Server, _ page: PageState, close: @escaping () -> Void) {
        host = FirstClick(rootView: SideView(server: server, page: page, close: close) { [weak self] z in DispatchQueue.main.async { self?.fit(z.height) } })
        host.sizingOptions = [.intrinsicContentSize]; host.translatesAutoresizingMaskIntoConstraints = false
        window.isOpaque = false; window.backgroundColor = .clear; window.level = .popUpMenu; window.hasShadow = true; window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; window.hidesOnDeactivate = false; window.isReleasedWhenClosed = false; window.onEscape = close
        glass.state = .active; glass.blendingMode = .behindWindow
        let mask = NSImage(size: .init(width: 37, height: 37), flipped: false) { NSBezierPath(roundedRect: $0, xRadius: 18, yRadius: 18).fill(); return true }
        mask.capInsets = .init(top: 18, left: 18, bottom: 18, right: 18); mask.resizingMode = .stretch; glass.maskImage = mask; glass.addSubview(host); window.contentView = glass
        NSLayoutConstraint.activate([host.topAnchor.constraint(equalTo: glass.topAnchor), host.leadingAnchor.constraint(equalTo: glass.leadingAnchor), host.trailingAnchor.constraint(equalTo: glass.trailingAnchor)])
        look = window.observe(\.effectiveAppearance, options: [.initial]) { [weak self] w, _ in MainActor.assumeIsolated { self?.glass.material = w.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .hudWindow : .popover } }
    }
    /// 放在面板的哪一边：先选离猫远的那边，放不下再换
    func show(beside p: NSWindow, at y: CGFloat, away s: Spot?) {
        guard let s else { return }; visible = s.visible; let f = p.frame, left = f.minX - 8 - Self.width, right = f.maxX + 8, first = s.near.midX > f.midX ? [left, right] : [right, left]
        x = first.first { $0 >= visible.minX + 4 && $0 + Self.width <= visible.maxX - 4 } ?? max(visible.minX + 4, min(left, visible.maxX - Self.width - 4))
        top = y + 34; window.layoutIfNeeded(); place(host.fittingSize.height); window.orderFront(nil); window.invalidateShadow()
    }
    func hide() { window.orderOut(nil) }
    private func place(_ h: CGFloat) { let t = max(min(top, visible.maxY - 4), visible.minY + 8 + h); window.setFrame(NSRect(x: x, y: t - h, width: Self.width, height: h).integral, display: true) }
    private func fit(_ h: CGFloat) { guard window.isVisible, abs(window.frame.height - h) > 0.5 else { return }; place(h); window.invalidateShadow() }
}
/// 窗口没被选中时，第一下点击就有用
private final class FirstClick<V: View>: NSHostingView<V> { override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }

struct SideView: View {
    let server: Server, page: PageState, close: () -> Void, resized: (CGSize) -> Void
    private static let dim = Color.primary.opacity(0.68)
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { if let j = server.stats?.jobs.first(where: { $0.name == page.open }) { inside(j, j.more) } else { Text("这个任务已经不在了").foregroundStyle(Self.dim) } }
            .font(.system(size: 13)).monospacedDigit().padding(15).frame(width: SidePanel.width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { resized($0) }
    }
    @ViewBuilder private func inside(_ j: Job, _ d: Detail) -> some View {
        HStack(spacing: 10) {
            ZStack { Circle().fill(.primary.opacity(j.bad ? 0.92 : 0.13)); Image(systemName: Icons.pick(j.name, j.icon)).font(.system(size: 14, weight: .medium)).foregroundStyle(j.bad ? AnyShapeStyle(.background) : AnyShapeStyle(.primary.opacity(0.9))) }.frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) { Text(j.name).font(.system(size: 14, weight: .semibold)).lineLimit(1); Text(status(j, d)).font(.system(size: 12)).foregroundStyle(j.bad ? .primary : Self.dim).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
        }
        if d.at != nil, !j.bad, !j.note.isEmpty { Text(j.note).fixedSize(horizontal: false, vertical: true).padding(.top, 9) }
        if !d.about.isEmpty { Text(d.about).font(.system(size: 12)).foregroundStyle(Self.dim).lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.top, 9) }
        if let p = j.progress { HStack(spacing: 9) { GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(.primary.opacity(0.15)); Capsule().fill(.primary.opacity(0.8)).frame(width: max(4, g.size.width * p)) } }.frame(height: 5); Text("\(Int((p * 100).rounded(.down)))%") }.padding(.top, 11) }
        if d.mem != nil || d.cpu != nil {
            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 1) { Text("CPU").font(.system(size: 12)).foregroundStyle(Self.dim); Text(d.cpu.map { String(format: "%.1f%%", $0 * 100) } ?? "–").font(.system(size: 19, weight: .semibold)) }.fixedSize()
                VStack(alignment: .leading, spacing: 1) { Text("内存").font(.system(size: 12)).foregroundStyle(Self.dim); Text(d.mem.map(bytes) ?? "–").font(.system(size: 19, weight: .semibold)) }.fixedSize()
                Spark(d.trail).frame(maxWidth: .infinity).frame(height: 30)
            }.padding(.top, 12).accessibilityElement(children: .combine)
        }
        if d.parts.count > 1 || d.parts.contains(where: { !$0.ok }) && !j.paused {
            Hairline().padding(.vertical, 11)
            VStack(spacing: 5) { ForEach(Array(d.parts.sorted { !$0.ok && $1.ok }.prefix(Self.most).enumerated()), id: \.offset) { part($0.element, j.paused) }
                if d.parts.count > Self.most { Text("还有 \(d.parts.count - Self.most) 个").foregroundStyle(Self.dim).frame(maxWidth: .infinity, alignment: .leading) } }.font(.system(size: 12))
        }
        if !d.links.isEmpty { VStack(spacing: 6) { ForEach(Array(d.links.enumerated()), id: \.offset) { i, l in if let u = l.web { Go(text: l.name.map { "打开\($0.first?.isASCII == true ? " " : "")\($0)" } ?? "打开网页", tip: l.url, main: i == 0) { page.jump(u) } } } }.padding(.top, 13) }
    }
    private static let most = 10
    private func status(_ j: Job, _ d: Detail) -> String {
        if j.name == "定时任务" { return "\(j.total) 个，最近要跑的在前" }
        if j.bad { let m = j.since.map { -$0.timeIntervalSinceNow } ?? 0; return (j.note.isEmpty ? j.state : j.note) + (m < 60 ? "" : "，已经 \(Say.long(m))") }
        if let a = d.at { let s = -a.timeIntervalSinceNow; return s < 60 ? "刚刚更新" : "\(Say.long(s))前更新" }
        return j.paused ? "已暂停" : d.since.map { "已运行 \(Say.long(-$0.timeIntervalSinceNow))" } ?? j.state
    }
    private func part(_ p: Part, _ paused: Bool) -> some View {
        HStack(spacing: 6) { if !p.ok, !paused { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)) }; Text(p.name).lineLimit(1).truncationMode(.middle); Spacer(minLength: 8); Text(p.state).foregroundStyle(p.ok || paused ? Self.dim : .primary).fixedSize() }.help(p.tip)
    }
}

/// 最近 3 分钟的处理器占用。太小的波动不放大，免得看着吓人
private struct Spark: View {
    let v: [Double]; init(_ v: [Double]) { self.v = v }
    var body: some View {
        GeometryReader { g in let top = max(0.02, (v.max() ?? 0) * 1.15), dx = g.size.width / 59, x0 = g.size.width - dx * Double(max(v.count - 1, 0))
            let pts = v.enumerated().map { CGPoint(x: x0 + dx * Double($0.offset), y: (g.size.height - 1) * (1 - $0.element / top)) }
            if pts.count > 1 {
                Path { p in p.move(to: .init(x: pts[0].x, y: g.size.height)); pts.forEach { p.addLine(to: $0) }; p.addLine(to: .init(x: g.size.width, y: g.size.height)); p.closeSubpath() }.fill(.primary.opacity(0.12))
                Path { p in p.addLines(pts) }.stroke(.primary.opacity(0.8), style: .init(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            } }.accessibilityHidden(true)
    }
}

/// 跳转按钮
private struct Go: View {
    let text: String, tip: String, main: Bool, act: () -> Void; @State private var on = false
    var body: some View {
        Button(action: act) {
            HStack(spacing: 5) { Text(text).fontWeight(.medium).lineLimit(1); Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)) }.frame(maxWidth: .infinity).frame(height: 30)
                .foregroundStyle(main ? AnyShapeStyle(.background) : AnyShapeStyle(.primary)).background(.primary.opacity(main ? (on ? 0.75 : 0.88) : (on ? 0.2 : 0.11)), in: .rect(cornerRadius: 9)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { on = $0 }.help(tip)
    }
}
