import AppKit
import QuartzCore

/// 猫头旁边的半透明小气泡，不拦鼠标。每帧调用 follow：head 是头顶的屏幕坐标，screen 是屏幕可见区。
/// 平时在头顶上方；上面放不下就挪到头的侧面
@MainActor final class Bubble {
    enum Side { case above, right, left }                      // 气泡在猫头的哪一边
    static let padX: CGFloat = 14, padY: CGFloat = 9, tail: CGFloat = 8, radius: CGFloat = 15, edge: CGFloat = 8
    let panel: NSPanel, glass = NSVisualEffectView(), rim = CAShapeLayer(), label = NSTextField(wrappingLabelWithString: "")
    private(set) var isVisible = false
    private(set) var body = CGSize.zero                        // 气泡本体大小，不含尾巴
    private var side = Side.above, tip: CGFloat = -1, born = 0.0, last = 0.0, head: NSPoint?, screen = NSRect.zero, at = CGPoint.zero, turn = 0

    init() {
        panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 100, height: 40), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.level = .statusBar; panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]; panel.isReleasedWhenClosed = false; panel.animationBehavior = .none
        glass.state = .active; glass.blendingMode = .behindWindow; glass.wantsLayer = true
        label.font = .systemFont(ofSize: 13, weight: .medium); label.textColor = .labelColor; label.cell?.truncatesLastVisibleLine = true
        rim.fillColor = nil; rim.lineWidth = 1; glass.addSubview(label); glass.layer?.addSublayer(rim); panel.contentView = glass
    }

    func show(_ text: String, seconds: Double) {
        lay(text); turn += 1; let me = turn
        if !isVisible { panel.alphaValue = 0; born = CACurrentMediaTime() }
        isVisible = true; last = 0; if head != nil { place() }  // 还没跟过猫头，就等第一次 follow 再出现
        fade(1, 0.2)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in if self?.turn == me { self?.hide() } }
    }
    func follow(_ head: NSPoint, in screen: NSRect) { self.head = head; self.screen = screen; if isVisible || panel.isVisible { place() } }
    func hide() {
        guard isVisible else { return }; isVisible = false; turn += 1; let me = turn
        fade(0, 0.25) { [weak self] in if self?.turn == me { self?.panel.orderOut(nil) } }
    }
    private func fade(_ a: CGFloat, _ d: Double, then: (@MainActor () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ $0.duration = d; $0.timingFunction = CAMediaTimingFunction(name: .easeOut); panel.animator().alphaValue = a }, completionHandler: { MainActor.assumeIsolated { then?() } })
    }

    // MARK: 排版
    /// 先按最宽量，再收窄到行数不变的最窄，免得最后一行只剩一两个字。两条消息时每条最多两行
    func lay(_ text: String) {
        let parts = text.split(whereSeparator: \.isNewline).suffix(3).map(String.init), many = parts.count > 1
        let t = many ? parts.map { $0.count > 36 ? $0.prefix(35) + "…" : $0 }.joined(separator: "\n") : parts.first ?? ""
        label.stringValue = t; label.alignment = many ? .left : .center; label.maximumNumberOfLines = 0        // 量的时候不限行，量完再限
        func size(_ w: CGFloat) -> CGSize { label.cell!.cellSize(forBounds: .init(x: 0, y: 0, width: w, height: 1000)) }
        let most: CGFloat = many || t.count > 40 ? 290 : 230, full = size(most), lines = many ? parts.count * 2 : 3; var lo = min(40, full.width), hi = min(full.width, most)
        while hi - lo > 1 { let m = (lo + hi) / 2; if size(m).height > full.height + 0.5 { lo = m } else { hi = m } }
        let one = size(10000).height / CGFloat(max(parts.count, 1)); label.maximumNumberOfLines = lines
        body = CGSize(width: max(ceil(hi) + 1 + Self.padX * 2, 52), height: ceil(min(full.height, one * CGFloat(lines))) + Self.padY * 2); tip = -1
    }

    /// 挑位置：头顶优先，放不下放侧面；整个气泡留在可见区里
    static func spot(_ head: NSPoint, _ body: CGSize, _ screen: NSRect, _ cat: CGFloat) -> (frame: NSRect, side: Side, tip: CGFloat) {
        let r = screen.insetBy(dx: edge, dy: edge)
        func put(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { max(a, min(v, max(a, b))) }
        if head.y + 2 + tail + body.height <= r.maxY {
            let z = CGSize(width: body.width, height: body.height + tail), o = NSPoint(x: put(head.x - z.width / 2, r.minX, r.maxX - z.width), y: put(head.y + 2, r.minY, r.maxY - z.height))
            return (NSRect(origin: o, size: z), .above, put(head.x - o.x, radius + tail, z.width - radius - tail))
        }
        let z = CGSize(width: body.width + tail, height: body.height), gap = cat * 0.26, mid = head.y - cat * 0.3
        let right = head.x + gap + z.width <= r.maxX || head.x < r.midX
        let o = NSPoint(x: put(right ? head.x + gap : head.x - gap - z.width, r.minX, r.maxX - z.width), y: put(mid - z.height / 2, r.minY, r.maxY - z.height))
        return (NSRect(origin: o, size: z), right ? .right : .left, put(mid - o.y, min(radius + 2, z.height / 2), max(z.height - radius - 2, z.height / 2)))
    }
    private func place() {
        guard let head else { return }
        let cat = UserDefaults.standard.object(forKey: "size") as? Double ?? 200, s = Self.spot(head, body, screen, cat), now = CACurrentMediaTime(), dt = now - last
        // 头会一点一点的，气泡跟得软一些；离得远就直接过去
        if last == 0 || dt > 0.3 || s.side != side || hypot(s.frame.minX - at.x, s.frame.minY - at.y) > 80 { at = s.frame.origin }
        else { at.x += (s.frame.minX - at.x) * (1 - exp(-dt / 0.06)); at.y += (s.frame.minY - at.y) * (1 - exp(-dt / 0.14)) }
        if s.side != side || abs(s.tip - tip) > 0.5 || glass.frame.size != s.frame.size { dress(s.frame.size, s.side, s.tip) }
        last = now
        let u = min(1, (now - born) / 0.28), rise = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 7 * pow(1 - u, 3)      // 出现时轻轻往上浮
        let r = screen.insetBy(dx: Self.edge, dy: Self.edge)
        panel.setFrameOrigin(NSPoint(x: max(r.minX, min(at.x, r.maxX - s.frame.width)), y: max(r.minY, min(at.y - rise, r.maxY - s.frame.height))))
        if isVisible, !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// 换形状：遮罩、描边、文字位置
    func dress(_ z: CGSize, _ side: Side, _ tip: CGFloat) {
        self.side = side; self.tip = tip
        panel.setFrame(NSRect(origin: panel.frame.origin, size: z), display: false); glass.frame = NSRect(origin: .zero, size: z)
        let dark = panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua; glass.material = dark ? .hudWindow : .popover      // 和面板一样：浅色时更实一点，字才清楚
        let p = Self.shape(z, side, tip)
        glass.maskImage = NSImage(size: z, flipped: false) { _ in guard let c = NSGraphicsContext.current?.cgContext else { return false }; c.addPath(p); c.setFillColor(.black); c.fillPath(); return true }
        CATransaction.begin(); CATransaction.setDisableActions(true); rim.frame = glass.bounds; rim.path = p; rim.strokeColor = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.16 : 0.07).cgColor
        rim.contentsScale = panel.backingScaleFactor; CATransaction.commit()
        label.frame = Self.box(z, side).insetBy(dx: Self.padX - 2, dy: Self.padY); panel.invalidateShadow()
    }
    private static func box(_ z: CGSize, _ side: Side) -> CGRect {
        switch side { case .above: return CGRect(x: 0, y: tail, width: z.width, height: z.height - tail)
        case .right: return CGRect(x: tail, y: 0, width: z.width - tail, height: z.height)
        case .left: return CGRect(x: 0, y: 0, width: z.width - tail, height: z.height) }
    }
    /// 圆角矩形加一个圆润的小尾巴，根部带弧度，像从气泡里长出来的
    static func shape(_ z: CGSize, _ side: Side, _ tip: CGFloat) -> CGPath {
        let b = box(z, side), r = min(radius, b.height / 2, b.width / 2), k = tail, w: CGFloat = side == .above ? 10 : 7, e: CGFloat = side == .above ? k : k + 1.1      // 侧面是弧形，根部收窄、埋深一点
        let t = CGMutablePath()                                 // 先按“尖在原点、朝下、根部在 y = e”画，再转到对应方向
        t.move(to: .init(x: -w, y: k + 7)); t.addLine(to: .init(x: -w, y: e)); t.addCurve(to: .init(x: -1.6, y: 1.2), control1: .init(x: -w * 0.52, y: k), control2: .init(x: -w * 0.36, y: k * 0.45))
        t.addQuadCurve(to: .init(x: 1.6, y: 1.2), control: .init(x: 0, y: -0.6)); t.addCurve(to: .init(x: w, y: e), control1: .init(x: w * 0.36, y: k * 0.45), control2: .init(x: w * 0.52, y: k)); t.addLine(to: .init(x: w, y: k + 7)); t.closeSubpath()
        var m: CGAffineTransform
        switch side { case .above: m = .init(translationX: tip, y: 0)
        case .right: m = CGAffineTransform(translationX: 0, y: tip).rotated(by: -.pi / 2)        // 猫在左边，尖朝左
        case .left: m = CGAffineTransform(translationX: z.width, y: tip).rotated(by: .pi / 2) }  // 尖朝右
        return CGPath(roundedRect: b, cornerWidth: r, cornerHeight: r, transform: nil).union(t.copy(using: &m)!)
    }
}

/// 摸它时冒一颗小爱心：弹出来，左右轻轻晃着往上飘，淡掉后自己移除
@MainActor enum Hearts {
    static func pop(in layer: CALayer, at p: CGPoint, size: CGFloat) {
        let h = CAShapeLayer(), up: CGFloat = layer.contentsAreFlipped() ? -1 : 1, s = size * .random(in: 0.85...1.15), life = Double.random(in: 1.3...1.7)
        h.bounds = CGRect(x: 0, y: 0, width: s, height: s); h.path = path(s, up); h.position = p; h.opacity = 0
        h.fillColor = [CGColor(srgbRed: 1, green: 0.50, blue: 0.62, alpha: 1), CGColor(srgbRed: 1, green: 0.60, blue: 0.68, alpha: 1), CGColor(srgbRed: 0.98, green: 0.44, blue: 0.58, alpha: 1)].randomElement()!
        h.strokeColor = CGColor(gray: 1, alpha: 0.85); h.lineWidth = max(1, s * 0.07); h.lineJoin = .round; h.contentsScale = max(layer.contentsScale, 2)       // 白边，深色浅色背景都看得清
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, sway = s * .random(in: 0.25...0.5) * (Bool.random() ? 1 : -1), rise = s * .random(in: 2.4...3.2)
        let move = CAKeyframeAnimation(keyPath: "position"); move.calculationMode = .cubic
        move.values = (0...12).map { i -> CGPoint in let u = CGFloat(i) / 12, e = 1 - (1 - u) * (1 - u); return still ? p : CGPoint(x: p.x + sway * sin(u * .pi * 1.6), y: p.y + up * rise * e) }
        let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.12, 0.55, 1]
        let grow = CAKeyframeAnimation(keyPath: "transform.scale"); grow.values = still ? [1, 1] : [0.3, 1.15, 1, 0.9]; grow.keyTimes = still ? [0, 1] : [0, 0.14, 0.26, 1]
        let g = CAAnimationGroup(); g.animations = [move, fade, grow]; g.duration = life
        CATransaction.begin(); CATransaction.setDisableActions(true); CATransaction.setCompletionBlock { MainActor.assumeIsolated { h.removeFromSuperlayer() } }
        layer.addSublayer(h); h.add(g, forKey: "float"); CATransaction.commit()
    }
    /// 圆鼓鼓的心形，尖朝下
    static func path(_ s: CGFloat, _ up: CGFloat) -> CGPath {
        let p = CGMutablePath(); func q(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: x * s, y: (up > 0 ? y : 1 - y) * s) }
        p.move(to: q(0.5, 0.06)); p.addCurve(to: q(0.02, 0.64), control1: q(0.36, 0.18), control2: q(0.02, 0.38)); p.addCurve(to: q(0.5, 0.78), control1: q(0.02, 0.98), control2: q(0.40, 1.02))
        p.addCurve(to: q(0.98, 0.64), control1: q(0.60, 1.02), control2: q(0.98, 0.98)); p.addCurve(to: q(0.5, 0.06), control1: q(0.98, 0.38), control2: q(0.64, 0.18)); p.closeSubpath(); return p
    }
}
