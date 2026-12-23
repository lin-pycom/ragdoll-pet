import Foundation
// 用法：server-test 秒数 [names] [more]。more 打印点开小图标看到的细节。连真实服务器，只读；不加 names 时只打印数字
@MainActor func go() async {
    let s = Server(); var n = 0; let secs = Double(CommandLine.arguments.dropFirst().first ?? "12") ?? 12, names = CommandLine.arguments.contains("names")
    s.onEvent = { print("事件：", names ? $0 : "\($0.count) 个字") }
    s.onUpdate = { n += 1; if let e = s.error { print("错误：", e) } else if let t = s.stats { print(n, "CPU", t.cpu.map { String(format: "%.2f", $0) } ?? "-", "任务", t.jobs.count, "定时", t.timers, "异常", t.jobs.filter { !$0.paused && ($0.up < $0.total || $0.sick > 0) }.count, names && n < 2 ? t.jobs.map { "\($0.name) \($0.up)/\($0.total)\($0.paused ? "停" : "") \($0.note)" }.joined(separator: "；") : "") } }
    s.restart(); try? await Task.sleep(for: .seconds(secs)); s.stop()
    if CommandLine.arguments.contains("more") { for j in s.stats?.jobs ?? [] { let d = j.more; print("\n\(j.name) \(j.state)｜CPU", d.cpu.map { String(format: "%.2f%%", $0 * 100) } ?? "-", "内存", d.mem.map { "\(Int($0 / 1e6)) MB" } ?? "-", "开始", d.since.map { "\($0)" } ?? "-", "\n ", d.about, "\n ", d.parts.map { "\($0.name)：\($0.state)" }.joined(separator: "；"), "\n ", d.links.map { "\($0.name ?? "")=\($0.url)" }.joined(separator: " ")) } }
    exit(0)
}
setbuf(stdout, nil); Task { await go() }; RunLoop.main.run()
