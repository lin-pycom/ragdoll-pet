import AppKit

/// 给猫加功能：新建一个文件，写一个类遵守 Ability，再在 abilities 里加一行。不用改 Pet、Brain 和猫的模型。
/// 用不到的方法可以不写，下面都有默认实现。说明和例子见 docs/加功能.md
@MainActor protocol Ability: AnyObject {
    var id: String { get }                                  // 英文编号，也是设置里开关的键：ability.<id>
    var title: String { get }                               // 菜单里显示的名字
    func start(_ pet: Pet)                                  // 应用启动、或从关到开时调用一次
    func stop()                                             // 被关掉时调用
    func tick(_ s: Senses, _ pet: Pet)                      // 约每秒一次
    func server(_ s: Stats, _ pet: Pet)                     // 服务器有新数据，约每 3 秒一次；任务在 s.jobs
    func menu(_ pet: Pet) -> [(String, () -> Void)]         // 右键菜单里多出来的项
    func open(_ words: [String: String], _ pet: Pet)        // 收到 ragdoll://<id>?键=值
}
extension Ability {
    func start(_ pet: Pet) {}; func stop() {}; func tick(_ s: Senses, _ pet: Pet) {}; func server(_ s: Stats, _ pet: Pet) {}
    func menu(_ pet: Pet) -> [(String, () -> Void)] { [] }; func open(_ words: [String: String], _ pet: Pet) {}
}

@MainActor final class Abilities {
    /// 新功能加在这里
    static let all: [() -> Ability] = [{ Timer25() }, { Fold() }]
    private var on: [Ability] = [], every = 0.0; let list = Abilities.all.map { $0() }; unowned let pet: Pet
    init(_ pet: Pet) { self.pet = pet; sync() }
    func enabled(_ a: Ability) -> Bool { UserDefaults.standard.object(forKey: "ability.\(a.id)") as? Bool ?? true }
    func flip(_ a: Ability) { UserDefaults.standard.set(!enabled(a), forKey: "ability.\(a.id)"); sync() }
    private func sync() { for a in list { let has = on.contains { $0 === a }; if enabled(a), !has { on.append(a); a.start(pet) } else if !enabled(a), has { on.removeAll { $0 === a }; a.stop() } } }
    func tick(_ s: Senses) { if s.now >= every { every = s.now + 1; on.forEach { $0.tick(s, pet) } } }
    func server(_ s: Stats) { on.forEach { $0.server(s, pet) } }
    var menu: [(String, () -> Void)] { on.flatMap { $0.menu(pet) } }

    /// 本机口令：open "ragdoll://say?text=喝水啦"。内置 say、do、come、size、hide、show、sleep、wake；其他编号转给对应的功能
    func open(_ u: URL) {
        guard u.scheme == "ragdoll", let h = u.host() else { return }; var w: [String: String] = [:]; for q in URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? [] { w[q.name] = String((q.value ?? "").prefix(120)) }
        let d = UserDefaults.standard
        switch h {
        case "say": if let t = w["text"], !t.isEmpty { pet.say(t) }
        case "do": if let a = w["action"].flatMap(CatRig.Action.init), ![.walk, .run, .lifted].contains(a) { pet.perform(a, seconds: min(max(Double(w["seconds"] ?? "") ?? 5, 1), 600)) }
        case "come": pet.come()
        case "hide", "show": d.set(h == "hide", forKey: "hide"); pet.settings()
        case "size": if let v = Double(w["value"] ?? "") { pet.resize(v) }
        case "sleep", "wake": d.set(h == "sleep", forKey: "nap"); pet.settings()
        default: on.first { $0.id == h }?.open(w, pet)
        }
    }
}

/// 例子兼实用小功能：专注 25 分钟，时间到了猫走过来叫你休息
@MainActor final class Timer25: Ability {
    let id = "focus", title = "专注计时"; private var end: Date?
    func stop() { end = nil }
    func tick(_ s: Senses, _ pet: Pet) { if let e = end, .now >= e { end = nil; pet.come(); pet.say("时间到啦，起来活动一下吧", force: true) } }
    func menu(_ pet: Pet) -> [(String, () -> Void)] {
        if let e = end { return [("停止专注（还剩 \(max(1, Int((e.timeIntervalSinceNow / 60).rounded(.up)))) 分钟）", { self.end = nil })] }
        return [("专注 25 分钟", { self.open(["minutes": "25"], pet) })]
    }
    func open(_ w: [String: String], _ pet: Pet) { let m = min(max(Double(w["minutes"] ?? "") ?? 25, 0.02), 240); end = .now.addingTimeInterval(m * 60); if m >= 1 { pet.say("好，陪你专注 \(Int(m)) 分钟", force: true) } }
}
