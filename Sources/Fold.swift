import AppKit

/// 折叠菜单栏：小箭头左边的图标平时收起来，点箭头才展开。
/// 做法是把一个看不见的分隔项拉得很长，把左边的图标推到屏幕外；不需要任何授权，退出应用就全部还原。
/// 想让哪个图标一直露着：按住 Command，把它拖到竖线右边。
@MainActor final class Fold: Ability {
    let id = "fold", title = "折叠菜单栏图标"
    static weak var cat: NSStatusItem?              // 小猫自己的图标，永远露着
    static let catSpot = "ragdollCat"
    private var arrow: NSStatusItem?, line: NSStatusItem?, clock: Timer?, openAt = Date.distantPast; private(set) var folded = false
    /// 第一次用时，把小猫、箭头、竖线放到最靠近系统图标的位置；以后用户自己拖过就听用户的
    static func seat(_ name: String, _ at: Double) { let k = "NSStatusItem Preferred Position \(name)"; if UserDefaults.standard.object(forKey: k) == nil { UserDefaults.standard.set(at, forKey: k) } }
    func start(_ pet: Pet) {
        Self.seat("ragdollArrow", 345); Self.seat("ragdollLine", 360)
        let a = NSStatusBar.system.statusItem(withLength: 20); a.autosaveName = "ragdollArrow"; a.button?.target = self; a.button?.action = #selector(flip); arrow = a
        let l = NSStatusBar.system.statusItem(withLength: 12); l.autosaveName = "ragdollLine"; l.button?.image = NSImage(size: .init(width: 1.5, height: 14), flipped: false) { r in NSColor.black.withAlphaComponent(0.5).setFill(); r.fill(); return true }; l.button?.image?.isTemplate = true; l.button?.toolTip = "按住 Command 把重要的图标拖到这条线右边，它就一直露着"; line = l
        draw(); clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.set(true) }
    }
    func stop() { clock?.invalidate(); clock = nil; for i in [arrow, line] { if let i { NSStatusBar.system.removeStatusItem(i) } }; arrow = nil; line = nil; folded = false }
    @objc func flip() { set(!folded) }
    func set(_ on: Bool) {
        guard let line, let l = line.button?.window, let a = arrow?.button?.window else { return }
        // 小猫或箭头被拖到了竖线左边：先不折，免得把自己也藏掉
        let mine = [a.frame.minX] + (Self.cat?.button?.window.map { [$0.frame.minX] } ?? []); if on, !folded, mine.contains(where: { $0 < l.frame.minX }) { return }
        folded = on; line.length = on ? 10_000 : 12; line.button?.image?.isTemplate = true; line.button?.appearsDisabled = on; if !on { openAt = .now }; draw()
    }
    private func draw() { let b = arrow?.button; b?.image = NSImage(systemSymbolName: folded ? "chevron.left" : "chevron.right", accessibilityDescription: folded ? "展开菜单栏图标" : "收起菜单栏图标")?.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold)); b?.toolTip = folded ? "展开收起来的图标" : "收起竖线左边的图标" }
    /// 展开 15 秒后自己收回去；鼠标还在菜单栏上、或正按着 Command 拖图标时先等等
    private func look() {
        guard !folded, Date.now.timeIntervalSince(openAt) > 15 else { return }; let m = NSEvent.mouseLocation
        if NSEvent.modifierFlags.contains(.command) || NSEvent.pressedMouseButtons != 0 || NSScreen.screens.contains(where: { $0.frame.insetBy(dx: 0, dy: -2).contains(m) && m.y > $0.frame.maxY - 40 }) { openAt = .now.addingTimeInterval(-10); return }
        set(true)
    }
    func menu(_ pet: Pet) -> [(String, () -> Void)] { [(folded ? "展开菜单栏图标" : "收起菜单栏图标", { self.flip() })] }
    func open(_ w: [String: String], _ pet: Pet) { set(w["open"] == nil) }
}
