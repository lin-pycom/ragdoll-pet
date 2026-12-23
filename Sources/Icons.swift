import AppKit

/// 给任务配图标（SF Symbols 的名字）。顺序：任务自己上报的 → 用户配置里 icons 指定的 → 按名字猜 → 按名字固定挑一个
enum Icons {
    private static let words: [(String, String)] = [
        ("备份|backup", "externaldrive.fill"), ("数据库|postgres|mysql|redis|db", "cylinder.split.1x2.fill"), ("定时|cron|timer", "clock.fill"), ("推送|通知|ntfy|notify|提醒", "bell.fill"),
        ("炒股|股|trade|stock|fund", "chart.line.uptrend.xyaxis"), ("模拟|测试|sim|test", "flask.fill"), ("课|school|course", "graduationcap.fill"), ("统计|访问|analytics|umami|监控|monitor", "chart.bar.fill"),
        ("桌面|desktop|vnc", "display"), ("简历|resume|cv", "person.text.rectangle.fill"), ("设备|接入|enroll|device", "laptopcomputer"), ("远程|remote|手机", "iphone"), ("书|笔记|note|wiki", "book.closed.fill"),
        ("照片|相册|photo|图", "photo.fill"), ("音乐|music", "music.note"), ("视频|字幕|video", "play.rectangle.fill"), ("下载|download", "arrow.down.circle.fill"), ("天气|weather", "cloud.sun.fill"), ("邮|mail", "envelope.fill"),
        ("训练|模型|ai|gpt|claude|agent|bot", "sparkles"), ("报告|report|日报|周报", "doc.text.fill"), ("更新|同步|sync|update|抓取|爬", "arrow.triangle.2.circlepath"), ("安全|guard|防护", "shield.fill"), ("网站|web|site|caddy|nginx|proxy", "globe")]
    private static let spare = ["cube.fill", "gearshape.fill", "bolt.fill", "leaf.fill", "star.fill", "puzzlepiece.fill", "paperplane.fill", "tray.full.fill"]
    static func pick(_ name: String, _ want: String?) -> String {
        if let w = want, NSImage(systemSymbolName: w, accessibilityDescription: nil) != nil { return w }
        let n = name.lowercased(); for (k, s) in words where k.split(separator: "|").contains(where: { w in w.allSatisfy(\.isASCII) && w.count <= 3 ? n.split(whereSeparator: { !$0.isLetter }).contains(w) : n.contains(w) }) { return s }
        return spare[Int(name.unicodeScalars.reduce(UInt32(7)) { $0 &* 31 &+ $1.value } % UInt32(spare.count))]
    }
}
