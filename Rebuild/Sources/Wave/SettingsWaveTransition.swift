import UIKit
import SwiftUI

/// 设置 ⇄ 故障报告 的切换波浪（DistortionWavesKit，MIT，Jakub Antalik；见 LICENSES/DistortionWaves-MIT.txt）。
/// 只在 iOS 17 及以上播放；更低版本，或开了「减少动态效果」，直接用原来的切换。
enum SettingsWave {
    /// 设置里的「波浪动效」：微模糊 4 pt；无模糊 0.01（管线不变，几乎不模糊）
    static var blurRadius: Double { 0.01 }      // 苹果不再有「微模糊」：液态玻璃折射失效时就是无模糊

    /// 「波浪动效」（存的值 → 含义）：soft = 快速冷启动（默认，实时波浪，和安卓一样）；clear = 截图折射（静态截图 + 折射）。
    /// 「无」这个选项已经删掉；以前存过 none 的，统一当作快速冷启动。
    enum Mode { case live, refract }
    static func mode(forKey key: String) -> Mode { SettingsStore.get(key) == "clear" ? .refract : .live }
    /// 开屏波浪用哪种（设置 → 界面与外观 → 波浪动画 → 开屏波浪动画选择）
    static var splashMode: Mode { mode(forKey: "waveBlur") }
    /// 应用内其他波浪（设置页 → 故障日记 / 关于 等）用哪种（「其他波浪动画选择」）
    static var otherMode: Mode { mode(forKey: "otherWaveBlur") }
    /// 「其他波浪动画」开关：关掉后，除开屏外应用内所有波浪都不播，直接切换页面
    static var otherOn: Bool { canPlay && SettingsStore.get("otherWave") != "0" }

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

/// 实时版舞台（快速冷启动，和安卓的实时波浪一样）：content 是「要带走的」画面（静态截图）；revealed 一侧什么都不画，
/// 波浪扫过的区域直接透出下面真实的界面 —— 不截图新页、边播边能点。波浪边缘、彩色光环、折射都和截图折射一样，只是下面是真的。
@available(iOS 17.0, *)
private struct SettingsWaveLiveStage: View {
    let content: UIImage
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
            EmptyView()
        }
        .ignoresSafeArea()
        .onAppear {
            // 第一帧先停在起点，再翻转，动画才会开始（前进：false → true；返回：true → false）
            DispatchQueue.main.async { model.isRevealed = !model.startRevealed }
        }
    }
}

@available(iOS 17.0, *)
enum SettingsWaveRunner {
    /// 启动画面用的实时波浪（相机页启动时调用，不需要从外面控制）。
    /// onStageUp：舞台第一帧已把 content 画上屏时调用（这时才撤掉真正的启动画面视图，中间不会露出真界面）。
    static func playLive(on host: UIViewController, content: UIImage, source: CGRect, onStageUp: @escaping () -> Void) {
        _ = playInteractive(on: host, content: content, source: source, forward: true) { _ in }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: onStageUp)
    }

    /// 实时波浪（可中途倒放）：覆盖层不拦触摸，触摸落到下面真实的界面。
    /// forward = true：content 被波浪带走，露出下面的真实页面；forward = false：波浪收回，content 重新盖回来。
    /// 返回的模型用来控制（翻转 isRevealed）；播完时 completion 告诉调用方「是否停在 revealed 一侧」。
    @discardableResult
    static func playInteractive(on host: UIViewController, content: UIImage, source: CGRect, forward: Bool, completion: @escaping (Bool) -> Void) -> SettingsWaveModel {
        let model = SettingsWaveModel(startRevealed: !forward)
        var hosting: UIHostingController<SettingsWaveLiveStage>?
        var finished = false
        let stage = SettingsWaveLiveStage(content: content, source: source, model: model, onFinish: {
            guard !finished else { return }
            finished = true
            if let hc = hosting {
                hc.willMove(toParent: nil)
                hc.view.removeFromSuperview()
                hc.removeFromParent()
            }
            hosting = nil
            completion(model.isRevealed)
        })
        let hc = UIHostingController(rootView: stage)
        hosting = hc
        hc.view.backgroundColor = .clear
        hc.view.isUserInteractionEnabled = false        // 关键：触摸全程落到下面的真实界面（返回按钮可以点）
        host.addChild(hc)
        hc.view.frame = host.view.bounds
        hc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.addSubview(hc.view)
        hc.didMove(toParent: host)
        return model
    }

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
        switch SettingsWave.otherMode {
        case .live:
            // 快速冷启动 = 和安卓一样的实时波浪：设置的截图盖在上面被波浪带走，新页面真的放在下面，波浪扫过的地方露出它（实时、能点）。
            let content = SettingsWave.shotHierarchy(of: nav.view, size: size)      // 现在看到的（设置）：截图
            // 先用同一张截图把屏幕盖住：SwiftUI 的波浪舞台第一帧可能晚一拍，这拍里不能露出下面的新页面
            let cover = UIImageView(image: content)
            cover.frame = nav.view.bounds
            cover.isUserInteractionEnabled = false
            nav.view.addSubview(cover)
            (to as? SettingsPageViewController)?.rebuild()
            nav.pushViewController(to, animated: false)
            nav.view.bringSubviewToFront(cover)
            nav.view.layoutIfNeeded()
            activeModel = SettingsWaveRunner.playInteractive(on: nav, content: content, source: SettingsWave.source(for: size), forward: true) { endedRevealed in
                activeModel = nil
                if !endedRevealed { nav.popViewController(animated: false) }       // 中途按返回：倒放回设置，把新页面拿掉
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { cover.removeFromSuperview() }   // 舞台已经盖在上面，遮盖可以撤了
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
        switch SettingsWave.otherMode {
        case .live:
            // 和安卓一样：波浪收回，设置页的截图重新盖回来；波浪退走的地方，下面是真实的故障报告页，收完再正式回到设置。
            // 要回到的设置页是离屏的：必须先放进窗口渲染一次再截（以前直接截离屏页面是空白，这就是「返回黑屏」的原因）
            let content = refractShotPage(under, in: nav.view, size: size)
            activeModel = SettingsWaveRunner.playInteractive(on: nav, content: content, source: SettingsWave.source(for: size), forward: false) { endedRevealed in
                activeModel = nil
                if !endedRevealed { nav.popViewController(animated: false) }       // 收完：正式回到设置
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
