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
    static func shotHierarchy(of view: UIView, size: CGSize) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            _ = view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: false)   // false：不强制提交，隐藏状态不会闪到屏幕上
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
        let img = shotHierarchy(of: v, size: size)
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
private struct SettingsWaveLiveStage: View {
    let content: UIImage
    let source: CGRect
    @ObservedObject var model: SettingsWaveModel
    let onFinish: () -> Void

    private var style: DistortionWaveStyle {
        var s = DistortionWaveStyle.vertical
        s.aberration = 0.35          // 与截图版一致（库里的默认是 0.78）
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
    /// 启动画面用的实时版（相机页启动时调用，不需要从外面控制）。
    /// onStageUp：舞台第一帧已把 content 画上屏时调用（撤掉真正的启动画面视图）。
    static func playLive(on host: UIViewController, content: UIImage, source: CGRect, onStageUp: @escaping () -> Void) {
        _ = playInteractive(on: host, content: content, source: source, forward: true) { _ in }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: onStageUp)
    }

    /// 实时版（可中途倒放）：覆盖层不拦触摸，触摸落到下面真实的界面。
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

    /// 在 host 上播一次波浪；结束后移除覆盖层，再调用 completion
    /// 在 host 上播一次波浪；结束后移除覆盖层，再调用 completion（旧的截图版，设置页已不再使用）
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
    static let aboutRevision = 1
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
        let img = SettingsWave.shotHierarchy(of: v, size: size)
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
            let content = SettingsWave.shotHierarchy(of: nav.view, size: size)      // 现在看到的（设置）
            (to as? SettingsPageViewController)?.rebuild()
            nav.pushViewController(to, animated: false)                             // 新页直接放好，底下是真实页面
            activeModel = SettingsWaveRunner.playInteractive(on: nav, content: content, source: SettingsWave.source(for: size), forward: true) { endedRevealed in
                activeModel = nil
                if !endedRevealed { nav.popViewController(animated: false) }       // 中途返回倒放到了设置
            }
        case .refract:
            let content = SettingsWave.shotHierarchy(of: nav.view, size: size)      // 现在看到的（设置）：截图
            var revealed: UIImage? = nil
            if let k = cacheKey, let cached = AboutSnapshot.load(k) { revealed = cached }
            let shot = revealed ?? refractShotPage(to, in: nav.view, size: size)    // 新页：截图（关于页用缓存）
            if let k = cacheKey, revealed == nil { AboutSnapshot.save(shot, k) }
            activeModel = SettingsWaveRunner.playStatic(on: nav, content: content, revealed: shot, forward: true) { endedRevealed in
                activeModel = nil
                if endedRevealed { nav.pushViewController(to, animated: false) }   // 波浪结束：正式放入页面栈
            }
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
            let content = SettingsWave.shotHierarchy(of: under.view, size: size)   // 要回到的（设置）
            activeModel = SettingsWaveRunner.playInteractive(on: nav, content: content, source: SettingsWave.source(for: size), forward: false) { _ in
                activeModel = nil
                nav.popViewController(animated: false)
            }
        case .refract:
            let content = SettingsWave.shotHierarchy(of: under.view, size: size)   // 要回到的（设置）：截图
            let revealed = SettingsWave.shotHierarchy(of: nav.view, size: size)    // 现在看到的（会被收回）：截图
            activeModel = SettingsWaveRunner.playStatic(on: nav, content: content, revealed: revealed, forward: false) { _ in
                activeModel = nil
                nav.popViewController(animated: false)
            }
        }
    }
}
