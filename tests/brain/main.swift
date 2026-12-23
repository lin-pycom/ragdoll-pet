import AppKit
import Metal
import QuartzCore

// 用假时间快进，检查脑子的每条规则；再离屏画出气泡和爱心
var failed = 0, passed = 0, shown: [String: Int] = [:]
func check(_ ok: Bool, _ what: @autoclosure () -> String) { if ok { passed += 1; return }; failed += 1; let w = what(), k = String(w.prefix(6)); shown[k, default: 0] += 1; if shown[k]! <= 3 { print("  ✗ " + w) } }

/// 假的主负责人：和 Pet.swift 一样，走动时不调用 next，收到新安排就停下
@MainActor final class Sim {
    struct Event { let t: Double, order: Order }
    let brain: Brain; var s: Senses, log: [Event] = [], doing: CatRig.Action = .idle, goal: (x: CGFloat, run: Bool)?
    var time: [CatRig.Action: Double] = [:], walks: [(a: Double, b: Double, run: Bool, d: CGFloat)] = [], start = (t: 0.0, x: CGFloat(0)), minX: CGFloat = 1e9, maxX: CGFloat = -1e9, frozen = false
    init(_ seed: UInt64, hour: Double = 9, x: CGFloat = 700) { brain = Brain(seed: seed); s = Senses(now: hour * 3600, userIdle: 0, hour: Int(hour), nap: false, quiet: false, busy: false, x: x, minX: 100, maxX: 1340, cursorX: 500, height: 200) }
    func stop() { if let g = goal { walks.append((start.t, s.now, g.run, abs(s.x - start.x))); goal = nil } }
    func take(_ o: [Order]) {
        if !o.isEmpty { if goal != nil { check(o.contains { if case .say = $0 { false } else { true } }, "走路时只发说话会原地踏步 \(o)") }; stop() }
        for i in o { log.append(.init(t: s.now, order: i)); switch i { case .act(let a, _): doing = a; case .go(let x, let r): goal = (x, r); doing = r ? .run : .walk; start = (s.now, s.x); case .say: break } } }
    func tick() {
        s.now += 0.25; s.hour = Int(s.now / 3600) % 24; time[doing, default: 0] += 0.25
        if let g = goal, !frozen { let v = (g.run ? 1.51 : 0.39) * s.height * 0.25, d = g.x - s.x; if abs(d) <= v { s.x = g.x; stop(); take(brain.arrived(s)) } else { s.x += d > 0 ? v : -v } }
        minX = min(minX, s.x); maxX = max(maxX, s.x); if goal == nil || frozen { take(brain.next(s)) }
    }
    func run(_ sec: Double, idle: ((Double) -> Double)? = nil) { for _ in 0..<Int(sec * 4) { s.userIdle = idle?(s.now) ?? 0; tick() } }
    /// 走着的话先等它走完
    func rest() { while goal != nil { tick() } }
    func since(_ t: Double) -> [Order] { log.filter { $0.t >= t }.map(\.order) }
    func acts(_ t: Double) -> [CatRig.Action] { since(t).compactMap { if case .act(let a, _) = $0 { a } else { nil } } }
    func says(_ t: Double = -1) -> [String] { since(t).compactMap { if case .say(let x, _) = $0 { x } else { nil } } }
    func went(_ t: Double) -> Bool { since(t).contains { if case .go = $0 { true } else { false } } }
    /// 任何时候都要成立的规则
    func always(_ n: String, calm: Bool = false) {        // calm：没被提醒、开关打断过
        check(minX >= s.minX && maxX <= s.maxX, "\(n)：走出了范围 \(minX)~\(maxX)")
        var last: CatRig.Action?, bad = "", from = -1.0
        for e in log { switch e.order {
            case .act(let a, let d):
                if a == last { bad += " 重复\(a)" }
                if a == .sleep, last != .lie { bad += " \(last?.rawValue ?? "无")→睡" }
                if a == .lie, ![.sit, .groom, .paw, .sleep].contains(last) { bad += " \(last?.rawValue ?? "无")→趴" }
                if a == .stretch, d != Double(CatRig.loop(.stretch)) { bad += " 伸懒腰时长\(d)" }
                if calm, last == .stretch, e.t - from < 4.4 { bad += " 伸懒腰没做完" }
                if a == .lifted || a == .walk || a == .run { bad += " 不该发\(a)" }
                last = a; from = e.t
            case .go(_, let r): last = r ? .run : .walk; from = e.t
            case .say: break } }
        check(bad.isEmpty, "\(n)：动作衔接\(bad.prefix(200))")
    }
}
func share(_ t: [CatRig.Action: Double]) -> String { let a = t.values.reduce(0, +); return t.sorted { $0.value > $1.value }.map { "\($0.key) \(String(format: "%.1f%%", $0.value / a * 100))" }.joined(separator: "，") }

@MainActor func behaviour() {
    print("== 连续用电脑 24 小时 × 20 个种子")
    var sum: [CatRig.Action: Double] = [:], perHour = [Double](repeating: 0, count: 24), dist: [CGFloat] = [], gaps: [Double] = [], talk = 0
    for seed in 1...20 { let m = Sim(UInt64(seed)); m.run(86400) { _ in 3 }; m.always("全天", calm: true)
        for (k, v) in m.time { sum[k, default: 0] += v }; for w in m.walks { perHour[Int(w.a / 3600) % 24] += 1 / 20; dist.append(w.d / 200) }
        gaps += zip(m.walks, m.walks.dropFirst()).map { $1.a - $0.b }; check(m.walks.allSatisfy { !$0.run }, "平时不跑")
        let night = m.log.filter { if case .say = $0.order { true } else { false } }; talk += night.count
        check(night.allSatisfy { (0..<5).contains(Int($0.t / 3600) % 24) }, "白天不说话"); check(zip(night, night.dropFirst()).allSatisfy { $1.t - $0.t >= 3600 }, "深夜一小时最多一句"); check((3...5).contains(night.count), "深夜说了 \(night.count) 句") }
    print("  占比 " + share(sum)); print("  每小时走动（0~23 点）" + perHour.map { String(format: "%.1f", $0) }.joined(separator: " "))
    print("  走动间隔最短 \(Int(gaps.min()!)) 秒，中位 \(Int(gaps.sorted()[gaps.count / 2])) 秒；距离 \(String(format: "%.1f~%.1f", dist.min()!, dist.max()!)) 个猫高；深夜平均 \(Double(talk) / 20) 句")
    let all = sum.values.reduce(0, +)
    check(gaps.min()! >= 45, "两次走动间隔 \(gaps.min()!)"); check(dist.max()! <= 3.05 && dist.min()! >= 0.4, "走的距离"); check((sum[.sit]! + sum[.lie]! + sum[.sleep]!) / all > 0.88, "大部分时间坐着趴着"); check(perHour[8..<22].allSatisfy { $0 > 1 && $0 < 9 }, "白天走动次数")

    print("== 像真人的一天：午饭、傍晚走开，凌晨 1 点睡到 8 点半")
    let d = Sim(7, hour: 8); d.run(86400) { t in let h = t.truncatingRemainder(dividingBy: 86400) / 3600; let gone = h >= 1 && h < 8.5 ? h - 1 : h >= 12 && h < 13 ? h - 12 : h >= 18 && h < 19.5 ? h - 18 : -1; return gone >= 0 ? gone * 3600 + 3 : 5 }
    d.always("真人", calm: true); print("  占比 " + share(d.time) + "；共走 \(d.walks.count) 次")

    print("== 各种情况 × 200 个种子")
    func bad(_ m: Sim, _ t: String) { m.take(m.brain.alert(t, m.s)) }
    func note(_ m: Sim, _ t: String) { m.take(m.brain.notice(t, m.s)) }
    for seed in 1...200 { let k = UInt64(seed)
        do { // 离开和回来
            let m = Sim(k); m.run(Double(seed) * 7); let t = m.s.now; m.run(480) { $0 - t }; check(m.doing == .sleep, "走开后应睡着 \(m.doing)")
            let u = m.s.now; m.run(3600) { $0 - t }; check(m.since(u).isEmpty, "陪睡时应一直睡"); let v = m.s.now; m.run(8); check(Array(m.acts(v).prefix(2)) == [.stretch, .sit], "回来先伸懒腰再坐 \(m.acts(v))"); m.always("离开", calm: true) }
        do { // 深夜
            let m = Sim(k, hour: 23.9); m.s.cursorX = CGFloat(150 + seed * 5); m.run(3600 * 3); let n = m.says(); check((1...3).contains(n.count) && zip(n, n.dropFirst()).allSatisfy { $0 != $1 }, "深夜提醒 \(n)"); m.always("深夜", calm: true)
            let q = Sim(k, hour: 0); q.s.quiet = true; q.run(7200); check(q.says().isEmpty, "安静时不说"); let a = Sim(k, hour: 0); a.run(7200) { _ in 900 }; check(a.says().isEmpty, "人不在不说") }
        do { // 出问题
            let m = Sim(k, x: CGFloat(100 + seed * 6)); m.run(Double(seed * 5)); m.s.cursorX = CGFloat((seed * 37) % 1440); let t = m.s.now; bad(m, "相册停了"); m.run(3); bad(m, "备份：退出码 1"); m.run(22)
            let said = m.says(t); check(said.joined().contains("相册停了") && said.joined().contains("备份：退出码 1") && said.count <= 2, "说清楚 \(said)"); check(m.acts(t).contains(.paw), "扒拉")
            let gap = abs(m.s.x - m.s.cursorX) / 200; check(gap > 0.75 && gap < 1.55, "离鼠标 \(gap) 个猫高，猫 \(m.s.x) 鼠标 \(m.s.cursorX)"); let w = m.s.now; m.run(60); check(m.walks.filter { $0.a > w }.allSatisfy { $0.a - w > 15 }, "报完别马上又走"); m.always("出问题")
            m.rest(); let g = m.s.now; bad(m, "相册好了"); check(m.says(g) == ["相册好了"] && !m.went(g) && !m.acts(g).contains(.paw), "恢复只说一句 \(m.since(g))")
            let q = Sim(k); q.s.quiet = true; q.run(50); bad(q, "相册停了"); q.run(20); check(q.says().isEmpty && q.acts(0).contains(.paw), "安静时只有动作") }
        do { // 不在时出问题，回来再说一遍
            let m = Sim(k); m.run(100); let t = m.s.now; m.run(600) { $0 - t }; bad(m, "相册停了"); m.run(600) { $0 - t }; check(m.says() == ["相册停了"] && m.doing == .sleep, "报完接着睡 \(m.doing)"); let n = m.s.now; note(m, "新任务来了：备份"); m.run(60) { $0 - t }; check(m.says(n).count == 1 && m.acts(n).isEmpty, "人不在就不坐起来 \(m.since(n))")
            let v = m.s.now; m.run(8); check(m.says(v) == ["你不在的时候，相册停了\n新任务来了：备份"], "回来补一句 \(m.says(v))"); m.always("补报") }
        do { // 普通消息：坐起来说一句；在走路就等走完
            let m = Sim(k); m.run(Double(seed * 13)); let was = m.doing, t = m.s.now, moving = m.goal != nil; note(m, "新任务来了：备份\n整理照片完成了"); if !moving { check(m.says(t).count == 1, "马上说"); if [.lie, .sleep].contains(was) { check(m.acts(t) == [.sit], "坐起来 \(was) \(m.acts(t))") } }
            m.run(40); check(m.says(t) == ["新任务来了：备份\n整理照片完成了"] && !m.acts(t).contains(.paw), "消息说一次 \(m.says(t))"); check(!m.since(t).contains { if case .go(_, true) = $0 { true } else { false } }, "消息不跑"); m.always("消息")
            m.rest(); m.run(1); m.rest(); let u = m.s.now; bad(m, "相册停了"); m.run(1); note(m, "下载完成了"); m.run(45); check(m.says(u) == ["相册停了", "下载完成了"], "先说问题再说消息 \(m.says(u))")
            let ts = m.log.filter { $0.t >= u }.compactMap { e -> Double? in if case .say = e.order { e.t } else { nil } }; check(ts.count == 2 && ts[1] - ts[0] >= 8, "别盖住上一句 \(ts)")
            let q = Sim(k); q.s.quiet = true; q.run(100); let v = q.s.now; note(q, "下载完成了"); check(q.since(v).isEmpty, "安静时不说消息"); q.s.quiet = false; q.run(20); check(q.says().isEmpty, "安静时的消息不补") }
        do { // 一直睡觉
            let m = Sim(k); m.run(Double(seed * 11)); m.s.nap = true; let t0 = m.s.now; m.rest(); m.run(20); check(m.doing == .sleep, "睡觉模式 \(m.doing)"); let u = m.s.now; m.run(20000); check(m.since(u).isEmpty && !m.went(t0), "睡觉时没有别的安排")
            bad(m, "相册停了"); m.run(60); check(m.since(u) == [.say("相册停了", seconds: 8)], "睡觉时只说话 \(m.since(u))"); note(m, "下载完成了"); m.run(60); check(m.says(u).count == 2 && m.acts(u).isEmpty && !m.went(u), "睡觉时消息只说话 \(m.since(u))")
            m.s.busy = true; m.run(1); m.s.busy = false; m.run(20); check(m.acts(u).isEmpty, "点一下不该吵醒"); m.s.busy = true; m.take(m.brain.petted(m.s)); m.run(3); m.s.busy = false; m.run(20); check(m.acts(u).isEmpty, "睡觉时摸它继续睡")
            m.s.busy = true; m.run(1); let w = m.s.now; m.s.busy = false; m.take(m.brain.dropped(hard: true, m.s)); m.run(20); check(m.acts(w) == [.sit, .lie, .sleep], "睡觉时放下 \(m.acts(w))"); m.s.nap = false; let x = m.s.now; m.run(8); check(m.acts(x) == [.stretch, .sit], "取消睡觉 \(m.acts(x))"); m.always("睡觉模式") }
        do { // 摸它、拖它；next 先后顺序都要对
            let m = Sim(k); m.run(Double(seed * 9)); let t = m.s.now; m.s.busy = true; if seed % 2 == 0 { m.tick() }; m.stop(); m.take(m.brain.petted(m.s))
            for _ in 0..<40 { m.tick(); if seed % 3 == 0 { m.take(m.brain.petted(m.s)) } }; check(m.acts(t).filter { $0 != .sit }.isEmpty && m.doing == .sit, "摸的时候坐着 \(m.acts(t)) \(m.doing)")
            m.s.busy = false; let u = m.s.now; m.run(5.5); check(m.since(u).isEmpty, "摸完先缓一会"); m.run(200)
            let b = m.s.now + 0.01; m.s.busy = true; m.stop(); m.doing = .lifted; m.run(5); bad(m, "相册停了"); m.run(1); check(m.since(b).isEmpty, "拖着不发安排")
            m.s.busy = false; let c = m.s.now, hard = seed % 2 == 0; m.take(m.brain.dropped(hard: hard, m.s)); m.run(1); check(m.acts(c) == (hard ? [.stretch] : [.sit]), "落地 \(m.acts(c))"); m.run(30); check(m.says(c) == ["相册停了"], "放下后补说 \(m.says(c))"); if hard { check(Array(m.acts(c).prefix(2)) == [.stretch, .sit], "重落地后坐下 \(m.acts(c))") } }
        do { // 用户点名做动作、叫它过来：脑子不能跟丢
            let m = Sim(k); m.run(Double(seed * 7)); m.rest(); let t = m.s.now + 0.01; m.take(m.brain.perform(.groom, seconds: 7.2, m.s)); check(m.doing == .groom, "点名"); m.run(9); check(m.acts(t) == [.sit], "做完坐下 \(m.acts(t))")
            m.run(100); m.rest(); m.goal = (300, false); m.doing = .walk; m.start = (m.s.now, m.s.x); let u = m.s.now + 0.01; m.s.busy = seed % 2 == 0; m.rest(); check(m.acts(u) == [.sit], "叫过来后坐下 \(m.acts(u))"); m.s.busy = false
            m.s.nap = true; m.run(20); m.take(m.brain.perform(.stretch, seconds: 4.5, m.s)); m.run(20); check(m.doing == .sleep, "睡觉时点名，做完接着睡 \(m.doing)") }
        do { // 正跑去报信时被抓起来，不能忘
            let m = Sim(k, x: 1300); m.s.cursorX = 200; m.run(20); bad(m, "相册停了"); m.run(2); check(m.doing == .run, "跑过去"); m.s.busy = true; m.stop(); m.run(4); m.s.busy = false; m.take(m.brain.dropped(hard: false, m.s)); m.run(30); check(m.says() == ["相册停了"], "被打断后补说 \(m.says())") }
        do { // 走到了却没人通知，也不会卡死
            let m = Sim(k); m.frozen = true; m.run(20000); check(m.log.count > 40, "没收到 arrived 也能继续 \(m.log.count)") }
        do { // 屏幕窄得走不开
            let m = Sim(k); m.s.minX = 700; m.s.maxX = 750; m.run(7200); check(m.walks.isEmpty, "太窄就不走"); bad(m, "相册停了"); m.run(20); check(m.says() == ["相册停了"], "窄屏也能报"); m.always("窄屏") }
    }
    let a = Sim(3), b = Sim(3); a.run(20000); b.run(20000); check(a.log.map(\.order) == b.log.map(\.order), "同一种子结果相同")
}

@MainActor func alerts() {
    print("== 服务器提醒（每 3 秒一次数据）")
    func st(_ j: [Job] = [Job(name: "网站", up: 3, total: 3, sick: 0, paused: false)], mem: Double = 0.5, disk: Double = 0.5, host: String = "a") -> Stats { var s = Stats(); s.host = host; s.memTotal = 100; s.memUsed = mem * 100; s.diskTotal = 100; s.diskUsed = disk * 100; s.jobs = j; return s }
    func job(_ n: String, _ up: Int, _ of: Int = 1, sick: Int = 0, paused: Bool = false, note: String = "") -> Job { Job(name: n, up: up, total: of, sick: sick, paused: paused, note: note) }
    var a = Alerts(), t = 0.0
    /// 连续喂 sec 秒同样的数据，收集说出来的话和时间
    func feed(_ s: Stats?, _ e: String? = nil, _ sec: Double) -> [(Double, String)] { var o: [(Double, String)] = []; let t0 = t; while t < t0 + sec { if let x = a.check(stats: s, error: e, now: t) { o.append((t - t0, x)) }; t += 3 }; return o }
    func eq(_ o: [(Double, String)], _ want: String?, _ n: String, from: Double = 15) { for i in o { print("  \(Int(i.0)) 秒「\(i.1)」") }; check(o.map(\.1) == (want.map { [$0] } ?? []), "\(n)：得到 \(o)，应为 \(want ?? "无")"); if let f = o.first { check(f.0 >= from && f.0 < from + 3, "\(n)：第 \(f.0) 秒才报") } }
    let ok = st([job("相册", 1)]), off = st([job("相册", 0)]), e = "连不上，看看网络或 VPN 开了没有"
    eq(feed(nil, nil, 9), nil, "没数据"); eq(feed(off, nil, 600), "相册停了", "打开时就有的问题，只报一次"); eq(feed(ok, nil, 12), nil, "恢复要稳定"); eq(feed(off, nil, 60), nil, "没稳住不重报"); eq(feed(ok, nil, 60), "相册好了", "恢复"); eq(feed(off, nil, 12), nil, "重启的瞬间"); eq(feed(ok, nil, 60), nil, "重启完不说"); eq(feed(off, nil, 60), "相册停了", "再坏再报")
    for _ in 0..<50 { eq(feed(ok, nil, 3) + feed(off, nil, 6), nil, "来回重启不刷屏") }
    a = Alerts(); eq(feed(st([job("网站", 2, 3), job("笔记", 1, sick: 1), job("测试", 0, paused: true)]), nil, 60), "网站有 1 个停了，笔记运行不正常", "部分停、不健康、暂停不算"); eq(feed(st([job("网站", 0, 3), job("笔记", 1, sick: 1)]), nil, 60), "网站停了", "更糟再报"); eq(feed(st([job("网站", 1, 3), job("笔记", 1, sick: 1)]), nil, 60), nil, "好一点不说")
    a = Alerts(); eq(feed(st([job("备份", 0, note: "退出码 1"), job("相册", 0), job("音乐", 0)]), nil, 60), "相册、音乐停了，备份：退出码 1", "带上任务的话"); eq(feed(st([job("备份", 1, note: "正在跑"), job("相册", 0), job("音乐", 0)]), nil, 60), "备份好了", "任务恢复")
    check(!Alerts.isGood("备份：说好了") && !Alerts.isGood("相册停了；音乐好了") && Alerts.isGood("相册好了，内存降下来了"), "好坏消息分得清")
    a = Alerts(); eq(feed(st(mem: 0.90), nil, 60), nil, "正好 90%"); for _ in 0..<20 { eq(feed(st(mem: 0.91), nil, 3) + feed(st(mem: 0.89), nil, 3), nil, "还没稳定超过") }; eq(feed(st(mem: 0.93), nil, 60), "内存快满了，用了 93%", "内存"); for _ in 0..<30 { eq(feed(st(mem: 0.88), nil, 21) + feed(st(mem: 0.92), nil, 21), nil, "阈值附近") }
    eq(feed(st(mem: 0.8, disk: 0.95), nil, 60), "内存降下来了，不过硬盘快满了，用了 95%", "一好一坏"); check(!Alerts.isGood("内存降下来了，不过硬盘快满了，用了 95%"), "有坏消息就算坏"); eq(feed(st(), nil, 60), "硬盘空出来了", "硬盘")
    a = Alerts(); _ = feed(ok, nil, 30); eq(feed(ok, e, 18), nil, "断一下不报"); eq(feed(ok, nil, 30), nil, "很快连上不说"); eq(feed(off, nil, 9), nil, ""); eq(feed(off, e, 120), "服务器连不上了，看看网络或 VPN 开了没有", "断线，不看旧数据", from: 20); eq(feed(ok, nil, 60), "服务器又连上了", "连上")
    a = Alerts(); eq(feed(nil, "还没填服务器，点“设置”填一个", 90), nil, "没填服务器不算断线"); eq(feed(nil, "服务器不认这台 Mac 的钥匙", 60), "服务器连不上了，服务器不认这台 Mac 的钥匙", "一开始就断着", from: 20); eq(feed(ok, nil, 60), "服务器又连上了", "第一次连上")
    a = Alerts(); eq(feed(st(["甲", "乙", "丙", "丁"].map { job($0, 0) }, mem: 0.95, disk: 0.95), nil, 60), "甲、乙等 4 个服务停了，内存快满了，用了 95%，硬盘快满了，用了 95%", "合并成一句"); eq(feed(st([], mem: 0.95, disk: 0.95), nil, 60), nil, "整张表空是没读到"); eq(feed(st([job("戊", 1)], host: "b"), nil, 60), nil, "换服务器不说好了")
}

/// 离屏画气泡。真正的毛玻璃要窗口服务器合成，离屏用接近的底色代替，看形状、排版、颜色对比
@MainActor func pictures(_ dir: URL) {
    print("== 气泡位置和出图")
    let scr = NSRect(x: 0, y: 70, width: 1440, height: 800), b = Bubble()
    for t in ["喵", "很晚啦，早点睡吧", "网站有 1 个停了，笔记运行不正常，内存快满了，用了 95%"] { b.lay(t); for x in stride(from: -100.0, through: 1540, by: 37) { for y in stride(from: 0.0, through: 1000, by: 41) {
        let r = Bubble.spot(.init(x: x, y: y), b.body, scr, 200); check(scr.insetBy(dx: 7.9, dy: 7.9).contains(r.frame), "气泡出屏 \(x),\(y) \(r.frame)") } } }
    check(b.panel.ignoresMouseEvents && b.panel.collectionBehavior.contains(.canJoinAllSpaces) && !b.panel.collectionBehavior.contains(.fullScreenAuxiliary), "窗口属性"); check(!b.isVisible && !b.panel.isVisible, "没说话时不出现")
    let texts: [(String, Bubble.Side)] = [("喵", .above), ("很晚啦，早点睡吧", .above), ("相册停了", .above), ("服务器连不上了，看看网络或 VPN 开了没有", .above), ("甲、乙等 4 个服务停了，内存快满了，用了 95%，硬盘快满了，用了 95%", .above), ("网站有 1 个停了，笔记运行不正常", .right), ("还不睡呀？我都困了", .left),
        ("新任务来了：备份\n整理照片完成了，一共 128 张", .above), ("你不在的时候，服务器有 5 次动静，最近一次：网站有 1 个停了，笔记运行不正常\n有 3 条新消息，最近一条：整理照片：" + String(repeating: "很长的话", count: 14), .above)]
    for dark in [false, true] {
        let W = 900, H = 330, c = CGContext(data: nil, width: W * 2, height: H * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.scaleBy(x: 2, y: 2)
        let g = CGGradient(colorsSpace: nil, colors: (dark ? [CGColor(srgbRed: 0.10, green: 0.13, blue: 0.24, alpha: 1), CGColor(srgbRed: 0.32, green: 0.20, blue: 0.36, alpha: 1)] : [CGColor(srgbRed: 0.62, green: 0.78, blue: 0.92, alpha: 1), CGColor(srgbRed: 0.97, green: 0.86, blue: 0.78, alpha: 1)]) as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: .zero, end: .init(x: W, y: H), options: []); b.panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); var x: CGFloat = 24, y: CGFloat = 235
        for (t, side) in texts { b.lay(t); let z = side == .above ? CGSize(width: b.body.width, height: b.body.height + Bubble.tail) : CGSize(width: b.body.width + Bubble.tail, height: b.body.height), tip = side == .above ? z.width / 2 : z.height / 2
            if x + z.width > CGFloat(W) - 20 { x = 24; y -= 105 }; b.dress(z, side, tip); c.saveGState(); c.translateBy(x: x, y: y)
            let p = Bubble.shape(z, side, tip); c.saveGState(); c.setShadow(offset: .init(width: 0, height: -3), blur: 14, color: CGColor(gray: 0, alpha: 0.28)); c.addPath(p); c.setFillColor(dark ? CGColor(gray: 0.17, alpha: 0.80) : CGColor(gray: 0.98, alpha: 0.86)); c.fillPath(); c.restoreGState()
            c.addPath(p); c.setStrokeColor(b.rim.strokeColor!); c.setLineWidth(1); c.strokePath()
            let r = b.label.bounds, rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(r.width * 2), pixelsHigh: Int(r.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!; rep.size = r.size
            b.label.cacheDisplay(in: r, to: rep); c.draw(rep.cgImage!, in: b.label.frame); c.restoreGState(); x += z.width + 26 }
        save(c.makeImage()!, dir.appending(path: dark ? "bubble-dark.png" : "bubble-light.png"))
    }
}
/// 真的窗口走一遍出现、跟随、消失；放在所有屏幕之外，用户看不到
@MainActor func live() {
    let scr = NSRect(x: -9000, y: -9000, width: 1440, height: 800), b = Bubble(), t0 = CACurrentMediaTime(); var x: CGFloat = -8900, worst: CGFloat = 0
    func pump(_ sec: Double, _ every: () -> Void = {}) { let e = CACurrentMediaTime() + sec; while CACurrentMediaTime() < e { every(); RunLoop.main.run(until: .now + 1 / 60.0) } }
    b.show("相册停了", seconds: 1.2); check(b.isVisible && !b.panel.isVisible, "没有猫头位置先不出现")
    pump(0.8) { x += 1.3; b.follow(.init(x: x, y: -8700 + 4 * sin((CACurrentMediaTime() - t0) * 12)), in: scr); if !scr.contains(b.panel.frame) { worst += 1 } }
    check(b.panel.isVisible && b.panel.alphaValue > 0.99 && worst == 0, "出现并跟随 \(b.panel.alphaValue) \(b.panel.frame)"); check(abs(b.panel.frame.midX - max(x, scr.minX + 8 + b.panel.frame.width / 2)) < 12, "跟得上 \(b.panel.frame.midX) \(x)")
    pump(1.0) { b.follow(.init(x: x, y: -8700), in: scr) }; check(!b.isVisible && !b.panel.isVisible, "到时间消失")
    b.show("甲", seconds: 0.3); pump(0.2) { b.follow(.init(x: x, y: -8220), in: scr) }; b.show("新任务来了：备份\n完成了", seconds: 1); pump(0.5) { b.follow(.init(x: x, y: -8220), in: scr) }; check(b.isVisible && b.panel.isVisible && scr.contains(b.panel.frame), "新的一句不被旧的定时关掉"); b.hide(); b.show("乙", seconds: 5); pump(0.5) { b.follow(.init(x: x, y: -8700), in: scr) }; check(b.panel.isVisible && b.panel.alphaValue > 0.99, "收起途中又说话 \(b.panel.alphaValue)"); b.hide(); pump(0.5); check(!b.panel.isVisible, "收起")
}
@MainActor func hearts(_ dir: URL) {
    let dev = MTLCreateSystemDefaultDevice()!, W = 240, H = 320, N = 6, sheet = CGContext(data: nil, width: W * N, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let root = CALayer(); root.frame = .init(x: 0, y: 0, width: W, height: H); root.backgroundColor = CGColor(srgbRed: 0.55, green: 0.66, blue: 0.74, alpha: 1)
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: W, height: H, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
    let t = dev.makeTexture(descriptor: d)!, r = CARenderer(mtlTexture: t, options: nil); r.layer = root; r.bounds = root.frame; CATransaction.flush()
    Hearts.pop(in: root, at: .init(x: 80, y: 60), size: 44); Hearts.pop(in: root, at: .init(x: 160, y: 60), size: 32); CATransaction.flush(); let t0 = CACurrentMediaTime()
    for i in 0..<N { r.beginFrame(atTime: t0 + 0.05 + Double(i) * 0.27, timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame(); Thread.sleep(forTimeInterval: 0.05)
        var b = [UInt8](repeating: 0, count: W * H * 4); t.getBytes(&b, bytesPerRow: W * 4, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
        let c = CGContext(data: &b, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!; sheet.saveGState(); sheet.translateBy(x: 0, y: CGFloat(H)); sheet.scaleBy(x: 1, y: -1); sheet.draw(c.makeImage()!, in: .init(x: i * W, y: 0, width: W, height: H)); sheet.restoreGState() }      // CARenderer 出的图上下颠倒
    save(sheet.makeImage()!, dir.appending(path: "hearts.png")); RunLoop.main.run(until: .now + 2.2); check((root.sublayers ?? []).isEmpty, "爱心飘完要移除")
}
func save(_ i: CGImage, _ u: URL) { try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: u) }

MainActor.assumeIsolated {
    _ = NSApplication.shared; NSApp.setActivationPolicy(.prohibited)
    let dir = URL(filePath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory())
    behaviour(); alerts(); pictures(dir); live(); hearts(dir)
    print(failed == 0 ? "全部通过（\(passed) 项）" : "失败 \(failed) 项，通过 \(passed) 项"); exit(failed == 0 ? 0 : 1)
}
