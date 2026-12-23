import AppKit
import Metal
import SceneKit

private typealias F3 = SIMD3<Float>
private func clamp01(_ t: Float) -> Float { min(max(t, 0), 1) }
private func ss(_ t: Float) -> Float { let t = clamp01(t); return t * t * (3 - 2 * t) }
private func ss(_ a: Float, _ b: Float, _ t: Float) -> Float { ss((t - a) / (b - a)) }
private func rad(_ d: Float) -> Float { d * .pi / 180 }
private func quat(_ e: F3) -> simd_quatf { simd_quatf(angle: e.y, axis: F3(0, 1, 0)) * simd_quatf(angle: e.x, axis: F3(1, 0, 0)) * simd_quatf(angle: e.z, axis: F3(0, 0, 1)) }
private func arc(_ a: F3, _ b: F3) -> simd_quatf { let a = simd_normalize(a), b = simd_normalize(b); return simd_dot(a, b) < -0.9999 ? simd_quatf(angle: .pi, axis: F3(1, 0, 0)) : simd_quatf(from: a, to: b) }

/// 布偶猫的骨骼、动作和 GPU 蒙皮。用法：let rig = CatRig(目录, cat); rig.action = .walk; 每帧 rig.update(dt:)
/// 顶点怎么摆由 CatModel 的着色器读 rootTex 决定；这里每帧用计算着色器更新 rootTex，眨眼时再改眼皮附近的顶点
final class CatRig {
    enum Action: String, CaseIterable { case idle, walk, run, sit, lie, sleep, lifted, stretch, groom, paw }

    // MARK: 对外接口
    var action: Action = .idle { didSet { if action != oldValue { from = shown; fade = 0; fadeLen = Self.slow(action) || Self.slow(oldValue) ? 0.55 : 0.4; time = 0 } } }
    /// 0 睁眼，1 闭眼。睡觉、眨眼时会自动合上；这里是外部额外叠加的量
    var blink: Float = 0
    /// 当前实际的闭眼程度（外部 blink、自动眨眼、睡觉三者取最大）
    private(set) var lid: Float = 0
    /// 走和跑时地面向后退的速度（模型单位/秒，猫高约 1）。窗口按它移动，脚就不打滑
    var groundSpeed: Float { let g = Self.gait(action); return g.map { $0.stride / ($0.duty * $0.period) } ?? 0 }
    /// 毛的比例 0.1...1：小尺寸显示时调低省 GPU，剩下的毛自动加粗补密度
    var hairDensity: Float = 1 { didSet { applyDensity() } }
    /// 一个循环多少秒（出图用）
    static func loop(_ a: Action) -> Float { gait(a)?.period ?? [.idle: 6, .sit: 6, .lie: 6, .sleep: 5, .lifted: 2.4, .stretch: 4.5, .groom: 2.4, .paw: 2.4][a] ?? 4 }
    /// 让头和眼看向某个方向（模型坐标，+z 朝前，+y 向上，+x 是猫的左边）；nil 表示不看
    func look(at dir: SIMD3<Float>?) { if let d = dir, simd_length(d) > 1e-4 { let n = simd_normalize(d); lookTo = SIMD2(atan2(n.x, n.z), asin(n.y)) } else { lookTo = nil } }
    /// 头骨节点：眼球、胡须挂在下面，别的头部附件也可以挂（用模型坐标）
    let headNode = SCNNode()
    private let tongue = SCNNode()

    /// 当前每根骨头的矩阵（模型坐标，从静止姿势到当前姿势），检查用
    private(set) var matrices: [simd_float4x4] = []

    // MARK: 骨骼
    private struct Rig: Decodable { struct Bone: Decodable { let name: String, parent: Int, pos: [Float] }; let verts: Int, hairs: Int, stride: Int, bones: [Bone], ball: [String: [Float]], tip: [Float] }
    private let cat: CatModel, J: [F3], parent: [Int], id: [String: Int], nb: Int, ball: [F3], legs: [[Int]], tail: [Int], tailDir: [F3], tailRest: [SIMD2<Float>]
    private let kernel: MTLComputePipelineState, queue: MTLCommandQueue, ownQueue: Bool, rootBuf: MTLBuffer, roots: Int, rootFile: Mapped
    private var blinkKernel: MTLComputePipelineState?, blinkRec: [MTLBuffer] = [], blinkNow: Float = 0, eyeRest: [F3] = []

    /// 一个姿势的全部参数，可以整体线性混合
    private struct Pose {
        var r: [F3], o: [F3], s: [F3]                      // 每根骨头的转角（弧度，x 低头为正、y 左转、z 侧倾）、位移、缩放
        var tail: [SIMD2<Float>]                           // 尾巴 6 段各自的朝向（水平角：0 朝后，正数绕向 -x；仰角）
        var foot: [F3], heel: [Float], toe: [Float], yaw: [Float], out: [Float], own: [Float]   // 左前、右前、左后、右后：落点、抬跟、翘趾、外八、膝盖外张、是否跟着身体
        var floor: Float = 0.0, hang: Float = 0, lid: Float = 0, look: Float = 1, tongue: Float = 0
        mutating func mix(_ b: Pose, _ t: Float) {
            func m<T: SIMD>(_ a: inout [T], _ b: [T]) where T.Scalar == Float { for i in a.indices { a[i] += (b[i] - a[i]) * T(repeating: t) } }
            func f(_ a: inout [Float], _ b: [Float]) { for i in a.indices { a[i] += (b[i] - a[i]) * t } }
            m(&r, b.r); m(&o, b.o); m(&s, b.s); m(&tail, b.tail); m(&foot, b.foot); f(&heel, b.heel); f(&toe, b.toe); f(&yaw, b.yaw); f(&out, b.out); f(&own, b.own)
            floor += (b.floor - floor) * t; hang += (b.hang - hang) * t; lid += (b.lid - lid) * t; look += (b.look - look) * t; tongue += (b.tongue - tongue) * t
        }
    }
    private var rest: Pose, shown: Pose, from: Pose, fade: Float = 1, fadeLen: Float = 0.4, time: Float = 0, clock: Float = 0
    private var lookTo: SIMD2<Float>?, lookNow = SIMD2<Float>(0, 0), lookVel = SIMD2<Float>(0, 0)
    private static func slow(_ a: Action) -> Bool { a == .sit || a == .lie || a == .sleep }

    /// queue 传渲染器自己的 commandQueue（SCNView / SCNRenderer 都有），GPU 上按先后排队，不用等；不传就自建一条并等它算完
    init(_ dir: URL, _ cat: CatModel, device: MTLDevice = MTLCreateSystemDefaultDevice()!, queue: MTLCommandQueue? = nil) {
        self.cat = cat
        let g = try! JSONDecoder().decode(Rig.self, from: Data(contentsOf: dir.appending(path: "rig.json"))), w = Mapped(dir.appending(path: "rig.bin"))!
        nb = g.bones.count; J = g.bones.map { F3($0.pos[0], $0.pos[1], $0.pos[2]) }; parent = g.bones.map(\.parent)
        let ids = Dictionary(uniqueKeysWithValues: g.bones.enumerated().map { ($1.name, $0) }); id = ids
        legs = ["L", "R"].map { s in ["scap", "arm", "fore", "hand"].map { ids[$0 + s]! } } + ["L", "R"].map { s in ["thigh", "shin", "meta", "foot"].map { ids[$0 + s]! } }
        ball = ["handL", "handR", "footL", "footR"].map { let p = g.ball[$0]!; return F3(p[0], p[1], p[2]) }
        tail = (1...6).map { ids["tail\($0)"]! }
        var td: [F3] = []; for i in 0..<6 { td.append(simd_normalize((i < 5 ? J[tail[i + 1]] : F3(g.tip[0], g.tip[1], g.tip[2])) - J[tail[i]])) }; tailDir = td
        tailRest = td.map { SIMD2(atan2(-$0.x, -$0.z), asin($0.y)) }
        rest = Pose(r: Array(repeating: .zero, count: nb), o: Array(repeating: .zero, count: nb), s: Array(repeating: .one, count: nb), tail: [(-6, -38), (-10, -52), (-12, -46), (-12, -22), (-10, 12), (-6, 38)].map { SIMD2(rad($0.0), rad($0.1)) }, foot: ball, heel: [0, 0, 0, 0], toe: [0, 0, 0, 0], yaw: [0, 0, 0, 0], out: [0, 0, 0, 0], own: [0, 0, 0, 0])
        shown = rest; from = rest
        precondition(w.raw.count == (cat.verts + cat.hairs) * 56 && g.verts == cat.verts, "rig.bin 和 ragdoll.bin 不是同一次生成的"); roots = g.verts + g.hairs
        rootFile = w; rootBuf = device.makeBuffer(bytesNoCopy: UnsafeMutableRawPointer(mutating: w.raw.baseAddress!), length: w.mapped, options: .storageModeShared, deallocator: nil)!      // 直接用文件映射，不复制
        let lib = try! device.makeLibrary(source: Self.kernelSource, options: nil); kernel = try! device.makeComputePipelineState(function: lib.makeFunction(name: "skinRoots")!)
        ownQueue = queue == nil; self.queue = queue ?? device.makeCommandQueue()!
        // 皮肤是第 1 个子节点，毛是第 2 个；其余（眼球、胡须、眼皮……）都跟头骨
        let kids = cat.root.childNodes
        cat.root.addChildNode(headNode); for k in kids.dropFirst(2) { headNode.addChildNode(k) }; eyeRest = cat.eyes.map(\.simdEulerAngles)
        flatten(); loadBlink(dir, lib)
        // 舌头：只在舔爪时伸出来
        let ts = SCNSphere(radius: 1); ts.segmentCount = 32; ts.materials = [CatModel.mat(CatModel.light + "\n#pragma body\nfloat3 V=normalize(_surface.view), N=normalize(_surface.normal); _surface.diffuse=float4(lit(float3(0.86,0.50,0.50),N,V,0.92),1.0);")]
        tongue.geometry = ts; tongue.isHidden = true; headNode.addChildNode(tongue)
        update(dt: 0)
    }

    // MARK: GPU 蒙皮
    /// 每帧先跑一个很小的计算着色器：给每个皮肤点、每根毛根算出“位置 + 拉伸倍数”和旋转四元数，写进两张纹理，顶点着色器只读这两个像素
    private static let kernelSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct Root { packed_float3 p; uchar4 i; ushort4 w; packed_half3 g[4]; short4 n; };
    static float4 quatOf(float3x3 m){ float t=m[0][0]+m[1][1]+m[2][2]; float4 q;
        if(t>0){ float s=sqrt(t+1)*2; q=float4((m[1][2]-m[2][1])/s,(m[2][0]-m[0][2])/s,(m[0][1]-m[1][0])/s,s/4); }
        else if(m[0][0]>m[1][1]&&m[0][0]>m[2][2]){ float s=sqrt(max(1+m[0][0]-m[1][1]-m[2][2],1e-9))*2; q=float4(s/4,(m[1][0]+m[0][1])/s,(m[2][0]+m[0][2])/s,(m[1][2]-m[2][1])/s); }
        else if(m[1][1]>m[2][2]){ float s=sqrt(max(1+m[1][1]-m[0][0]-m[2][2],1e-9))*2; q=float4((m[1][0]+m[0][1])/s,s/4,(m[2][1]+m[1][2])/s,(m[2][0]-m[0][2])/s); }
        else { float s=sqrt(max(1+m[2][2]-m[0][0]-m[1][1],1e-9))*2; q=float4((m[2][0]+m[0][2])/s,(m[2][1]+m[1][2])/s,s/4,(m[0][1]-m[1][0])/s); }
        return normalize(q); }
    kernel void skinRoots(device const Root* R [[buffer(0)]], constant float4x4* B [[buffer(1)]], constant uint& n [[buffer(2)]], texture2d<float,access::write> o [[texture(0)]], texture2d<float,access::write> o1 [[texture(1)]], uint k [[thread_position_in_grid]]){
        if(k>=n) return; Root r=R[k]; float4 w=float4(r.w); w/=(w.x+w.y+w.z+w.w); float3 p=r.p, n0=normalize(float3(r.n.xyz)); float3 a=normalize(cross(n0,abs(n0.y)<0.9?float3(0,1,0):float3(1,0,0))), b=cross(n0,a);
        float3 q=0, Fa=0, Fb=0, Fn=0; float3x3 L=float3x3(0); float3 pos[4];
        for(int i=0;i<4;i++){ float4x4 M=B[r.i[i]]; pos[i]=(M*float4(p,1)).xyz; q+=w[i]*pos[i]; L+=w[i]*float3x3(M[0].xyz,M[1].xyz,M[2].xyz); }
        Fa=L*a; Fb=L*b; Fn=normalize(cross(Fa,Fb)); for(int i=0;i<4;i++){ float3 g=float3(half3(r.g[i])); float3 d=pos[i]-q; Fa+=dot(g,a)*d; Fb+=dot(g,b)*d; }
        float3 cr=cross(Fa,Fb); float ar=length(cr); float3 N=normalize(cr/max(ar,0.15)+0.30*Fn); float3 A=Fa-N*dot(Fa,N), C=Fb-N*dot(Fb,N); A/=max(length(A),1e-4); C/=max(length(C),1e-4);
        float3 X=normalize(A+cross(C,N)+1e-5), Y=cross(N,X); float3x3 m=float3x3(X,Y,N)*transpose(float3x3(a,b,n0));
        uint2 at=uint2(k&1023u,k>>10); o.write(float4(q,clamp(sqrt(ar),0.35,1.7)),at); o1.write(quatOf(m),at); }
    // 眨眼：只改眼皮周围的顶点。位置=原位置+t*d+4t(1-t)*m
    struct Lid { uint i, h; float w, f; packed_half3 p, d, m, n, dn, t0, t1; };
    static float2 oct(float3 v){ v/=abs(v.x)+abs(v.y)+abs(v.z)+1e-9; float2 e=v.z<0.0?(1.0-abs(v.yx))*float2(v.x<0.0?-1.0:1.0,v.y<0.0?-1.0:1.0):v.xy; return e*0.5+0.5; }
    kernel void blinkVerts(device const Lid* L [[buffer(0)]], device uchar* v [[buffer(1)]], constant float& t [[buffer(2)]], constant uint& hair [[buffer(3)]], texture2d<float,access::write> o2 [[texture(0)]], uint k [[thread_position_in_grid]]){
        Lid a=L[k]; float3 p=float3(a.p)+t*float3(a.d)+4.0*t*(1.0-t)*float3(a.m), n=normalize(float3(a.n)+t*float3(a.dn));
        if(hair==0u){ device uchar* o=v+ulong(a.i)*28; *(device packed_float3*)o=p; *(device short4*)(o+12)=short4(short3(n*32767.0),0); return; }
        float3 g=normalize(mix(float3(a.t0),float3(a.t1),t)+1e-6); for(uint s=0;s<2;s++){ device uchar* o=v+ulong(a.i+s)*12; *(device packed_half3*)o=packed_half3(half3(p)); *(device packed_uchar2*)(o+6)=packed_uchar2(uchar2(oct(g)*255.0+0.5)); }
        if(a.h!=0xffffffffu) o2.write(float4(oct(n),a.w,a.f),uint2((a.h&1023u)*2u+1u,a.h>>10)); }
    """
    /// 第 h 根毛长在哪个朝向的皮肤上：压成 8+8 位
    private func face(_ h: Int) -> UInt16 { let q = (rootFile.raw.baseAddress! + (cat.verts + h) * 56 + 48).assumingMemoryBound(to: Int16.self), o = CatModel.oct(F3(Float(q[0]), Float(q[1]), Float(q[2]))) * 255 + 0.5; return max(1, UInt16(o.x) << 8 | UInt16(o.y)) }
    /// 后颈的长毛离皮肤太远的压低一点，低头时轮廓不炸刺（压多少写在 rig.bin 每条的最后一个数）
    /// 顺便把皮肤朝向填进 hairTex
    private func flatten() {
        let rg = rootFile.raw.baseAddress! + cat.verts * 56, out = cat.hairBuf.contents(), st = CatModel.hairStride, n = cat.hairs, fi = cat.first
        let tex = cat.hairTex; DispatchQueue.concurrentPerform(iterations: tex.height) { y in withUnsafeTemporaryAllocation(of: SIMD4<UInt16>.self, capacity: 2048) { r in let at = MTLRegionMake2D(0, y, 2048, 1)
            tex.getBytes(r.baseAddress!, bytesPerRow: 2048 * 8, from: at, mipmapLevel: 0); for h in (y * 1024)..<min(n, y * 1024 + 1024) { r[(h & 1023) * 2 + 1].w = face(h) }; tex.replace(region: at, mipmapLevel: 0, withBytes: r.baseAddress!, bytesPerRow: 2048 * 8) } }
        DispatchQueue.concurrentPerform(iterations: 8) { c in for h in (n * c / 8)..<(n * (c + 1) / 8) { let q = (rg + h * 56 + 48).assumingMemoryBound(to: Int16.self); guard q[3] > 0 else { continue }
            let nn = F3(Float(q[0]), Float(q[1]), Float(q[2])) / 32767, k = Float(q[3]) / 32767
            for i in stride(from: Int(fi[h]), to: Int(fi[h + 1]), by: 2) { let t = (out + i * st).assumingMemoryBound(to: Float16.self); var v = F3(Float(t[0]), Float(t[1]), Float(t[2])); let e = simd_dot(v, nn) - 0.012; guard e > 0 else { continue }; v -= nn * (e * k)
                for o in [0, st / 2] { t[o] = Float16(v.x); t[o + 1] = Float16(v.y); t[o + 2] = Float16(v.z) } } } }
    }
    /// 读 out/blink.bin（格式见 README），整理成逐点的记录（毛的每一节左右两个点共用一条）；没有这个文件就不眨眼
    private func loadBlink(_ dir: URL, _ lib: MTLLibrary) {
        guard let d = Mapped(dir.appending(path: "blink.bin")), d.raw.count >= 8 else { return }
        let U = d.raw.bindMemory(to: UInt32.self), f = d.raw.bindMemory(to: Float.self), ns = Int(U[0]), nh = Int(U[1]), size = 60; func v(_ o: Int) -> F3 { F3(f[o], f[o + 2], -f[o + 1]) }
        guard d.raw.count == 8 + ns * 40 + nh * 160  else { print("error: blink.bin 长度不对"); return }
        let file = Mapped(dir.appending(path: "ragdoll.bin"))!, bf = file.raw.bindMemory(to: Float.self), h0 = bf.count - cat.hairs * 26
        var at = 0; let nr = (0..<nh).reduce(0) { $0 + cat.rings(Int(U[2 + ns * 10 + $1 * 40])).count }, rec = [ns, nr].map { cat.device.makeBuffer(length: max($0, 1) * size, options: .storageModeShared)! }
        func put(_ g: Int, _ k: Int, _ i: Int, _ q: [F3], _ h: UInt32 = .max, _ wd: Float = 0, _ fc: Float = 0) { let p = rec[g].contents() + k * size; p.storeBytes(of: UInt32(i), as: UInt32.self); (p + 4).storeBytes(of: h, as: UInt32.self); (p + 8).storeBytes(of: wd, as: Float.self); (p + 12).storeBytes(of: fc, as: Float.self); let w = (p + 16).assumingMemoryBound(to: Float16.self); for (c, x) in q.enumerated() { w[c * 3] = Float16(x.x); w[c * 3 + 1] = Float16(x.y); w[c * 3 + 2] = Float16(x.z) } }
        for k in 0..<ns { let o = 2 + k * 10, i = Int(U[o]); put(0, k, i, [.zero, v(o + 1), v(o + 4), F3(bf[i * 9 + 3], bf[i * 9 + 5], -bf[i * 9 + 4]), v(o + 7), .zero, .zero]) }
        for k in 0..<nh { let o = 2 + ns * 10 + k * 40, h = Int(U[o]), b = h0 + h * 26; func P(_ i: Int) -> F3 { F3(bf[b + i * 3], bf[b + i * 3 + 2], -bf[b + i * 3 + 1]) }; let nn = F3(bf[b + 18], bf[b + 20], -bf[b + 19])
            func T(_ q: Int, _ t: Float) -> F3 { let a = min(q + 1, 5), c = max(q - 1, 0), e = P(a) + v(o + 1 + a * 3) * t - P(c) - v(o + 1 + c * 3) * t; return e / max(simd_length(e), 1e-6) }
            for (c, q) in cat.rings(h).enumerated() { put(1, at, Int(cat.first[h]) + c * 2, [P(q) - P(0), v(o + 1 + q * 3), v(o + 19 + q * 3), nn, v(o + 37), T(q, 0), T(q, 1)], c == 0 ? UInt32(h) : .max, bf[b + 24] / CatModel.hairWidth, Float(face(h)) / 65535); at += 1 } }
        blinkRec = rec; blinkKernel = try! cat.device.makeComputePipelineState(function: lib.makeFunction(name: "blinkVerts")!)
    }
    private func applyDensity() {
        let e = cat.hairElement, f = min(max(hairDensity, 0.1), 1), b = cat.batch; e.primitiveRange = f > 0.999 ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: b[max(0, Int(Float(b.count) * f) - 1)] - 3); cat.hairMat.setValue(NSNumber(value: pow(f, -0.75)), forKey: "hairWide") }

    // MARK: 每帧
    func update(dt: Float) {
        clock += dt; time += dt; fade = min(1, fade + dt / fadeLen)
        var p = pose(action, time); if fade < 1 { var a = from; a.mix(p, ss(fade)); p = a }; shown = p
        // 看向：弹簧平滑，脖子和头分担，剩下的交给眼睛
        let want = lookTo.map { SIMD2(max(-1.15, min(1.15, $0.x)), max(-0.6, min(0.6, $0.y))) } ?? .zero, k: Float = 9, h = min(dt, 0.05)
        lookVel += ((want - lookNow) * k * k - lookVel * 2 * k) * h; lookNow += lookVel * h
        let hd = SIMD2(max(-0.85, min(0.85, lookNow.x * 0.8)), lookNow.y * 0.75) * p.look, eye = (want * p.look - hd)
        p.r[id["neck"]!] += F3(-hd.y * 0.35, hd.x * 0.35, 0); p.r[id["head"]!] += F3(-hd.y * 0.65, hd.x * 0.65, -hd.x * 0.10)
        // 自动眨眼
        let b = clock.truncatingRemainder(dividingBy: 4.7), auto: Float = action == .sleep ? 0 : max(0, 1 - abs(b - 4.5) / 0.09); lid = clamp01(max(blink, p.lid, auto))
        for (i, e) in cat.eyes.enumerated() { e.simdEulerAngles = eyeRest[i] + F3(-max(-0.22, min(0.22, eye.y)), max(-0.32, min(0.32, eye.x)), 0) }
        let k2 = p.tongue; tongue.isHidden = k2 < 0.02; tongue.simdScale = F3(0.0125, 0.0045, 0.008 + 0.020 * k2); tongue.simdEulerAngles = F3(rad(14), 0, 0); tongue.simdPosition = F3(0, 0.7065 - 0.002 * k2, 0.752 + 0.014 * k2)
        solve(p)
    }

    /// 正向运动学 + 四条腿的两段反向运动学，算出每根骨头的矩阵送进纹理
    private func solve(_ p: Pose) {
        var R = [simd_quatf](repeating: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), count: nb), P = J, M = [simd_float4x4](repeating: matrix_identity_float4x4, count: nb)
        func put(_ b: Int, _ s: simd_float3x3) { let m = simd_float3x3(R[b]) * s, t = P[b] - m * J[b]; M[b] = simd_float4x4(SIMD4(m.columns.0, 0), SIMD4(m.columns.1, 0), SIMD4(m.columns.2, 0), SIMD4(t, 1)) }
        func diag(_ v: F3) -> simd_float3x3 { simd_float3x3(diagonal: v) }
        let leg = Set(legs.flatMap { $0.dropFirst(0) }), tl = Set(tail), scaps = Set([legs[0][0], legs[1][0]])
        for pass in 0..<(p.hang > 0.001 ? 2 : 1) {
            let lift = pass == 0 ? F3.zero : (F3(0, 0.98, 0.10) - P[id["neck"]!]) * p.hang
            for b in 0..<nb where !tl.contains(b) && (!leg.contains(b) || scaps.contains(b)) {
                if parent[b] < 0 { P[b] = J[b] + p.o[b] + lift; R[b] = quat(p.r[b]) } else { let a = parent[b]; P[b] = P[a] + R[a].act(p.s[a] * (J[b] - J[a]) + p.o[b]); R[b] = simd_normalize(R[a] * quat(p.r[b])) }
                put(b, diag(p.s[b])) }
        }
        // 尾巴：每段给定朝向，从骨盆开始逐段最小扭转
        let pv = id["pelvis"]!, hv = quat(F3(0, p.r[0].y, 0)); var q = R[pv]
        for (i, b) in tail.enumerated() { let a = parent[b], y = p.tail[i].x, e = p.tail[i].y, d = hv.act(F3(-sin(y) * cos(e), sin(e), -cos(y) * cos(e)))
            P[b] = P[a] + (i == 0 ? R[a].act(p.s[a] * (J[b] - J[a]) + p.o[b]) : R[a].act(p.s[a] * (J[b] - J[a]))); q = simd_normalize(arc(q.act(tailDir[i]), d) * q); R[b] = q; put(b, diag(p.s[b])) }
        // 四条腿
        for i in 0..<4 { let L = legs[i], front = i < 2, body = front ? id["chest"]! : pv, sd: Float = i % 2 == 0 ? 1 : -1, own = p.own[i]
            let bw = simd_mix(p.foot[i], (M[body] * SIMD4(p.foot[i], 1)).xyz, F3(repeating: own)), base = simd_slerp(hv, R[body], own) * simd_quatf(angle: p.yaw[i] * sd, axis: F3(0, 1, 0))
            let up = L[front ? 1 : 0], mid = L[front ? 2 : 1], end = L[front ? 3 : 2]
            R[end] = base * simd_quatf(angle: p.heel[i], axis: F3(1, 0, 0))
            if front { P[end] = bw + R[end].act(J[end] - ball[i]) } else { let f = L[3], c = J[f] - ball[i]; P[f] = bw + base.act(c); R[f] = base * simd_quatf(angle: p.toe[i], axis: F3(1, 0, 0)); put(f, diag(p.s[f])); P[end] = P[f] + R[end].act(J[end] - J[f]) }
            put(end, diag(p.s[end]))
            let A = P[parent[up]] + R[parent[up]].act(p.s[parent[up]] * (J[up] - J[parent[up]]) + p.o[up]), d0 = J[mid] - J[up], d1 = J[end] - J[mid], W = P[end]
            var a = simd_length(d0), c = simd_length(d1); let v = W - A, d = max(simd_length(v), 0.02), k = max(1, d / ((a + c) * 0.99)); a *= k; c *= k
            let n = v / d, dd = max(d, abs(a - c) * 1.02), x = (a * a - c * c + dd * dd) / (2 * dd), hgt = sqrt(max(0, a * a - x * x))
            var pole = base.act(front ? F3(sd * 0.25 + sd * p.out[i], 0, -1) : F3(sd * (0.30 + p.out[i]), 0.15, 1)); pole = simd_normalize(pole - n * simd_dot(pole, n)); let E = A + n * x + pole * hgt
            P[up] = A; P[mid] = E
            for (b, r0, nw) in [(up, d0, E - A), (mid, d1, W - E)] { let u = simd_normalize(r0); R[b] = arc(base.act(u), nw) * base; put(b, diag(p.s[b]) + (k - 1) * simd_float3x3(u * u.x, u * u.y, u * u.z)) }
        }
        matrices = M; headNode.simdTransform = M[id["head"]!]
        let cb = queue.makeCommandBuffer()!, e = cb.makeComputeCommandEncoder()!; var count = UInt32(roots)
        e.setComputePipelineState(kernel); e.setBuffer(rootBuf, offset: 0, index: 0); M.withUnsafeBytes { e.setBytes($0.baseAddress!, length: $0.count, index: 1) }; e.setBytes(&count, length: 4, index: 2); e.setTexture(cat.rootTex, index: 0); e.setTexture(cat.turnTex, index: 1)
        e.dispatchThreads(MTLSize(width: roots, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: kernel.threadExecutionWidth, height: 1, depth: 1)); 
        if let k = blinkKernel, abs(lid - blinkNow) > 0.002 || (lid == 0 && blinkNow != 0) { blinkNow = lid; e.setComputePipelineState(k)     // 眼皮没动就不跑
            for g in 0..<2 { var hair = UInt32(g); e.setBuffer(blinkRec[g], offset: 0, index: 0); e.setBuffer(g == 0 ? cat.skinBuf : cat.hairBuf, offset: 0, index: 1); e.setBytes(&blinkNow, length: 4, index: 2); e.setBytes(&hair, length: 4, index: 3); e.setTexture(cat.hairTex, index: 0)
                e.dispatchThreads(MTLSize(width: blinkRec[g].length / 60, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: k.threadExecutionWidth, height: 1, depth: 1)) } }
        e.endEncoding(); cb.commit(); if ownQueue { cb.waitUntilCompleted() }
        for m in [cat.skinMat, cat.hairMat] { m.setValue(NSNumber(value: p.hang > 0.5 ? Float(-10) : p.floor), forKey: "floorSoft") }
    }

    // MARK: 动作
    private struct Gait { let period, duty, stride, height: Float; let phase: [Float] }   // phase：左前、右前、左后、右后
    private static func gait(_ a: Action) -> Gait? {
        switch a {
        case .walk: return Gait(period: 1.0, duty: 0.64, stride: 0.25, height: 0.055, phase: [0.25, 0.75, 0, 0.5])      // 左后、左前、右后、右前
        case .run: return Gait(period: 0.52, duty: 0.42, stride: 0.33, height: 0.085, phase: [0.5, 0, 0, 0.5])          // 对角小跑
        default: return nil }
    }
    /// 偶尔来一下的脉冲：每 every 秒一次，持续 len 秒，中间抖 n 下
    private func flick(_ t: Float, _ every: Float, _ at: Float, _ len: Float, _ n: Float) -> Float { let u = (t.truncatingRemainder(dividingBy: every) - at) / len; return u > 0 && u < 1 ? sin(u * .pi) * abs(sin(u * .pi * n)) : 0 }

    private func pose(_ a: Action, _ t: Float) -> Pose {
        var p = rest; let w = 2 * Float.pi
        func rot(_ n: String, _ x: Float, _ y: Float = 0, _ z: Float = 0) { p.r[id[n]!] += F3(rad(x), rad(y), rad(z)) }
        func off(_ n: String, _ x: Float, _ y: Float, _ z: Float) { p.o[id[n]!] += F3(x, y, z) }
        func scl(_ n: String, _ x: Float, _ y: Float, _ z: Float) { p.s[id[n]!] *= F3(x, y, z) }
        func breathe(_ hz: Float, _ amt: Float) { let b = sin(t * w * hz); scl("spine2", 1 + amt * b, 1 + amt * b, 1); scl("spine1", 1 + amt * 0.8 * b, 1 + amt * 0.8 * b, 1); scl("chest", 1 + amt * 0.5 * b, 1 + amt * 0.5 * b, 1) }
        func tailTo(_ v: [(Float, Float)]) { for i in 0..<6 { p.tail[i] = SIMD2(rad(v[i].0), rad(v[i].1)) } }
        func ears(_ s: Float = 0) { let l = flick(t, 6, 1.7 + s, 0.45, 3), r = flick(t, 6, 4.1 + s, 0.4, 2); rot("earL", 0, -22 * l, -14 * l); rot("earR", 0, 22 * r, 14 * r) }
        func swish(_ hz: Float, _ amp: Float) { for i in 0..<6 { p.tail[i].x += rad(amp) * (0.25 + 0.75 * Float(i) / 5) * sin(t * w * hz - Float(i) * 0.65) } }
        switch a {
        case .idle:
            breathe(0.5, 0.010); ears(); swish(1.0 / 3, 13); for i in 2..<6 { p.tail[i].y += rad(5) * sin(t * w / 6 - Float(i) * 0.5) }
            rot("head", 1.5 * sin(t * w / 3), 7 * sin(t * w / 6), 2 * sin(t * w / 6 + 1)); rot("neck", 0, 3 * sin(t * w / 6)); off("pelvis", 0.004 * sin(t * w / 6), 0, 0)
        case .walk, .run:
            let g = Self.gait(a)!, u = t / g.period, run = a == .run
            for i in 0..<4 { let f = (u + g.phase[i]) - floor(u + g.phase[i]), hind = i > 1, D = g.duty; var z: Float, y: Float = 0, h: Float
                if f < D { let s = f / D; z = 0.5 - s; h = (hind ? 38 : 34) * ss(0.72, 1, s) }
                else { let s = (f - D) / (1 - D), m = -(1 - D) / D, s2 = s * s, s3 = s2 * s     // 摆动：离地、落地时的速度和地面一致，所以不打滑
                    z = -0.5 * (2 * s3 - 3 * s2 + 1) + m * (s3 - 2 * s2 + s) + 0.5 * (3 * s2 - 2 * s3) + m * (s3 - s2); y = g.height * pow(sin(.pi * pow(s, 0.8)), 1.3) * (hind ? 0.72 : 1.0)
                    h = (hind ? 38 : 34) * (1 - ss(0.35, 0.85, s)) + (hind ? 8 : 26) * sin(.pi * clamp01(s / 0.8)) - 10 * sin(.pi * ss(0.6, 1, s)) }
                p.foot[i] += F3((i % 2 == 0 ? -1 : 1) * (hind ? 0.030 : 0.020), y, z * g.stride + (hind ? 0.01 : 0)); p.heel[i] = rad(h)
                off(["armL", "armR", "thighL", "thighR"][i], 0, (hind ? 0.80 : 0.45) * (y + max(0, sin(rad(h))) * (hind ? 0.095 : 0.07)), hind ? 0.10 * z * g.stride : 0) }     // 抬腿时大腿根跟着提起来，腿根不挤出褶子
            let c = sin(u * w), c2 = sin(2 * u * w)
            if run { off("pelvis", 0, 0.016 * cos(2 * u * w + 0.6) - 0.004, 0); rot("pelvis", 2.5 * c2); rot("chest", -2.5 * c2); rot("neck", 4); rot("head", -5 + 1.5 * c2) }
            else { off("pelvis", 0.008 * c, 0.006 * cos(2 * u * w - 0.6) - 0.004, 0); rot("neck", 5); rot("head", -4 + 1.2 * c2, 0, 0) }
            let k: Float = run ? 0.7 : 1; rot("pelvis", 0, 3.2 * k * cos(u * w), 3.2 * k * c); rot("spine1", 0, -1.6 * k * cos(u * w), -1.6 * k * c); rot("spine2", 0, -2.4 * k * cos(u * w), -2.4 * k * c); rot("chest", 0, -2.2 * k * cos(u * w), -1.8 * k * cos(u * w)); rot("neck", 0, 1.6 * k * cos(u * w), 1.2 * k * c); rot("head", 0, 1.4 * k * cos(u * w), 1.4 * k * c)
            for i in 0..<2 { let f = (u + g.phase[i]) * w; off(i == 0 ? "scapL" : "scapR", 0, 0.014 * k * cos(f - 0.9), -0.012 * k * cos(f)) }
            tailTo(run ? [(8, -10), (6, 0), (4, 10), (2, 16), (0, 16), (0, 8)] : [(8, 0), (6, 32), (4, 58), (2, 72), (0, 62), (0, 34)]); for i in 0..<6 { p.tail[i].x += rad(run ? 6 : 9) * sin(u * w - Float(i) * 0.55) * Float(i + 2) / 7; p.tail[i].y += rad(4) * c2 }
            ears()
        case .sit:
            sitPose(&p); breathe(0.5, 0.010); ears(); rot("head", 1.2 * sin(t * w / 3), 6 * sin(t * w / 6), 2 * sin(t * w / 6 + 1)); for i in 3..<6 { p.tail[i].x += rad(9) * max(0, sin(t * w / 3 - Float(i) * 0.5)) }
        case .lie, .sleep:
            loafPose(&p, a == .sleep); let s = a == .sleep; breathe(s ? 0.2 : 0.5, s ? 0.022 : 0.011); if s { off("chest", 0, 0.004 * sin(t * w * 0.2), 0) } else { ears(); rot("head", 1.2 * sin(t * w / 3), 6 * sin(t * w / 6), 1.5 * sin(t * w / 6 + 1)) }
        case .lifted:
            liftPose(&p, t); breathe(5 / 2.4, 0.006); ears()
        case .stretch: stretchPose(&p, t)
        case .groom, .paw: pawPose(&p, t, a == .groom)
        }
        return p
    }
    private func add(_ p: inout Pose, _ n: String, _ x: Float, _ y: Float = 0, _ z: Float = 0) { p.r[id[n]!] += F3(rad(x), rad(y), rad(z)) }
    private func move(_ p: inout Pose, _ n: String, _ v: F3) { p.o[id[n]!] += v }

    private func setTail(_ p: inout Pose, _ v: [(Float, Float)], _ big: Float = 1) { for b in tail { p.s[b] = F3(repeating: big) }; for i in 0..<6 { p.tail[i] = SIMD2(rad(v[i].0), rad(v[i].1)) } }
    private func sitPose(_ p: inout Pose) {
        move(&p, "pelvis", F3(0, -0.235, 0.05)); add(&p, "pelvis", -52); add(&p, "spine1", 2); add(&p, "spine2", 8); add(&p, "chest", 16); add(&p, "neck", 24); add(&p, "head", 2)
        p.s[id["spine1"]!] = F3(0.96, 0.92, 0.94); p.s[id["spine2"]!] = F3(0.88, 0.84, 0.95); p.s[id["pelvis"]!].x = 1.07; p.s[id["chest"]!] = F3(0.87, 0.82, 0.76); p.s[id["neck"]!] = F3(0.88, 0.80, 1); move(&p, "neck", F3(0, 0.005, -0.012)); move(&p, "head", F3(0, 0.02, 0.022))
        for i in 0..<2 { let sd: Float = i == 0 ? 1 : -1, th = id[i == 0 ? "thighL" : "thighR"]!; p.foot[i] += F3(-0.022 * sd, 0, -0.10); p.foot[i + 2] += F3(0.010 * sd, 0, 0.185); p.yaw[i + 2] = rad(12); p.out[i + 2] = 0.20; p.o[th] += F3(0.012 * sd, -0.075, 0.035); p.s[th] = F3(0.98, 1.18, 1.12); p.s[id[i == 0 ? "shinL" : "shinR"]!] = F3(1.5, 1.2, 1.4) }
        setTail(&p, [(-28, -38), (-62, -26), (-96, -8), (-126, 0), (-150, 0), (-168, 4)]); p.floor = 0.05
    }
    private func loafPose(_ p: inout Pose, _ sleep: Bool) {
        move(&p, "pelvis", F3(0, -0.215, 0)); p.floor = 0.06; setTail(&p, [(-25, -45), (-58, -32), (-92, -10), (-125, 0), (-152, 0), (-170, 0)])
        for i in 0..<2 { let sd: Float = i == 0 ? 1 : -1; p.foot[i] += F3(-0.03 * sd, 0.0, 0.05); p.foot[i + 2] += F3(0.012 * sd, 0, 0.09); p.s[id[i == 0 ? "thighL" : "thighR"]!] = F3(1.10, 1.05, 1.10) }
        if sleep {      // 身体朝左侧（+x）弯成一团，尾巴从同一侧绕过来，头搁在前爪上
            p.lid = 1; p.look = 0; move(&p, "pelvis", F3(0.03, 0, 0.05)); add(&p, "pelvis", -2, -24); add(&p, "spine1", 3, 15); add(&p, "spine2", 5, 17); add(&p, "chest", 9, 17); add(&p, "neck", 5, 15); add(&p, "head", -7, 14, -9)
            for b in ["pelvis", "spine1", "spine2"] { p.s[id[b]!].z = 0.90 }; move(&p, "head", F3(0, -0.10, 0.02)); move(&p, "neck", F3(0, -0.07, 0))
            p.foot[0] += F3(0.05, 0, 0); p.foot[1] += F3(0.10, 0, 0.03); p.foot[2] += F3(-0.035, 0, -0.03); p.foot[3] += F3(0, 0, -0.03); p.yaw[0] = rad(35); p.yaw[1] = rad(-35)
            setTail(&p, [(-28, -45), (-65, -32), (-102, -10), (-136, 0), (-165, 0), (-188, 0)])
        }
    }
    private func liftPose(_ p: inout Pose, _ t: Float) {
        let s = sin(t * 2 * .pi / 2.4), c = cos(t * 2 * .pi / 2.4); p.hang = 1; p.floor = 0; p.look = 0.6
        add(&p, "root", -62 + 2.5 * s, 0, 3 * c); add(&p, "spine1", 4 + s); add(&p, "pelvis", 6); add(&p, "spine2", 8); add(&p, "chest", 22); add(&p, "neck", 20); add(&p, "head", 0 - 2 * s); p.s[id["chest"]!] = F3(0.92, 0.88, 0.76); p.s[id["neck"]!] = F3(0.92, 0.84, 1); move(&p, "neck", F3(0, 0.01, 0.0)); move(&p, "head", F3(0, 0.02, 0.02))
        for i in 0..<2 { let sd: Float = i == 0 ? 1 : -1; p.own[i] = 1; p.own[i + 2] = 1; p.foot[i] += F3(-0.01 * sd, 0.03, -0.12 + 0.01 * s * sd); p.heel[i] = rad(62); p.foot[i + 2] += F3(-0.02 * sd, 0.0, -0.14 - 0.008 * s * sd); p.heel[i + 2] = rad(50); p.toe[i + 2] = rad(62) }
        let v: [(Float, Float)] = [(6, -58), (6, -72), (4, -78), (2, -74), (0, -62), (0, -46)]; for i in 0..<6 { p.tail[i] = SIMD2(rad(v[i].0 + 5 * s), rad(v[i].1 + 3 * c)) }
    }
    private func stretchPose(_ p: inout Pose, _ t: Float) {
        let k = ss(0, 1.3, t.truncatingRemainder(dividingBy: 4.5)) * (1 - ss(3.2, 4.4, t.truncatingRemainder(dividingBy: 4.5)))
        var q = p; move(&q, "pelvis", F3(0, 0.045, -0.07)); add(&q, "pelvis", 22); add(&q, "spine1", 3); add(&q, "spine2", -4); add(&q, "chest", -7); add(&q, "neck", -12); add(&q, "head", -4); for i in 0..<2 { q.foot[i].z += 0.13 }; q.floor = 0.02; q.heel[2] = rad(10); q.heel[3] = rad(10); q.lid = 1
        let v: [(Float, Float)] = [(6, 10), (5, 40), (4, 62), (2, 70), (0, 58), (0, 30)]; for i in 0..<6 { q.tail[i] = SIMD2(rad(v[i].0), rad(v[i].1)) }; p.mix(q, k)
    }
    private func pawPose(_ p: inout Pose, _ t: Float, _ groom: Bool) {
        sitPose(&p); let u = t / 2.4 * 2 * Float.pi
        if groom {      // 右前爪竖在嘴前，脚背朝嘴；头低下来，舌头从爪子中段往上舔：头慢慢抬、快快落
            let s = sin(2 * u + 0.5 * sin(2 * u)); p.look = 0; p.lid = 1; add(&p, "neck", 11, -3); add(&p, "head", 13 - 5 * s, -5, 6); p.tongue = clamp01(0.55 + 0.6 * cos(2 * u))
            p.foot[1] = F3(-0.030, 0.694 + 0.010 * s, 0.632 + 0.005 * s); p.heel[1] = rad(-82 + 4 * s); move(&p, "armR", F3(0.01, 0.03, 0.02)) }
        else {      // 扒拉：爪子抬起往前够（趾尖朝上），再往下勾（趾尖朝下）
            p.foot[1] = F3(-0.115 + 0.012 * cos(2 * u), 0.53 + 0.075 * sin(2 * u), 0.655 + 0.035 * cos(2 * u)); p.heel[1] = rad(2 - 34 * cos(2 * u - 0.3)); add(&p, "chest", 0, 0, -2); add(&p, "head", 1 - 3 * sin(2 * u - 0.4), -5 + 2 * sin(u), -6) }
    }
}
private extension SIMD4 where Scalar == Float { var xyz: SIMD3<Float> { SIMD3(x, y, z) } }
