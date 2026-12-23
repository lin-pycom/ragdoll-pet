import AppKit
import Metal
import QuartzCore
import SceneKit

typealias V3 = SIMD3<Float>

/// 猫高可以调的范围（点）。再大也不超过屏幕的六成
@MainActor enum CatSize {
    static let range: ClosedRange<CGFloat> = 80...500
    static func fit(_ v: CGFloat) -> CGFloat { min(max(v, range.lowerBound), min(range.upperBound, (NSScreen.main?.visibleFrame.height ?? 900) * 0.6)) }
}

/// 一只猫、一份模型，可以画到好几个图层上（桌面一处，面板里一处），每处自己的朝向
@MainActor final class Stage {
    static let half = 1.06, mid = 0.60, tilt = 6.0 * .pi / 180      // 画面半高（猫高约 1）、画面中心高度、镜头俯角
    let device = MTLCreateSystemDefaultDevice()!, queue: MTLCommandQueue, renderer: SCNRenderer, cat: CatModel, rig: CatRig
    private let scene = SCNScene(), holder = SCNNode(), cam = SCNNode(); private var targets: [ObjectIdentifier: (MTLTexture, MTLTexture)] = [:]
    private var drawing: Set<ObjectIdentifier> = []; var skipped = 0
    private struct Bones: Decodable { struct B: Decodable { let name: String, pos: [Float] }; let bones: [B], tip: [Float] }
    private let joints: [String: (Int, V3)], tip: V3
    init(_ dir: URL) {
        queue = device.makeCommandQueue()!; cat = autoreleasepool { CatModel(dir) }; renderer = SCNRenderer(device: device, options: nil)
        rig = autoreleasepool { [cat, device, queue] in CatRig(dir, cat, device: device, queue: queue) }
        let j = try! JSONDecoder().decode(Bones.self, from: Data(contentsOf: dir.appending(path: "rig.json")))
        joints = Dictionary(uniqueKeysWithValues: j.bones.enumerated().map { ($1.name, ($0, V3($1.pos[0], $1.pos[1], $1.pos[2]))) }); tip = V3(j.tip[0], j.tip[1], j.tip[2])
        scene.background.contents = NSColor.clear; holder.addChildNode(cat.root); scene.rootNode.addChildNode(holder); scene.rootNode.addChildNode(cam)
        cam.camera = SCNCamera(); cam.camera!.usesOrthographicProjection = true; cam.camera!.orthographicScale = Self.half; cam.camera!.zNear = 1; cam.camera!.zFar = 12
        cam.position = SCNVector3(0, Self.mid + sin(Self.tilt) * 5, cos(Self.tilt) * 5); cam.look(at: SCNVector3(0, Self.mid, 0), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        renderer.scene = scene; renderer.pointOfView = cam
    }
    /// 猫在世界里的摆放：先转身，再绕后颈晃
    static func place(yaw: Float, swing: Float) -> simd_float4x4 {
        func t(_ v: V3) -> simd_float4x4 { var m = matrix_identity_float4x4; m.columns.3 = SIMD4(v, 1); return m }
        let n = V3(0, 0.98, 0); return t(n) * simd_float4x4(simd_quatf(angle: swing, axis: V3(0, 0, 1))) * t(-n) * simd_float4x4(simd_quatf(angle: yaw, axis: V3(0, 1, 0)))
    }
    /// 关节现在在画面上的位置，单位是猫高，原点是脚下正中
    func point(_ bone: String, _ m: simd_float4x4) -> SIMD2<Float> { let j = joints[bone]!; return project(m * rig.matrices[j.0] * SIMD4(j.1, 1)) }
    private func project(_ p: SIMD4<Float>) -> SIMD2<Float> { SIMD2(p.x, p.y * Float(cos(Self.tilt)) - p.z * Float(sin(Self.tilt))) }
    /// 点有没有落在猫身上：身体用几段粗胶囊近似
    func hit(_ q: SIMD2<Float>, _ m: simd_float4x4) -> String? {
        func near(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ r: Float) -> Bool { let d = b - a, k = max(0, min(1, simd_dot(q - a, d) / max(simd_length_squared(d), 1e-6))); return simd_distance(q, a + d * k) < r }
        func P(_ n: String) -> SIMD2<Float> { point(n, m) }
        if near(P("head") + SIMD2(0, 0.06), P("head") + SIMD2(0, 0.12), 0.21) { return "head" }
        if near(P("pelvis"), P("chest"), 0.24) { return "body" }
        for s in ["L", "R"] { if near(P("arm" + s), P("hand" + s), 0.08) || near(P("shin" + s), P("foot" + s), 0.08) { return "leg" } }
        let e = project(m * rig.matrices[joints["tail6"]!.0] * SIMD4(tip, 1)); for i in 1..<6 where near(P("tail\(i)"), P("tail\(i + 1)"), 0.09) { return "tail" }
        return near(P("tail6"), e, 0.09) ? "tail" : nil
    }
    func pass(_ w: Int, _ h: Int, _ key: AnyObject, _ out: MTLTexture) -> MTLRenderPassDescriptor {
        let k = ObjectIdentifier(key); if targets[k]?.0.width != w || targets[k]?.0.height != h {
            func make(_ f: MTLPixelFormat) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false); d.textureType = .type2DMultisample; d.sampleCount = 4; d.usage = .renderTarget; d.storageMode = .private; return device.makeTexture(descriptor: d)! }
            targets[k] = (make(.bgra8Unorm), make(.depth32Float)) }
        let p = MTLRenderPassDescriptor(), t = targets[k]!; p.colorAttachments[0].texture = t.0; p.colorAttachments[0].resolveTexture = out; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].storeAction = .multisampleResolve; p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        p.depthAttachment.texture = t.1; p.depthAttachment.loadAction = .clear; p.depthAttachment.storeAction = .dontCare; p.depthAttachment.clearDepth = 1; return p
    }
    func draw(_ layer: CAMetalLayer, _ m: simd_float4x4) {
        let w = Int(layer.drawableSize.width), h = Int(layer.drawableSize.height); let k = ObjectIdentifier(layer); guard w > 0, h > 0, !drawing.contains(k), let d = layer.nextDrawable(), let cb = queue.makeCommandBuffer() else { skipped += 1; return }      // 上一帧还没画完就跳过，不让主线程等
        drawing.insert(k); cb.addCompletedHandler { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { _ = self?.drawing.remove(k) } } }
        encode(cb, pass(w, h, layer, d.texture), w, h, m); cb.present(d); cb.commit()
    }
    private func encode(_ cb: MTLCommandBuffer, _ p: MTLRenderPassDescriptor, _ w: Int, _ h: Int, _ m: simd_float4x4) {
        holder.simdTransform = m; SCNTransaction.flush(); renderer.render(atTime: CACurrentMediaTime(), viewport: CGRect(x: 0, y: 0, width: w, height: h), commandBuffer: cb, passDescriptor: p)
    }
    func forget(_ layer: CAMetalLayer) { targets[ObjectIdentifier(layer)] = nil }
    /// 存一张当前画面，自测用
    func snapshot(_ m: simd_float4x4, _ px: Int, _ to: URL) {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: px, height: px, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
        let t = device.makeTexture(descriptor: d)!, cb = queue.makeCommandBuffer()!, key = NSObject(); encode(cb, pass(px, px, key, t), px, px, m); cb.commit(); cb.waitUntilCompleted(); targets[ObjectIdentifier(key)] = nil
        var b = [UInt8](repeating: 0, count: px * px * 4); t.getBytes(&b, bytesPerRow: px * 4, from: MTLRegionMake2D(0, 0, px, px), mipmapLevel: 0)
        let c = CGContext(data: &b, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        try? NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])?.write(to: to)
    }
}

/// 透明的 Metal 图层视图
class CatLayerView: NSView {
    let metal = CAMetalLayer()
    init(_ d: MTLDevice, _ side: CGFloat) { super.init(frame: .init(x: 0, y: 0, width: side, height: side)); wantsLayer = true; metal.device = d; metal.pixelFormat = .bgra8Unorm; metal.isOpaque = false; metal.backgroundColor = .clear; metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB); metal.maximumDrawableCount = 3; metal.allowsNextDrawableTimeout = true; layer!.addSublayer(metal); fit() }
    required init?(coder: NSCoder) { fatalError() }
    func fit() { let s = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2; CATransaction.begin(); CATransaction.setDisableActions(true); metal.frame = bounds; metal.contentsScale = s; metal.drawableSize = CGSize(width: bounds.width * s, height: bounds.height * s); CATransaction.commit() }
    override func setFrameSize(_ n: NSSize) { super.setFrameSize(n); fit() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); fit() }
}
