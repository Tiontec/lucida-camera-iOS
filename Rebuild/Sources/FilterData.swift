import UIKit

/// 滤镜影调：「原画面」+ 6 个模拟风格（数值取自网页版 11.6.x 的 FILTERS，按 -100~+100 刻度）。
/// 与安卓的 FilterState.java 一一对应：同样的 sid、名称、说明、数值（tools/check_filters.py 会比对两端）。
///
/// 用法：选中的滤镜是全局的（前后摄共用）。GradeState.math(_:) 会把它并进「滤镜层」参数（FilterParams），
/// 所以预览、拍照、录像（都走 GradeState.apply）自动都带上滤镜。
struct FilterItem {
    let sid: String, name: String, desc: String
    let con: Double, sat: Double, hi: Double, sh: Double, tmp: Double, cl: Double, sp: Double, gr: Double, hal: Double
    let tint: [Double], shd: [Double]

    init(_ sid: String, _ name: String, _ desc: String,
         con: Double = 0, sat: Double = 0, hi: Double = 0, sh: Double = 0, tmp: Double = 0, cl: Double = 0, sp: Double = 0, gr: Double = 0, hal: Double = 0,
         tint: [Double] = [0, 0, 0], shd: [Double] = [0, 0, 0]) {
        self.sid = sid; self.name = name; self.desc = desc
        self.con = con; self.sat = sat; self.hi = hi; self.sh = sh; self.tmp = tmp; self.cl = cl; self.sp = sp; self.gr = gr; self.hal = hal
        self.tint = tint; self.shd = shd
    }
    var isNone: Bool { sid == "none" }

    /// 换算成着色器用的参数（照抄网页版 filterParamsFor）
    var params: FilterParams? {
        if isNone { return nil }
        var o = FilterParams()
        o.con = con / 100; o.sat = sat / 100; o.hi = hi / 100; o.sh = sh / 100
        o.tmp = tmp / 100 * 2; o.cl = cl / 100 * 1.6; o.sp = sp / 100 * 2; o.gr = gr / 100 * 0.35; o.hal = hal
        o.tint = tint; o.shd = shd
        return o
    }
}

enum FilterStore {
    // 顺序和数值必须与安卓的 FilterState.java、网页版 FILTERS 一致
    static let items: [FilterItem] = [
        FilterItem("none", "原画面", "不应用滤镜"),
        FilterItem("leicanat", "徕卡自然纪实", "Leica Natural · 人文、街拍、日常人像", con: 8, sat: -8, hi: -20, sh: -8, tmp: 2, sp: 8),
        FilterItem("leicabw", "徕卡黑白", "Leica Monochrom · 黑白人像、建筑、纪实", con: 22, sat: -100, hi: -15, sh: -18, cl: 12, gr: 10),
        FilterItem("portra", "Kodak Portra 400", "人像、奶油肤色、柔和胶片", con: -10, sat: -8, hi: -25, sh: 12, tmp: 4, gr: 12),
        FilterItem("classic", "Fujifilm Classic Chrome", "旅行、街拍、青蓝阴影", con: 12, sat: -18, hi: -15, sh: -8, gr: 6, tint: [-0.012, 0.004, 0.012]),
        FilterItem("zeiss", "蔡司清透", "Zeiss-inspired Clear · 风景、建筑、清晰通透", con: 10, sat: 5, hi: -12, sh: 5, cl: 12, sp: 10),
        FilterItem("cine800", "CineStill 800T 电影夜景", "夜景、霓虹、城市电影感", con: 15, sat: 8, hi: -20, sh: -12, gr: 14, hal: 0.5, shd: [-0.03, 0.02, 0.04]),
    ]

    private static let key = "lucida.dual2.filterSid"
    private static let lock = NSLock()
    private static var _sel: Int = {
        let sid = UserDefaults.standard.string(forKey: "lucida.dual2.filterSid") ?? "none"
        return FilterStore.items.firstIndex { $0.sid == sid } ?? 0       // 写全类型名：静态属性初始化里不依赖「省略类型名」的查找规则，编译更稳
    }()

    /// 当前选中的滤镜下标（0 = 原画面）。预览线程会读，界面线程会写
    static var selected: Int { lock.lock(); defer { lock.unlock() }; return _sel }
    static var current: FilterItem { items[max(0, min(items.count - 1, selected))] }
    static var isOn: Bool { selected > 0 }

    /// 选一个滤镜：存档，并让前后摄的调色表重新计算
    static func select(_ i: Int) {
        let n = max(0, min(items.count - 1, i))
        lock.lock(); _sel = n; lock.unlock()
        UserDefaults.standard.set(items[n].sid, forKey: key)
        DualSettings.shared.gradeBack.refresh()
        DualSettings.shared.gradeFront.refresh()
    }

    /// 把滤镜并进已有的滤镜层参数（质感 / 颗粒）：数值相加，饱和度下限 -1
    static func merged(with base: FilterParams?, filter: FilterItem? = nil) -> FilterParams? {
        guard let f = (filter ?? current).params else { return base }
        guard var o = base else { return f }
        o.con += f.con; o.sat += f.sat; o.hi += f.hi; o.sh += f.sh; o.tmp += f.tmp
        o.cl += f.cl; o.sp += f.sp; o.gr += f.gr; o.hal += f.hal
        for i in 0..<3 { o.tint[i] += f.tint[i]; o.shd[i] += f.shd[i] }
        o.sat = max(-1, o.sat)
        return o
    }
}

// MARK: - 缩略图（CPU 上算一遍滤镜层的颜色部分；清晰度 / 颗粒 / 光晕是空间运算，缩略图不画）

enum FilterThumbs {
    private static func lum(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
    private static func sstep(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = max(0, min(1, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
    private static func c01(_ v: Double) -> Double { max(0, min(1, v)) }

    /// 对一个像素（0..1）套用滤镜的颜色部分：高光 / 阴影 → 色温 / 色调 → 对比 → 饱和度
    static func shade(_ f: FilterItem, _ r0: Double, _ g0: Double, _ b0: Double) -> (Double, Double, Double) {
        var r = r0, g = g0, b = b0
        if !f.isNone, let p = f.params {
            let yy = lum(r, g, b), wH = sstep(0.45, 1, yy), wS = 1 - sstep(0, 0.55, yy)
            let kk = (1 + p.hi * 0.5 * wH) * (1 + p.sh * 0.8 * wS)
            r *= kk; g *= kk; b *= kk
            r *= 1 + p.tmp * 0.5; b *= 1 - p.tmp * 0.5
            r += p.tint[0] + p.shd[0] * wS; g += p.tint[1] + p.shd[1] * wS; b += p.tint[2] + p.shd[2] * wS
            let kc = 1 + p.con * 0.8
            r = 0.5 + (r - 0.5) * kc; g = 0.5 + (g - 0.5) * kc; b = 0.5 + (b - 0.5) * kc
            let y2 = lum(r, g, b), ks = max(0, 1 + p.sat)
            r = y2 + (r - y2) * ks; g = y2 + (g - y2) * ks; b = y2 + (b - y2) * ks
        }
        return (c01(r), c01(g), c01(b))
    }

    /// 样张：天空渐变 + 地面 + 暖色皮肤圆 + 红 / 蓝 / 绿三块色卡 + 一点高光（和安卓同一张）
    static func scene(_ u: Double, _ v: Double) -> (Double, Double, Double) {
        var r, g, b: Double
        if v < 0.58 {
            let t = v / 0.58
            r = 0.36 + 0.50 * t; g = 0.58 + 0.22 * t; b = 0.88 - 0.06 * t
        } else {
            let t = (v - 0.58) / 0.42
            r = 0.30 - 0.20 * t; g = 0.50 - 0.30 * t; b = 0.24 - 0.14 * t
        }
        let dx = u - 0.5, dy = v - 0.40
        if dx * dx + dy * dy < 0.020 { r = 0.86; g = 0.64; b = 0.52 }
        if dx * dx + dy * dy < 0.020 && dy < -0.07 { r = 0.22; g = 0.15; b = 0.12 }
        if v > 0.74 && v < 0.90 {
            if u > 0.08 && u < 0.26 { r = 0.85; g = 0.12; b = 0.14 }
            else if u > 0.40 && u < 0.60 { r = 0.12; g = 0.35; b = 0.85 }
            else if u > 0.74 && u < 0.92 { r = 0.18; g = 0.72; b = 0.26 }
        }
        let sx = u - 0.84, sy = v - 0.12
        if sx * sx + sy * sy < 0.004 { r = 1; g = 0.98; b = 0.90 }
        return (r, g, b)
    }

    /// 画一张 w×h 的缩略图
    static func image(_ f: FilterItem, width w: Int, height h: Int) -> UIImage? {
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let s = scene((Double(x) + 0.5) / Double(w), (Double(y) + 0.5) / Double(h))
                let c = shade(f, s.0, s.1, s.2)
                let i = (y * w + x) * 4
                px[i] = UInt8((c.0 * 255).rounded()); px[i + 1] = UInt8((c.1 * 255).rounded()); px[i + 2] = UInt8((c.2 * 255).rounded()); px[i + 3] = 255
            }
        }
        let data = Data(px)
        guard let prov = CGDataProvider(data: data as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}
