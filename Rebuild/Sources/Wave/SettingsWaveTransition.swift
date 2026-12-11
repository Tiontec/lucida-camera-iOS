import UIKit
import SwiftUI

/// 设置 ⇄ 故障报告 的切换波浪（DistortionWavesKit，MIT，Jakub Antalik；见 LICENSES/DistortionWaves-MIT.txt）。
/// 只在 iOS 17 及以上播放；更低版本，或开了「减少动态效果」，直接用原来的切换。
enum SettingsWave {
    /// 设置里的「波浪动效」：微模糊 4 pt；无模糊 0.01（管线不变，几乎不模糊）
    static var blurRadius: Double { 0.01 }      // 苹果不再有「微模糊」：液态玻璃折射失效时就是无模糊

    /// 苹果端「波浪动效」（存的值 → 含义）：soft = 快速冷启动（默认，实时版）；clear = 截图折射（静态截图 + 折射）；none = 无
    enum Mode { case live, refract, none }
    static var mode: Mode {
        switch SettingsStore.get("waveBlur") {
        case "clear": return .refract
        case "none": return .none
        default: return .live
        }
    }

    static var canPlay: Bool {
        if #available(iOS 17.0, *) { return !UIAccessibility.isReduceMotionEnabled }
        return false
    }

    /// 光源：屏幕底部的一条（与安卓版一致）
    static func source(for size: CGSize) -> CGRect {
        CGRect(x: 20, y: size.height - 92, width: size.width - 40, height: 58)
    }

    /// 截取屏幕上正在显示的视图（能截到系统渲染的内容，例如相机预览）
    /// afterScreenUpdates：false = 截「已经显示在屏幕上的样子」（不强制提交，不会闪）；
    /// true = 先把刚加进窗口、还没渲染过的视图提交渲染一次再截。**刚放进窗口的新页面必须用 true**：用 false 截到的是空白透明图，
    /// 波浪扫过的地方就什么都露不出来（录屏里「播完波浪还停在原页面、过一会儿才跳过去」就是这个原因）。
    static func shotHierarchy(of view: UIView, size: CGSize, afterScreenUpdates: Bool = false) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            _ = view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: afterScreenUpdates)
        }
    }

    /// 把还没显示的页面临时放进窗口（放在最底层，外面的东西盖住它），截下它真实的样子，截完立刻拿掉。
    /// 液态玻璃之类的系统效果只有在窗口里才能截到。
    static func shotPageInWindow(_ vc: UIViewController, in host: UIView, size: CGSize) -> UIImage {
        vc.loadViewIfNeeded()
        (vc as? SettingsPageViewController)?.rebuild()          // 内容在 viewWillAppear 里生成，截图前先生成
        let v = vc.view!
        v.removeFromSuperview()
        host.insertSubview(v, at: 0)
        v.frame = CGRect(origin: .zero, size: size)
        v.setNeedsLayout()
        v.layoutIfNeeded()
        let img = shotHierarchy(of: v, size: size, afterScreenUpdates: true)   // 刚放进窗口的页面必须强制渲染再截，否则是空白
        v.removeFromSuperview()
        return img
    }

    /// 把一个视图的当前样子画成图片（离屏也可以）
    static func snapshot(of view: UIView, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            view.layer.render(in: ctx.cgContext)
        }
    }
}

/// 截图折射舞台：两张截图；翻转开关 = 播放；中途翻回去 = 从当前进度倒放
@available(iOS 17.0, *)
private struct SettingsWaveRefractStage: View {
    let content: UIImage
    let revealed: UIImage
    let source: CGRect
    @ObservedObject var model: SettingsWaveModel
    let onFinish: () -> Void

    private var style: DistortionWaveStyle {
        var s = DistortionWaveStyle.vertical
        s.aberration = 0.35          // 与截图折射一致（库里的默认是 0.78）
        s.blur = SettingsWave.blurRadius
        return s
    }

    var body: some View {
        DistortionWave(isRevealed: model.isRevealed, source: source, style: style, onFinish: onFinish) {
            Image(uiImage: content).resizable().ignoresSafeArea()
        } revealed: {
            Image(uiImage: revealed).resizable().ignoresSafeArea()
        }
        .ignoresSafeArea()
        .onAppear {
            // 第一帧先停在起点，再翻转，动画才会开始（前进：false → true；返回：true → false）
            DispatchQueue.main.async { model.isRevealed = !model.startRevealed }
        }
    }
}

/// 可以从外面控制的开关：翻转 = 播放；中途翻回去 = 从当前位置倒放
@available(iOS 17.0, *)
final class SettingsWaveModel: ObservableObject {
    @Published var isRevealed: Bool {
        didSet { onFlip?(isRevealed) }
    }
    var onFlip: ((Bool) -> Void)?                 // 玻璃罩的动画跟着它倒放
    let startRevealed: Bool
    init(startRevealed: Bool) {
        self.startRevealed = startRevealed
        self.isRevealed = startRevealed
    }
}

/// 实时版舞台：content 是「要带走的」画面（静态截图）；revealed 一侧什么都不画，
/// 波浪扫过的区域直接透出下面真实的界面 —— 不截图、边播边能点。
@available(iOS 17.0, *)
enum SettingsWaveRunner {
    /// 截图折射（静态）：两张截图 + 折射；返回模型，用来中途倒放。completion(是否停在 revealed 一侧)
    @discardableResult
    static func playStatic(on host: UIViewController, content: UIImage, revealed: UIImage, forward: Bool, completion: @escaping (Bool) -> Void) -> SettingsWaveModel {
        let model = SettingsWaveModel(startRevealed: !forward)
        var hosting: UIHostingController<SettingsWaveRefractStage>?
        var finished = false
        let stage = SettingsWaveRefractStage(content: content, revealed: revealed, source: SettingsWave.source(for: host.view.bounds.size), model: model) {
            guard !finished else { return }
            finished = true
            if let hc = hosting {
                hc.willMove(toParent: nil)
                hc.view.removeFromSuperview()
                hc.removeFromParent()
            }
            hosting = nil
            completion(model.isRevealed)
        }
        let hc = UIHostingController(rootView: stage)
        hosting = hc
        hc.view.backgroundColor = .clear
        hc.view.isUserInteractionEnabled = false
        host.addChild(hc)
        hc.view.frame = host.view.bounds
        hc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.addSubview(hc.view)
        hc.didMove(toParent: host)
        return model
    }
}

/// 关于澄影的截图缓存：内容没改就复用；关于页内容改了，就把 SettingsWaveNav.aboutRevision 加 1
enum AboutSnapshot {
    private static func url(_ key: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("aboutSnapshot-\(key).png")
    }
    static func load(_ key: String) -> UIImage? { UIImage(contentsOfFile: url(key).path) }
    static func save(_ img: UIImage, _ key: String) {
        guard let data = img.pngData() else { return }
        try? data.write(to: url(key), options: .atomic)
    }
}

/// 设置页的导航：设置 → 故障报告 / 关于澄影（前进），返回（后退）。三种模式：快速冷启动（实时）、截图折射（静态）、无
@available(iOS 17.0, *)
enum SettingsWaveNav {
    /// 正在播的波浪：播的过程中按返回 = 从当前进度倒放
    static var activeModel: SettingsWaveModel?
    /// 关于页内容改了，就把它 +1（缓存的截图会重新生成）
    static let aboutRevision = 2        // 2：旧版本可能把「空白截图」缓存下来了，加 1 让它们作废、重新截
    static var aboutCacheKey: String { "\(AppInfo.version)-\(AppInfo.build)-r\(aboutRevision)" }

    /// 把还没显示的页面临时放进窗口截图，截完立即移除（液态玻璃之类的效果只有在窗口里才能截到）
    private static func refractShotPage(_ vc: UIViewController, in host: UIView, size: CGSize) -> UIImage {
        vc.loadViewIfNeeded()
        (vc as? SettingsPageViewController)?.rebuild()
        let v = vc.view!
        v.removeFromSuperview()
        host.insertSubview(v, at: 0)
        v.frame = CGRect(origin: .zero, size: size)
        v.setNeedsLayout()
        v.layoutIfNeeded()
        let img = SettingsWave.shotHierarchy(of: v, size: size, afterScreenUpdates: true)   // 同上
        v.removeFromSuperview()
        return img
    }

    /// 前进：设置 → 故障报告 / 关于澄影
    static func forward(nav: UINavigationController, to: UIViewController, cacheKey: String? = nil) {
        let size = nav.view.bounds.size
        nav.view.layoutIfNeeded()
        switch SettingsWave.mode {
        case .none:
            nav.pushViewController(to, animated: false)
        case .live:
            let content = SettingsWave.shotHierarchy(of: nav.view, size: size)      // 现在看到的（设置）：截图盖在最上面
            (to as? SettingsPageViewController)?.rebuild()
            nav.pushViewController(to, animated: false)                             // 故障报告放在下面，圆形区域露出真实页面
            nav.view.layoutIfNeeded()
            activeModel = SettingsWaveRunner.playMask(on: nav, content: content, source: SettingsWave.source(for: size)) { revealed in
                activeModel = nil
                if !revealed { nav.popViewController(animated: false) }            // 中途按返回：回到设置
            }
        case .refract:
            let content = SettingsWave.shotHierarchy(of: nav.view, size: size)      // 现在看到的（设置）：截图
            // 1) 先用设置的截图把屏幕盖住（看起来一点没变）；2) 把新页面「真的」放进去（在截图下面）并渲染；
            // 3) 新页面渲染过之后再截它的样子；4) 波浪扫过的地方露出的就是新页面，走完时它已经在那里，不会再「停一下才跳过去」。
            let cover = UIImageView(image: content)
            cover.frame = nav.view.bounds
            cover.isUserInteractionEnabled = false
            nav.view.addSubview(cover)
            (to as? SettingsPageViewController)?.rebuild()
            nav.pushViewController(to, animated: false)
            nav.view.bringSubviewToFront(cover)
            nav.view.layoutIfNeeded()
            to.view.layoutIfNeeded()
            let shot: UIImage
            if let k = cacheKey, let cached = AboutSnapshot.load(k) {
                shot = cached                                                       // 关于页用缓存
            } else {
                shot = SettingsWave.shotHierarchy(of: to.view, size: size, afterScreenUpdates: true)   // 新页：必须强制渲染一次再截
                if let k = cacheKey { AboutSnapshot.save(shot, k) }
            }
            activeModel = SettingsWaveRunner.playStatic(on: nav, content: content, revealed: shot, forward: true) { endedRevealed in
                activeModel = nil
                if !endedRevealed { nav.popViewController(animated: false) }       // 中途按返回：回到设置（新页面已经在栈里，要拿掉）
            }
            cover.removeFromSuperview()                                             // 波浪舞台已经盖在上面（第一帧和 cover 一模一样）
        }
    }

    /// 返回：故障报告 / 关于澄影 → 设置
    static func back(nav: UINavigationController) {
        let stack = nav.viewControllers
        guard stack.count >= 2, activeModel == nil else { return }
        let under = stack[stack.count - 2]
        let size = nav.view.bounds.size
        nav.view.layoutIfNeeded()
        under.loadViewIfNeeded()
        (under as? SettingsPageViewController)?.rebuild()                         // 右边的当前值要刷新
        under.view.frame = CGRect(origin: .zero, size: size)
        under.view.layoutIfNeeded()
        switch SettingsWave.mode {
        case .none:
            nav.popViewController(animated: false)
        case .live:
            let top = nav.viewControllers[nav.viewControllers.count - 1]           // 故障报告（当前页）
            let content = SettingsWave.shotHierarchy(of: nav.view, size: size)     // 现在看到的（故障报告）：截图盖在最上面
            nav.popViewController(animated: false)                                 // 设置页露到下面
            nav.view.layoutIfNeeded()
            activeModel = SettingsWaveRunner.playMask(on: nav, content: content, source: SettingsWave.source(for: size)) { revealed in
                activeModel = nil
                if !revealed { nav.pushViewController(top, animated: false) }      // 中途按返回：故障报告回来
            }
        case .refract:
            let top = nav.viewControllers[nav.viewControllers.count - 1]           // 故障报告 / 关于（当前页）
            let revealed = SettingsWave.shotHierarchy(of: nav.view, size: size)    // 现在看到的（会被收回）：截图
            // 先用它的截图盖住屏幕，再把设置真的放出来并渲染，渲染后再截设置的样子（没渲染过的页面截出来是空白）
            let cover = UIImageView(image: revealed)
            cover.frame = nav.view.bounds
            cover.isUserInteractionEnabled = false
            nav.view.addSubview(cover)
            nav.popViewController(animated: false)                                 // 设置页露到下面
            nav.view.bringSubviewToFront(cover)
            nav.view.layoutIfNeeded()
            under.view.layoutIfNeeded()
            let content = SettingsWave.shotHierarchy(of: under.view, size: size, afterScreenUpdates: true)   // 要回到的（设置）：截图
            activeModel = SettingsWaveRunner.playStatic(on: nav, content: content, revealed: revealed, forward: false) { endedRevealed in
                activeModel = nil
                if endedRevealed { nav.pushViewController(top, animated: false) }  // 中途又翻回去：故障报告回来
            }
            cover.removeFromSuperview()
        }
    }
}


// MARK: - 圆形遮罩揭示（苹果实时版）
// 内容截图盖在真实页面上，圆形区域从光源逐帧扩大，露出下面真实的页面。没有折射、没有空视图，不会黑屏。
// 进度 0 = 全部是截图，1 = 全部露出真实页面；中途翻转 isRevealed 会从当前进度反向。

@available(iOS 17.0, *)
enum SettingsMaskEase {
    static let forwardDuration: Double = 3.62
    static let returnDuration: Double = 3.62 / 1.45
    /// 与安卓 PathInterpolator(0.22, 1, 0.36, 1) 相同的三次贝塞尔
    static func value(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let s = (low + high) / 2
            let r = 1 - s
            let bx = 3 * r * r * s * 0.22 + 3 * r * s * s * 0.36 + s * s * s
            if bx < x { low = s } else { high = s }
        }
        let s = (low + high) / 2
        let r = 1 - s
        return 3 * r * s * s + s * s * s
    }
}

@available(iOS 17.0, *)
private final class MaskRevealDriver: NSObject {
    let overlay: UIView
    let mask = CAShapeLayer()
    let center: CGPoint
    let maxR: CGFloat
    var progress: Double = 0
    private var from: Double = 0
    private var to: Double = 0
    private var t0: CFTimeInterval = 0
    private var dur: Double = 0
    private var link: CADisplayLink?
    var onDone: ((Bool) -> Void)?

    init(overlay: UIView, center: CGPoint) {
        self.overlay = overlay
        self.center = center
        let b = overlay.bounds
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: b.width, y: 0), CGPoint(x: 0, y: b.height), CGPoint(x: b.width, y: b.height)]
        var m: CGFloat = 0
        for c in corners { m = max(m, hypot(c.x - center.x, c.y - center.y)) }
        self.maxR = m
        super.init()
        mask.frame = b
        update()
    }

    func setTarget(_ target: Double) {
        from = progress
        to = target
        let full = target == 1 ? SettingsMaskEase.forwardDuration : SettingsMaskEase.returnDuration
        dur = full * abs(target - from)
        t0 = CACurrentMediaTime()
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(tick))
            l.add(to: .main, forMode: .common)
            link = l
        }
    }

    @objc private func tick() {
        let k = dur <= 0 ? 1.0 : min(1.0, (CACurrentMediaTime() - t0) / dur)
        progress = from + (to - from) * SettingsMaskEase.value(k)
        update()
        if k >= 1 {
            link?.invalidate()
            link = nil
            let done = onDone
            onDone = nil
            done?(to == 1)
        }
    }

    private func update() {
        let r = CGFloat(progress) * maxR
        let path = UIBezierPath(rect: overlay.bounds)
        path.append(UIBezierPath(arcCenter: center, radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: true))
        mask.path = path.cgPath
        mask.fillRule = .evenOdd
    }
}

@available(iOS 17.0, *)
extension SettingsWaveRunner {
    /// 圆形遮罩揭示：content 是盖在最上面的截图，圆形区域露出下面真实的页面。completion(是否走完)
    @discardableResult
    static func playMask(on host: UIViewController, content: UIImage, source: CGRect, completion: @escaping (Bool) -> Void) -> SettingsWaveModel {
        let model = SettingsWaveModel(startRevealed: false)
        let overlay = UIImageView(image: content)
        overlay.frame = host.view.bounds
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.isUserInteractionEnabled = false
        host.view.addSubview(overlay)
        let driver = MaskRevealDriver(overlay: overlay, center: CGPoint(x: source.midX, y: source.midY))
        overlay.layer.mask = driver.mask
        driver.onDone = { revealed in
            overlay.removeFromSuperview()
            completion(revealed)
        }
        model.onFlip = { revealed in driver.setTarget(revealed ? 1 : 0) }
        model.isRevealed = true
        return model
    }
}
