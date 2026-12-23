import Foundation

/// 每次思考时看到的情况。x、cursorX 是屏幕横坐标（猫的中心），height 是猫高（点）
struct Senses { var now: Double; var userIdle: Double; var hour: Int; var nap: Bool; var quiet: Bool; var busy: Bool /*被拖、飞、摸着*/; var x: CGFloat; var minX: CGFloat; var maxX: CGFloat; var cursorX: CGFloat; var height: CGFloat }
/// act 的动作一直保持到下一条安排；收到 act 就停下正在进行的 go
enum Order: Equatable { case act(CatRig.Action, seconds: Double); case go(x: CGFloat, run: Bool); case say(String, seconds: Double) }

/// 可以指定种子的随机数，测试时能重现
struct Dice: RandomNumberGenerator { var s: UInt64
    mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }

/// 猫的脑子：一只安静的居家猫。只决定做什么，不碰窗口，不读系统时间
@MainActor final class Brain {
    static let awayAfter = 300.0, walkGap = 45.0, stretchLen = 4.5, lapLen = 2.4, keep = 0.9    // 离开多久算走开；两次走动的间隔；伸懒腰、舔爪一轮的时长；离鼠标几个猫高
    static let nightWords = ["很晚啦，早点睡吧", "还不睡呀？我都困了", "忙完这点就去睡，好不好", "夜深了，眼睛歇一歇吧", "明天再弄也来得及的", "我陪你收个尾，然后去睡觉"]

    private enum Step { case act(CatRig.Action, Double), go(CGFloat, Bool), say(String), tell }     // tell：说出还没说的服务器问题
    private var plan: [Step] = [], doing: CatRig.Action?, until = 0.0, moveEnd: Double?             // moveEnd 有值就是在走，过了这个时间还没到就当作到了
    private var lastWalk = -1e9, lastStretch = -1e9, lastGroom = -1e9, lastNight = -1e9, nightWait = 0.0, night = -1, born: Double?
    private var telling: String?, pending: String?, unread: [String] = []                            // 服务器问题：正要说的、等空了再说的、用户不在时发生的
    private var notes: [String] = [], missed: [String] = [], freeAt = 0.0, mouth = 0.0               // 普通消息：等着说的、用户不在时的；什么时候有空；这句话说到什么时候
    private var held = false, petting = false, away = false, napping = false
    private var dice: Dice
    init(seed: UInt64 = .random(in: .min ... .max)) { dice = Dice(s: seed) }

    // MARK: 对外
    func next(_ s: Senses) -> [Order] {
        if born == nil { born = s.now }
        if s.busy { held = true; if petting { hold(s) }; return [] }        // 只是按一下不算打断；摸和放下另有通知
        held = false
        petting = false
        if let e = moveEnd { if s.now < e { if s.nap { interrupt() } else { return [] } } else { land(s) } }
        if s.nap { return napTime(s) }
        if napping { napping = false; away = false; wake(s) }

        if let t = pending, s.now >= freeAt, s.now >= mouth || !Alerts.isGood(t) { pending = nil; return tell(t, s) }
        if telling == nil, doing != .paw, let o = tellNotes(s) { return o }
        let gone = s.userIdle > Self.awayAfter
        if gone {
            if !(calm || s.now >= until) || telling != nil { return pump(s) }                       // 手上的事做完再去睡
            if !away { away = true; plan = toSleep(roll(20, 60)); if calm { until = s.now } }
            else if doing != .sleep, plan.isEmpty, s.now >= until { plan = toSleep(roll(8, 20)) }
            return pump(s)
        }
        if away { away = false; wake(s); return pump(s) }
        if let o = goodNight(s) { return o }
        if s.now >= until, plan.isEmpty { choose(s) }
        return pump(s)
    }

    /// 走到了。不是自己安排的走动（用户叫它过来）也认，走到就坐下
    func arrived(_ s: Senses) -> [Order] {
        if moveEnd == nil { interrupt(); doing = nil }
        land(s); if s.nap, !s.busy { return napTime(s) }
        if s.busy, case .act(.idle, _)? = plan.first { plan.removeFirst() }      // 面板开着时不会再有下一步，别一直站着
        return pump(s)
    }
    /// 用户点名要它做一个动作（菜单里的伸懒腰等）：做完坐下，再接着过日子
    func perform(_ a: CatRig.Action, seconds: Double, _ s: Senses) -> [Order] {
        interrupt(); away = false; until = s.now; doing = nil
        plan = [.act(a, seconds)] + (a == .sit ? [] : [.act(.sit, s.nap ? 2 : roll(15, 30))]); if s.nap { napping = true }
        return pump(s)
    }

    /// 服务器出问题，或者恢复了（恢复只说一句，不跑）
    func alert(_ text: String, _ s: Senses) -> [Order] {
        if s.userIdle > Self.awayAfter { if unread.last != text { unread.append(text) } }
        if s.busy || held { pending = Self.join(pending, text); return [] }
        return tell(text, s)
    }

    /// 普通消息（新任务、任务完成、任务让猫说的话）：坐起来说一句，不跑不扒拉。在走路或正说着别的，就等一会再说
    func notice(_ text: String, _ s: Senses) -> [Order] {
        guard !s.quiet, !text.isEmpty else { return [] }
        if s.userIdle > Self.awayAfter { missed.append(text) }
        if notes.last != text { notes = (notes + [text]).suffix(3) }
        return s.busy || held || moveEnd != nil || telling != nil || doing == .paw ? [] : tellNotes(s) ?? []
    }
    private func tellNotes(_ s: Senses) -> [Order]? {
        guard !notes.isEmpty, s.now >= freeAt, s.now >= mouth else { return nil }
        let t = notes.joined(separator: "\n"); notes = []; if s.quiet { return nil }
        let up = !s.nap && s.userIdle <= Self.awayAfter && [nil, .lie, .sleep, .idle].contains(doing)      // 人不在就不用坐起来
        if up { plan = [.act(.sit, roll(25, 45))]; until = s.now }
        return talk(t, 5, s) + (up ? pump(s) : [])
    }

    /// 摸它：坐下享受。摸的时候反复调用也没关系
    func petted(_ s: Senses) -> [Order] {
        petting = true; if s.nap { return [] }
        interrupt(); away = false; hold(s)
        guard doing != .sit else { return [] }
        doing = .sit; return [.act(.sit, seconds: until - s.now)]
    }

    func dropped(hard: Bool, _ s: Senses) -> [Order] {
        interrupt(); petting = false; away = false; doing = nil; until = s.now; freeAt = s.now + (hard ? Self.stretchLen + 0.5 : 1.5)
        if s.nap { napping = true; plan = toSleep(roll(4, 8)) }
        else { plan = (hard ? [.act(.stretch, Self.stretchLen)] : []) + [.act(.sit, roll(15, 30))] }
        return pump(s)
    }

    // MARK: 一步一步执行
    private var calm: Bool { [.sit, .lie, .sleep, .idle].contains(doing) || doing == nil }           // 这些姿势随时可以打断
    private func pump(_ s: Senses) -> [Order] {
        var out: [Order] = []
        while s.now >= until, let step = plan.first {
            plan.removeFirst()
            switch step {
            case .say(let t): out += talk(t, 4, s)
            case .tell: if let t = telling { telling = nil; out += talk(t, 8, s) }
            case .act(let a, let d):
                until = s.now + d; if a == .stretch { lastStretch = s.now }; if a == .groom { lastGroom = s.now }
                if a != doing { doing = a; out.append(.act(a, seconds: d)) }                         // 已经是这个姿势就只延长
            case .go(let x, let run):
                let x = clamp(x, s), d = abs(x - s.x); guard d > 1 else { continue }
                doing = run ? .run : .walk; out.append(.go(x: x, run: run))
                moveEnd = s.now + 5 + 1.6 * Double(d / max(s.height, 1)) / (run ? 1.5 : 0.39)       // 按 CatRig 的步速估算，留足余量
                return out
            }
        }
        return out
    }
    private func land(_ s: Senses) { moveEnd = nil; lastWalk = s.now; until = s.now; if plan.isEmpty { plan = [.act(.sit, roll(40, 100))] } }
    /// 停下手里的事；没说出口的提醒留着，空了再说
    private func interrupt() { if let t = telling { pending = Self.join(t, pending); telling = nil }; plan = []; moveEnd = nil }
    private func hold(_ s: Senses) { until = s.now + roll(6, 10); freeAt = s.now + 1.5 }

    // MARK: 睡觉、离开、回来
    /// 坐下、趴下、再睡着，少一步都很突兀
    private func toSleep(_ lie: Double) -> [Step] {
        switch doing { case .sleep: return []; case .lie: return [.act(.lie, lie / 2), .act(.sleep, 86400)]
        case .sit, .groom, .paw: return [.act(.lie, lie), .act(.sleep, 86400)]
        default: return [.act(.sit, roll(2, 4)), .act(.lie, lie), .act(.sleep, 86400)] }
    }
    private func wake(_ s: Senses) {
        interrupt(); until = s.now
        plan = [.lie, .sleep].contains(doing) ? [.act(.stretch, Self.stretchLen)] : []
        if let t = recap() { plan.append(.say(t)) }
        plan.append(.act(.sit, roll(25, 50)))
    }
    private func napTime(_ s: Senses) -> [Order] {
        if !napping { napping = true; interrupt(); until = s.now }
        var out: [Order] = []
        if s.userIdle <= Self.awayAfter, let t = recap() { out += talk(t, 8, s) }
        if let t = pending, s.now >= freeAt, s.now >= mouth { pending = nil; out += talk(t, 8, s) } else if let o = tellNotes(s) { out += o }
        if doing != .sleep, plan.isEmpty { plan = toSleep(roll(4, 8)) }
        return out + pump(s)
    }

    // MARK: 提醒
    private func talk(_ t: String, _ least: Double, _ s: Senses) -> [Order] { if s.quiet { return [] }; let d = max(least, Self.readTime(t)); mouth = s.now + d; return [.say(t, seconds: d)] }
    private func tell(_ text: String, _ s: Senses) -> [Order] {
        if telling != nil { telling = Self.join(telling, text); return [] }                          // 正在跑过去的路上，合成一句说
        if s.nap { return talk(text, 8, s) }
        if Alerts.isGood(text) { if moveEnd != nil || s.now < mouth { pending = Self.join(pending, text); return [] }; return talk(text, 5, s) }
        interrupt(); telling = text; until = s.now
        let near = beside(s), d = abs(near - s.x), h = max(s.height, 1), gap = abs(s.x - s.cursorX) / h
        if gap < Self.keep - 0.1 || gap > Self.keep + 0.6, d > 0.08 * h {
            if doing == .lie || doing == .sleep { plan.append(.act(.idle, 0.6)) }                    // 先站起来
            plan.append(.go(near, d > 1.2 * h))
        }
        plan += [.tell, .act(.paw, Self.lapLen * 3), .act(.sit, roll(30, 50))]
        return pump(s)
    }
    /// 鼠标旁边、不挡住鼠标的位置：两侧都放得下就选近的，放不下就选离鼠标远的
    private func beside(_ s: Senses) -> CGFloat {
        let k = Self.keep * s.height, c = [s.cursorX - k, s.cursorX + k], ok = c.filter { $0 >= s.minX && $0 <= s.maxX }
        if let b = ok.min(by: { abs($0 - s.x) < abs($1 - s.x) }) { return b }
        return c.map { clamp($0, s) }.max { abs($0 - s.cursorX) < abs($1 - s.cursorX) }!
    }
    private func clamp(_ x: CGFloat, _ s: Senses) -> CGFloat { max(s.minX, min(max(s.maxX, s.minX), x)) }

    /// 深夜还在用电脑：一小时最多一次，走近一点说一句
    private func goodNight(_ s: Senses) -> [Order]? {
        guard (0..<5).contains(s.hour), !s.quiet, s.userIdle < 60, s.now - (born ?? s.now) > 120, s.now - lastNight >= 3600 + nightWait,
              s.now - lastWalk >= Self.walkGap, calm, plan.isEmpty, telling == nil, s.now >= mouth else { return nil }
        lastNight = s.now; nightWait = roll(0, 900); until = s.now
        var i = Int.random(in: 0..<Self.nightWords.count, using: &dice); if i == night { i = (i + 1) % Self.nightWords.count }; night = i
        let h = s.height, to = beside(s), d = to - s.x, step = min(abs(d), 3 * h)
        if step > 0.5 * h { plan = getUp(s) + [.go(s.x + (d < 0 ? -step : step), false)] }
        plan += [.say(Self.nightWords[i]), .act(.sit, roll(30, 60))]
        return pump(s)
    }
    private func getUp(_ s: Senses) -> [Step] {
        let lying = doing == .lie || doing == .sleep
        return (lying ? [s.now - lastStretch > 300 ? .act(.stretch, Self.stretchLen) : .act(.sit, roll(2, 4))] : []) + [.act(.idle, roll(0.8, 1.6))]
    }

    // MARK: 平时
    private func choose(_ s: Senses) {
        let late = s.hour >= 22 || s.hour < 7, h = max(s.height, 1), room = s.maxX - s.minX > 1.2 * h
        let walk = room && s.now - lastWalk >= Self.walkGap ? (late ? 5.0 : 15) : 0, stretch = s.now - lastStretch > 600 ? 1.0 : 0, groom = s.now - lastGroom > 90 ? 1.0 : 0
        let w: [(String, Double)]
        switch doing {
        case .sit: w = [("lie", late ? 60 : 40), ("groom", 32 * groom), ("walk", walk), ("stretch", 7 * stretch)]
        case .lie: w = [("sit", late ? 25 : 55), ("sleep", late ? 60 : 18), ("walk", walk * 0.7), ("stretch", 14 * stretch)]
        case .sleep: w = [("lie", 60), ("stretch", 30 * stretch)]
        case .groom: w = [("sit", 60), ("lie", 40)]
        default: w = [("sit", 1)]                    // 站着、伸完懒腰、扒拉完：先坐下
        }
        var r = Double.random(in: 0..<w.reduce(0) { $0 + $1.1 }, using: &dice), pick = w[0].0
        for (n, k) in w { if r < k { pick = n; break }; r -= k }
        switch pick {
        case "lie": plan = [.act(.lie, late ? roll(120, 300) : roll(60, 160))]
        case "sleep": plan = [.act(.sleep, late ? roll(200, 600) : roll(90, 220))]
        case "groom": plan = [.act(.groom, Self.lapLen * Double(Int.random(in: 3...6, using: &dice)))]
        case "stretch": plan = [.act(.stretch, Self.stretchLen), .act(.sit, roll(40, 100))]
        case "walk": plan = getUp(s) + [.go(stroll(s), false), .act(.idle, roll(1, 2)), .act(.sit, roll(40, 100))]
        default: plan = [.act(.sit, roll(40, 100))]
        }
    }
    /// 溜达一小段：1 到 3 个猫高，尽量不停在鼠标正下方
    private func stroll(_ s: Senses) -> CGFloat {
        let h = s.height, all = (0..<12).map { _ in s.x + CGFloat(roll(1, 3)) * h * (Bool.random(using: &dice) ? 1 : -1) }.filter { $0 >= s.minX && $0 <= s.maxX }
        return all.first { abs($0 - s.cursorX) > 0.8 * h } ?? all.first ?? (s.x - s.minX > s.maxX - s.x ? max(s.minX, s.x - 2 * h) : min(s.maxX, s.x + 2 * h))
    }
    private func roll(_ a: Double, _ b: Double) -> Double { .random(in: a...b, using: &dice) }
    static func readTime(_ t: String) -> Double { min(12, max(4, 2.5 + 0.22 * Double(t.count))) }
    private static func join(_ a: String?, _ b: String?) -> String? { guard let a, !a.isEmpty else { return b }; guard let b, !b.isEmpty, !a.contains(b) else { return a }; return a + "；" + b }
    /// 用户回来时补一句：问题在前，普通消息在后
    private func recap() -> String? {
        defer { unread = []; missed = [] }; if unread.isEmpty, missed.isEmpty { return nil }
        let bad = unread.count <= 2 ? unread.joined(separator: "；") : "服务器有 \(unread.count) 次动静，最近一次：" + unread.last!
        let news = missed.count <= 1 ? missed.first ?? "" : "有 \(missed.count) 条新消息，最近一条：" + missed.last!
        return "你不在的时候，" + [bad, news].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// 从读数里挑出“新出现”的问题。数据几秒来一次，所以都要稳定一阵才算数，容器重启那一下不误报
@MainActor final class Alerts {
    static let high = 0.90, low = 0.85, steady = 15.0, lost = 20.0          // 超过 90% 报，降到 85% 以下才算恢复；坏和好都要持续 15 秒，断线 20 秒
    private struct State { var level = 0, bad: Double?, good: Double?, gone: Double? }      // level 是已经报过的程度：1 不正常，2 停了一部分，3 全停了；其余是各种情况从什么时候开始
    private var jobs: [String: State] = [:], full: [String: State] = [:], failing: Double?, linked: Double?, cut = false, host = ""

    /// 是不是好消息（只说一句，不用跑过去）
    static func isGood(_ t: String) -> Bool { !t.contains("：") && t.components(separatedBy: "；").allSatisfy { p in ["好了", "连上了", "降下来了", "空出来了"].contains { p.hasSuffix($0) } } }

    func check(stats: Stats?, error: String?, now: Double) -> String? {
        if let e = error {                                              // 断线时 stats 是旧的，不看；之前的计时也作废
            for k in jobs.keys { jobs[k]!.bad = nil; jobs[k]!.good = nil; jobs[k]!.gone = nil }; for k in full.keys { full[k]!.bad = nil; full[k]!.good = nil }
            linked = nil; if e.hasPrefix("还没填") { failing = nil; return nil }
            let f = failing ?? now; failing = f; guard now - f >= Self.lost, !cut else { return nil }; cut = true
            return e.hasPrefix("连不上，") ? "服务器连不上了，" + e.dropFirst(4) : e.hasPrefix("数据没读全") ? "服务器的数据一直读不全" : "服务器连不上了，" + e
        }
        guard let s = stats else { return nil }
        if s.host != host { if !host.isEmpty { jobs = [:]; full = [:]; cut = false }; host = s.host }       // 换了服务器，从头看
        failing = nil; let since = linked ?? now; linked = since
        var fine: [String] = [], down: [String] = [], bad: [String] = [], tail: [String] = []
        if cut, now - since >= Self.steady { cut = false; tail.append("服务器又连上了") }

        for j in s.jobs {
            if j.paused { jobs[j.name] = nil; continue }
            let v = j.total > 0 && j.up == 0 ? 3 : j.up < j.total ? 2 : j.sick > 0 ? 1 : 0
            switch step(&jobs[j.name, default: State()], v, true, now) {
            case .bad: let n = j.note.split(whereSeparator: \.isNewline).joined(separator: " ")
                if !n.isEmpty { bad.append("\(j.name)：\(n)") } else if v == 3 { down.append(j.name) } else { bad.append(v == 2 ? "\(j.name)有 \(j.total - j.up) 个停了" : "\(j.name)运行不正常") }
            case .good: fine.append(j.name)
            case nil: break }
        }
        // 从列表里消失的：多半是删掉了，过一阵悄悄忘掉；整张表都空是没读到
        if !s.jobs.isEmpty { let have = Set(s.jobs.map(\.name)); for k in Array(jobs.keys) where !have.contains(k) { jobs[k]!.bad = nil; jobs[k]!.good = nil; let g = jobs[k]!.gone ?? now; jobs[k]!.gone = g; if now - g >= Self.steady { jobs[k] = nil } } }

        for (n, v, ok) in [("内存", s.mem, "内存降下来了"), ("硬盘", s.disk, "硬盘空出来了")] {
            switch step(&full[n, default: State()], v > Self.high ? 1 : 0, v < Self.low, now) {
            case .bad: bad.append("\(n)快满了，用了 \(Int((v * 100).rounded()))%")
            case .good: tail.append(ok)
            case nil: break }
        }
        if !fine.isEmpty { tail.insert(Self.names(fine) + "好了", at: 0) }
        if !down.isEmpty { bad.insert(Self.names(down) + "停了", at: 0) }
        let good = tail.joined(separator: "，"); if bad.isEmpty { return good.isEmpty ? nil : good }
        let news = bad.count > 3 ? bad.prefix(2).joined(separator: "，") + "，还有 \(bad.count - 2) 个问题" : bad.joined(separator: "，")
        return good.isEmpty ? news : good + "，不过" + news
    }
    private enum Change { case bad, good }
    /// v 是现在的程度，clear 表示好得够彻底。比报过的更糟并持续一阵才报；好了并持续一阵才算恢复
    private func step(_ t: inout State, _ v: Int, _ clear: Bool, _ now: Double) -> Change? {
        t.gone = nil
        if v > t.level { let b = t.bad ?? now; t.bad = b; t.good = nil; if now - b >= Self.steady { t.level = v; t.bad = nil; return .bad }; return nil }
        t.bad = nil; guard t.level > 0, v == 0, clear else { t.good = nil; return nil }
        let g = t.good ?? now; t.good = g; if now - g >= Self.steady { t = State(); return .good }; return nil
    }
    private static func names(_ n: [String]) -> String { n.count > 3 ? n.prefix(2).joined(separator: "、") + "等 \(n.count) 个服务" : n.joined(separator: "、") }
}
