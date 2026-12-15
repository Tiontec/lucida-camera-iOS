import Foundation

/// 球形全景拼接引擎（3.6.0）。移植自网页版澄影的 makeStitcher，和安卓的 PanoStitcher.java 是同一套算法（坐标约定、覆盖范围、
/// 融合权重、曝光增益、补洞都一样）。安卓那边的纯 Java 版本在电脑上用合成场景跑过验证（水平一圈误差 0.4/255、完整球面 100% 覆盖、
/// 东北天姿态换算 + 起点对齐的端到端误差 0.3/255）；这里是逐行对照的 Swift 版本。
///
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
    /// 真正的 360° 拼接（3.11.0）：水平一圈 + 可选的天顶 / 天底两张。
    /// 水平照片还是走原来的 stitch；天顶 / 天底照片单独按「极冠」贴到等距柱状图的最上 / 最下一条带里，
    /// 与水平部分的重叠处按融合权重混合（和 stitch 内部同一套加权平均）。
    /// 天顶 / 天底传 nil（没拍）时那两块由 stitch 原有的补洞逻辑用周围颜色填上。
    static func stitchSpherical(_ horizon: [PanoShot], fovLongDeg: Double, zenith: PanoShot?, nadir: PanoShot?, outW: Int, progress: ((Float, String) -> Bool)?) throws -> PanoStitchResult {
        var all = horizon
        if zenith != nil { all.append(zenith!) }
        if nadir != nil { all.append(nadir!) }
        var res = try stitch(all, fovLongDeg: fovLongDeg, outW: outW) { f, m in
            if let p = progress { return p(f, m) }
            return true
        }
        // 没有上下照片就不用再处理（补洞已经把没拍到的填了）
        guard zenith != nil || nadir != nil else { return res }
        let W = res.w, H = res.h
        let tanL = tan(fovLongDeg * Double.pi / 360)
        // 极冠半径（像素）：照片短边视角 ≈ 2·atan(tanL·h/w)，它在球面上盖住距极点那么大的角。
        // 用照片「竖直方向覆盖角」的一半换算到输出行数，再放宽 10% 保证接上一圈重叠。
        var r0 = H / 2
        if let z = zenith {
            let ty = z.w >= z.h ? tanL * Double(z.h) / Double(z.w) : tanL
            r0 = Int((atan(ty) / Double.pi) * Double(H) * 1.1)
        }
        r0 = max(2, min(H / 2, r0))
        let zenithRows = zenith != nil ? r0 : 0
        let nadirStart = H - (nadir != nil ? r0 : 0)
        // 权重：距极点 r0 行以内是照片自己的地盘（权重向边缘线性降到 0），外面只剩水平照片的贡献
        var acc = [Float](repeating: 0, count: W * H * 3)
        var wsum = [Float](repeating: 0, count: W * H)
        for y in 0..<H {
            let inZenith = y < zenithRows
            let inNadir = y >= nadirStart
            if !inZenith && !inNadir { continue }
            let shot = inZenith ? zenith! : nadir!
            let src = (inZenith ? zenith! : nadir!).rgba
            for x in 0..<W {
                let p = y * W + x
                let horiz = res.known[p] ? 1 : 0
                if horiz == 0 {
                    // 水平没拍到的像素：直接用上下照片的值
                    if let c = pixel(of: inZenith ? zenith! : nadir!, lon: (Double(x) + 0.5) / Double(W) * 2 * Double.pi - Double.pi,
                                     lat: Double.pi / 2 - (Double(y) + 0.5) / Double(H) * Double.pi, tanL: tanL) {
                        acc[p * 3] = c.0; acc[p * 3 + 1] = c.1; acc[p * 3 + 2] = c.2
                        wsum[p] = 1
                    }
                    continue
                }
                // 极冠内的权重：从极点 1 → 边缘 0（离极点越近越信上下照片）
                let dy = inZenith ? Double(zenithRows - y) : Double(y - nadirStart + 1)
                let t = Float(max(0, min(1, 1 - dy / Double(max(1, r0)))))
                let w = t * t
                if w <= 0 { continue }
                guard let c = pixel(of: shot, lon: (Double(x) + 0.5) / Double(W) * 2 * Double.pi - Double.pi,
                                    lat: Double.pi / 2 - (Double(y) + 0.5) / Double(H) * Double.pi, tanL: tanL) else { continue }
                acc[p * 3] = w * c.0 + Float(horiz) * Float(res.rgba[p * 4])
                acc[p * 3 + 1] = w * c.1 + Float(horiz) * Float(res.rgba[p * 4 + 1])
                acc[p * 3 + 2] = w * c.2 + Float(horiz) * Float(res.rgba[p * 4 + 2])
                wsum[p] = w + Float(horiz)
            }
        }
        for y in 0..<H {
            let inZenith = y < zenithRows, inNadir = y >= nadirStart
            guard inZenith || inNadir else { continue }
            for x in 0..<W {
                let p = y * W + x
                if wsum[p] > 0 {
                    let inv = 1 / wsum[p]
                    res.rgba[p * 4] = UInt8(max(0, min(255, Int((acc[p * 3] * inv).rounded()))))
                    res.rgba[p * 4 + 1] = UInt8(max(0, min(255, Int((acc[p * 3 + 1] * inv).rounded()))))
                    res.rgba[p * 4 + 2] = UInt8(max(0, min(255, Int((acc[p * 3 + 2] * inv).rounded()))))
                }
            }
        }
        return res
    }

    /// 在等距柱状图的 (lon, lat) 处从一张照片取双线性插值颜色（照片姿态 R：相机 → 世界）
    private static func pixel(of s: PanoShot, lon: Double, lat: Double, tanL: Double) -> (Float, Float, Float)? {
        let cl = cos(lat)
        let dx = Float(cl * sin(lon)), dy = Float(sin(lat)), dz = Float(-cl * cos(lon))
        let R = s.R
        let zc = R[2] * dx + R[5] * dy + R[8] * dz
        if zc >= -1e-6 { return nil }
        let fw = s.w, fh = s.h
        let tx = fw >= fh ? tanL : tanL * Double(fw) / Double(fh)
        let ty = fw >= fh ? tanL * Double(fh) / Double(fw) : tanL
        let nx = R[0] * dx + R[3] * dy + R[6] * dz
        let ny = R[1] * dx + R[4] * dy + R[7] * dz
        let ix = Float(Double(nx) / Double(-zc) / tx), iy = Float(Double(ny) / Double(-zc) / ty)
        if ix <= -1 || ix >= 1 || iy <= -1 || iy >= 1 { return nil }
        let px = (ix + 1) * Float(fw - 1) * 0.5, py = (1 - iy) * Float(fh - 1) * 0.5
        var x0 = Int(px), y0 = Int(py)
        if x0 >= fw - 1 { x0 = fw - 2 }
        if y0 >= fh - 1 { y0 = fh - 2 }
        if x0 < 0 { x0 = 0 }
        if y0 < 0 { y0 = 0 }
        let fx = px - Float(x0), fy = py - Float(y0)
        let i = (y0 * fw + x0) * 4, j = i + fw * 4
        let a = (1 - fx) * (1 - fy), b = fx * (1 - fy), c2 = (1 - fx) * fy, e = fx * fy
        let r = Float(s.rgba[i]) * a + Float(s.rgba[i + 4]) * b + Float(s.rgba[j]) * c2 + Float(s.rgba[j + 4]) * e
        let g = Float(s.rgba[i + 1]) * a + Float(s.rgba[i + 5]) * b + Float(s.rgba[j + 1]) * c2 + Float(s.rgba[j + 5]) * e
        let bl = Float(s.rgba[i + 2]) * a + Float(s.rgba[i + 6]) * b + Float(s.rgba[j + 2]) * c2 + Float(s.rgba[j + 6]) * e
        return (r, g, bl)
    }
}

enum PanoStitcher {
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
    static func stitch(_ shots: [PanoShot], fovLongDeg: Double, outW: Int, progress: ((Float, String) -> Bool)?) throws -> PanoStitchResult {
        let n = shots.count, outH = outW / 2
        if n == 0 { throw PanoError.message("没有照片") }
        let tanL = tan(fovLongDeg * Double.pi / 360)
        let check: (Float, String) throws -> Void = { f, m in
            if let p = progress, !p(f, m) { throw PanoStitchCancelled() }
        }
        try check(0.02, "准备拼接…")

        // 1) 曝光 / 白平衡增益（低分辨率）
        let gains = try solveGains(shots, tanL, check)

        // 2) 按条带投影并融合
        let T = Tables(outW, outH)
        var out = [UInt8](repeating: 0, count: outW * outH * 4)
        var known = [Bool](repeating: false, count: outW * outH)
        let strip = max(16, min(128, 4_000_000 / outW))
        var sR = [Float](repeating: 0, count: outW * strip), sG = sR, sB = sR, sW = sR
        var knownCount = 0
        var knownArea = 0.0
        var ys = 0
        while ys < outH {
            let ye = min(outH, ys + strip), rows = ye - ys, base = ys * outW
            for q in 0..<(rows * outW) { sR[q] = 0; sG[q] = 0; sB[q] = 0; sW[q] = 0 }
            for i in 0..<n {
                let s = shots[i]
                let gr = gains[i * 3], gg = gains[i * 3 + 1], gb = gains[i * 3 + 2]
                s.rgba.withUnsafeBufferPointer { d in
                    cover(s, tanL, T, ys, ye - 1) { idx, px, py, w in
                        let c = sample(d, s.w, s.h, px, py)
                        let q = idx - base
                        sR[q] += w * gr * c.0; sG[q] += w * gg * c.1; sB[q] += w * gb * c.2; sW[q] += w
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
        fillHoles(&out, known, outW, outH, knownCount)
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
            try check(0.02 + 0.2 * Float(i + 1) / Float(n), "匹配曝光 / 白平衡…")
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
