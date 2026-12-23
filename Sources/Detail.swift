import Foundation

/// 一个网址。只认 http 和 https
struct Link: Codable, Equatable, Identifiable { var id: String { url }; var name: String?; let url: String
    var web: URL? { URL(string: url).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.host() != nil ? $0 : nil } }
    var place: String { web.map { "\($0.host()?.lowercased() ?? ""):\($0.port ?? ($0.scheme == "http" ? 80 : 443))" } ?? url }      // 同一个地方只列一次
}
/// 小任务里的一个零件：容器、后台服务或定时任务
struct Part: Equatable { let name: String; let state: String; var ok = true; var tip = "" }

/// 点开小图标看到的东西
struct Detail: Equatable { var about = "", parts: [Part] = [], links: [Link] = [], cpu: Double? = nil, mem: Double? = nil, since: Date? = nil, trail: [Double] = [], at: Date? = nil }

/// 项目登记：服务器 ~/.task-board/apps/<编号>.json，由 task-report app 命令写。新项目上线登记一条，就有名字、简介、图标和网址
struct Entry: Decodable { let id: String; var name: String?, about: String?, icon: String?, match: [String]?, links: [Link]?
    var title: String { String((name ?? id).prefix(16)) }
}

/// 把每段数据里的细节攒起来，最后按任务名取
struct Gather {
    struct Use { var mem = 0.0, busy = 0.0 }
    var parts: [String: [Part]] = [:], keys: [String: [String]] = [:], ports: [String: [(port: Int, part: String)]] = [:], since: [String: Date] = [:], about: [String: String] = [:]
    var use: [String: Use] = [:], serve: [Int: String] = [:], unitPorts: [String: [Int]] = [:], timers: [String: (next: Double, last: Double)] = [:]
    mutating func began(_ k: String, _ t: Date?) { if let t { since[k] = min(since[k] ?? t, t) } }      // 取最早的

    /// tailscale serve 的配置：本机端口 → 内网网址
    mutating func readServe(_ s: String) {
        struct S: Decodable { struct T: Decodable { var HTTPS: Bool? }; struct H: Decodable { var Proxy: String? }; struct W: Decodable { var Handlers: [String: H]? }; var TCP: [String: T]?, Web: [String: W]? }
        guard let c = try? JSONDecoder().decode(S.self, from: Data(s.utf8)) else { return }
        for (at, w) in c.Web ?? [:] { let port = at.split(separator: ":").last.map(String.init) ?? "443", tls = c.TCP?[port]?.HTTPS == true, host = at.split(separator: ":").first.map(String.init) ?? at
            for (path, h) in w.Handlers ?? [:] { guard let p = h.Proxy, let to = URL(string: p)?.port else { continue }
                let u = "\(tls ? "https" : "http")://\(host)\(port == (tls ? "443" : "80") ? "" : ":" + port)\(path == "/" ? "" : path)"; if serve[to].map({ u.count > $0.count }) ?? true { serve[to] = u } } }      // 同一个端口有长短两个名字时用完整的
    }
    mutating func readTimers(_ s: String) {
        struct T: Decodable { var next: Double?, last: Double?, activates: String? }
        for t in (try? JSONDecoder().decode([T].self, from: Data(s.utf8))) ?? [] { if let a = t.activates { timers[a] = ((t.next ?? 0) / 1e6, (t.last ?? 0) / 1e6) } }
    }
    /// 自动认出来的网址；登记过的排前面，同一个地方不重复
    func links(_ k: String, _ given: [Link]) -> [Link] {
        var out = given.filter { $0.web != nil }; let auto = (ports[k] ?? []).compactMap { p in serve[p.port].map { (p.part, $0) } }
        for (n, u) in auto { let l = Link(name: auto.count > 1 ? n : nil, url: u); if l.web != nil, !out.contains(where: { $0.place == l.place }) { out.append(l) } }
        return Array(out.prefix(4))
    }
}

enum Say {
    static func when(_ t: Double, _ now: Double) -> String {
        let d = Date(timeIntervalSince1970: t), c = Calendar.current, hm = String(format: "%02d:%02d", c.component(.hour, from: d), c.component(.minute, from: d))
        return c.isDate(d, inSameDayAs: Date(timeIntervalSince1970: now)) ? hm : c.isDate(d, inSameDayAs: Date(timeIntervalSince1970: now + 86400)) ? "明天 \(hm)" : "\(c.component(.month, from: d)) 月 \(c.component(.day, from: d)) 日 \(hm)"
    }
    static func long(_ s: Double) -> String { s < 60 ? "不到 1 分钟" : s < 3600 ? "\(Int(s / 60)) 分钟" : s < 86400 ? "\(Int(s / 3600)) 小时" : "\(Int(s / 86400)) 天" }
    /// docker 的 “Up 12 hours (healthy)” → 大约从什么时候开始
    static func began(_ status: String) -> Date? {
        guard let m = status.firstMatch(of: #/^Up (?:(\d+)|About an?|Less than a) (second|minute|hour|day|week|month|year)/#) else { return nil }
        let unit: Double = ["second": 1.0, "minute": 60, "hour": 3600, "day": 86400, "week": 604_800, "month": 2_592_000, "year": 31_536_000][String(m.2)] ?? 1
        let n: Double = m.1.flatMap { Double(String($0)) } ?? 1; return .now.addingTimeInterval(-unit * n)
    }
}
