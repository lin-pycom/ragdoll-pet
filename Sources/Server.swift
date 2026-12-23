import Foundation
import Observation

/// 可选的个人配置：~/.config/ragdoll-pet/config.json，样子见 docs/config.example.json。没有时用仓鼠监控的那份
struct Config: Decodable {
    struct Name: Decodable { let prefix: String; let name: String }
    var names: [Name]?          // 容器名以 prefix 开头的合并成一行（多个都符合时取最长的），按这里的顺序显示
    var units: [Name]?          // 还想看的 systemd 用户服务
    var paused: [String]?       // 这些停着是正常的，显示“已暂停”而不是警告
    var icons: [String: String]?    // 显示名 → SF Symbols 图标名，不写就自动配
    var links: [String: [Link]]?    // 显示名 → 点开后能跳的网址，盖过服务器上登记的
    var about: [String: String]?    // 显示名 → 一句话简介
    static func load() -> Config {
        let h = FileManager.default.homeDirectoryForCurrentUser
        for n in ["ragdoll-pet", "hamster-monitor"] { if let d = try? Data(contentsOf: h.appending(path: ".config/\(n)/config.json")) { return (try? JSONDecoder().decode(Config.self, from: d)) ?? Config() } }
        return Config()
    }
}

/// 一个小任务：同一个项目的容器合并成一行
struct Job: Identifiable, Equatable { var id: String { name }; let name: String; let up: Int; let total: Int; let sick: Int; let paused: Bool; var note = ""; var progress: Double? = nil; var icon: String? = nil; var since: Date? = nil, more = Detail()      // icon：指定的图标；since：从什么时候开始出问题
    var bad: Bool { !paused && (up < total || sick > 0) }
    var busy: Bool { !paused && !bad && note != "完成" && (progress != nil || !note.isEmpty) }
    var state: String { total == 0 ? "没有常驻程序" : paused ? "已暂停" : up == 0 ? "停了" : up < total ? "停了 \(total - up) 个" : sick > 0 ? "运行不正常" : "运行中" }
}   // note、progress：任务自己上报的一句话和进度 0...1
struct Eater: Identifiable, Equatable { var id: String { name }; let name: String; let mb: Double }

struct Stats: Equatable {
    var host = "", cores = 0, days = 0.0, load = 0.0
    var cpu: Double? = nil, down: Double? = nil, up: Double? = nil          // 要两次读数相减，第一次没有
    var memUsed = 0.0, memTotal = 1.0, diskUsed = 0.0, diskTotal = 1.0
    var jobs: [Job] = [], eaters: [Eater] = [], timers = 0, age: Double? = nil
    var mem: Double { memUsed / max(memTotal, 1) }
    var disk: Double { diskUsed / max(diskTotal, 1) }
}

extension Stats {        // 展示用的假数据：open 布偶猫.app --args -demo fake（或 fake-sleep、fake-sweat）
    static func sample(_ d: String) -> Stats { var s = base
        if d == "fake-sleep" { s.cpu = 0.02; s.down = 3_000; s.up = 1_000 }
        if d == "fake-sweat" { s.cpu = 0.91; s.memUsed = 14.9e9; s.jobs[2] = Job(name: "相册", up: 0, total: 1, sick: 0, paused: false) }
        let words = ["网站": "个人主页和博客", "数据库": "给网站和笔记存数据", "相册": "手机照片自动备份到这里", "音乐": "自己的曲库，手机也能听", "笔记": "随手记，多台设备同步", "下载": "夜里自动下载", "天气": "每小时取一次天气", "测试": "平时停着"], parts = ["网站": ["web", "proxy", "cache"], "数据库": ["main", "replica"], "下载": ["queue", "worker"]]
        for i in s.jobs.indices { let j = s.jobs[i], f = Double(i); s.jobs[i].more = Detail(about: words[j.name] ?? "", parts: (parts[j.name] ?? [j.name]).map { Part(name: $0, state: j.up > 0 ? "运行中" : "停了", ok: j.up > 0) },
            links: ["数据库", "天气", "测试"].contains(j.name) ? [] : [Link(name: nil, url: "https://example.com")] + (j.name == "网站" ? [Link(name: "后台", url: "https://admin.example.com")] : []),
            cpu: j.up > 0 ? 0.021 + 0.013 * f : nil, mem: j.up > 0 ? 180e6 + 95e6 * f : nil, since: j.up > 0 ? .now.addingTimeInterval(-86400 * 42) : nil, trail: j.up > 0 ? (0..<60).map { 0.02 + 0.013 * f + 0.012 * sin(Double($0) / 4 + f) + 0.006 * sin(Double($0) * 1.7) } : []) }
        return s }
    private static let base = Stats(host: "my-server", cores: 8, days: 42, load: 1.2, cpu: 0.36, down: 184_000, up: 52_000, memUsed: 9.8e9, memTotal: 16e9, diskUsed: 212e9, diskTotal: 512e9,
        jobs: [("网站", 3, false), ("数据库", 2, false), ("相册", 1, false), ("音乐", 1, false), ("笔记", 1, false), ("下载", 2, false), ("天气", 1, false), ("测试", 1, true)].map { Job(name: $0.0, up: $0.2 ? 0 : $0.1, total: $0.1, sick: 0, paused: $0.2) },
        eaters: [Eater(name: "Postgres", mb: 2900), Eater(name: "Node", mb: 1700), Eater(name: "Python", mb: 950), Eater(name: "Redis", mb: 410)], age: 130)
}

/// 经 SSH 只读地取数据。服务器上不装东西，也不改任何东西。
@MainActor @Observable final class Server {
    var stats: Stats?
    var error: String?
    var loading = false
    var onUpdate: (() -> Void)?
    var onEvent: ((String) -> Void)?        // 新任务出现、任务完成、任务自己想说的话
    @ObservationIgnored private var config = Config()
    @ObservationIgnored var fast = false        // 面板开着；数据本来就每 3 秒来一次，留给以后用
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var last: (busy: Double, all: Double, rx: Double, tx: Double, t: Date)?

    var host: String {
        get { UserDefaults.standard.string(forKey: "host") ?? UserDefaults(suiteName: "local.hamster.monitor")?.string(forKey: "host") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "host"); stats = nil; error = nil; last = nil; used = [:]; usedAt = 0; trail = [:]; restart() }
    }

    func restart() {
        loop?.cancel(); feed?.stop(); feed = nil; last = nil
        loop = Task { while !Task.isCancelled { await listen(); try? await Task.sleep(for: .seconds(5)) } }
    }
    func refresh() async { if let d = UserDefaults.standard.string(forKey: "demo"), d.hasPrefix("fake") { stats = .sample(d); onUpdate?() } else { restart() } }
    func stop() { loop?.cancel(); feed?.stop() }

    /// 开一条长连接，服务器每 3 秒吐一段数据；断了由 restart 里的循环重连
    private func listen() async {
        if let d = UserDefaults.standard.string(forKey: "demo"), d.hasPrefix("fake") { stats = .sample(d); onUpdate?(); try? await Task.sleep(for: .seconds(60)); return }
        let h = host; guard !h.isEmpty else { error = "还没填服务器，点“设置”填一个"; onUpdate?(); try? await Task.sleep(for: .seconds(30)); return }
        loading = true; config = Config.load(); let f = Feed(); feed = f
        for await e in f.open(host: h, script: Self.script) { guard feed === f else { break }; loading = false; switch e { case .block(let t): parse(t); case .failed(let m): error = m; last = nil }; onUpdate?() }
        if feed === f { feed = nil; loading = false }
    }
    @ObservationIgnored private var feed: Feed?

    // 只有读取命令
    nonisolated static let script = #"""
    export LC_ALL=C; n=0; B="$HOME/.task-board"
    d=$(ip route show default 2>/dev/null | awk '{for(i=1;i<NF;i++)if($i=="dev"){print $(i+1);exit}}')
    own() { find "$1" -maxdepth 1 -type f \( -name '*.service' -o -name '*.timer' \) ! -name 'snap.*' ! -name '*@*' -printf '%f\n' 2>/dev/null; }
    units() { [ -n "$2" ] && systemctl $1 show -p Id,Type,ActiveState,Result,UnitFileState,TriggeredBy,Restart,Description,ActiveEnterTimestampMonotonic $2 2>/dev/null | awk -F= -v s="$3" '
      function out(){ if(v["Id"]~/service$/) print "UNIT",s"|"v["Id"]"|"v["Type"]"|"v["ActiveState"]"|"v["Result"]"|"v["UnitFileState"]"|"v["TriggeredBy"]"|"v["Restart"]"|"v["ActiveEnterTimestampMonotonic"]"|"v["Description"]; delete v }
      /^$/{out();next}{k=$1;sub(/^[^=]*=/,"");v[k]=$0}END{out()}'; }
    while :; do
      if [ $((n % 5)) = 0 ]; then
        slow=$(echo "HOST $(hostname)"; echo "CORES $(nproc)"; echo "BORN $(stat -c %Y /etc/machine-id 2>/dev/null)"; df -B1 -P / | awk 'NR==2{print "DISK",$3,$3+$4}'
          command -v tailscale >/dev/null && echo "SERVE $(timeout 5 tailscale serve status --json 2>/dev/null | tr -d '\n')"
          for x in --user --system; do echo "TIMERS $(systemctl $x list-timers --all --output=json 2>/dev/null | tr -d '\n')"; done
          ss -Hltnp 2>/dev/null | sed -n 's/^[^ ]* *[0-9]* *[0-9]* *[^ ]*:\([0-9]*\) .*pid=\([0-9]*\).*/\1 \2/p' | while read -r a b; do echo "PORT $a $(sed -n 's/.*\/\([^/]*\.service\).*/\1/p' "/proc/$b/cgroup" 2>/dev/null)"; done
          ps -eo rss=,comm= | awk '{r=$1;$1="";sub(/^ /,"");s[$0]+=r}END{for(k in s)print "PS",s[k]/1024,k}' | sort -k2 -nr | head -12)
        U=$(own "$HOME/.config/systemd/user" | tr '\n' ' '); S=$(own /etc/systemd/system | tr '\n' ' ')
      fi
      { echo "$slow"; echo "UP $(cut -d' ' -f1 /proc/uptime)"; echo "LOAD $(cut -d' ' -f1 /proc/loadavg)"
      awk '/^cpu /{i=$5+$6; t=0; for(k=2;k<=9;k++)t+=$k; print "CPU",t-i,t}' /proc/stat
      [ -n "$d" ] && echo "NET $(cat /sys/class/net/$d/statistics/rx_bytes) $(cat /sys/class/net/$d/statistics/tx_bytes)"
      awk '/^MemTotal/{t=$2}/^MemAvailable/{a=$2}END{print "MEM",(t-a)*1024,t*1024}' /proc/meminfo
      command -v docker >/dev/null && timeout 5 docker ps -a --format 'DOCK {{.Names}}|{{.State}}|{{.Status}}|{{.Label "com.docker.compose.project"}}|{{.ID}}|{{.Ports}}' --no-trunc 2>/dev/null
      set --; for x in $U $S; do case $x in *.service) set -- "$@" /sys/fs/cgroup/system.slice/"$x" /sys/fs/cgroup/user.slice/user-*.slice/user@*.service/app.slice/"$x" ;; esac; done
      for x in "$@" /sys/fs/cgroup/system.slice/docker-*.scope /sys/fs/cgroup/docker/*; do [ -d "$x" ] && echo "$x/memory.current" && echo "$x/memory.stat" && echo "$x/cpu.stat"; done | xargs -r grep -sHE '^(usage_usec |inactive_file |[0-9]+$)' | awk '{
        i=index($0,":"); f=substr($0,1,i-1); split(substr($0,i+1),v," "); sub(/\/[^\/]*$/,"",f); sub(/.*\//,"",f); sub(/^docker-/,"",f); sub(/\.scope$/,"",f)
        if(v[1]=="usage_usec")c[f]=v[2]; else if(v[1]=="inactive_file")k[f]=v[2]; else m[f]=v[1]; s[f]=1 } END{for(f in s) printf "CG %s %.0f %.0f\n",f,m[f]-k[f],c[f]}'
      units --user "$U" u; units "" "$S" s
      for f in $(ls -t "$B"/*.json 2>/dev/null | head -40); do echo "TASK $(head -c 3000 "$f" | tr -d '\n\r')"; done
      for f in $(ls "$B"/apps/*.json 2>/dev/null | head -60); do echo "APP $(head -c 3000 "$f" | tr -d '\n\r')"; done
      echo "NOW $(date +%s)"; echo END; } || exit 0
      n=$((n + 1)); sleep 3
    done
    """#

    func parse(_ text: String) {
        guard text.hasSuffix("END") else { error = "数据没读全，稍后会自动重试"; return }
        var units: [[String]] = [], docks: [[String]] = [], apps: [Entry] = [], more = Gather(), reports: [Report] = [], now = Date.now.timeIntervalSince1970; var s = Stats(), ps: [String: Double] = [:], order: [String] = [], g: [String: (up: Int, n: Int, sick: Int)] = [:]
        for line in text.split(separator: "\n") {
            let p = line.split(separator: " ", maxSplits: 1).map(String.init); guard p.count == 2 else { continue }
            let f = p[1].split(separator: " ").map(String.init), n = f.map { Double($0) ?? 0 }
            switch p[0] {
            case "HOST": s.host = p[1]
            case "CORES": s.cores = Int(n[0])
            case "UP": s.days = n[0] / 86400
            case "BORN" where n[0] > 0: s.age = (Date.now.timeIntervalSince1970 - n[0]) / 86400       // 系统装好的时间
            case "LOAD": s.load = n[0]
            case "CPU" where n.count == 2: cur.busy = n[0]; cur.all = n[1]
            case "NET" where n.count == 2: cur.rx = n[0]; cur.tx = n[1]
            case "MEM" where n.count == 2: s.memUsed = n[0]; s.memTotal = n[1]
            case "DISK" where n.count == 2: s.diskUsed = n[0]; s.diskTotal = n[1]
            case "PS" where f.count >= 2: ps[Self.pretty(f.dropFirst().joined(separator: " ")), default: 0] += n[0]
            case "DOCK":
                let c = p[1].split(separator: "|", omittingEmptySubsequences: false).map(String.init); guard c.count >= 3 else { continue }
                if c[1] == "exited", c[2].hasPrefix("Exited (0)") { continue }      // 跑完就退出的一次性任务
                docks.append(c)
            case "CG" where f.count == 3: more.use[f[0]] = .init(mem: max(0, n[1]), busy: n[2] / 1e6)
            case "SERVE": more.readServe(p[1])
            case "TIMERS": more.readTimers(p[1])
            case "PORT" where f.count == 2: more.unitPorts[f[1], default: []].append(Int(n[0]))
            case "APP": if let a = try? JSONDecoder().decode(Entry.self, from: Data(p[1].utf8)) { apps.append(a) }
            case "UNIT": units.append(p[1].split(separator: "|", maxSplits: 9, omittingEmptySubsequences: false).map(String.init))
            case "TASK": if let t = try? JSONDecoder().decode(Report.self, from: Data(p[1].utf8)) { reports.append(t) }
            case "NOW": now = n[0]
            default: break
            }
        }
        /// 归到哪个名字下：先看这台 Mac 的配置，再看服务器上的登记；都取最长的前缀
        func owner(_ n: String) -> (name: String, prefix: String)? {
            let a = (config.names ?? []).filter { n.hasPrefix($0.prefix) }.max { $0.prefix.count < $1.prefix.count }.map { ($0.name, $0.prefix) }
            return a ?? apps.flatMap { a in (a.match ?? [a.id]).map { (a.title, $0) } }.filter { !$0.1.isEmpty && n.hasPrefix($0.1) }.max { $0.1.count < $1.1.count }
        }
        func short(_ n: String, _ prefix: String?) -> String { var t = Substring(n); if let p = prefix { t = t.dropFirst(p.count) }; t = t.drop { "-_.".contains($0) }; let r = String(t).replacing(#/[-_]1$/#, with: ""); return r.isEmpty || r == "1" ? n : r }
        for c in docks {
            let o = owner(c[0]), project = c.count > 3 && !c[3].isEmpty ? c[3] : nil, k = o?.name ?? project ?? c[0], on = c[1] == "running", sick = c[2].contains("unhealthy")      // 没配置就按 compose 项目合并
            if g[k] == nil { order.append(k); g[k] = (0, 0, 0) }
            g[k]!.n += 1; if on { g[k]!.up += 1 }; if sick { g[k]!.sick += 1 }
            let part = short(c[0], o?.prefix ?? project); more.parts[k, default: []].append(Part(name: part, state: on ? (sick ? "不正常" : "运行中") : "停了", ok: on && !sick, tip: c[0]))
            if on { more.began(k, Say.began(c[2])) }; if c.count > 5 { more.keys[k, default: []].append(c[4]); more.ports[k, default: []] += c[5].matches(of: #/:(\d+)->/#).compactMap { Int($0.1) }.map { ($0, part) } }
        }
        // 后台服务和定时任务：自动发现，不用登记。名字对得上的并进同一行；正常的定时任务只计数，不占地方
        var timers = 0
        var clock: [(at: Double, part: Part)] = []
        for u in units where u.count == 10 {
            let id = u[1].replacingOccurrences(of: ".service", with: ""), own = owner(id), known = config.units?.first { $0.prefix == id }?.name ?? own?.name
            let live = u[3] == "active" || u[3] == "activating" || u[3] == "reloading", failed = u[3] == "failed", timed = u[6].contains(".timer")
            if timed { let t = more.timers[u[1]], next = t?.next ?? 0, part = Part(name: own.map { "\($0.name) \(short(id, $0.prefix))" } ?? id, state: failed ? "上次没成功" : live ? "正在跑" : next > 0 ? Say.when(next, now) : "等下一次", ok: !failed, tip: u[9])
                clock.append((failed ? 0 : next > 0 ? next : .infinity, part)); if let o = own { more.parts[o.name, default: []].append(Part(name: short(id, o.prefix), state: !failed && !live && next > 0 ? "下次 " + part.state : part.state, ok: part.ok, tip: u[9])) } }
            if timed || u[2] == "oneshot" { if failed { let k = (known ?? id) + "（定时）"; if g[k] == nil { order.append(k) }; g[k] = (0, 1, 0) } else if timed { timers += 1 }; continue }
            guard live || failed || (u[5] == "enabled" && u[7] != "no") else { continue }       // 没启用的、跑一次就结束的，停着是正常的
            let k = known ?? id; if g[k] == nil { order.append(k); g[k] = (0, 0, 0) }; g[k]!.n += 1; if live { g[k]!.up += 1 }
            let part = short(id, own?.prefix); more.parts[k, default: []].append(Part(name: part, state: live ? "运行中" : "停了", ok: live, tip: u[9])); more.keys[k, default: []].append(u[1]); more.ports[k, default: []] += (more.unitPorts[u[1]] ?? []).map { ($0, part) }
            if live, let mono = Double(u[8]), mono > 0 { more.began(k, Date(timeIntervalSince1970: now - s.days * 86400 + mono / 1e6)) }; if more.about[k] == nil { more.about[k] = u[9] }
        }
        for a in apps where g[a.title] == nil && !reports.contains(where: { $0.show(now) && $0.title == a.title }) { order.append(a.title); g[a.title] = (0, 0, 0) }      // 登记了但没有常驻程序的，也给一个图标，能看简介、能跳转
        cur.t = .now
        if let l = last, cur.all > l.all {
            s.cpu = max(0, min(1, (cur.busy - l.busy) / (cur.all - l.all)))
            let dt = max(cur.t.timeIntervalSince(l.t), 0.5); s.down = max(0, cur.rx - l.rx) / dt; s.up = max(0, cur.tx - l.tx) / dt
        } else { s.cpu = stats?.cpu; s.down = stats?.down; s.up = stats?.up }
        last = cur
        let rank = (config.names ?? []).map(\.name) + (config.units ?? []).map(\.name), rest = config.paused ?? []
        s.jobs = order.map { Job(name: $0, up: g[$0]!.up, total: g[$0]!.n, sick: g[$0]!.sick, paused: rest.contains($0) && g[$0]!.up == 0) }
            .sorted { a, b in a.paused != b.paused ? b.paused : (rank.firstIndex(of: a.name) ?? 99, a.name) < (rank.firstIndex(of: b.name) ?? 99, b.name) }
        if timers > 0 { s.jobs.append(Job(name: "定时任务", up: timers, total: timers, sick: 0, paused: false)) }
        s.jobs = reports.filter { $0.show(now) }.map { $0.job(now) } + s.jobs.filter { j in !reports.contains { $0.show(now) && $0.title == j.name } }      // 主动上报的排最前，同名的以上报为准
        for i in s.jobs.indices { let j = s.jobs[i]; if j.icon == nil { s.jobs[i].icon = config.icons?[j.name] }; if j.bad { let t = since[j.name] ?? .now; since[j.name] = t; s.jobs[i].since = t } else { since[j.name] = nil } }
        // 点开小图标要看的细节
        for i in s.jobs.indices { let j = s.jobs[i], k = j.name, app = apps.first { $0.title == k }; var d = Detail(); let rep = reports.first { $0.show(now) && $0.title == k }
            if j.icon == nil { s.jobs[i].icon = app?.icon }
            d.about = config.about?[k] ?? app?.about ?? more.about[k] ?? ""; d.parts = k == "定时任务" ? clock.sorted { $0.at < $1.at }.map(\.part) : more.parts[k] ?? []; d.since = more.since[k]; d.at = rep.map { Date(timeIntervalSince1970: $0.at) }
            d.links = more.links(k, ((rep?.url).map { [Link(name: nil, url: $0)] } ?? []) + (config.links?[k] ?? app?.links ?? []))
            let u = (more.keys[k] ?? []).compactMap { key in more.use[key].map { (key, $0) } }
            if !u.isEmpty { d.mem = u.reduce(0) { $0 + $1.1.mem }; let was = used
                if usedAt > 0, now > usedAt { d.cpu = u.reduce(0.0) { a, x in a + (was[x.0].map { max(0, x.1.busy - $0) } ?? 0) } / (now - usedAt) / Double(max(s.cores, 1)); trail[k, default: []].append(d.cpu!); if trail[k]!.count > 60 { trail[k]!.removeFirst() } } }
            d.trail = trail[k] ?? []; s.jobs[i].more = d }
        used = more.use.mapValues(\.busy); usedAt = now
        s.timers = timers; news(s.jobs, reports, now)
        s.eaters = ps.map { Eater(name: $0.key, mb: $0.value) }.sorted { $0.mb > $1.mb }.prefix(4).map { $0 }
        stats = s; error = nil
    }
    @ObservationIgnored private var cur = (busy: 0.0, all: 0.0, rx: 0.0, tx: 0.0, t: Date.now)

    /// 和上一次比：新出现的任务、上报的完成和留言，各说一次
    private func news(_ jobs: [Job], _ reports: [Report], _ now: Double) {
        let names = Set(jobs.map(\.name)), first = seen.isEmpty; defer { seen.formUnion(names); for r in reports { told[r.id] = r.stamp } }
        if first { return }                 // 刚打开时已有的不算新
        var out: [String] = []
        for r in reports where told[r.id] != r.stamp && now - r.at < 600 { if let t = r.say, !t.isEmpty { out.append("\(r.title)：\(String(t.prefix(60)))") } else if r.state == "done" { out.append("\(r.title)完成了" + (r.note.isEmpty ? "" : "，\(r.note)")) } }
        for n in names.subtracting(seen) where !out.contains(where: { $0.hasPrefix(n) }) && !n.hasSuffix("（定时）") { out.append("新任务来了：\(n)") }
        if !out.isEmpty { onEvent?(out.prefix(2).joined(separator: "\n")) }
    }
    @ObservationIgnored private var seen: Set<String> = []
    @ObservationIgnored private var since: [String: Date] = [:]
    @ObservationIgnored private var used: [String: Double] = [:]
    @ObservationIgnored private var usedAt = 0.0
    @ObservationIgnored private var trail: [String: [Double]] = [:]      // 每个容器和服务用掉的处理器秒数；最近 3 分钟的占用
    @ObservationIgnored private var told: [String: String] = [:]

    static func pretty(_ c: String) -> String {
        if c.wholeMatch(of: #/\d+\.\d+\.\d+/#) != nil { return "Claude" }     // Claude Code 的进程名就是版本号
        let m = ["chromium": "Chromium", "chrome": "Chrome", "claude": "Claude", "postgres": "Postgres", "node": "Node", "dockerd": "Docker", "caddy": "Caddy"]
        if c.hasPrefix("python") { return "Python" }; if c.hasPrefix("next-server") { return "Next.js" }
        return m[c] ?? c
    }
}

/// 任务主动上报的一条：服务器 ~/.task-board/<编号>.json，由 task-report 命令或任务自己写。只当数据显示，不执行
struct Report: Decodable {
    let id: String, state: String, at: Double; var name: String?, msg: String?, say: String?, icon: String?, url: String?, progress: Double?, ttl: Double?
    var title: String { String((name ?? id).prefix(16)) }
    var note: String { String((msg ?? "").prefix(40)) }
    var stamp: String { "\(at)\(state)" }
    /// 完成的留 1 小时，其他的留到被撤掉或超过 3 天没更新
    func show(_ now: Double) -> Bool { now - at < (state == "done" ? 3600 : 259_200) }
    func job(_ now: Double) -> Job {
        let lost = state == "running" && ttl.map { $0 > 0 && now - at > $0 } == true, bad = state == "fail" || lost
        return Job(name: title, up: bad ? 0 : 1, total: 1, sick: state == "warn" ? 1 : 0, paused: state == "paused", note: lost ? "很久没动静了" : state == "done" ? "完成" : note, progress: progress.map { max(0, min(1, $0 / 100)) }, icon: icon)
    }
}

/// 一条长连接，把 ssh 的输出切成一段一段
final class Feed: @unchecked Sendable {
    enum Event { case block(String), failed(String) }
    private let p = Process(); private var buf = Data()
    func stop() { if p.isRunning { p.terminate() } }
    func open(host: String, script: String) -> AsyncStream<Event> {
        AsyncStream { c in
            guard host.wholeMatch(of: #/[A-Za-z0-9_][A-Za-z0-9_.@-]*/#) != nil else { c.yield(.failed("服务器名字只能用字母、数字、点和横线")); c.finish(); return }
            let i = Pipe(), o = Pipe(), e = Pipe(); p.executableURL = URL(filePath: "/usr/bin/ssh")
            p.arguments = ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=3", "-o", "ControlMaster=no", "-o", "ControlPath=none", host, "bash -s"]
            p.standardInput = i; p.standardOutput = o; p.standardError = e; let q = DispatchQueue(label: "feed")
            o.fileHandleForReading.readabilityHandler = { h in let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil; return }
                q.async { [self] in buf.append(d); let end = Data("\nEND\n".utf8)
                    while let r = buf.range(of: end) { c.yield(.block(String(decoding: buf[buf.startIndex..<r.upperBound].dropLast(), as: UTF8.self))); buf.removeSubrange(buf.startIndex..<r.upperBound) }
                    if buf.count > 4_000_000 { buf.removeAll() } } }
            p.terminationHandler = { _ in q.async { let m = String(decoding: e.fileHandleForReading.availableData, as: UTF8.self); c.yield(.failed(SSH.explain(m, host))); c.finish() } }
            c.onTermination = { [weak self] _ in self?.stop() }
            do { try p.run() } catch { c.yield(.failed("没法启动 ssh")); c.finish(); return }
            try? i.fileHandleForWriting.write(contentsOf: Data(script.utf8)); try? i.fileHandleForWriting.close()
        }
    }
}
enum SSH {
    static func explain(_ msg: String, _ host: String) -> String {
        if msg.contains("Permission denied") { return "服务器不认这台 Mac 的钥匙" }
        if msg.contains("Could not resolve") { return "找不到叫 \(host) 的服务器" }
        if msg.contains("Host key verification") { return "服务器身份变了，先在终端里连一次确认" }
        return "连不上，看看网络或 VPN 开了没有"
    }
}
