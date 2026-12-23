import Foundation

// 甩出去的手感：移植自 Comi 桌宠的 ComiPet.swift（MIT 许可，许可全文见 CREDITS.md）
enum Throw {
    static let window = 0.12, minSpan = 0.02, maxSpeed: CGFloat = 2600, throwMin: CGFloat = 280, g: CGFloat = 1200, restitution: CGFloat = 0.55, friction: CGFloat = 0.72, landSpeed: CGFloat = 260, maxBounces = 4
    static func velocity(_ s: [(t: Double, p: CGPoint)], now: Double) -> CGVector? {
        let u = s.filter { now - $0.t <= window }; guard let a = u.first, let b = u.last, b.t - a.t >= minSpan else { return nil }
        let k = 1 / (b.t - a.t); var v = CGVector(dx: (b.p.x - a.p.x) * k, dy: (b.p.y - a.p.y) * k); let n = hypot(v.dx, v.dy); guard n > 1e-6 else { return nil }
        if n > maxSpeed { v.dx *= maxSpeed / n; v.dy *= maxSpeed / n }; return v
    }
    enum Event { case fly, bounce, land }
    static func step(_ p: inout CGPoint, _ v: inout CGVector, dt: CGFloat, minX: CGFloat, maxX: CGFloat, maxY: CGFloat, floor: CGFloat) -> Event {
        v.dy -= g * dt; p.x += v.dx * dt; p.y += v.dy * dt
        if p.x < minX { p.x = minX; v.dx = abs(v.dx) * restitution } else if p.x > maxX { p.x = maxX; v.dx = -abs(v.dx) * restitution }
        if p.y > maxY { p.y = maxY; v.dy = -abs(v.dy) * restitution }
        guard p.y <= floor else { return .fly }
        p.y = floor; if abs(v.dy) > landSpeed || abs(v.dx) > landSpeed { v.dy = abs(v.dy) * restitution; v.dx *= friction; return .bounce }
        v = .zero; return .land
    }
}
