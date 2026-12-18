import UIKit
import CoreImage
import CoreVideo

// MARK: - 折射渲染（液态玻璃的自绘版）

/// 取景画面一份缩小的副本 + 一个定时器：每隔一会儿，给每个「小玻璃控件」从取景画面里裁出它背后的那一块，
/// 套上玻璃透镜（CIGlassLozenge：边缘把背后的画面向内折弯），再轻轻虚化提亮，贴回控件里。
/// 只有控件在取景框上面、尺寸不大（短边 ≤ 90）时才折射，其余情况露出底下的模糊，不会出错。
final class GlassRefractHub {
    static let shared = GlassRefractHub()
    weak var stage: UIView?                                        // 取景容器；设了才会折射
    private let views = NSHashTable<DualBackdrop>.weakObjects()
    private var link: CADisplayLink?
    // Read one existing preview buffer on demand. No work on the capture queue.
    var preview:(()->CVPixelBuffer?)?
    private let renderQ = DispatchQueue(label: "lucida.glass.refract", qos: .userInitiated)
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private var busy = false

    func register(_ v: DualBackdrop) {
        views.add(v)
        if link == nil {
            let l = CADisplayLink(target: HubTarget(self), selector: #selector(HubTarget.tick))
            l.preferredFramesPerSecond = 15
            l.add(to: .main, forMode: .common)
            link = l
        }
    }

    func unregister(_ v: DualBackdrop) {
        views.remove(v)
        if views.count == 0 { link?.invalidate(); link = nil }
    }

    fileprivate func tick() {
        guard !busy, dualClassicGlass,UIApplication.shared.applicationState == .active,
              let stage = stage,let win = stage.window,win.isKeyWindow,
              !stage.isHidden,stage.bounds.width > 0,stage.bounds.height > 0 else { return }
        let stageRect = stage.convert(stage.bounds, to: win)
        let scale = min(2, win.screen.scale)
        struct Job { let view: DualBackdrop; let rect: CGRect }
        var jobs: [Job] = []
        for v in views.allObjects {
            guard v.mode == .refract, v.window === win, !v.isHidden, v.alpha > 0.02, v.bounds.width > 4, v.bounds.height > 4 else { continue }
            if min(v.bounds.width, v.bounds.height) > 90 { if v.refractReady { v.showRefraction(nil) }; continue }
            var a: CGFloat = 1; var p: UIView? = v
            while let q = p { a *= q.alpha; if q.isHidden { a = 0; break }; p = q.superview }
            let r = v.convert(v.bounds, to: win)
            if a < 0.02 || !r.intersects(stageRect) { if v.refractReady { v.showRefraction(nil) }; continue }
            jobs.append(Job(view: v, rect: r))
        }
        guard !jobs.isEmpty,let buffer = preview?() else { return }
        busy = true
        let fit = stageRect
        renderQ.async { [weak self] in
            guard let self = self else { return }
            let input = CIImage(cvPixelBuffer:buffer)
            let k = min(1,640/max(input.extent.width,input.extent.height))
            let small = input.transformed(by:CGAffineTransform(scaleX:k,y:k))
            guard let image = self.ci.createCGImage(small,from:small.extent) else {
                DispatchQueue.main.async { self.busy = false }; return
            }
            var out: [(DualBackdrop, CGImage?)] = []
            for j in jobs { out.append((j.view, self.render(image, fit: fit, rect: j.rect, scale: scale))) }
            DispatchQueue.main.async {
                if dualClassicGlass {
                    for (v,img) in out where v.window != nil { v.showRefraction(img) }
                }
                self.busy = false
            }
        }
    }

    /// 把「取景画面按 aspect-fit 铺进 stage」后，rect 那一块（窗口坐标）裁出来，做玻璃透镜
    private func render(_ cg: CGImage, fit: CGRect, rect: CGRect, scale: CGFloat) -> CGImage? {
        let iw = CGFloat(cg.width), ih = CGFloat(cg.height)
        let s = min(fit.width / iw, fit.height / ih)
        let ox = fit.minX + (fit.width - iw * s) / 2, oy = fit.minY + (fit.height - ih * s) / 2
        // 图像（y 向上）→ 控件本地（y 向上，单位 = 像素）
        let t = CGAffineTransform(a: s * scale, b: 0, c: 0, d: s * scale, tx: (ox - rect.minX) * scale, ty: (rect.maxY - oy - s * ih) * scale)
        let W = rect.width * scale, H = rect.height * scale
        let box = CGRect(x: 0, y: 0, width: W, height: H)
        var img = CIImage(cgImage: cg).transformed(by: t).clampedToExtent()
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.setValue(img, forKey: kCIInputImageKey); blur.setValue(2.0 * scale, forKey: kCIInputRadiusKey)
            if let o = blur.outputImage { img = o.clampedToExtent() }
        }
        let horizontal = W >= H
        let r = min(W, H) / 2
        let p0 = horizontal ? CGPoint(x: r, y: H / 2) : CGPoint(x: W / 2, y: r)
        let p1 = horizontal ? CGPoint(x: W - r, y: H / 2) : CGPoint(x: W / 2, y: H - r)
        if let lens = CIFilter(name: "CIGlassLozenge") {
            lens.setValue(img, forKey: kCIInputImageKey)
            lens.setValue(CIVector(cgPoint: p0), forKey: "inputPoint0")
            lens.setValue(CIVector(cgPoint: p1), forKey: "inputPoint1")
            lens.setValue(r, forKey: kCIInputRadiusKey)
            lens.setValue(1.35, forKey: "inputRefraction")
            if let o = lens.outputImage { img = o.clampedToExtent() }
        }
        if let cc = CIFilter(name: "CIColorControls") {                       // 玻璃比背后的画面略亮、略鲜
            cc.setValue(img, forKey: kCIInputImageKey)
            cc.setValue(0.05, forKey: kCIInputBrightnessKey); cc.setValue(1.18, forKey: kCIInputSaturationKey)
            if let o = cc.outputImage { img = o }
        }
        return ci.createCGImage(img.cropped(to: box), from: box)
    }
}

private final class HubTarget: NSObject {
    private weak var hub: GlassRefractHub?
    init(_ h: GlassRefractHub) { hub = h }
    @objc func tick() { hub?.tick() }
}
