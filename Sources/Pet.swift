import AppKit
import QuartzCore
import SceneKit
import simd

final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }      // 允许透明的边伸到屏幕外
}
@MainActor final class PetView: CatLayerView {
    weak var pet: Pet?
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { pet?.press() }
    override func mouseDragged(with e: NSEvent) { pet?.drag() }
    override func mouseUp(with e: NSEvent) { pet?.release() }
    override func rightMouseDown(with e: NSEvent) { if let m = pet?.menu() { NSMenu.popUpContextMenu(m, with: e, for: self) } }
    override func magnify(with e: NSEvent) { if let p = pet { p.resize(p.height * (1 + e.magnification)) } }      // 双指捏合调大小
    override func scrollWheel(with e: NSEvent) { if e.modifierFlags.contains(.option), let p = pet { p.resize(p.height * (1 + e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.004 : 0.04))); return }; pet?.spin(Float(e.scrollingDeltaX) * (e.hasPreciseScrollingDeltas ? 0.012 : 0.15)) }
}

/// 桌面上的猫：窗口、拖、甩、摸、走动。做什么由 Brain 决定，这里负责做出来
@MainActor final class Pet: NSObject {
    enum Mode { case ground, held, air }
    let stage: Stage, brain = Brain(), bubble = Bubble(), window: PetPanel, view: PetView
    var click: () -> Void = {}, menu: () -> NSMenu? = { nil }, frameDone: () -> Void = {}, sensed: (Senses) -> Void = { _ in }, panelOpen: () -> Bool = { false }
    var cursor: () -> NSPoint = { NSEvent.mouseLocation }, idleTime: () -> Double = { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) }      // 自测时可以换掉
    private(set) var mode = Mode.ground, foot = CGPoint.zero, yaw: Float = -0.6
    private var size: CGFloat = 200, ground: CGFloat?, vel = CGVector.zero, bounces = 0, hard = false, impact: CGFloat = 0
    private var yawTo: Float = -0.6, yawV: Float = 0, extra: Float = 0, extraAt = 0.0, swing: Float = 0, swingV: Float = 0, squash: Float = 0, squashV: Float = 0
    private var pressed: NSPoint?, trail: [(t: Double, p: CGPoint)] = [], grab = CGVector.zero, grabT = 0.0
    private var queue: [Order] = [], goal: (x: CGFloat, run: Bool)?, busyTill = 0.0, thought = 0.0
    private var fur: CGFloat = 0, petting = false, petAt = 0.0, heartAt = 0.0, lastMouse = NSPoint.zero, mouseMoved = 0.0, shut: Float = 0
    private var awake: NSObjectProtocol?       // 不让系统的 App Nap 把动画压成一顿一顿的
    private let shade = CAGradientLayer(); private var link: CADisplayLink?, last = 0.0, fps: Float = 0, clock = 0.0
    var frames = (n: 0, draw: 0.0, worst: 0.0, hidden: 0)       // 自测用：帧数、画图用时
    var place: simd_float4x4 { let w: Float = 1 + squash * 0.5, d = SIMD4<Float>(w, 1 - squash, w, 1); return Stage.place(yaw: yaw + extra, swing: swing) * simd_float4x4(diagonal: d) }
    private static let sole = Stage.half - Stage.mid * cos(Stage.tilt)       // 脚下离画面底边多高，单位是猫高
    var state: String { "\(mode) \(stage.rig.action.rawValue) 脚(\(Int(foot.x)),\(Int(foot.y))) 朝向\(Int((yaw + extra) * 180 / .pi)) 摸\(petting)" }
    var action: CatRig.Action { stage.rig.action }

    init(stage: Stage) {
        self.stage = stage; view = PetView(stage.device, 424)
        window = PetPanel(contentRect: .init(x: 0, y: 0, width: 424, height: 424), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init(); view.pet = self
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false; window.level = .floating; window.isReleasedWhenClosed = false; window.hidesOnDeactivate = false; window.isMovable = false; window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]      // 不加 fullScreenAuxiliary：看全屏时自己躲起来
        window.contentView = view; window.setAccessibilityLabel("布偶猫")
        shade.type = .radial; shade.startPoint = CGPoint(x: 0.5, y: 0.5); shade.endPoint = CGPoint(x: 1, y: 1); shade.colors = [0.34, 0.20, 0].map { CGColor(gray: 0, alpha: $0) }; shade.locations = [0, 0.45, 1]; view.layer!.insertSublayer(shade, at: 0)
        let v = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame; foot = CGPoint(x: v.maxX - 260, y: v.minY); stage.rig.action = .sit
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "桌面动画")
        settings(); link = view.displayLink(target: self, selector: #selector(tick)); link!.add(to: .main, forMode: .common)
    }

    // MARK: 设置
    func resize(_ v: CGFloat) { let n = CatSize.fit(v); if abs(n - size) > 0.2 { UserDefaults.standard.set(Double(n), forKey: "size"); settings() } }
    var height: CGFloat { size }
    func settings() {
        let d = UserDefaults.standard, s = d.double(forKey: "size"); size = s > 0 ? CatSize.fit(s) : 200; let hair = Float(min(max(0.5 + (size - 140) / 280, 0.4), 1)); if hair != stage.rig.hairDensity { stage.rig.hairDensity = hair }      // 越小的猫画越少的毛
        if mode == .ground { let (a, b) = limits(screen); foot.x = min(max(foot.x, a), b) }
        if !d.bool(forKey: "stay") { if ground != nil, mode == .ground { ground = nil; mode = .air; vel = .zero; bounces = 0 } }
        let side = size * 2 * Stage.half; window.setContentSize(NSSize(width: side, height: side)); view.frame = .init(x: 0, y: 0, width: side, height: side); move()
        if d.bool(forKey: "hide") { window.orderOut(nil); bubble.hide() } else if !window.isVisible { window.orderFrontRegardless() }
        thought = 0
    }
    private var screen: NSRect { (NSScreen.screens.first { $0.frame.contains(foot) || $0.frame.contains(CGPoint(x: foot.x, y: foot.y + size / 2)) } ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame }
    private func limits(_ v: NSRect) -> (CGFloat, CGFloat) { let m = min(size * 0.62, v.width / 2 - 1); return (v.minX + m, v.maxX - m) }
    private func move() { window.setFrameOrigin(NSPoint(x: foot.x - size * Stage.half, y: foot.y - size * Self.sole)) }
    /// 猫身体大概占的屏幕范围，给面板当锚点
    var body: NSRect { NSRect(x: foot.x - size * 0.5, y: foot.y, width: size, height: size) }
    private func onScreen(_ bone: String) -> CGPoint { let p = stage.point(bone, place); return CGPoint(x: foot.x + CGFloat(p.x) * size, y: foot.y + CGFloat(p.y) * size) }

    // MARK: 鼠标
    func press() { pressed = cursor(); trail = [(clock, cursor())] }
    func drag() {
        guard let p = pressed else { return }; let c = cursor(); trail.append((clock, c)); if trail.count > 60 { trail.removeFirst(30) }
        if mode != .held, hypot(c.x - p.x, c.y - p.y) > 5 { mode = .held; ground = nil; goal = nil; queue = []; stopPetting(); bubble.hide(); stage.rig.action = .lifted; let n = onScreen("neck"); grab = CGVector(dx: n.x - c.x, dy: n.y - c.y); grabT = 1 }
    }
    func release() {
        guard pressed != nil else { return }; pressed = nil
        guard mode == .held else { if mode == .ground { click() }; return }
        let v = Throw.velocity(trail + [(clock, cursor())], now: clock) ?? .zero, fast = hypot(v.dx, v.dy) > Throw.throwMin
        bounces = 0; impact = 0; hard = fast; vel = fast ? v : .zero
        if !fast, UserDefaults.standard.bool(forKey: "stay") { ground = max(foot.y, screen.minY); vel = .zero; land() } else { mode = .air }
    }
    /// 直接放到某处（拍图用）
    func drop(at x: CGFloat, up: CGFloat = 0) { goal = nil; queue = []; foot = CGPoint(x: x, y: screen.minY + up); ground = foot.y; mode = .ground; stage.rig.action = .sit; face(.sit) }
    func spin(_ d: Float) { extra += d; extraAt = clock }
    private func land() {
        mode = .ground; let v = screen, (a, b) = limits(v); foot.x = min(max(foot.x, a), b); if ground == nil { foot.y = v.minY }; vel = .zero; squashV = min(2.6, 0.5 + Float(impact) / 700); stage.rig.action = .idle
        take(brain.dropped(hard: hard && impact > 420, senses()))
    }

    // MARK: 行为
    func alert(_ t: String) { if UserDefaults.standard.bool(forKey: "hide") { return }; take(brain.alert(t, senses())) }
    func notice(_ t: String) { if UserDefaults.standard.bool(forKey: "hide") || mode != .ground { return }; take(brain.notice(t, senses())) }
    /// 说一句话。用户选了“不弹提醒”就不说，除非 force（用户自己点的功能）
    func say(_ t: String, force: Bool = false) { if hidden || (!force && UserDefaults.standard.bool(forKey: "quiet")) { return }; bubble.show(t, seconds: 3 + Double(t.count) * 0.18); follow() }
    /// 做一个动作，做完自己接着过日子
    func perform(_ a: CatRig.Action, seconds: Double) { guard !hidden, mode == .ground, !petting else { return }; take(brain.perform(a, seconds: seconds, senses())) }
    var hidden: Bool { UserDefaults.standard.bool(forKey: "hide") }
    func come() { guard !hidden, mode == .ground else { return }; let c = cursor().x; take([.go(x: c + (foot.x < c ? -1 : 1) * size * 0.8, run: abs(c - foot.x) > size * 3)]) }
    private func senses() -> Senses {
        let d = UserDefaults.standard, (a, b) = limits(screen)
        return Senses(now: clock, userIdle: idleTime(), hour: Calendar.current.component(.hour, from: .now), nap: d.bool(forKey: "nap"), quiet: d.bool(forKey: "quiet"), busy: mode != .ground || petting || pressed != nil || panelOpen(), x: foot.x, minX: a, maxX: b, cursorX: cursor().x, height: size)
    }
    private func take(_ o: [Order]) { guard !o.isEmpty else { return }; queue = o; goal = nil; busyTill = 0; advance() }
    private func advance() {
        while goal == nil, clock >= busyTill, !queue.isEmpty {
            switch queue.removeFirst() {
            case .say(let t, let s): bubble.show(t, seconds: s); follow()
            case .act(let a, let s): stage.rig.action = a; busyTill = queue.isEmpty ? 0 : clock + s; face(a)
            case .go(let x, let run): let (a, b) = limits(screen); let to = min(max(x, a), b)
                if abs(to - foot.x) < 6 { queue = brain.arrived(senses()) + queue } else { goal = (to, run); stage.rig.action = run ? .run : .walk; yawTo = to > foot.x ? 1.43 : -1.43 }
            }
        }
    }
    /// 停下来时朝向鼠标那一侧，露出大半张脸
    private func face(_ a: CatRig.Action) {
        let s: Float = cursor().x > foot.x ? 1 : -1
        yawTo = s * ([.sit: 0.55, .idle: 0.75, .lie: 0.95, .sleep: 0.8, .groom: 0.6, .paw: 0.9, .stretch: 1.35][a] ?? 0.6)
    }
    private func stopPetting() { petting = false; fur = 0 }
    private func follow() { bubble.follow(NSPoint(x: onScreen("head").x, y: foot.y + CGFloat(max(stage.point("earL", place).y, stage.point("earR", place).y) + 0.14) * size), in: screen) }

    // MARK: 每帧
    @objc private func tick() { let t = CACurrentMediaTime(), dt = last == 0 ? 1 / 60 : min(t - last, 0.1); last = t; autoreleasepool { step(dt) } }
    func step(_ dt: Double) {
        clock += dt; let shown = window.isVisible && window.occlusionState.contains(.visible), h = CGFloat(dt), f = Float(dt), c = cursor()
        if UserDefaults.standard.bool(forKey: "hide") { if panelOpen() { stage.rig.update(dt: f); frameDone() }; rate(panelOpen() ? 30 : 4); return }
        if c != lastMouse { mouseMoved = clock }
        let q = SIMD2(Float((c.x - foot.x) / size), Float((c.y - foot.y) / size)), part = mode == .held ? "body" : stage.hit(q, place)
        let pass = part == nil && pressed == nil; if window.ignoresMouseEvents != pass { window.ignoresMouseEvents = pass }
        // 摸：不按键，在身上来回蹭
        if mode == .ground, pressed == nil, part == "head" || part == "body" { fur += hypot(c.x - lastMouse.x, c.y - lastMouse.y) / size }
        fur = max(0, fur - h * 0.55); if fur > 1.6, !petting { petting = true; heartAt = clock; if !UserDefaults.standard.bool(forKey: "nap") { goal = nil; take(brain.petted(senses())) } }
        if fur > 0.2 { petAt = clock; fur = min(fur, 2.2) }; if petting, clock - petAt > 1.2 { stopPetting() }
        if petting, clock > heartAt { heartAt = clock + 0.85; let n = stage.point("head", place), hx: CGFloat = CGFloat(n.x) + Stage.half + CGFloat.random(in: -0.12...0.12), hy: CGFloat = CGFloat(n.y) + 0.28 + Self.sole; Hearts.pop(in: view.layer!, at: CGPoint(x: hx * size, y: hy * size), size: size * 0.09) }
        lastMouse = c; shut += ((petting ? 1 : 0) - shut) * min(1, f * 7); stage.rig.blink = shut < 0.02 ? 0 : shut

        switch mode {
        case .held:
            grabT = max(0, grabT - dt * 4); let n = stage.point("neck", place), k = CGFloat(grabT * grabT), old = foot
            foot = CGPoint(x: c.x + grab.dx * k - CGFloat(n.x) * size, y: c.y + grab.dy * k - CGFloat(n.y) * size); vel = CGVector(dx: (foot.x - old.x) / h, dy: 0)
        case .air:
            let v = screen, m = size * 0.35; var steps = max(1, Int((dt / 0.008).rounded(.up))); let sub = h / CGFloat(steps)
            while steps > 0, mode == .air { steps -= 1; let down = -vel.dy + Throw.g * sub
                switch Throw.step(&foot, &vel, dt: sub, minX: v.minX + m, maxX: v.maxX - m, maxY: v.maxY - size * 1.05, floor: v.minY) {
                case .fly: break
                case .bounce: impact = max(impact, down); bounces += 1; squashV = min(2.4, Float(down) / 520); if !hard || bounces >= Throw.maxBounces { land() }      // 轻轻放下就稳稳落地，甩出去才弹
                case .land: impact = max(impact, down); land() } }
        case .ground:
            let v = screen; if foot.y != ground ?? v.minY { if ground == nil, foot.y > v.minY + 2 { mode = .air; vel = .zero; bounces = 0; impact = 0; hard = false } else { foot.y = ground ?? v.minY } }      // 程序坞变高变矮时跟着
            if let g = goal { if abs(yaw - yawTo) < 0.6 { let s = CGFloat(stage.rig.groundSpeed) * size * h, d = g.x - foot.x; if abs(d) <= max(s, 1) { foot.x = g.x; goal = nil; queue = brain.arrived(senses()) + queue; if queue.isEmpty { stage.rig.action = .idle } } else { foot.x += d > 0 ? s : -s } } }
            advance(); if clock > thought { thought = clock + 0.25; sensed(senses()); if goal == nil, queue.isEmpty, clock >= busyTill { take(brain.next(senses())) } }
        }
        // 转身、摇晃、落地压一下
        let pull: Float = (yawTo - yaw) * 90 - yawV * 17; yawV += pull * f; yaw += yawV * f; if clock - extraAt > 3 { extra = remainder(extra, 2 * .pi) * exp(-f * 3) }
        let lean = mode == .ground ? 0 : max(-0.75, min(0.75, Float(vel.dx) / 2600)); let back: Float = (-lean - swing) * 70 - swingV * 6; swingV += back * f; swing += swingV * f
        let up0: Float = -squash * 420 - squashV * 26; squashV += up0 * f; squash = max(-0.12, min(0.24, squash + squashV * f))
        look(c); stage.rig.update(dt: f); move(); if bubble.isVisible { follow() }
        let high: CGFloat = foot.y - (ground ?? screen.minY), up: CGFloat = max(0, high) / size, w: CGFloat = size * (1.15 + up * 0.3), base: CGFloat = size * Self.sole - high
        CATransaction.begin(); CATransaction.setDisableActions(true); shade.frame = CGRect(x: size * Stage.half - w / 2, y: base - w * 0.10, width: w, height: w * 0.22); shade.opacity = Float(max(0, 0.9 - up * 1.2)); CATransaction.commit()
        let t0 = CACurrentMediaTime(); if shown { stage.draw(view.metal, place) }; let t1 = CACurrentMediaTime(); frames.n += 1; frames.draw += t1 - t0; frames.worst = max(frames.worst, t1 - t0); if !shown { frames.hidden += 1 }; frameDone()
        let calm = mode == .ground && goal == nil && abs(yawV) < 0.05 && !petting && abs(squashV) < 0.05 && abs(swingV) < 0.05
        rate(!shown && !panelOpen() ? 4 : !calm ? 60 : panelOpen() ? 30 : stage.rig.action == .sleep ? 15 : 30)
    }
    private func rate(_ r: Float) { if r != fps { fps = r; link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(r, 10), maximum: r, preferred: r) } }
    private func look(_ c: NSPoint) {
        let h = onScreen("head"), dx = Float((c.x - h.x) / size), dy = Float((c.y - h.y) / size); guard mode == .ground, goal == nil, action != .sleep, !petting, clock - mouseMoved < 8, hypot(dx, dy) < 7 else { stage.rig.look(at: nil); return }
        let a = -(yaw + extra), z: Float = 1.2, d = V3(dx * cos(a) + z * sin(a), dy, -dx * sin(a) + z * cos(a)); stage.rig.look(at: d.z > -0.2 ? d : nil)
    }
}
