import AppKit
import SceneKit

/// 只读映射一个文件：内容用到才进内存，系统随时可以收回，不占进程的份额
final class Mapped {
    let raw: UnsafeRawBufferPointer, mapped: Int
    init?(_ u: URL) {
        let fd = open(u.path(percentEncoded: false), O_RDONLY); guard fd >= 0 else { return nil }; defer { close(fd) }
        var st = stat(); guard fstat(fd, &st) == 0, st.st_size > 0 else { return nil }; let n = Int(st.st_size), pg = Int(getpagesize()); mapped = (n + pg - 1) / pg * pg
        guard let p = mmap(nil, mapped, PROT_READ, MAP_PRIVATE, fd, 0), p != MAP_FAILED else { return nil }; raw = UnsafeRawBufferPointer(start: p, count: n)
    }
    deinit { munmap(UnsafeMutableRawPointer(mutating: raw.baseAddress!), mapped) }
}

/// 布偶猫的实时模型：皮肤 + 三十几万根毛 + 眼球 + 胡须。+Z 朝前，+Y 向上，身高约 1
/// 顶点只存“相对自己那个根的偏移”，根的位置和旋转在 rootTex（位置+拉伸倍数）和 turnTex（四元数）里，每个根 1 个像素。不接 CatRig 时就是静止姿势
final class CatModel {
    let root = SCNNode(); var eyes: [SCNNode] = [], lids: [SCNNode] = []
    static let K = 5                                                    // 每根毛的段数
    let device = MTLCreateSystemDefaultDevice()!, verts: Int, hairs: Int
    private(set) var skinBuf: MTLBuffer, hairBuf: MTLBuffer, rootTex: MTLTexture, turnTex: MTLTexture, hairTex: MTLTexture, hairElement: SCNGeometryElement, skinMat: SCNMaterial, hairMat: SCNMaterial
    /// 皮肤顶点 28 字节：float3 偏移、short4 法线、uchar4 颜色、ushort2 根的序号
    static let skinStride = 28
    /// 毛的顶点 12 字节：half3 相对根的偏移、uchar2 切线（八面体压缩）、ushort2（第几根毛 20 位，第几节 3 位，左右 1 位）。整根共用的在 hairTex 里（每根 2 个像素）：颜色和深浅；光照朝向、粗细、皮肤朝向（8+8 位，0 表示没有，由 CatRig 填）
    static let hairStride = 12, hairWidth: Float = 0.002                // hairTex 里粗细的满刻度
    /// 第 h 根毛的顶点从 first[h] 开始，每节 2 个；batch[i] 是前 i+1 批的索引总数，抽稀用
    private(set) var first: [UInt32] = [], batch: [Int] = []
    /// 弯得不明显的毛只留 4 个控制点（差不到 0.0003，864 像素的图上约八分之一个像素），其余留 6 个
    static let rings = [[0, 1, 3, 5], [0, 1, 2, 3, 4, 5]]
    func rings(_ h: Int) -> [Int] { Self.rings[first[h + 1] - first[h] == 8 ? 0 : 1] }
    static func oct(_ v: SIMD3<Float>) -> SIMD2<Float> {
        let l = abs(v.x) + abs(v.y) + abs(v.z); guard l > 1e-6 else { return SIMD2(0.5, 0.5) }; var x = v.x / l, y = v.y / l; if v.z < 0 { (x, y) = ((1 - abs(y)) * (x < 0 ? -1 : 1), (1 - abs(x)) * (y < 0 ? -1 : 1)) }
        return SIMD2(x, y) * 0.5 + 0.5 }
    static func src<T>(_ a: [T], _ s: SCNGeometrySource.Semantic, _ c: Int) -> SCNGeometrySource {
        SCNGeometrySource(data: a.withUnsafeBytes { Data($0) }, semantic: s, vectorCount: a.count, usesFloatComponents: true, componentsPerVector: c, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<T>.stride)
    }
    static func geo(_ s: [SCNGeometrySource], _ ix: [UInt32], _ m: SCNMaterial) -> SCNGeometry {
        let g = SCNGeometry(sources: s, elements: [SCNGeometryElement(data: ix.withUnsafeBytes { Data($0) }, primitiveType: .triangles, primitiveCount: ix.count / 3, bytesPerIndex: 4)]); g.materials = [m]; return g
    }
    // 光照自己算：左前上方大柔光箱 + 天光补光 + 轮廓透光，跟着镜头走，不受桌面影响。skin 和毛共用 studio
    static let light = """
    float3 studio(float3 N){
        float k=saturate((dot(N,normalize(float3(-0.36,0.64,0.68)))+0.50)/1.50); k=k*sqrt(k); float up=N.y*0.5+0.5;
        return mix(float3(0.808,0.798,0.782),float3(0.825,0.825,0.822),up)+float3(0.345,0.343,0.338)*k;
    }
    float3 film(float3 o){ return o/pow(1.0+pow(max(o,0.0),float3(7.0)),float3(1.0/7.0)); }
    float3 lit(float3 c, float3 N, float3 V, float ao){
        float rim=pow(1.0-saturate(dot(N,V)),3.0)*(0.35+0.65*(N.y*0.5+0.5));
        return film(c*studio(N)*ao*0.95+c*rim*0.05);
    }
    """
    static func mat(_ surface: String, _ geometry: String? = nil, fragment: Bool = false) -> SCNMaterial {
        let m = SCNMaterial(); m.lightingModel = .constant; m.isDoubleSided = false
        var d: [SCNShaderModifierEntryPoint: String] = [fragment ? .fragment : .surface: surface]; if let geometry { d[.geometry] = geometry }; m.shaderModifiers = d; return m
    }

    /// 几何着色器开头：按根的位置和旋转摆放顶点，低于地面的压平
    static func place(_ hair: Bool) -> String { """
    #pragma arguments
    texture2d<float> rootTex;
    texture2d<float> turnTex;
    float floorSoft;
    \(hair ? "texture2d<float> hairTex;\nfloat hairWide;\nfloat hairFrom;" : "")
    #pragma body
    float2 idf=_geometry.texcoords[0]; uint hi=uint(idf.y+0.5); uint id=uint(idf.x+0.5)+(hi&15u)*65536u;\(hair ? " uint2 ha=uint2((id&1023u)*2u,id>>10); id+=uint(hairFrom+0.5); float4 hc=hairTex.read(ha), hb=hairTex.read(ha+uint2(1,0));" : "") uint2 at=uint2(id&1023u,id>>10); float4 a=rootTex.read(at), h=turnTex.read(at);
    float slope=1.0; float3 nn;
    {
        float3 v=_geometry.position.xyz; float3 q=a.xyz+v+2.0*cross(h.xyz,cross(h.xyz,v)+h.w*v); float3 n=\(hair ? "unoct(hb.xy)" : "_geometry.normal"); n+=2.0*cross(h.xyz,cross(h.xyz,n)+h.w*n);
        \(hair ? "q+=n*(max(0.0,0.92-a.w)*0.75*length(v));" : "")
        if(q.y<floorSoft){ float y=floorSoft*exp((q.y-floorSoft)/max(floorSoft,1e-4)); slope=y/max(floorSoft,1e-4); q.xz+=n.xz*min(y-q.y,0.12)*0.30; q.y=y; }
        _geometry.position.xyz=q; \(hair ? "nn=n;" : "_geometry.normal=n;")
    }

    """ }

    init(_ dir: URL) {
        let j = try! JSONSerialization.jsonObject(with: Data(contentsOf: dir.appending(path: "ragdoll.json"))) as! [String: Any], file = Mapped(dir.appending(path: "ragdoll.bin"))!, dev = device
        let nv = j["verts"] as! Int, nt = j["tris"] as! Int, nh = j["hairs"] as! Int, hs = j["hstride"] as! Int, f = file.raw.bindMemory(to: Float.self).baseAddress!, hf = f + nv * 9 + nt * 3; verts = nv; hairs = nh
        // 根的静止姿势
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: 1024, height: (nv + nh + 1023) / 1024, mipmapped: false); td.usage = [.shaderRead, .shaderWrite]; td.storageMode = .shared; let rt = dev.makeTexture(descriptor: td)!; rootTex = rt; td.pixelFormat = .rgba16Snorm; let qt = dev.makeTexture(descriptor: td)!; turnTex = qt
        DispatchQueue.concurrentPerform(iterations: td.height) { y in withUnsafeTemporaryAllocation(of: SIMD4<Float>.self, capacity: 1024) { r in
            for x in 0..<1024 { let k = y * 1024 + x, o = k < nv ? f + k * 9 : hf + min(k - nv, nh - 1) * hs; r[x] = SIMD4(o[0], o[2], -o[1], 1) }
            rt.replace(region: MTLRegionMake2D(0, y, 1024, 1), mipmapLevel: 0, withBytes: r.baseAddress!, bytesPerRow: 1024 * 16)
            for x in 0..<512 { r[x] = SIMD4(0, Float(bitPattern: 0x7fff0000), 0, Float(bitPattern: 0x7fff0000)) }; qt.replace(region: MTLRegionMake2D(0, y, 1024, 1), mipmapLevel: 0, withBytes: r.baseAddress!, bytesPerRow: 1024 * 8) } }      // 四元数 (0,0,0,1)，每个 8 字节
        func rgba(_ p: UnsafePointer<Float>, _ a: Float) -> SIMD4<UInt8> { SIMD4<UInt8>(simd_clamp(SIMD4(p[0], p[1], p[2], a), .zero, .one) * 255 + 0.5) }
        // 皮肤
        let ss = Self.skinStride, sb = dev.makeBuffer(length: nv * ss, options: .storageModeShared)!, so = sb.contents(); skinBuf = sb
        for i in 0..<nv { let q = f + i * 9, t = so + i * ss, n = simd_clamp(SIMD3(q[3], q[5], -q[4]), SIMD3(repeating: -1), .one) * 32767
            (t + 12).storeBytes(of: SIMD4<Int16>(Int16(n.x), Int16(n.y), Int16(n.z), 0), as: SIMD4<Int16>.self); (t + 20).storeBytes(of: rgba(q + 6, 1), as: SIMD4<UInt8>.self); (t + 24).storeBytes(of: SIMD2(UInt16(i & 0xffff), UInt16(i >> 16)), as: SIMD2<UInt16>.self) }
        func src(_ b: MTLBuffer, _ f: MTLVertexFormat, _ s: SCNGeometrySource.Semantic, _ n: Int, _ o: Int, _ st: Int) -> SCNGeometrySource { SCNGeometrySource(buffer: b, vertexFormat: f, semantic: s, vertexCount: n, dataOffset: o, dataStride: st) }
        let sm = Self.mat(Self.light + "\n#pragma body\nfloat3 V=normalize(_surface.view);float3 bc=_surface.diffuse.rgb; float3 N=normalize(_surface.normal); float pk=smoothstep(0.16,0.30,bc.r-bc.g); float3 H=normalize(normalize(float3(-0.25,0.70,0.66))+V); _surface.diffuse.rgb=lit(bc,N,V,0.95)+pk*pow(saturate(dot(N,H)),30.0)*0.22;", Self.place(false))
        sm.diffuse.contents = NSColor.white; sm.isDoubleSided = true; skinMat = sm
        let sg = SCNGeometry(sources: [src(sb, .float3, .vertex, nv, 0, ss), src(sb, .short4Normalized, .normal, nv, 12, ss), src(sb, .uchar4Normalized, .color, nv, 20, ss), src(sb, .ushort2, .texcoord, nv, 24, ss)],
                             elements: [SCNGeometryElement(buffer: dev.makeBuffer(bytes: f + nv * 9, length: nt * 12, options: .storageModeShared)!, primitiveType: .triangles, primitiveCount: nt, bytesPerIndex: 4)])
        // 毛：每根是一条始终朝向镜头的细带子，根粗梢细。直接写进显存用的缓冲，不经过中间数组
        let K = Self.K, st = Self.hairStride, parts = 32; @inline(__always) func P(_ q: UnsafePointer<Float>, _ i: Int) -> SIMD3<Float> { SIMD3(q[i * 3], q[i * 3 + 2], -q[i * 3 + 1]) }
        var fi = [UInt32](repeating: 0, count: nh + 1)
        fi.withUnsafeMutableBufferPointer { p in let p = p; DispatchQueue.concurrentPerform(iterations: parts) { c in for h in (nh * c / parts)..<(nh * (c + 1) / parts) { let q = hf + h * hs
            func off(_ i: Int) -> Float { let a = P(q, i - 1), d = P(q, i + 1) - a, v = P(q, i) - a; return simd_length_squared(v - d * simd_clamp(simd_dot(v, d) / max(simd_length_squared(d), 1e-12), 0, 1)) }
            p[h + 1] = max(off(2), off(4)) < 0.0003 * 0.0003 ? 8 : 12 } } }
        for h in 0..<nh { fi[h + 1] += fi[h] }; first = fi; let nhv = Int(fi[nh])
        let hb = dev.makeBuffer(length: nhv * st, options: .storageModeShared)!, ho = hb.contents(); hairBuf = hb
        let hd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Unorm, width: 2048, height: (nh + 1023) / 1024, mipmapped: false); hd.usage = [.shaderRead, .shaderWrite]; hd.storageMode = .shared; let ht = dev.makeTexture(descriptor: hd)!; hairTex = ht
        fi.withUnsafeBufferPointer { fi in let fi = fi; DispatchQueue.concurrentPerform(iterations: hd.height) { y in withUnsafeTemporaryAllocation(of: SIMD4<UInt16>.self, capacity: 2048) { tx in
            for x in 0..<1024 { let h = y * 1024 + x; guard h < nh else { tx[x * 2] = .zero; tx[x * 2 + 1] = .zero; continue }
                let q = hf + h * hs, r0 = P(q, 0), n = Self.oct(SIMD3(q[18], q[20], -q[19])), full = fi[h + 1] - fi[h] == 12; var t = ho + Int(fi[h]) * st
                func u16(_ v: SIMD4<Float>) -> SIMD4<UInt16> { SIMD4<UInt16>(simd_clamp(v, .zero, .one) * 65535 + 0.5) }
                tx[x * 2] = u16(SIMD4(q[21], q[22], q[23], q[25])); tx[x * 2 + 1] = u16(SIMD4(n.x, n.y, q[24] / Self.hairWidth, 0))
                for i in 0...K where full || i % 2 == 1 || i == 0 { let v = SIMD3<Float16>(P(q, i) - r0), tg = SIMD2<UInt8>(Self.oct(P(q, min(i + 1, K)) - P(q, max(i - 1, 0))) * 255 + 0.5)
                    for sd in 0..<2 { t.storeBytes(of: v.x, as: Float16.self); (t + 2).storeBytes(of: v.y, as: Float16.self); (t + 4).storeBytes(of: v.z, as: Float16.self); (t + 6).storeBytes(of: tg, as: SIMD2<UInt8>.self); (t + 8).storeBytes(of: SIMD2(UInt16(h & 0xffff), UInt16(h >> 16 | i << 4 | sd << 7)), as: SIMD2<UInt16>.self); t += st } } }
            ht.replace(region: MTLRegionMake2D(0, y, 2048, 1), mipmapLevel: 0, withBytes: tx.baseAddress!, bytesPerRow: 2048 * 8) } } }
        // 绘制顺序：以 32 根为一小批打乱，这样只画前面一部分就等于均匀抽稀，GPU 缓存也不吃亏。每根毛一条三角带，之间用 0xffffffff 断开
        var ord = Array(0..<((nh + 31) / 32)), s: UInt64 = 88172645463325252; for i in stride(from: ord.count - 1, to: 0, by: -1) { s ^= s << 13; s ^= s >> 7; s ^= s << 17; ord.swapAt(i, Int(s % UInt64(i + 1))) }
        let ib = dev.makeBuffer(length: (nhv + nh) * 4, options: .storageModeShared)!, ip = ib.contents().assumingMemoryBound(to: UInt32.self); var c = 0; batch.reserveCapacity(ord.count)
        for b in ord { for h in (b * 32)..<min(nh, b * 32 + 32) { for v in fi[h]..<fi[h + 1] { ip[c] = v; c += 1 }; ip[c] = .max; c += 1 }; batch.append(c) }
        hairElement = SCNGeometryElement(buffer: ib, primitiveType: .triangleStrip, primitiveCount: c - 3, bytesPerIndex: 4); hairMat = Self.fur()
        let hg = SCNGeometry(sources: [src(hb, .half3, .vertex, nhv, 0, st), src(hb, .uchar4Normalized, .color, nhv, 4, st), src(hb, .ushort2, .texcoord, nhv, 8, st)], elements: [hairElement])
        for (g, m) in [(sg, sm), (hg, hairMat)] { g.materials = [m]; g.boundingBox = (SCNVector3(-1.6, -0.6, -1.6), SCNVector3(1.6, 1.8, 1.6)); m.setValue(NSNumber(value: Float(-10)), forKey: "floorSoft"); m.setValue(SCNMaterialProperty(contents: rt), forKey: "rootTex"); m.setValue(SCNMaterialProperty(contents: qt), forKey: "turnTex"); root.addChildNode(SCNNode(geometry: g)) }
        hairMat.setValue(NSNumber(value: Float(1)), forKey: "hairWide"); hairMat.setValue(NSNumber(value: Float(nv)), forKey: "hairFrom"); hairMat.setValue(SCNMaterialProperty(contents: ht), forKey: "hairTex"); root.childNodes[1].renderingOrder = 4
        // 眼球：虹膜、瞳孔、高光都在着色器里画。视线先在角膜表面折射，再落到里面的虹膜平面上，所以斜看有深度
        let R = Float(j["R"] as! Double)
        for (k, e) in (j["eyes"] as! [[Double]]).enumerated() {
            let side: Float = k == 0 ? 1 : -1, en = SCNNode(); en.simdPosition = SIMD3(Float(e[0]), Float(e[2]), -Float(e[1])); en.simdEulerAngles = SIMD3(0, 0.27 * side, 0)   // 虹膜朝外偏的角度，比 40_eyes.py 的眼眶 YAW 略大，侧面看得到虹膜
            let ball = SCNSphere(radius: CGFloat(R * 1.164)); ball.segmentCount = 96
            let em = Self.mat("""
            #pragma varyings
            float3 op;
            float3 ov;
            float3 og;
            #pragma declaration
            float eh(float2 p){ return fract(sin(dot(p,float2(127.1,311.7)))*43758.5453); }
            float en(float2 p,float w){ float2 i=floor(p),f=fract(p); f=f*f*(3.0-2.0*f); float x0=fmod(i.x+w*4.0,w),x1=fmod(x0+1.0,w); return mix(mix(eh(float2(x0,i.y)),eh(float2(x1,i.y)),f.x),mix(eh(float2(x0,i.y+1.0)),eh(float2(x1,i.y+1.0)),f.x),f.y); }
            #pragma arguments
            float pupil;
            float side;
            #pragma body
            float3 d=normalize(in.op); float3 vi=normalize(in.ov); float3 rf=refract(-vi,d,1.0/1.336); if(dot(rf,rf)<0.1) rf=-d;
            float zi=0.54; float tt=max((zi-d.z)/min(rf.z,-0.05),0.0); float2 h=(d.xy+rf.xy*tt)/0.815; if(d.z<zi) h=d.xy/0.815;
            float r=length(h); r-=0.17*smoothstep(0.80,1.18,r)*saturate(d.x*side*1.3); float an=atan2(h.y,h.x)/6.2831853+0.5;
            float2 pc=h-float2(0.0,0.10); float pr=length(pc*float2(1.0,0.94)); float t=saturate((r-pupil)/(0.93-pupil));
            float f1=en(float2(an*150.0,r*3.0),150.0), f2=en(float2(an*64.0+f1*0.6,r*2.2+7.0),64.0), f3=en(float2(an*23.0,r*4.0+3.0),23.0); float fib=f1*0.40+f2*0.38+f3*0.22-0.5;
            float3 iris=mix(float3(0.285,0.315,0.365),float3(0.415,0.490,0.605),smoothstep(0.05,0.85,t));
            iris*=1.0+fib*mix(0.30,0.12,t); iris+=float3(0.05,0.055,0.06)*smoothstep(0.16,0.0,abs(t-0.24+fib*0.10))*0.6;
            float lo=smoothstep(0.35,-0.85,h.y); iris*=mix(0.74,1.18,lo);
            float cr=smoothstep(0.58,0.88,r)*smoothstep(0.985,0.885,r)*smoothstep(0.15,-0.62,h.y-0.22*h.x); iris=mix(iris,float3(0.78,0.845,0.945),cr*0.90*(0.92+fib*0.12));
            float3 c=mix(float3(0.122,0.080,0.074),iris,smoothstep(pupil-0.080,pupil+0.090,pr+fib*0.035));
            c=mix(c,float3(0.070,0.070,0.115),smoothstep(0.885,0.975,r)); c=mix(c,float3(0.24,0.185,0.185),smoothstep(1.03,1.22,r));
            float lid=smoothstep(0.76,0.06,d.y+0.10*d.x*side); c*=mix(0.24,1.0,lid);
            float3 N=normalize(_surface.normal); float2 q=N.xy-float2(-0.115,0.335)-in.og.xy*0.42; q=float2(q.x*0.95+q.y*0.31,-q.x*0.31+q.y*0.95)/float2(0.168,0.122); float s1=smoothstep(1.12,0.80,length(q));
            float2 w=abs(N.xy-float2(0.36,0.20)-float2(0.10,0.0)*N.y); float s2=smoothstep(0.110,0.070,w.x)*smoothstep(0.16,0.11,w.y)*smoothstep(0.004,0.016,w.x)*smoothstep(0.004,0.016,w.y);
            float fr=pow(1.0-saturate(dot(N,normalize(_surface.view))),4.0); float3 env=float3(0.80,0.88,1.0)*(fr*0.16*saturate(0.5+N.y)+0.035*smoothstep(-0.2,0.8,N.y));
            c+=env*mix(0.4,1.0,lid)+s2*0.012; c=mix(c,float3(0.985,0.99,1.0),s1*0.97); _surface.diffuse=float4(c,1.0);
            """, """
            #pragma varyings
            float3 op;
            float3 ov;
            float3 og;
            #pragma body
            float4 ep=scn_node.modelViewTransform*float4(_geometry.position.xyz,1.0); float3 ev=scn_frame.projectionTransform[3][3]>0.5?float3(0.0,0.0,1.0):-normalize(ep.xyz);
            out.op=_geometry.position.xyz; out.ov=(scn_node.inverseModelViewTransform*float4(ev,0.0)).xyz; out.og=normalize((scn_node.modelViewTransform*float4(0.0,0.0,1.0,0.0)).xyz);
            """)
            em.setValue(NSNumber(value: 0.47), forKey: "pupil"); em.setValue(NSNumber(value: side), forKey: "side"); ball.materials = [em]; en.geometry = ball; root.addChildNode(en); eyes.append(en)
        }
        // 胡须：每根 9 个数（根部、方向、长、下垂、半径）。细带子朝向镜头，根粗梢细；不足一个像素时改用透明度变淡，不会断成虚线
        var wp: [SIMD3<Float>] = [], wn = wp, wi: [UInt32] = [], w1: [SIMD2<Float>] = []
        let W = (j["wh"] as? [Double] ?? []).map(Float.init), wk = 16
        for h in 0..<(W.count / 9) { let o = h * 9, a = SIMD3(W[o], W[o + 2], -W[o + 1]), d0 = SIMD3(W[o + 3], W[o + 5], -W[o + 4]), len = W[o + 6], sag = W[o + 7], r = W[o + 8]
            func C(_ t: Float) -> SIMD3<Float> { a + d0 * (len * t) + SIMD3(0, -sag * (0.35 * t * t + 0.65 * t * t * t), -sag * 0.55 * t * t) }
            for i in 0...wk { let t = Float(i) / Float(wk), tg = simd_normalize(C(t + 0.01) - C(t - 0.01)), b = UInt32(wp.count)
                for s in [Float(-1), 1] { wp.append(C(t)); wn.append(tg); w1.append(SIMD2(s * r * (1 - 0.90 * pow(t, 1.3)), t)) }
                if i > 0 { wi += [b - 2, b - 1, b, b, b - 1, b + 1] } } }
        // 两遍：先用“正片叠底”压一道很淡的细影子，白须在白毛上才看得见；再用“滤色”画须子。两种混合都不会改坏透明度（alpha 混合会把猫变透）
        let wsrc = [Self.src(wp, .vertex, 3), Self.src(wn, .normal, 3), Self.src(w1, .texcoord, 2)]
        for (order, wide, drop, body) in [(6, "2.6", "0.00055", "float al=saturate(in.wv.y)*(1.0-e*e)*(1.0-e*e)*mix(0.22,0.10,t)*smoothstep(0.0,0.10,t); _output.color=float4(1.0-al*float3(0.90,1.0,1.05),1.0);"),
                                          (7, "1.0", "0.0", "float al=saturate(in.wv.y)*mix(0.97,0.72,t)*smoothstep(0.01,0.09,t)*(1.0-0.28*e*e); _output.color=float4(float3(1.0,0.99,0.975)*al,al);")] {
            let wm = Self.mat("#pragma varyings\nfloat3 wv;\n#pragma body\nfloat e=in.wv.x, t=saturate(in.wv.z); " + body, """
            #pragma varyings
            float3 wv;
            #pragma body
            float4 pv=scn_node.modelViewTransform*float4(_geometry.position.xyz,1.0); float3 tv=normalize((scn_node.modelViewTransform*float4(_geometry.normal,0.0)).xyz);
            float cw=(scn_frame.projectionTransform*pv).w; float px=cw*scn_frame.inverseResolution.y/scn_frame.projectionTransform[1][1]; float w0=abs(_geometry.texcoords[0].x), w1=max(w0,px*1.5);
            float3 sv=normalize(cross(tv,float3(0,0,-1))+float3(1e-5)); float sg=sign(_geometry.texcoords[0].x); float3 so=normalize((scn_node.inverseModelViewTransform*float4(sv,0.0)).xyz); _geometry.position.xyz+=so*(sg*w1*\(wide))-float3(0,\(drop),0);
            out.wv=float3(sg,w0/w1,_geometry.texcoords[0].y);
            """, fragment: true)
            wm.isDoubleSided = true; wm.blendMode = order == 6 ? .multiply : .screen; wm.writesToDepthBuffer = false
            let whn = SCNNode(geometry: Self.geo(wsrc, wi, wm)); whn.renderingOrder = order; root.addChildNode(whn)
        }
    }
    static func fur() -> SCNMaterial {
        // 每根毛只有一两个像素宽，光照在顶点上算好、沿毛插值就够细；片元只输出颜色，GPU 要暂存的数据少一大半
        let m = mat("#pragma varyings\nhalf3 hc;\n#pragma body\n_output.color=float4(float3(in.hc),1.0);", "#pragma varyings\nhalf3 hc;\n#pragma declaration\n" + light + "\nfloat3 unoct(float2 e){ e=e*2.0-1.0; float3 v=float3(e,1.0-abs(e.x)-abs(e.y)); if(v.z<0.0) v.xy=(1.0-abs(v.yx))*float2(v.x<0.0?-1.0:1.0,v.y<0.0?-1.0:1.0); return normalize(v); }\n" + place(true) + """
        float u=float((hi>>4)&7u)/5.0, wd=((hi&128u)!=0u?1.0:-1.0)*hb.z*\(hairWidth)*(1.0-0.88*pow(u,1.7)); float3 T=unoct(_geometry.color.zw);
        T+=2.0*cross(h.xyz,cross(h.xyz,T)+h.w*T); T.y*=slope; T=normalize(T+float3(1e-6));
        float4 pv=scn_node.modelViewTransform*float4(_geometry.position.xyz,1.0); T=normalize((scn_node.modelViewTransform*float4(T,0.0)).xyz);
        float3 sv=normalize(cross(T,normalize(pv.xyz))+float3(1e-5)); float3 so=(scn_node.inverseModelViewTransform*float4(sv,0.0)).xyz; _geometry.position.xyz+=normalize(so)*(wd*hairWide*max(a.w,0.85));
        float3 N=normalize((scn_node.modelViewTransform*float4(nn,0.0)).xyz), V=-normalize(pv.xyz);
        float3 K=normalize(float3(-0.36,0.64,0.68)); float3 M=normalize(N+T*0.28);
        float3 c=hc.rgb; float lum=dot(c,float3(0.30,0.59,0.11));
        float tl=dot(T,K), dif=sqrt(saturate(1.0-tl*tl));
        float root=smoothstep(0.0,0.75,u), dep=mix(0.34,0.08,lum);
        float3 b=mix(c*c*(1.0+0.12*(1.0-lum)),c,0.55+0.45*root);
        float3 o=b*studio(M)*(1.0-dep*(1.0-root))*mix(0.90+0.13*dif,0.98,lum*0.45)*(0.980+0.04*hc.a);
        float e=1.0-abs(dot(N,V)); o+=c*(e*e*e)*u*(0.10+0.10*saturate(N.y+0.4))*lum;
        float th=dot(T,normalize(K+V)), sp=saturate(1.0-th*th); sp*=sp; sp*=sp; sp*=sp; sp*=sp; o+=sp*u*saturate(dot(N,K)+0.2)*0.030;
        uint fc=uint(hb.w*65535.0+0.5); if(fc>0u){ float3 fn=unoct(float2(fc>>8,fc&255u)/255.0); fn+=2.0*cross(h.xyz,cross(h.xyz,fn)+h.w*fn); float3 ey=scn_frame.projectionTransform[3][3]>0.5?float3(0.0,0.0,1.0):V; if(dot(normalize((scn_node.modelViewTransform*float4(fn,0.0)).xyz),ey)<-0.45) _geometry.position.xyz=a.xyz; }   // 长在背面的毛反正被身体挡住：缩成一点，不进光栅化，省时间和显存
        out.hc=half3(film(o*1.145)); _geometry.color=float4(1.0);
        """, fragment: true)
        m.diffuse.contents = NSColor.white; m.isDoubleSided = true; return m
    }
}
