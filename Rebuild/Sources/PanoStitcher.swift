import Foundation

/// 球形全景拼接，使用纹理配准、球面姿态优化和按颜色差异自适应的羽化。
/// 约定：
///  - 输出是 2:1 等距柱状图 outW × (outW/2)；像素 (x, y) 的 lon = (x+0.5)/W·2π − π，lat = π/2 − (y+0.5)/H·π；
///    方向 d = (cos lat·sin lon, sin lat, −cos lat·cos lon)（x 向右，y 向上，相机默认朝 −z）。
///  - 每张照片有一个旋转 R（9 个数，按行存放）：相机坐标 → 世界坐标；相机朝 −z、x 向右、y 向上。镜头朝向 = R·(0,0,−1)。
///  - fov = 照片「长边」的视角（度）；短边按像素比例换算（针孔相机）。
///  - 融合权重 = ((1−x²)(1−y²))²；曝光 / 白平衡增益在低分辨率上迭代求解（0.7~1.45）；没拍到的地方在粗网格上扩散填充。
///  - 为了省内存，输出按「条带」累加，不需要整张图大小的浮点缓冲。
struct PanoShot {
    let w: Int, h: Int
    let rgba: [UInt8]            // w*h*4（R G B 和一个不用的字节）
    let R: [Float]               // 9 个数：相机 → 世界（按行）
}

struct PanoStitchResult {
    var w = 0, h = 0
    var rgba: [UInt8] = []       // w*h*4，不透明
    var known: [Bool] = []       // 是否真正拍到
    var coverage = 0.0           // 拍到的范围占整个球面的比例（按球面积加权）
    var gains: [Float] = []      // 每张照片 RGB 三个增益
}

struct PanoStitchCancelled: Error {}

extension PanoStitcher {
    /// Include poles in the same registration and exposure solve, exactly once.
    static func stitchSpherical(_ horizon: [PanoShot], fovLongDeg: Double, zenith: PanoShot?, nadir: PanoShot?, outW: Int, progress: ((Float, String) -> Bool)?) throws -> PanoStitchResult {
        var all = horizon
        if zenith != nil { all.append(zenith!) }
        if nadir != nil { all.append(nadir!) }
        return try stitch(all,fovLongDeg:fovLongDeg,outW:outW,progress:progress)
    }
}

enum PanoStitcher {
    /// The preview queue serializes calls. Shot file names are immutable within a draft.
    final class Preview {
        private struct Layer {
            let pose:[Float]
            var pixels = [(Int,SIMD4<Float>)]()
        }
        private let w:Int,h:Int,tables:Tables
        private var fov = 0.0
        private var layers = [String:Layer]()
        private var output = PanoStitchResult()
        private(set) var updated = 0
        init(width:Int = 384) {
            w = width; h = width/2; tables = Tables(width,width/2)
            output.w = width; output.h = width/2
            output.rgba = [UInt8](repeating:0,count:width*width*2)
            output.known = [Bool](repeating:false,count:width*width/2)
            for i in output.known.indices { output.rgba[i*4+3] = 255 }
        }
        func render(_ keys:[String],poses:[[Float]],degrees:Double,load:(Int)->PanoShot?)->PanoStitchResult? {
            guard keys.count == poses.count,Set(keys).count == keys.count else { return nil }
            var next = layers,dirty = [Bool](repeating:false,count:w*h)
            let kept = Set(keys)
            for (id,old) in layers where fov != degrees || !kept.contains(id) {
                for (p,_) in old.pixels { dirty[p] = true }
                next[id] = nil
            }
            for i in keys.indices {
                let key = keys[i],pose = poses[i]
                if let existing = next[key] {
                    if existing.pose == pose { continue }
                    for (p,_) in existing.pixels { dirty[p] = true }
                }
                guard let shot = load(i) else { return nil }
                var layer = Layer(pose:pose)
                shot.rgba.withUnsafeBufferPointer { bytes in
                    cover(shot,tan(degrees * .pi/360),tables,0,h-1) { p,x,y,weight in
                        let rgb = sample(bytes,shot.w,shot.h,x,y)
                        layer.pixels.append((p,SIMD4(rgb.0,rgb.1,rgb.2,weight)))
                        dirty[p] = true
                    }
                }
                next[key] = layer
            }
            layers = next; fov = degrees
            updated = dirty.reduce(0) { $0+($1 ? 1:0) }
            if updated == 0 { return output }
            var peak = [SIMD4<Float>](repeating:.zero,count:w*h),sum = peak
            var conflict = [Bool](repeating:false,count:w*h)
            for id in keys {
                guard let layer = layers[id] else { continue }
                for (p,c) in layer.pixels where dirty[p] && c.w > peak[p].w { peak[p] = c }
            }
            for id in keys {
                guard let layer = layers[id] else { continue }
                for (p,c) in layer.pixels where dirty[p] {
                    let d = c-peak[p],ratio = c.w/max(1e-12,peak[p].w)
                    let err = (d.x*d.x+d.y*d.y+d.z*d.z)/675
                    if err > 12 && ratio > 0.22 { conflict[p] = true }
                    sum[p] += SIMD4(c.x,c.y,c.z,1)*(ratio/(1+err*err))
                }
            }
            var area = 0.0,total = 0.0
            for p in dirty.indices {
                if dirty[p] {
                    let k = p*4,s = sum[p]
                    output.known[p] = s.w > 1e-5
                    for i in 0..<3 { output.rgba[k+i] = UInt8(clamping:Int((s[i]/max(s.w,1e-5)).rounded())) }
                    if conflict[p] { output.rgba[k] = 229; output.rgba[k+1] = 76; output.rgba[k+2] = 251 }
                    output.rgba[k+3] = 255
                }
                let weight = Double(tables.cLat[p/w])
                total += weight
                if output.known[p] { area += weight }
            }
            output.coverage = area/max(1,total)
            return output
        }
    }
    private static let LW = 512, LH = 256            // 求曝光增益用的低分辨率输出

    private struct Tables {
        let w: Int, h: Int
        var sLon: [Float], cLon: [Float], sLat: [Float], cLat: [Float]
        init(_ w: Int, _ h: Int) {
            self.w = w; self.h = h
            sLon = [Float](repeating: 0, count: w); cLon = sLon
            sLat = [Float](repeating: 0, count: h); cLat = sLat
            for x in 0..<w {
                let l = (Double(x) + 0.5) / Double(w) * 2 * Double.pi - Double.pi
                sLon[x] = Float(sin(l)); cLon[x] = Float(cos(l))
            }
            for y in 0..<h {
                let a = Double.pi / 2 - (Double(y) + 0.5) / Double(h) * Double.pi
                sLat[y] = Float(sin(a)); cLat[y] = Float(cos(a))
            }
        }
    }

    /// 把姿态绕竖直轴（y）转 dLon 弧度：它看向的方向的经度增加 dLon，纬度不变。
    /// 用来让整圈照片的「起点」朝向经度 0：传 dLon = −起点经度。返回 Y · R，其中 Y = [c 0 −s; 0 1 0; s 0 c]。
    static func rotateYaw(_ R: [Float], _ dLon: Double) -> [Float] {
        let c = Float(cos(dLon)), s = Float(sin(dLon))
        let Y: [Float] = [c, 0, -s, 0, 1, 0, s, 0, c]
        var o = [Float](repeating: 0, count: 9)
        for r in 0..<3 {
            for k in 0..<3 {
                let a: Float = Y[r * 3] * R[k]
                let b: Float = Y[r * 3 + 1] * R[3 + k]
                let d: Float = Y[r * 3 + 2] * R[6 + k]
                o[r * 3 + k] = a + b + d
            }
        }
        return o
    }

    /// 对第 s 张照片覆盖到的、行号在 [rowLo, rowHi] 内的每个输出像素调用 emit(像素下标, 照片 x, 照片 y, 权重)
    private static func cover(_ s: PanoShot, _ tanL: Double, _ T: Tables, _ rowLo: Int, _ rowHi: Int, _ emit: (Int, Float, Float, Float) -> Void) {
        let fw = s.w, fh = s.h
        let tx = fw >= fh ? tanL : tanL * Double(fw) / Double(fh)
        let ty = fw >= fh ? tanL * Double(fh) / Double(fw) : tanL
        let R = s.R
        let half = atan(hypot(tx, ty)) + 0.02
        let cx = Double(-R[2]), cy = Double(-R[5]), cz = Double(-R[8])
        let latc = asin(max(-1, min(1, cy))), lonc = atan2(cx, -cz)
        let w = T.w, h = T.h
        var la0 = latc - half, la1 = latc + half
        var full = false
        if la0 <= -Double.pi / 2 || la1 >= Double.pi / 2 {
            full = true
            la0 = max(la0, -Double.pi / 2); la1 = min(la1, Double.pi / 2)
        }
        let yTop = Int(floor((Double.pi / 2 - la1) / Double.pi * Double(h))) - 1
        let yBot = Int(ceil((Double.pi / 2 - la0) / Double.pi * Double(h))) + 1
        let y0 = max(rowLo, max(0, yTop))
        let y1 = min(rowHi, min(h - 1, yBot))
        if y0 > y1 { return }                                          // Swift 的 a...b 在 a > b 时会崩溃，先挡住
        var xa = 0, span = w
        if !full {
            let dl = asin(min(1, sin(half) / cos(latc)))
            xa = Int(floor((lonc - dl + Double.pi) / (2 * Double.pi) * Double(w))) - 1
            let xb = Int(ceil((lonc + dl + Double.pi) / (2 * Double.pi) * Double(w))) + 1
            span = min(w, xb - xa + 1)
        }
        if span <= 0 { return }
        let R0 = R[0], R1 = R[1], R2 = R[2], R3 = R[3], R4 = R[4], R5 = R[5], R6 = R[6], R7 = R[7], R8 = R[8]
        let sx = Float(fw - 1) * 0.5, sy = Float(fh - 1) * 0.5
        for y in y0...y1 {
            let dy = T.sLat[y], cl = T.cLat[y]
            for k in 0..<span {
                var x = xa + k
                x = ((x % w) + w) % w
                let dx = cl * T.sLon[x], dz = -cl * T.cLon[x]
                let zc = R2 * dx + R5 * dy + R8 * dz
                if zc >= -1e-6 { continue }
                let nx: Float = R0 * dx + R3 * dy + R6 * dz
                let ny: Float = R1 * dx + R4 * dy + R7 * dz
                let ix = Float(Double(nx) / Double(-zc) / tx)
                let iy = Float(Double(ny) / Double(-zc) / ty)
                if ix <= -1 || ix >= 1 || iy <= -1 || iy >= 1 { continue }
                let wx = 1 - ix * ix, wy = 1 - iy * iy
                let wt = wx * wy
                emit(y * w + x, (ix + 1) * sx, (1 - iy) * sy, wt * wt)
            }
        }
    }

    /// 双线性取色（0..255）
    @inline(__always)
    private static func sample(_ d: UnsafeBufferPointer<UInt8>, _ fw: Int, _ fh: Int, _ px: Float, _ py: Float) -> (Float, Float, Float) {
        var x0 = Int(px), y0 = Int(py)
        if x0 >= fw - 1 { x0 = fw - 2 }
        if y0 >= fh - 1 { y0 = fh - 2 }
        if x0 < 0 { x0 = 0 }
        if y0 < 0 { y0 = 0 }
        let fx = px - Float(x0), fy = py - Float(y0)
        let i = (y0 * fw + x0) * 4, j = i + fw * 4
        let a = (1 - fx) * (1 - fy), b = fx * (1 - fy), c = (1 - fx) * fy, e = fx * fy
        let r: Float = Float(d[i]) * a + Float(d[i + 4]) * b + Float(d[j]) * c + Float(d[j + 4]) * e
        let g: Float = Float(d[i + 1]) * a + Float(d[i + 5]) * b + Float(d[j + 1]) * c + Float(d[j + 5]) * e
        let bl: Float = Float(d[i + 2]) * a + Float(d[i + 6]) * b + Float(d[j + 2]) * c + Float(d[j + 6]) * e
        return (r, g, bl)
    }

    /// 拼接。fovLongDeg = 照片长边视角（度）；outW = 输出宽度（高度 = 宽度 / 2）。progress 返回 false = 取消（抛出 PanoStitchCancelled）
    static func stitch(_ input: [PanoShot], fovLongDeg: Double, outW: Int, preview:Bool = false, progress: ((Float, String) -> Bool)?) throws -> PanoStitchResult {
        let n = input.count, outH = outW / 2
        if n == 0 { throw PanoError.message("没有照片") }
        let tanL = tan(fovLongDeg * Double.pi / 360)
        let check: (Float, String) throws -> Void = { f, m in
            if let p = progress, !p(f, m) { throw PanoStitchCancelled() }
        }
        try check(0.02, "准备拼接…")

        let shots = try preview ? input : SphereAlignment.refine(input,tanL,check)
        // 1) 曝光 / 白平衡增益（低分辨率）
        let gains = try preview ? [Float](repeating:1,count:n*3) : solveGains(shots, tanL, check)

        // 2) 按条带投影并融合
        let T = Tables(outW, outH)
        var out = [UInt8](repeating: 0, count: outW * outH * 4)
        var known = [Bool](repeating: false, count: outW * outH)
        let strip = max(16, min(128, 4_000_000 / outW))
        var sR = [Float](repeating: 0, count: outW * strip), sG = sR, sB = sR, sW = sR
        var strongest = sR, hero = [SIMD3<Float>](repeating:.zero,count:outW*strip)
        var candidate = hero
        var votes = [Int16](repeating:0,count:outW*strip)
        var knownCount = 0
        var knownArea = 0.0
        var ys = 0
        while ys < outH {
            let ye = min(outH, ys + strip), rows = ye - ys, base = ys * outW
            for q in 0..<(rows * outW) { sR[q] = 0; sG[q] = 0; sB[q] = 0; sW[q] = 0; strongest[q] = 0; votes[q] = 0 }
            // Establish a deterministic best view before feathering. A moving subject
            // or parallax edge must not be averaged equally with a conflicting view.
            for i in 0..<n {
                let s = shots[i]
                s.rgba.withUnsafeBufferPointer { d in
                    cover(s,tanL,T,ys,ye-1) { idx,px,py,w in
                        let q = idx-base
                        guard w > strongest[q] || (!preview && w > 0.035) else { return }
                        let c = sample(d,s.w,s.h,px,py)
                        let sampleRGB = SIMD3(c.0*gains[3*i],c.1*gains[3*i+1],c.2*gains[3*i+2])
                        if w > strongest[q] { strongest[q] = w; hero[q] = sampleRGB }
                        // A repeated background can outvote one passing pedestrian or car.
                        if !preview && w > 0.035 {
                            if votes[q] == 0 { candidate[q] = sampleRGB }
                            let d = candidate[q]-sampleRGB
                            let close = d.x*d.x+d.y*d.y+d.z*d.z < 2700
                            votes[q] += close ? 1 : -1
                        }
                    }
                }
            }
            for i in 0..<n {
                let s = shots[i]
                let gr = gains[i * 3], gg = gains[i * 3 + 1], gb = gains[i * 3 + 2]
                s.rgba.withUnsafeBufferPointer { d in
                    cover(s, tanL, T, ys, ye - 1) { idx, px, py, w in
                        let c = sample(d, s.w, s.h, px, py)
                        let q = idx - base
                        let color = SIMD3(gr*c.0,gg*c.1,gb*c.2)
                        let reference = votes[q] >= 2 ? candidate[q]:hero[q]
                        let diff = color-reference
                        let residual = (diff.x*diff.x+diff.y*diff.y+diff.z*diff.z)/675
                        let ratio = w/max(1e-12,strongest[q])
                        let blend = ratio/(1+residual*residual)
                        sR[q] += blend*color.x; sG[q] += blend*color.y; sB[q] += blend*color.z; sW[q] += blend
                    }
                }
            }
            for y in ys..<ye {
                let rowArea = cos(Double.pi / 2 - (Double(y) + 0.5) / Double(outH) * Double.pi)
                for x in 0..<outW {
                    let p = y * outW + x, q = p - base
                    if sW[q] > 1e-5 {
                        let inv = 1 / sW[q]
                        let r = max(0, min(255, Int((sR[q] * inv).rounded())))
                        let g = max(0, min(255, Int((sG[q] * inv).rounded())))
                        let b = max(0, min(255, Int((sB[q] * inv).rounded())))
                        out[p * 4] = UInt8(r); out[p * 4 + 1] = UInt8(g); out[p * 4 + 2] = UInt8(b); out[p * 4 + 3] = 255
                        known[p] = true; knownCount += 1; knownArea += rowArea
                    }
                }
            }
            try check(0.25 + 0.6 * Float(ye) / Float(outH), "投影并融合…")
            ys = ye
        }
        var totalArea = 0.0
        for y in 0..<outH { totalArea += cos(Double.pi / 2 - (Double(y) + 0.5) / Double(outH) * Double.pi) * Double(outW) }

        // 3) 补洞
        try check(0.9, "填补空缺…")
        if !preview { fillHoles(&out, known, outW, outH, knownCount) }
        for p in 0..<(outW * outH) { out[p * 4 + 3] = 255 }
        try check(1, "完成")

        var res = PanoStitchResult()
        res.w = outW; res.h = outH; res.rgba = out; res.known = known; res.gains = gains
        res.coverage = totalArea > 0 ? knownArea / totalArea : 0
        return res
    }

    /// 低分辨率上，按重叠区逐通道迭代求每张照片的增益（移植自网页版 solveGains）
    private static func solveGains(_ shots: [PanoShot], _ tanL: Double, _ check: (Float, String) throws -> Void) throws -> [Float] {
        let n = shots.count, N = LW * LH
        var gains = [Float](repeating: 1, count: n * 3)
        if n < 2 { return gains }
        let T = Tables(LW, LH)
        var idxs = [[Int]](repeating: [], count: n)
        var ws = [[Float]](repeating: [], count: n)
        var vs = [[[Float]]](repeating: [[], [], []], count: n)
        for i in 0..<n {
            let s = shots[i]
            var ii: [Int] = [], ww: [Float] = [], v0: [Float] = [], v1: [Float] = [], v2: [Float] = []
            s.rgba.withUnsafeBufferPointer { d in
                cover(s, tanL, T, 0, LH - 1) { idx, px, py, w in
                    let c = sample(d, s.w, s.h, px, py)
                    ii.append(idx); ww.append(w); v0.append(c.0); v1.append(c.1); v2.append(c.2)
                }
            }
            idxs[i] = ii; ws[i] = ww; vs[i] = [v0, v1, v2]
            try check(0.15 + 0.09 * Float(i + 1) / Float(n), "匹配曝光 / 白平衡…")
        }
        for c in 0..<3 {
            var g = [Float](repeating: 1, count: n)
            for _ in 0..<6 {
                var num = [Float](repeating: 0, count: N), den = num
                var cnt = [UInt8](repeating: 0, count: N)
                for i in 0..<n {
                    let id = idxs[i], w = ws[i], v = vs[i][c]
                    for k in 0..<id.count {
                        let p = id[k]
                        if v[k] < 9 || v[k] > 246 { continue }
                        num[p] += w[k] * g[i] * v[k]; den[p] += w[k]
                        if cnt[p] < 255 { cnt[p] += 1 }
                    }
                }
                var ng = [Float](repeating: 1, count: n)
                for i in 0..<n {
                    let id = idxs[i], w = ws[i], v = vs[i][c]
                    var a = 0.0, b = 0.0
                    for k in 0..<id.count {
                        let p = id[k]
                        if v[k] < 9 || v[k] > 246 { continue }
                        if cnt[p] < 2 { continue }
                        let m = Double(num[p] / den[p])
                        a += Double(w[k]) * m
                        b += Double(w[k] * g[i] * v[k])
                    }
                    let r = (b > 1e-6 && a > 1e-6) ? a / b : 1.0
                    ng[i] = Float(Double(g[i]) * pow(min(1.5, max(0.67, r)), 0.8))
                }
                var mean = 0.0
                for i in 0..<n { mean += Double(ng[i]) }
                mean /= Double(n)
                for i in 0..<n { g[i] = Float(min(1.45, max(0.7, Double(ng[i]) / mean))) }
            }
            for i in 0..<n { gains[i * 3 + c] = g[i] }
        }
        return gains
    }

    /// 没拍到的像素：先在 16×16 的粗网格上做扩散填充，再双线性插回来（经度方向循环，纬度方向夹边）
    private static func fillHoles(_ out: inout [UInt8], _ known: [Bool], _ W: Int, _ H: Int, _ knownCount: Int) {
        if knownCount >= W * H { return }
        let B = 16, bw = (W + B - 1) / B, bh = (H + B - 1) / B
        var cr = [Float](repeating: 0, count: bw * bh * 3), ck = [Float](repeating: 0, count: bw * bh), cn = ck
        for y in 0..<H {
            for x in 0..<W {
                let p = y * W + x, b = (y / B) * bw + (x / B)
                cn[b] += 1
                if known[p] {
                    ck[b] += 1
                    cr[b * 3] += Float(out[p * 4]); cr[b * 3 + 1] += Float(out[p * 4 + 1]); cr[b * 3 + 2] += Float(out[p * 4 + 2])
                }
            }
        }
        var have = [Bool](repeating: false, count: bw * bh)
        var gm: [Double] = [0, 0, 0]
        var gc = 0
        for b in 0..<(bw * bh) {
            if ck[b] > cn[b] * 0.2 {
                have[b] = true
                for c in 0..<3 { cr[b * 3 + c] /= ck[b]; gm[c] += Double(cr[b * 3 + c]) }
                gc += 1
            } else { cr[b * 3] = 0; cr[b * 3 + 1] = 0; cr[b * 3 + 2] = 0 }
        }
        if gc == 0 { return }
        for c in 0..<3 { gm[c] /= Double(gc) }
        if gc < bw * bh {
            for b in 0..<(bw * bh) where !have[b] { cr[b * 3] = Float(gm[0]); cr[b * 3 + 1] = Float(gm[1]); cr[b * 3 + 2] = Float(gm[2]) }
            for _ in 0..<220 {
                for by in 0..<bh {
                    for bx in 0..<bw {
                        let b = by * bw + bx
                        if have[b] { continue }
                        let l = by * bw + ((bx + bw - 1) % bw), r = by * bw + ((bx + 1) % bw)
                        let u = by > 0 ? (by - 1) * bw + bx : b, d = by < bh - 1 ? (by + 1) * bw + bx : b
                        for c in 0..<3 { cr[b * 3 + c] = (cr[l * 3 + c] + cr[r * 3 + c] + cr[u * 3 + c] + cr[d * 3 + c]) * 0.25 }
                    }
                }
            }
        }
        for y in 0..<H {
            let fy = min(Float(bh) - 1.001, max(0, (Float(y) + 0.5) / Float(B) - 0.5))
            let y0 = Int(fy), ty = fy - Float(y0), y1 = y0 + 1
            for x in 0..<W {
                let p = y * W + x
                if known[p] { continue }
                var fx = (Float(x) + 0.5) / Float(B) - 0.5
                if fx < 0 { fx += Float(bw) }
                let x0 = Int(fx), x1 = (x0 + 1) % bw, tx = fx - Float(x0)
                for c in 0..<3 {
                    let a: Float = cr[(y0 * bw + x0) * 3 + c] * (1 - tx) + cr[(y0 * bw + x1) * 3 + c] * tx
                    let b2: Float = cr[(y1 * bw + x0) * 3 + c] * (1 - tx) + cr[(y1 * bw + x1) * 3 + c] * tx
                    let v = Int((a * (1 - ty) + b2 * ty).rounded())
                    out[p * 4 + c] = UInt8(max(0, min(255, v)))
                }
            }
        }
    }
}

/// Match patches in overlapping camera planes, then distribute the angular error
/// across the whole sphere. Each measurement is a pair of unit rays in world space.
enum SphereAlignment {
    typealias Ray = SIMD3<Double>
    typealias Point = SIMD2<Double>
    static func dot(_ a:Ray,_ b:Ray)->Double { a.x*b.x+a.y*b.y+a.z*b.z }
    static func cross(_ a:Ray,_ b:Ray)->Ray {
        Ray(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x)
    }
    static func norm(_ v:Ray)->Double { sqrt(dot(v,v)) }
    static func rotate(_ v:Ray,_ w:Ray)->Ray {
        let t = norm(w)
        guard t > 1e-10 else { return v }
        let axis = w/t
        return v*cos(t) + cross(axis,v)*sin(t) + axis*(dot(axis,v)*(1-cos(t)))
    }
    private struct Plane {
        let w:Int,h:Int, f:Double
        let x:Ray,y:Ray,z:Ray
        var luma:[Double]
        init(_ s:PanoShot,_ tanL:Double) {
            func col(_ i:Int)->Ray { Ray(Double(s.R[i]),Double(s.R[i+3]),Double(s.R[i+6])) }
            x = col(0); y = col(1); z = col(2)
            let step = max(1,Int(ceil(Double(max(s.w,s.h))/360)))
            w = s.w/step; h = s.h/step; f = Double(max(w,h)-1)/(2*tanL)
            var values = [Double](); values.reserveCapacity(w*h)
            for j in 0..<h {
                for i in 0..<w {
                    var sum = 0
                    for dy in 0..<step {
                        var p = ((j*step+dy)*s.w+i*step)*4
                        for _ in 0..<step {
                            sum += Int(s.rgba[p])+2*Int(s.rgba[p+1])+Int(s.rgba[p+2]); p += 4
                        }
                    }
                    values.append(Double(sum)/Double(4*step*step))
                }
            }
            luma = values
        }
        func ray(_ p:Point)->Ray {
            let d = x*(p.x-Double(w-1)*0.5) + y*(Double(h-1)*0.5-p.y) - z*f
            return d/norm(d)
        }
        func project(_ d:Ray)->Point? {
            let depth = -dot(z,d)
            guard depth > 0.05 else { return nil }
            let p = Point(Double(w-1)*0.5+dot(x,d)*f/depth,Double(h-1)*0.5-dot(y,d)*f/depth)
            return p.x >= 0 && p.x < Double(w-1) && p.y >= 0 && p.y < Double(h-1) ? p : nil
        }
        func value(_ p:Point)->Double {
            let i = Int(p.x), j = Int(p.y), k = j*w+i
            let a = p.x-Double(i), b = p.y-Double(j)
            let u = (1-a)*luma[k]+a*luma[k+1], v = (1-a)*luma[k+w]+a*luma[k+w+1]
            return u*(1-b)+v*b
        }
    }
    private struct Match {
        let i:Int,j:Int,a:Ray,b:Ray
    }
    // Sample in the second plane, reproject the entire patch into the first.
    // Normalized correlation removes local brightness and contrast differences.
    private static func match(_ p:Point,_ a:Plane,_ b:Plane)->Point? {
        var ref = [Double](), taps = [Point]()
        for v in -3...3 {
            for u in -3...3 {
                let q = p+Point(Double(u)*1.6,Double(v)*1.6)
                guard let source = a.project(b.ray(q)) else { return nil }
                ref.append(a.value(source)); taps.append(q)
            }
        }
        let count = Double(ref.count), mean = ref.reduce(0,+)/count
        var power = 0.0
        for i in ref.indices { ref[i] -= mean; power += ref[i]*ref[i] }
        if power < 25*count { return nil }
        func score(_ delta:Point)->Double {
            if p.x+delta.x < 5 || p.y+delta.y < 5 || p.x+delta.x >= Double(b.w-6) || p.y+delta.y >= Double(b.h-6) { return -1 }
            var sum = 0.0, sq = 0.0, cov = 0.0
            for k in taps.indices {
                let t = b.value(taps[k]+delta)
                sum += t; sq += t*t; cov += ref[k]*t
            }
            let variance = sq-sum*sum/count
            return variance > 12*count ? cov/sqrt(variance*power) : -1
        }
        var best = Point.zero, peak = -1.0
        var candidates = [(Point,Double)]()
        for v in -6...6 {
            for u in -6...6 {
                let d = Point(Double(2*u),Double(2*v)), r = score(d)
                if r > peak { peak = r; best = d }
                if r > 0.6 { candidates.append((d,r)) }
            }
        }
        guard peak > 0.65 else { return nil }
        for step in [1.0,0.5,0.25] {
            let center = best
            for v in -1...1 {
                for u in -1...1 where u != 0 || v != 0 {
                    let q = center+Point(Double(u)*step,Double(v)*step), s = score(q)
                    if s > peak { peak = s; best = q }
                }
            }
        }
        if peak < 0.87 { return nil }
        for (q,r) in candidates where r > peak-0.045 && max(abs(q.x-best.x),abs(q.y-best.y)) > 3 { return nil }
        return p+best
    }
    static func refine(_ shots:[PanoShot],_ tanL:Double,_ check:(Float,String)throws->Void) throws -> [PanoShot] {
        guard shots.count > 1,shots.allSatisfy({ min($0.w,$0.h) >= 64 }) else { return shots }
        let planes = shots.map { Plane($0,tanL) }
        let n = planes.count
        var links = [Match]()
        for i in planes.indices {
            try check(0.02+0.13*Float(i)/Float(n),"分析重叠纹理与相机角度…")
            let a = planes[i]
            let candidates = ((i+1)..<n).filter { dot(a.z,planes[$0].z) > cos(2*atan(tanL*1.22)) }
                .sorted { dot(a.z,planes[$0].z) > dot(a.z,planes[$1].z) }
            for j in candidates.prefix(10) {
                let b = planes[j]
                var pairs = [Match]()
                for v in 1...9 {
                    for u in 1...7 {
                        let p = Point(Double(b.w*u)/8,Double(b.h*v)/10)
                        guard a.project(b.ray(p)) != nil,let q = match(p,a,b) else { continue }
                        pairs.append(Match(i:i,j:j,a:b.ray(p),b:b.ray(q)))
                    }
                }
                if pairs.count >= 3 { links.append(contentsOf:pairs) }
            }
        }
        if links.isEmpty { return shots }
        // Robust small-angle iteration. Keep the first pose fixed to avoid global drift.
        var corrections = [Ray](repeating:.zero,count:n)
        let maxCorrection = min(0.095,0.18*tanL)
        for pass in 0..<65 {
            var sum = [Ray](repeating:.zero,count:n), weights = [Double](repeating:0,count:n)
            let cutoff = max(0.001, min(0.025, tanL*(pass < 9 ? 0.035 : 0.009)))
            for l in links {
                let e = cross(rotate(l.a,corrections[l.i]),rotate(l.b,corrections[l.j]))
                let weight = 1/(1+dot(e,e)/(cutoff*cutoff))
                sum[l.i] += e*weight; sum[l.j] -= e*weight
                weights[l.i] += weight; weights[l.j] += weight
            }
            for i in 1..<n where weights[i] > 0.3 {
                corrections[i] += (sum[i]-corrections[i]*0.015)*(0.66/weights[i])
                let size = norm(corrections[i])
                if size > maxCorrection { corrections[i] *= maxCorrection/size }
            }
        }
        return shots.indices.map { i in
            let p = planes[i], s = shots[i]
            let columns = [p.x,p.y,p.z].map { rotate($0,corrections[i]) }
            let matrix = (0..<9).map { Float(columns[$0%3][$0/3]) }
            return PanoShot(w:s.w,h:s.h,rgba:s.rgba,R:matrix)
        }
    }
}
