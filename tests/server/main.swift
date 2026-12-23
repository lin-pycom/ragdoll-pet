import Foundation
// 用法：server-test 秒数 [names]。连真实服务器，只读；不加 names 时只打印数字
@MainActor func go() async {
    let s = Server(); var n = 0; let secs = Double(CommandLine.arguments.dropFirst().first ?? "12") ?? 12, names = CommandLine.arguments.contains("names")
    s.onEvent = { print("事件：", names ? $0 : "\($0.count) 个字") }
    s.onUpdate = { n += 1; if let e = s.error { print("错误：", e) } else if let t = s.stats { print(n, "CPU", t.cpu.map { String(format: "%.2f", $0) } ?? "-", "任务", t.jobs.count, "定时", t.timers, "异常", t.jobs.filter { !$0.paused && ($0.up < $0.total || $0.sick > 0) }.count, names && n < 2 ? t.jobs.map { "\($0.name) \($0.up)/\($0.total)\($0.paused ? "停" : "") \($0.note)" }.joined(separator: "；") : "") } }
    s.restart(); try? await Task.sleep(for: .seconds(secs)); s.stop(); exit(0)
}
setbuf(stdout, nil); Task { await go() }; RunLoop.main.run()
