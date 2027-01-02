import UIKit
import Photos
import AVKit
import AVFoundation
import CoreMotion
import os        // os_proc_available_memory()

/// 原生双摄相机界面：取景（引擎合成的画面）+ 顶部 / 底部控件 + 变焦转盘 + 调色面板 + 设置 + 相册。
final class DualCamViewController: UIViewController, UIGestureRecognizerDelegate {
    enum Mode { case photo, video, night }
    struct Item { var kind: String; var url: URL; var saved: Bool }

    var startMode: Mode = .photo
    var onFinish: (([Item], String?, String?) -> Void)?

    private let engine = DualCamEngine()
    private let st = DualSettings.shared
    private var mode: Mode = .photo
    private var modeIndex: Int { mode == .video ? 0 : (mode == .night ? 2 : 1) }
    private var nightBusy = false
    private var items: [Item] = []
    private var finished = false, ready = false, reconfiguring = false
    private var saving = 0 { didSet { if isViewLoaded { statusChanged() } } }
    private var wantUW = false
    private var wantTele = false
    private var torchOn = false
    private let gridView = DualGridView(), levelView = DualLevelView(), countLabel = UILabel()
    private let motion = CMMotionManager()
    private var counting = false, countLeft = 0
    private var countTimer: Timer?
    private var recTimer: Timer?
    private var recStart = Date()
    private let yellow = UIColor(red: 1, green: 0.84, blue: 0.04, alpha: 1)

    private let stage = UIView()
    private let zoomCtl = DualZoomControl()
    private let bottomBar = UIView()
    private let shutter = UIButton(type: .custom)
    private let shutterFace = UIView()
    private let shutterRing = UIView()
    private let thumb = UIButton(type: .custom)
    private let modeSlider = GlassModeSlider(items: ["视频", "照片", "夜景"], selected: 1, itemWidth: UIScreen.main.bounds.width < 370 ? 43 : 56)     // 视频 / 照片：液态玻璃胶囊滑块（iPhone 相机同款）
    private let toastBox = DualToastView()
    private let hintStack = UIStackView()          // 取景框左上角：实况计时 + 提示条，从上往下排
    private let timerLabel = UILabel()
    private var timerTop: NSLayoutConstraint!   // 调色盘打开时录像时间往下让开参数栏
    private let spinner = UIActivityIndicatorView(style: .large)
    private let specPill = DualPillButton()
    private let dolbyPill = DualPillButton()
    private let specPanel = UIView()
    private var specSegs: [GlassSegmented] = []
    private let specBack = DualBackdrop(radius: 20)
    private var roundBtns: [DualCircleButton] = []
    private var btnBack: DualCircleButton!, btnLive: DualCircleButton!, btnPalette: DualCircleButton!, btnSettings: DualCircleButton!
    private var btnMore: DualCircleButton!
    private var btnMotion: DualCircleButton!
    private var motionRequested = false
    private var motionFeedbackPending = false
    private var motionAvailable = false
    private var btnLayout: DualCircleButton!, btnShape: DualCircleButton!, btnMirror: DualCircleButton!, btnTorch: DualCircleButton!, btnSwap: DualCircleButton!
    private let palette = DualPalettePanel()
    private let readout = UILabel(), presetLabel = UILabel()
    private var paletteOpen = false
    private let pageDots = PresetDots()
    // 实况连拍：每张各自一行进度（取景框左上角），全部拍完 / 存完后一起消失
    private final class LiveTask {
        let output = StudioProfile.current["输出"]
        let before = StudioProfile.current.before
        let n: Int, t0 = Date(), total: Double, photo: URL
        let cid = UUID().uuidString        // 实况标识：拍照和合成视频时就写进去（存相册时不用再加工）
        var actualDur = 0.0                // 实际录到的秒数（写 Live Photo 元数据用，比请求的时长更准）
        var stillDone = false, stillOK = false
        var rendered = false
        var photoTagged = false, movTagged = false
        var liveDone = false, mov: URL?, stillAt = 0.0, err: String?
        var phase = 0                      // 0 录制中 · 1 合成保存中 · 2 完成 · 3 失败
        var note = ""
        let row = PaddedLabel()
        init(n: Int, total: Double, photo: URL) { self.n = n; self.total = total; self.photo = photo }
    }
    private var liveTasks: [LiveTask] = []
    private var liveSeq = 0
    private let liveStack = UIStackView()
    /// 灵动岛：屏幕顶部中间，拍实况时显示进度（设置关掉时不显示）
    private let islandView = UIView()
    private let islandLabel = UILabel()
    private var islandWidthC: NSLayoutConstraint?
    private var islandHeightC: NSLayoutConstraint?
    private var liveTick: Timer?
    private var liveHideToken = 0
    private let focusBox = FocusIndicator()
    private var focusBack = true, biasBase: Float = 0, exposureDragging = false, pipDragging = false
    private var stageFrame = CGRect.zero
    private var lastAspect: CGFloat = 0
    private var pipDragStart = CGPoint.zero

    override var prefersStatusBarHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    // MARK: - 生命周期

    /// 当前模式的片门全开：双摄读「双摄设置」里的，单摄读「取景与拍摄」里单摄的
    private var fullNow: Bool { engine.dual ? st.fullSensor : SettingsStore.bool("sFull") }
    private var skinMasc: UIImageView?
    /// 变焦放大取景框（左上角）
    private let zoomMini = DualZoomMiniView()
    private var zoomFrameThreshold: CGFloat { CGFloat(Double(st.zoomFrame) ?? 10) }
    /// 皮肤（设置 → 外观 → 皮肤）：原中版 = 黑底；大肥鱼 = 深蓝底 + 吉祥物（图片取自 11.6.x 网页，位置是近似的）
    func applySkin() {
        let fish = dualSkinIsFish
        view.backgroundColor = fish ? UIColor(red: 0.024, green: 0.039, blue: 0.094, alpha: 1) : .black
        view.viewWithTag(420718)?.removeFromSuperview()
        if let skin = SkinLibrary.active {
            view.backgroundColor = skin.background ?? .black
            if let image = skin.wallpaper {
                let paper = UIImageView(image:image); paper.tag = 420718
                paper.contentMode = .scaleAspectFill; paper.clipsToBounds = true
                paper.frame = view.bounds; paper.autoresizingMask = [.flexibleWidth,.flexibleHeight]
                view.insertSubview(paper,at:0)
            }
        }
        skinMasc?.removeFromSuperview(); skinMasc = nil
        if (fish || SkinLibrary.active?.mascot != nil) && SettingsStore.bool("mascotOn") {
            if skinMasc == nil {
                let iv = UIImageView(image: SkinLibrary.active?.mascot ?? UIImage(named: "SkinMasc"))
                iv.contentMode = .scaleAspectFit
                iv.isUserInteractionEnabled = true
                iv.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(greetMascot(_:))))
                iv.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(iv)
                NSLayoutConstraint.activate([
                    SkinLibrary.active?.right == true ? iv.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-12) : iv.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
                    iv.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -150),
                    iv.widthAnchor.constraint(equalToConstant: SkinLibrary.active?.size ?? 96),
                    iv.heightAnchor.constraint(equalTo: iv.widthAnchor, multiplier: 287.0 / 460.0)])
                skinMasc = iv
                if SettingsStore.bool("mascotJump") {
                    iv.transform = CGAffineTransform(translationX:0,y:65); iv.alpha = 0
                    UIView.animate(withDuration:0.58,delay:0.12,usingSpringWithDamping:0.6,initialSpringVelocity:0.2) { iv.alpha = 1; iv.transform = .identity }
                }
            }
            skinMasc?.isHidden = false
        } else {
            skinMasc?.isHidden = true
        }
    }

    // ───── 启动画面（3.0.0）：图标 + 澄影文字，停一会儿，波浪过渡到拍摄界面（设置里默认关闭）─────
    private var splashChecked = false

    /// 相机预览的一帧（CVPixelBuffer）转成图片（截图折射用）
    private func uiImage(from pb: CVPixelBuffer) -> UIImage? {
        let ci = CIImage(cvPixelBuffer: pb)
        guard let cg = CIContext().createCGImage(ci, from: ci.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func startSplashIfOn() {
        guard !splashChecked else { return }
        splashChecked = true
        guard SettingsStore.bool("splash") else { return }   // 关闭：快速打开
        let splash = UIView(frame: view.bounds)
        splash.backgroundColor = UIColor(red: 0.043, green: 0.055, blue: 0.110, alpha: 1)                   // LaunchBG = #0B0E1C
        splash.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let logo = UIImageView(image: UIImage(named: "LaunchIcon"))                                          // 图标 + 澄影文字
        logo.contentMode = .scaleAspectFit
        logo.frame = splash.bounds.insetBy(dx: splash.bounds.width * 0.18, dy: splash.bounds.height * 0.22)
        logo.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        splash.addSubview(logo)
        view.addSubview(splash)
        let t0 = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self = self else { splash.removeFromSuperview(); return }
            splash.isUserInteractionEnabled = false                                // 启动画面本身也不拦触摸了
            // 开了「减少动态效果」/ 系统太旧：不播波浪，直接开始拍摄。
            // 快速冷启动（和安卓一样的实时波浪，下面是真实的相机界面）；截图折射：见 waitMainScreenThenRefract
            if !SettingsWave.canPlay {
                splash.removeFromSuperview()
            } else if #available(iOS 17.0, *) {
                if SettingsWave.splashMode == .refract {
                    self.waitMainScreenThenRefract(splash: splash, t0: t0)
                } else {
                    let size = self.view.bounds.size
                    let launchImg = SettingsWave.shotHierarchy(of: splash, size: size)     // 启动画面截图（波浪要带走的）
                    SettingsWaveRunner.playLive(on: self, content: launchImg, source: SettingsWave.source(for: size)) {
                        splash.removeFromSuperview()                                       // 舞台第一帧上屏后才撤掉真正的启动画面
                    }
                }
            } else {
                splash.removeFromSuperview()
            }
        }
    }

    /// 从 360° 全景页回来：进去前把相机会话停了，这里重新启动
    private var panoOpened = false

    /// 截图折射的开屏：折射露出来的必须是「完全打开相机之后的整个主界面」（取景画面 + 顶栏 + 底栏 + 快门 + 变焦条……），
    /// 不是只有取景框里的相机画面。等相机画面出来（引擎缓存到第一帧）再合成，最多等 5 秒；5 秒还没画面就回落到圆形遮罩。
    @available(iOS 17.0, *)
    private func waitMainScreenThenRefract(splash: UIView, t0: Date) {
        if engine.snapshotPreview() == nil, Date().timeIntervalSince(t0) < 5 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self = self else { splash.removeFromSuperview(); return }
                self.waitMainScreenThenRefract(splash: splash, t0: t0)
            }
            return
        }
        let size = view.bounds.size
        let launchImg = SettingsWave.shotHierarchy(of: splash, size: size)         // 启动画面截图（波浪要带走的）
        if let pb = engine.snapshotPreview(), let cam = uiImage(from: pb) {
            let mainImg = composeMainScreen(excluding: splash, camera: cam)
            SettingsWaveRunner.playStatic(on: self, content: launchImg, revealed: mainImg, forward: true) { _ in
                splash.removeFromSuperview()
            }
        } else {
            // 5 秒还没有相机画面：回落到实时波浪（下面就是真实界面，不需要相机截图）
            SettingsWaveRunner.playLive(on: self, content: launchImg, source: SettingsWave.source(for: size)) {
                splash.removeFromSuperview()
            }
        }
    }

    /// 把「现在拍摄界面本来的样子」合成一张图（不含开屏画面）：
    /// 取景区用相机最后一帧（所见即所得，和预览一样按 resizeAspect 放进取景区），其余每个控件按原来的叠放顺序用 drawHierarchy 画上去。
    /// 不隐藏 / 不移动任何视图，所以屏幕上不会闪一下。
    private func composeMainScreen(excluding splash: UIView, camera: UIImage) -> UIImage {
        let size = view.bounds.size
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            for sub in view.subviews where sub !== splash && !sub.isHidden && sub.alpha > 0.01 {
                if sub === stage {
                    // 取景框：先画相机画面（居中、等比放进取景区，剪在取景框里），再画取景框上的叠加层（网格 / 水平仪 / 读数 / 对焦框等）
                    ctx.cgContext.saveGState()
                    ctx.cgContext.clip(to: stage.frame)
                    let box = stage.frame
                    let k = min(box.width / camera.size.width, box.height / camera.size.height)
                    let w = camera.size.width * k, h = camera.size.height * k
                    camera.draw(in: CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h))
                    ctx.cgContext.restoreGState()
                    for o in stage.subviews where !o.isHidden && o.alpha > 0.01 {
                        _ = o.drawHierarchy(in: stage.convert(o.frame, to: view), afterScreenUpdates: false)
                    }
                } else {
                    _ = sub.drawHierarchy(in: sub.frame, afterScreenUpdates: false)
                }
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        CapturePreferences.shared.refresh()
        AlbumCache.shared.preheat()
        startSplashIfOn()
        applyWidget()
        if panoOpened { panoOpened = false; resumeCamera() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        applySkin()
        view.addSubview(zoomMini)
        engine.onOverview = { [weak self] frame, factor in self?.zoomMini.display(frame, factor: factor) }
        zoomMini.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            zoomMini.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            zoomMini.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 96),
            zoomMini.widthAnchor.constraint(equalToConstant: 86),
            zoomMini.heightAnchor.constraint(equalToConstant: 114)])
        islandView.backgroundColor = .black
        islandView.layer.borderWidth = 1
        islandView.layer.borderColor = UIColor(white: 1, alpha: 0.28).cgColor   // 黑底上的细边，看得见
        islandView.layer.cornerRadius = 18.5; islandView.layer.cornerCurve = .continuous
        islandView.isHidden = true
        islandView.isUserInteractionEnabled = false
        islandView.translatesAutoresizingMaskIntoConstraints = false
        islandLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        islandLabel.textColor = .white; islandLabel.textAlignment = .center
        islandLabel.numberOfLines = 0                             // 特别长时兜底换成两行
        islandLabel.translatesAutoresizingMaskIntoConstraints = false
        islandView.addSubview(islandLabel)
        view.addSubview(islandView)
        let iw = islandView.widthAnchor.constraint(equalToConstant: dualIslandStandardWidth)
        islandWidthC = iw
        let ih = islandView.heightAnchor.constraint(equalToConstant: 37)
        islandHeightC = ih
        NSLayoutConstraint.activate([
            islandView.heightAnchor.constraint(greaterThanOrEqualToConstant: 37), ih, iw,
            islandLabel.centerXAnchor.constraint(equalTo: islandView.centerXAnchor),
            islandLabel.centerYAnchor.constraint(equalTo: islandView.centerYAnchor),
            islandLabel.leadingAnchor.constraint(greaterThanOrEqualTo: islandView.leadingAnchor, constant: 10),
            islandLabel.trailingAnchor.constraint(lessThanOrEqualTo: islandView.trailingAnchor, constant: -10)])
        mode = startMode
        engine.dual = st.dualOn && DualCamEngine.isSupported
        engine.layout.backIsMain = engine.dual ? st.backIsMain : !st.singleFront
        engine.layout.mirrorFront = st.mirror
        engine.layout.border = st.border
        engine.layout.style = st.pipStyleSplit ? .split : .pip
        buildUI()
        setupShortcuts(); installCaptureTools(); refreshStudio()
        view.insertSubview(zoomMini, aboveSubview: stage)              // 取景区不能盖住变焦小框
        engine.onMotionState = { [weak self] requested, supported, status in
            self?.showMotionState(requested, supported, status)
        }
        engine.onPressure = { [weak self] m in self?.say(m, 3.5) }
        applyGlass()
        refreshThumb()
        spinner.startAnimating()
        requestPermissions { [weak self] videoOK, audioOK in
            guard let self = self else { return }
            guard videoOK else { self.finish(code: "denied", msg: "没有相机权限"); return }
            self.view.layoutIfNeeded()
            let spec = self.currentSpec()
            self.engine.sessionQueue.async {
                do {
                    var note = ""
                    do { note = try self.engine.configure(spec, wantAudio: audioOK) }
                    catch let e as DualError where self.engine.dual {
                        // 上次开着双摄、这次开不了：退回单摄，并告诉用户为什么
                        self.engine.dual = false
                        var l = self.engine.layout; l.backIsMain = !self.st.singleFront; self.engine.layout = l
                        DispatchQueue.main.async { self.st.dualOn = false }
                        note = try self.engine.configure(spec, wantAudio: audioOK)
                        note = "双摄不可使用（\(e.message)），已退回单摄。" + note
                    }
                    DispatchQueue.main.async {
                        self.afterConfigured(note)
                        self.engine.fullRate = self.st.fullRate
                        self.engine.start()
                    }
                } catch let e as DualError {
                    switch e {
                    case .unsupported(let m): DispatchQueue.main.async { self.finish(code: "unsupported", msg: m) }
                    case .failed(let m): DispatchQueue.main.async { self.finish(code: "error", msg: m) }
                    }
                } catch { DispatchQueue.main.async { self.finish(code: "error", msg: error.localizedDescription) } }
            }
        }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(runtimeError(_:)), name: .AVCaptureSessionRuntimeError, object: nil)
        nc.addObserver(self, selector: #selector(interrupted(_:)), name: .AVCaptureSessionWasInterrupted, object: nil)
        nc.addObserver(self, selector: #selector(interruptionEnded(_:)), name: .AVCaptureSessionInterruptionEnded, object: nil)
    }
    deinit { UIDevice.current.endGeneratingDeviceOrientationNotifications(); dragLink?.invalidate(); NotificationCenter.default.removeObserver(self) }

    private func requestPermissions(_ done: @escaping (Bool, Bool) -> Void) {
        func ask(_ type: AVMediaType, _ cb: @escaping (Bool) -> Void) {
            switch AVCaptureDevice.authorizationStatus(for: type) {
            case .authorized: cb(true)
            case .notDetermined: AVCaptureDevice.requestAccess(for: type) { ok in DispatchQueue.main.async { cb(ok) } }
            default: cb(false)
            }
        }
        ask(.video) { v in guard v else { done(false, false); return }; ask(.audio) { a in done(true, a) } }
    }

    private func currentSpec() -> DualSpec {
        var s = DualSpec(); s.res = st.res; s.fps = st.fps; s.full = fullNow; s.ultraWide = wantUW; s.tele = wantTele
        s.hdr = st.hdr; s.dolby = st.dolby && mode == .video
        s.aspect = stageFrame.height > 0 ? stageFrame.width / stageFrame.height : 9.0 / 16.0
        let cfg = StudioProfile.current
        if mode == .photo && st.liveOn {
            if cfg.edge > 1920 { s.res = 2160 }
            if cfg.edge == 1920 && cfg["实况规格"] > 0 { s.res = max(1080,s.res) }
            if cfg.fps > 0 { s.fps = cfg.fps }
            if s.fps == 120 { s.res = min(s.res,1080) }
        }
        return s
    }

    private func afterConfigured(_ note: String) {
        spinner.stopAnimating(); ready = true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6) { [weak self] in
            guard let self = self else { return }
            self.applyWidget(); CaptureQueue.shared.recover(self)
        }
        engine.liveEnabled = st.liveOn && mode == .photo
        if !note.isEmpty { say(note, 4.5) }
        syncZoomRange(resetTo: nil)
        syncSpecPill(); syncButtons(); syncOverlays()
        engine.layout.pipRadius = pipRadiusValue()
    }

    // MARK: - 网格线 / 水平仪 / 倒计时

    /// 按设置显示 / 隐藏网格线和水平仪（水平仪开着才读陀螺仪）
    private func syncOverlays() {
        gridView.isHidden = minimal || !st.gridLines
        levelView.isHidden = minimal || !st.level
        if !panoOpened, st.level, motion.isDeviceMotionAvailable {
            if !motion.isDeviceMotionActive {
                motion.deviceMotionUpdateInterval = 1.0 / 30
                motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
                    guard let g = m?.gravity else { return }
                    self?.levelView.apply(gx: g.x, gy: g.y, gz: g.z)
                }
            }
        } else if motion.isDeviceMotionActive { motion.stopDeviceMotionUpdates() }
    }

    private func startCountdown(_ sec: Int, then fire: @escaping () -> Void) {
        counting = true; countLeft = sec
        func show() {
            countLabel.text = "\(countLeft)"; countLabel.isHidden = false
            countLabel.transform = CGAffineTransform(scaleX: 1.35, y: 1.35); countLabel.alpha = 0.3
            UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseOut]) { self.countLabel.transform = .identity; self.countLabel.alpha = 1 }
            if self.st.countVibrate {
                // 相机在录音时 iOS 默认会压掉震动，要明确允许
                try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 1)
            }
        }
        show()
        countTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            self.countLeft -= 1
            if self.countLeft > 0 { show(); return }
            t.invalidate(); self.countTimer = nil
            self.counting = false; self.countLabel.isHidden = true
            fire()
        }
    }

    private func cancelCountdown(say msg: Bool = true) {
        guard counting else { return }
        countTimer?.invalidate(); countTimer = nil
        counting = false; countLabel.isHidden = true
        if msg { say("已取消倒计时") }
    }

    // MARK: - 布局

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let W = view.bounds.width, H = view.bounds.height
        let top = view.safeAreaInsets.top, bot = max(view.safeAreaInsets.bottom, 12)
        let barH: CGFloat = 178 + bot
        let stageTop = top + 52
        let avail = H - stageTop - barH
        var sw = W, sh: CGFloat
        if fullNow { sh = min(W * 4 / 3, avail); sw = sh * 3 / 4 }
        else {
            switch st.ratio {
            case "4:3": sh = min(W * 4 / 3, avail); sw = sh * 3 / 4
            case "1:1": sh = min(W, avail); sw = sh
            default: sh = min(W * 16 / 9, avail)
            }
        }
        let f = CGRect(x: ((W - sw) / 2).rounded(), y: stageTop, width: sw.rounded(), height: sh.rounded())
        if f != stageFrame {
            stageFrame = f
            stage.frame = f
            engine.previewLayer.frame = stage.bounds
            gridView.frame = stage.bounds; levelView.frame = stage.bounds; countLabel.frame = stage.bounds
            zoomCtl.frame = CGRect(x: f.minX, y: f.maxY - 160, width: f.width, height: 160)
        }
        bottomBar.frame = CGRect(x: 0, y: H - barH, width: W, height: barH)
        // 调色盘这三个视图在动画中会带位移变换：这里用 bounds + center 摆位，不给带变换的视图赋 frame（否则会被位移带偏）
        let pf = CGRect(x: 8, y: H - bot - 286, width: W - 16, height: 280)
        let lf = CGRect(x: (W - 130) / 2, y: pf.minY - 62, width: 130, height: 26)
        let df = CGRect(x: (W - 220) / 2, y: pf.minY - 32, width: 220, height: 20)
        for (v, r) in [(palette, pf), (presetLabel, lf), (pageDots, df)] as [(UIView, CGRect)] {
            v.bounds = CGRect(origin: .zero, size: r.size); v.center = CGPoint(x: r.midX, y: r.midY)
        }
        repeatGuide.image.frame = stage.bounds
        repeatGuide.hint.frame = CGRect(x:0,y:stage.bounds.midY+60,width:stage.bounds.width,height:30)
        stats.frame = CGRect(x:max(6,stage.bounds.width-124),y:50,width:116,height:28)
        layoutShortcuts()
        spinner.center = stage.center
        layoutBottom()
    }

    // MARK: - 界面搭建

    private func rb(_ sym: String, _ size: CGFloat = 40, _ sel: Selector) -> DualCircleButton {
        let b = DualCircleButton(symbol: sym, size: size)
        b.addTarget(self, action: sel, for: .touchUpInside)
        roundBtns.append(b); return b
    }

    private func buildUI() {
        stage.backgroundColor = .black; stage.clipsToBounds = true
        stage.layer.addSublayer(engine.previewLayer)
        view.addSubview(stage)
        GlassRefractHub.shared.stage = stage
        GlassRefractHub.shared.preview = { [weak self] in self?.engine.snapshotPreview() }
        // 灵动岛贴在取景框上方：必须等取景框加入视图之后才能激活（否则启动即崩溃）
        NSLayoutConstraint.activate([
            islandView.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            islandView.topAnchor.constraint(equalTo: stage.topAnchor, constant: 10),     // 取景框里面的上方
        ])
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panStage(_:))); pan.delegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapStage(_:)))
        let dbl = UITapGestureRecognizer(target: self, action: #selector(doubleTapStage(_:))); dbl.numberOfTapsRequired = 2
        tap.require(toFail: dbl)
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(longPressStage(_:))); lp.minimumPressDuration = 0.5
        let swipeL = UISwipeGestureRecognizer(target: self, action: #selector(swipePreset(_:))); swipeL.direction = .left
        let swipeR = UISwipeGestureRecognizer(target: self, action: #selector(swipePreset(_:))); swipeR.direction = .right
        [pan, tap, dbl, lp, swipeL, swipeR].forEach { stage.addGestureRecognizer($0) }
        stage.addSubview(gridView); stage.addSubview(levelView); stage.addSubview(countLabel)
        countLabel.textAlignment = .center; countLabel.font = .systemFont(ofSize: 110, weight: .bold); countLabel.textColor = .white
        countLabel.shadowColor = UIColor(white: 0, alpha: 0.5); countLabel.shadowOffset = CGSize(width: 0, height: 2)
        countLabel.isHidden = true; countLabel.isUserInteractionEnabled = false
        view.addSubview(zoomCtl)
        zoomCtl.onZoom = { [weak self] z in
            guard let self = self else { return }
            self.engine.setZoom(back: self.mainIsBack, z, animated: true)
            self.zoomMini.update(zoom: self.mainIsBack ? z : 0, threshold: self.zoomFrameThreshold)
        }
        zoomCtl.onSettle = { [weak self] z in self?.zoomSettled(z) }

        // 顶部
        btnBack = rb("chevron.left", 40, #selector(closeTapped))
        btnLive = rb("livephoto", 40, #selector(toggleLive))
        btnPalette = rb("circle.hexagongrid.fill", 40, #selector(togglePalette))
        btnSettings = rb("gearshape.fill", 40, #selector(openSettings))
        specPill.addTarget(self, action: #selector(toggleSpecPanel), for: .touchUpInside)
        let right = UIStackView(arrangedSubviews: [btnLive, btnPalette, btnSettings]); right.spacing = 8
        btnBack.isHidden = true            // 重构版没有上一级，相机就是主界面
        dolbyPill.setTitle(UIScreen.main.bounds.width < 390 ? "杜比" : "杜比视界", for: .normal)
        dolbyPill.accessibilityLabel = "杜比视界录像"
        dolbyPill.addTarget(self, action: #selector(toggleDolby), for: .touchUpInside)
        dolbyPill.isHidden = true
        dolbyPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        specPill.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        specPill.titleLabel?.adjustsFontSizeToFitWidth = true
        specPill.titleLabel?.minimumScaleFactor = 0.6
        let left = UIStackView(arrangedSubviews: [btnBack, specPill, dolbyPill]); left.spacing = 8; left.alignment = .center
        for s in [left, right] {
            s.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(s)
            s.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4).isActive = true
        }
        specPill.heightAnchor.constraint(equalToConstant: 36).isActive = true
        dolbyPill.heightAnchor.constraint(equalToConstant: 36).isActive = true
        left.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -8).isActive = true
        left.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14).isActive = true
        right.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14).isActive = true
        buildSpecPanel()

        // 取景区信息
        for l in [readout] {
            l.textColor = .white; l.font = .systemFont(ofSize: 13, weight: .semibold); l.textAlignment = .center
            l.backgroundColor = UIColor(white: 0, alpha: 0.45); l.layer.cornerRadius = 13; l.clipsToBounds = true; l.isHidden = true
            l.translatesAutoresizingMaskIntoConstraints = false; stage.addSubview(l)
            l.centerXAnchor.constraint(equalTo: stage.centerXAnchor).isActive = true
            l.heightAnchor.constraint(equalToConstant: 26).isActive = true
        }
        readout.topAnchor.constraint(equalTo: stage.topAnchor, constant: 53).isActive = true   // 让出灵动岛的一行（10 + 37 + 6）
        readout.widthAnchor.constraint(greaterThanOrEqualToConstant: 190).isActive = true
        presetLabel.textColor = .white; presetLabel.font = .systemFont(ofSize: 13, weight: .semibold); presetLabel.textAlignment = .center
        presetLabel.backgroundColor = UIColor(white: 0, alpha: 0.45); presetLabel.layer.cornerRadius = 13; presetLabel.clipsToBounds = true; presetLabel.isHidden = true
        view.addSubview(presetLabel)
        pageDots.isUserInteractionEnabled = false; pageDots.isHidden = true
        view.addSubview(pageDots)
        // 实况进度（取景框左上角，一张一行）
        liveStack.axis = .vertical; liveStack.spacing = 4; liveStack.alignment = .leading
        liveStack.translatesAutoresizingMaskIntoConstraints = false
        // 左上角提示区：以后所有提示都出现在这里（实况计时在上，提示条在下）
        toastBox.translatesAutoresizingMaskIntoConstraints = false
        hintStack.axis = .vertical; hintStack.spacing = 6; hintStack.alignment = .leading
        hintStack.translatesAutoresizingMaskIntoConstraints = false
        hintStack.addArrangedSubview(liveStack); hintStack.addArrangedSubview(toastBox)
        stage.addSubview(hintStack)
        NSLayoutConstraint.activate([hintStack.topAnchor.constraint(equalTo: stage.topAnchor, constant: 10),
            hintStack.leadingAnchor.constraint(equalTo: stage.leadingAnchor, constant: 12),
            toastBox.widthAnchor.constraint(lessThanOrEqualTo: stage.widthAnchor, multiplier: 0.6)])
        focusBox.isHidden = true; stage.addSubview(focusBox)
        timerLabel.textColor = .white; timerLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        timerLabel.backgroundColor = UIColor(red: 0.9, green: 0.15, blue: 0.15, alpha: 1); timerLabel.layer.cornerRadius = 12
        timerLabel.clipsToBounds = true; timerLabel.textAlignment = .center; timerLabel.isHidden = true
        timerLabel.translatesAutoresizingMaskIntoConstraints = false; stage.addSubview(timerLabel)
        timerTop = timerLabel.topAnchor.constraint(equalTo: stage.topAnchor, constant: 10); timerTop.isActive = true
        timerLabel.centerXAnchor.constraint(equalTo: stage.centerXAnchor).isActive = true
        timerLabel.widthAnchor.constraint(equalToConstant: 92).isActive = true; timerLabel.heightAnchor.constraint(equalToConstant: 24).isActive = true

        // 底部（纯黑平面）
        bottomBar.backgroundColor = .black
        view.addSubview(bottomBar)
        btnLayout = rb("rectangle.split.1x2", 34, #selector(toggleStyle))
        btnShape = rb("square.on.square", 34, #selector(cycleShape))
        btnMirror = rb("arrow.left.and.right.righttriangle.left.righttriangle.right", 34, #selector(toggleMirror))
        btnTorch = rb("bolt.fill", 34, #selector(toggleTorch))
        btnSwap = rb("arrow.triangle.2.circlepath", 46, #selector(swapMain))
        btnMore = rb("square.grid.2x2.fill", 46, #selector(openMore))
        btnMotion = rb("figure.run", 46, #selector(toggleMotion))
        btnMotion.setImage(Self.motionOffIcon, for: .normal)
        btnMotion.accessibilityLabel = "运动模式"
        btnMotion.accessibilityValue = "已关闭"
        btnMotion.accessibilityHint = "录像开始前切换运动防抖"
        for b in [btnLayout!, btnShape!, btnMirror!, btnTorch!, btnSwap!, btnMore!, btnMotion!] { bottomBar.addSubview(b); b.translatesAutoresizingMaskIntoConstraints = true }
        modeSlider.onChange = { [weak self] i in self?.modeSliderChanged(i) }
        bottomBar.addSubview(modeSlider)
        shutterRing.layer.borderColor = UIColor.white.cgColor; shutterRing.layer.borderWidth = 4; shutterRing.isUserInteractionEnabled = false
        // Only the glyph shrinks to a 28 pt stop square. Its button remains the full ring.
        shutterFace.backgroundColor = .white
        shutterFace.isUserInteractionEnabled = false
        shutter.addSubview(shutterFace)
        shutter.addTarget(self, action: #selector(shutterTapped), for: .touchUpInside)
        bottomBar.addSubview(shutterRing); bottomBar.addSubview(shutter)
        if let mascot = skinMasc { view.bringSubviewToFront(mascot) }
        let series = UILongPressGestureRecognizer(target:self,action:#selector(smartSeries(_:)))
        series.delegate = self
        series.minimumPressDuration = 0.38
        shutter.addGestureRecognizer(series)
        thumb.backgroundColor = UIColor(white: 0.2, alpha: 1); thumb.layer.cornerRadius = 10; thumb.clipsToBounds = true
        thumb.imageView?.contentMode = .scaleAspectFill; thumb.setImage(UIImage(systemName: "photo.on.rectangle"), for: .normal); thumb.tintColor = .white
        thumb.addTarget(self, action: #selector(openAlbum), for: .touchUpInside)
        bottomBar.addSubview(thumb)

        spinner.color = .white; view.addSubview(spinner)

        palette.isHidden = true
        palette.onClose = { [weak self] in self?.setPalette(false) }
        palette.onShutter = { [weak self] in self?.shutterTapped() }
        palette.onChange = { [weak self] in self?.paletteChanged() }
        view.addSubview(palette)
        installAdvancedColor()
        syncSpecPill(); syncButtons(); syncTabs()
    }

    private func layoutBottom() {
        let W = bottomBar.bounds.width, y0: CGFloat = 8
        // 第一行：左 [布局][小窗形状]  中 [视频 照片]  右 [镜像][手电筒]
        btnLayout.frame = CGRect(x: 16, y: y0, width: 34, height: 34)
        btnShape.frame = CGRect(x: 58, y: y0, width: 34, height: 34)
        btnTorch.frame = CGRect(x: W - 50, y: y0, width: 34, height: 34)
        btnMirror.frame = CGRect(x: W - 92, y: y0, width: 34, height: 34)
        let width = modeSlider.intrinsicContentSize.width
        modeSlider.frame = CGRect(x: (W - width) / 2, y: y0, width: width, height: 34)
        // 第二行：缩略图 · 快门 · 翻转
        let cy: CGFloat = 8 + 34 + 16 + 38
        shutterRing.frame = CGRect(x: W / 2 - 38, y: cy - 38, width: 76, height: 76); shutterRing.layer.cornerRadius = 38
        // 视频模式：深色玻璃圈 + 红色圆（没录像）⇄ 红色圆角方块（录像中），两个状态之间用弹簧动画衔接
        let rec = mode == .video && recUI
        shutter.frame = shutterRing.frame
        shutter.accessibilityLabel = mode == .video ? (rec ? "停止录像" : "开始录像") : "拍照"
        let profile = StudioProfile.current
        let inset: CGFloat = rec ? 24 : (mode == .video ? 6 : (76-profile.diameter)/2)
        let target = shutter.bounds.insetBy(dx: inset, dy: inset)
        let toR: CGFloat = rec ? 11 : (mode != .video && profile["快门形状"] == 1 ? 14:target.width/2)
        if !profile.reduced,shutter.window != nil, shutterFace.frame != target, shutterFace.frame.width > 0 {
            let a = CABasicAnimation(keyPath: "cornerRadius")
            a.fromValue = shutterFace.layer.presentation()?.cornerRadius ?? shutterFace.layer.cornerRadius
            a.toValue = toR; a.duration = 0.42; a.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.25, 0.5, 1)
            shutterFace.layer.add(a, forKey: "cr")
            shutterFace.layer.cornerRadius = toR
            UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState]) { self.shutterFace.frame = target }
        } else {
            shutterFace.frame = target; shutterFace.layer.cornerRadius = toR
        }
        let albumX = mode == .video ? max(6, min(26, W / 2 - 148)) : 26
        thumb.frame = CGRect(x: albumX, y: cy - 27, width: 54, height: 54)
        let motionX = (thumb.frame.maxX + shutterRing.frame.minX) / 2
        btnMotion.frame = CGRect(x: motionX - 23, y: cy - 23, width: 46, height: 46)
        btnSwap.frame = CGRect(x: W - 26 - 46, y: cy - 23, width: 46, height: 46)
        // 多功能按键：快门和翻转按钮之间
        let mid = (W / 2 + 38 + btnSwap.frame.minX) / 2
        btnMore.frame = CGRect(x: mid - 23, y: cy - 23, width: 46, height: 46)
        if profile["手持"] == 1 {
            for button in [btnSwap!,btnMore!,btnMotion!,thumb] { button.center.x = W-button.center.x }
        }
    }

    private func buildSpecPanel() {
        specPanel.isHidden = true
        specPanel.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(specPanel)
        specBack.translatesAutoresizingMaskIntoConstraints = false; specPanel.addSubview(specBack)
        let defs: [(String, [String], Int)] = [
            ("分辨率", ["720p", "1080p", "4K"], [720, 1080, 2160].firstIndex(of: st.res) ?? 1),
            ("帧率", ["24", "30", "60"], [24, 30, 60].firstIndex(of: st.fps) ?? 1),
            ("照片格式", ["JPEG", "HEIF", "ProRAW"], st.heif ? 1 : 0),
            ("画幅", ["16:9", "4:3", "1:1"], ["16:9", "4:3", "1:1"].firstIndex(of: st.ratio) ?? 0),
            ("HDR", ["关", "开"], st.hdr ? 1 : 0)]
        let col = UIStackView(); col.axis = .vertical; col.spacing = 10; col.translatesAutoresizingMaskIntoConstraints = false
        specPanel.addSubview(col)
        for (i, d) in defs.enumerated() {
            let l = UILabel(); l.text = d.0; l.textColor = UIColor(white: 1, alpha: 0.75); l.font = .systemFont(ofSize: 13); l.widthAnchor.constraint(equalToConstant: 60).isActive = true
            let s = GlassSegmented(items: d.1, selected: d.2)
            s.onChange = { [weak self] idx in self?.specChanged(i, idx) }
            s.heightAnchor.constraint(equalToConstant: 34).isActive = true
            specSegs.append(s)
            let r = UIStackView(arrangedSubviews: [l, s]); r.spacing = 8; r.alignment = .center; col.addArrangedSubview(r)
        }
        let note = UILabel(); note.text = "ProRAW 需要单摄像头模式，双摄同时拍摄时系统不支持。HDR：录像取景用视频 HDR，照片、实况、夜景带 HDR 增益图（iOS 18 起）"; note.font = .systemFont(ofSize: 11)
        note.textColor = UIColor(white: 1, alpha: 0.45); note.numberOfLines = 0; col.addArrangedSubview(note)
        NSLayoutConstraint.activate([
            specPanel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 50),
            specPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            specPanel.widthAnchor.constraint(equalToConstant: 310),
            specBack.topAnchor.constraint(equalTo: specPanel.topAnchor), specBack.bottomAnchor.constraint(equalTo: specPanel.bottomAnchor),
            specBack.leadingAnchor.constraint(equalTo: specPanel.leadingAnchor), specBack.trailingAnchor.constraint(equalTo: specPanel.trailingAnchor),
            col.topAnchor.constraint(equalTo: specPanel.topAnchor, constant: 14), col.bottomAnchor.constraint(equalTo: specPanel.bottomAnchor, constant: -14),
            col.leadingAnchor.constraint(equalTo: specPanel.leadingAnchor, constant: 14), col.trailingAnchor.constraint(equalTo: specPanel.trailingAnchor, constant: -14)])
    }

    private func applyGlass() {
        let g = cameraGlassEnabled
        quick.cameraSurface(18)
        stats.cameraSurface(12)
        advancedColor.cameraSurface(19)
        roundBtns.forEach { $0.setGlass(g) }
        modeSlider.glass = g
        zoomCtl.glass = g
        palette.glass = g
        specSegs.forEach { $0.glass = g }
        specBack.apply(glass: g, flat: UIColor(white: 0.1, alpha: 0.94))
        specPill.setGlass(g)
        dolbyPill.setGlass(g)
        toastBox.setGlass(g)
        thumb.layer.cornerCurve = .continuous
    }

    // MARK: - 同步状态

    private var mainIsBack: Bool { engine.layout.backIsMain }

    private func syncZoomRange(resetTo z: CGFloat?) {
        let (lo, hi) = engine.zoomRange(back: mainIsBack)
        let current = z ?? engine.currentZoom(back: mainIsBack)
        zoomCtl.setRange(lo: lo, hi: hi, current: current)
        zoomMini.update(zoom: mainIsBack ? current : 0, threshold: zoomFrameThreshold)
    }
    private func syncSpecPill() {
        let fmt = st.heif ? "HEIF" : "JPEG"
        let r = engine.spec.res, f = engine.spec.fps
        let shown = ready ? (r == 2160 ? "4K" : "\(r)p") + " · \(f)" : (st.res == 2160 ? "4K" : "\(st.res)p") + " · \(st.fps)"
        specPill.setTitle("\(shown) · \(fmt)" + (fullNow ? " · 片门" : "") + ["", " · ⚡自动", " · ⚡开"][st.flashMode] + (st.timerSec > 0 ? " · ⏱\(st.timerSec)s" : ""), for: .normal)
    }
    private func syncButtons() {
        btnLive.active = st.liveOn; btnLive.isEnabled = mode == .photo; btnLive.alpha = mode == .photo ? 1 : 0.4
        btnPalette.active = !(st.gradeBack.isPaletteNeutral && st.gradeFront.isPaletteNeutral) || paletteOpen
        updatePaletteGlyph()
        btnMotion.isHidden = mode != .video || minimal
        dolbyPill.isHidden = mode != .video || minimal
        dolbyPill.alpha = engine.dual ? 0.4 : 1
        dolbyPill.setTitleColor(st.dolby && engine.dolbyActive ? dualYellow : (st.dolby ? UIColor(white: 1, alpha: 0.6) : .white), for: .normal)
        dolbyPill.accessibilityValue = st.dolby && engine.dolbyActive ? "已开启" : "未开启"
        btnTorch.active = torchOn; btnMirror.active = st.mirror
        btnLayout.setSymbol(engine.layout.style == .pip ? "rectangle.split.1x2" : "pip", size: 34)
        btnShape.isEnabled = engine.layout.style == .pip; btnShape.alpha = btnShape.isEnabled ? 1 : 0.4
        // 单摄时没有布局 / 小窗形状可调；前置单摄没有手电筒
        btnLayout.isHidden = minimal || !engine.dual; btnShape.isHidden = minimal || !engine.dual
        btnTorch.isEnabled = !(!engine.dual && !mainIsBack); btnTorch.alpha = btnTorch.isEnabled ? 1 : 0.4
    }
    private func syncTabs() {
        let reduced = StudioProfile.current.reduced
        modeSlider.select(modeIndex, animated: !reduced)
        let vid = mode == .video
        UIView.animate(withDuration: reduced ? 0:0.3) {
            self.shutterFace.backgroundColor = vid ? UIColor(red: 0.937, green: 0.325, blue: 0.314, alpha: 1) : StudioProfile.current.shutterColor
            self.shutterRing.backgroundColor = vid ? UIColor(white: 0.11, alpha: 0.92) : .clear
        }
        shutterRing.layer.borderColor = (vid ? UIColor(white: 1, alpha: 0.28) : UIColor.white).cgColor
        shutterRing.layer.borderWidth = vid ? 1.5 : 4
    }
    private func pipRadiusValue() -> CGFloat { [0.14, 0.3, 0.0][shapeIdx % 3] }
    private var shapeIdx = 0

    // MARK: - 动作

    private static let motionOnIcon = drawMotionIcon(slashed: false)
    private static let motionOffIcon = drawMotionIcon(slashed: true)

    // Shared 28-unit drawing grid with Android. Cut a transparent channel
    // around the slash so the camera background remains visible through it.
    private static func drawMotionIcon(slashed: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 26, height: 26)).image { context in
            let c = context.cgContext
            c.scaleBy(x: 26.0 / 28.0, y: 26.0 / 28.0)
            c.setLineCap(.round); c.setLineJoin(.round)
            c.setStrokeColor(UIColor.white.cgColor); c.setFillColor(UIColor.white.cgColor)
            func stroke(_ x: CGFloat, _ y: CGFloat, _ u: CGFloat, _ v: CGFloat, _ width: CGFloat = 2.2) {
                c.setLineWidth(width)
                c.move(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: u, y: v)); c.strokePath()
            }
            stroke(6,5,11,5,1.45); stroke(1,10,7.5,10,1.45)
            stroke(4.5,15.5,10,15.5,1.45); stroke(1,20.5,6.5,20.5,1.45)
            c.fillEllipse(in: CGRect(x:18.1, y:2.1, width:4.8, height:4.8))
            stroke(12.5,12,13,8.7); stroke(13,8.7,19,8.7)
            stroke(19,8.7,22.5,13.5); stroke(22.5,13.5,26,12)
            stroke(18,9,16.5,15,3.6)
            stroke(16.5,15,22,18.5); stroke(22,18.5,18.9,21.6)
            stroke(16,15,14,20.5); stroke(14,20.5,10.5,24.5)
            if slashed {
                c.setBlendMode(.clear); stroke(2.5,2.5,24.5,24.5,4)
                c.setBlendMode(.normal); stroke(2.5,2.5,24.5,24.5,1.7)
            }
        }.withRenderingMode(.alwaysTemplate)
    }

    @objc private func toggleMotion() {
        guard mode == .video, ready, !reconfiguring, !motionFeedbackPending else { return }
        guard !recUI, !engine.isRecording, !counting else { say("请在录像开始前切换运动模式"); return }
        motionFeedbackPending = true
        engine.applyStabilization(change: .set(!(motionRequested && motionAvailable)))
    }

    private func showMotionState(_ requested: Bool, _ supported: Bool, _ status: String) {
        let active = requested && supported
        let lost = motionAvailable && motionRequested && requested && !supported
        motionRequested = requested
        motionAvailable = supported
        if btnMotion.active != active {
            let update = {
                self.btnMotion.active = active
                self.btnMotion.setImage(active ? Self.motionOnIcon : Self.motionOffIcon, for: .normal)
            }
            if btnMotion.isHidden || StudioProfile.current.reduced || UIAccessibility.isReduceMotionEnabled {
                update()
            } else {
                UIView.transition(with: (btnMotion.imageView as UIView?) ?? btnMotion!, duration: 0.16,
                                  options: [.transitionCrossDissolve, .beginFromCurrentState, .allowUserInteraction],
                                  animations: update)
            }
        }
        btnMotion.accessibilityValue = active ? "已开启，" + status : "已关闭"
        guard mode == .video else { return }
        let tapped = motionFeedbackPending
        motionFeedbackPending = false
        if requested && !supported && (tapped || lost) {
            say("当前镜头或录像规格不支持运动防抖")
            if tapped && !recUI && !engine.isRecording { engine.applyStabilization(change: .set(false)) }
        } else if tapped {
            say(active ? "运动模式 · " + status : "运动模式已关闭")
        }
    }

    private func modeSliderChanged(_ i: Int) {
        guard ready, !engine.isRecording, !recUI, !reconfiguring else { modeSlider.select(modeIndex, animated: true); return }
        if mode == .video && i != 0 {
            motionFeedbackPending = false
            engine.applyStabilization(change: .reset)
        }
        mode = i == 0 ? .video : (i == 2 ? .night : .photo)
        if mode == .night { say("夜景 · 多帧合成，请握稳手机", 2) }
        engine.liveEnabled = st.liveOn && mode == .photo
        syncTabs(); layoutBottom(); syncButtons()
        if st.dolby && engine.spec.dolby != (mode == .video) { applySpec() }
        if st.liveOn && (StudioProfile.current.fps > 0 || StudioProfile.current["实况规格"] != 0) { applySpec() }
    }
    @objc private func toggleLive() {
        guard !reconfiguring,!recUI,saving == 0 else { say("请等当前拍摄完成"); return }
        st.liveOn.toggle(); engine.liveEnabled = st.liveOn && mode == .photo; syncButtons()
        let profile = StudioProfile.current
        if profile.fps > 0 || profile["实况规格"] != 0 { applySpec() }
        say(st.liveOn ? "实况已开启 · 快门前 \(profile.before) 秒" : "实况已关闭")
    }
    @objc private func toggleStyle() {
        var l = engine.layout; l.style = l.style == .pip ? .split : .pip; engine.layout = l
        st.pipStyleSplit = l.style == .split; syncButtons()
    }
    @objc private func cycleShape() {
        shapeIdx += 1; var l = engine.layout; l.pipRadius = pipRadiusValue(); engine.layout = l
        say(["小窗：圆角", "小窗：大圆角", "小窗：直角"][shapeIdx % 3])
    }
    @objc private func toggleMirror() {
        st.mirror.toggle(); var l = engine.layout; l.mirrorFront = st.mirror; engine.layout = l; syncButtons()
    }
    @objc private func toggleTorch() {
        torchOn.toggle(); engine.setTorch(torchOn); syncButtons()
    }
    @objc private func swapMain() {
        focusBox.hide(); engine.resetFocus(back: focusBack)
        if !engine.dual {
            // 单摄：翻转 = 前后摄像头切换（要重配会话）
            guard ready, !engine.isRecording, !recUI, !reconfiguring else { return }
            if torchOn { torchOn = false; engine.setTorch(false) }
            var l = engine.layout; l.backIsMain.toggle(); engine.layout = l; st.singleFront = !l.backIsMain
            wantUW = false; wantTele = false
            applySpec(); return
        }
        var l = engine.layout; l.backIsMain.toggle(); engine.layout = l; st.backIsMain = l.backIsMain
        syncZoomRange(resetTo: nil)
    }

    /// 双摄开关（多功能面板里）。开不了就退回单摄并说明原因。完成回调：最终的开关状态
    func setDual(_ on: Bool, _ done: @escaping (Bool, String?) -> Void) {
        guard ready, !engine.isRecording, !recUI, !reconfiguring else { done(engine.dual, "正在拍摄 / 切换中，稍后再试"); return }
        if on && !DualCamEngine.isSupported { st.dualOn = false; done(false, "这台设备不支持前后摄像头同时工作，双摄不可使用"); return }
        let oldDual = engine.dual, oldBackMain = engine.layout.backIsMain
        engine.dual = on
        var l = engine.layout; l.backIsMain = on ? st.backIsMain : !st.singleFront; engine.layout = l
        if torchOn { torchOn = false; engine.setTorch(false) }
        wantUW = false; wantTele = false
        reconfiguring = true; spinner.startAnimating()
        engine.reconfigure(currentSpec(), revert: { [weak self] in
            guard let self = self else { return }
            self.engine.dual = oldDual
            var l2 = self.engine.layout; l2.backIsMain = oldBackMain; self.engine.layout = l2
        }) { [weak self] note, err in
            guard let self = self else { return }
            self.reconfiguring = false; self.spinner.stopAnimating()
            if let e = err {
                self.st.dualOn = oldDual
                done(oldDual, "双摄不可使用：\(e)")
            } else {
                self.st.dualOn = on
                done(on, note.isEmpty ? nil : note)
            }
            self.wantUW = self.engine.spec.ultraWide; self.wantTele = self.engine.spec.tele
            self.syncZoomRange(resetTo: nil); self.syncSpecPill(); self.syncButtons()
            self.view.setNeedsLayout()
            self.engine.liveEnabled = self.st.liveOn && self.mode == .photo
        }
    }
    /// 要的是哪个状态（按「最后一次点的意思」切换，不看动画走到哪一步；否则收起动画途中再点一下会变成「再收一次」，像是打不开）
    private var specWanted = false
    @objc private func toggleSpecPanel() { setSpecPanel(!specWanted) }

    /// 规格面板展开 / 收起：开了液态玻璃就像史莱姆一样 Q 弹地从「帧率画质」那颗胶囊下面弹出、再缩回到那里；没开就直接显示 / 隐藏。
    /// 玻璃本身用「在动画里把 effect 设成 / 取消」来出现和消失（只改透明度的话，玻璃会在原地留几帧残影）。
    private var specAnimating = false
    private var specGen = 0
    /// 收起状态：整块缩成一小点，落在胶囊下沿的中点（不盖住胶囊）
    private func specCollapsed() -> CGAffineTransform {
        let pill = specPill.convert(specPill.bounds, to: view)
        let px = pill.midX, py = pill.maxY - 2, c = specPanel.center, s: CGFloat = 0.1
        return CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: (1 - s) * (px - c.x), ty: (1 - s) * (py - c.y))
    }
    private func setSpecPanel(_ open: Bool) {
        specWanted = open
        if open == !specPanel.isHidden && !specAnimating { return }
        specPanel.layer.removeAllAnimations(); specBack.layer.removeAllAnimations()
        specGen += 1; let gen = specGen
        guard st.glass else { specPanel.transform = .identity; specPanel.alpha = 1; specPanel.isHidden = !open; return }
        view.layoutIfNeeded()
        specAnimating = true
        if open {
            specBack.effect = nil; specBack.backgroundColor = nil
            specPanel.isHidden = false; specPanel.alpha = 1
            specPanel.transform = specCollapsed()
            UIView.animate(withDuration: 0.75, delay: 0, usingSpringWithDamping: 0.5, initialSpringVelocity: 1.0, options: [.allowUserInteraction]) {
                self.specPanel.transform = .identity
            } completion: { _ in if gen == self.specGen { self.specAnimating = false } }
            UIView.animate(withDuration: 0.3, delay: 0, options: [.allowUserInteraction]) {
                self.specBack.effect = dualGlassEffect()
            }
        } else {
            UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut]) {
                self.specPanel.transform = CGAffineTransform(scaleX: 1.04, y: 0.96)
            } completion: { _ in
                guard gen == self.specGen else { return }
                UIView.animate(withDuration: 0.42, delay: 0, usingSpringWithDamping: 0.62, initialSpringVelocity: 0.8, options: []) {
                    self.specPanel.transform = self.specCollapsed()
                    self.specBack.effect = nil          // 玻璃一起「化掉」
                    self.specPanel.alpha = 0
                } completion: { _ in
                    guard gen == self.specGen else { return }
                    self.specAnimating = false
                    self.specPanel.isHidden = true; self.specPanel.transform = .identity; self.specPanel.alpha = 1
                    self.specBack.apply(glass: true, flat: UIColor(white: 0.1, alpha: 0.94))
                }
            }
        }
    }
    private func specChanged(_ tag: Int, _ idx: Int) {
        switch tag {
        case 0: st.res = [720, 1080, 2160][idx]
        case 1: st.fps = [24, 30, 60][idx]
        case 3:
            let r = ["16:9", "4:3", "1:1"][idx]
            if r == st.ratio { return }
            if fullNow { specSegs[3].select(["16:9", "4:3", "1:1"].firstIndex(of: st.ratio) ?? 0); say("「片门全开」开着时画幅固定为 4:3，关掉后才能改", 3.5); return }
            if engine.isRecording || recUI || reconfiguring || !ready { specSegs[3].select(["16:9", "4:3", "1:1"].firstIndex(of: st.ratio) ?? 0); say("录像中或正在切换，稍后再改画幅", 3); return }
            st.ratio = r
            view.setNeedsLayout(); view.layoutIfNeeded()
            applySpec()
            return
        case 4:
            if engine.isRecording || reconfiguring || !ready { specSegs[4].select(st.hdr ? 1 : 0); say("录像中或正在切换，稍后再改 HDR", 3); return }
            st.hdr = idx == 1
        default:
            if idx == 2 { specSegs[2].select(st.heif ? 1 : 0); say("双摄同时拍摄时系统不支持 ProRAW"); return }
            st.heif = idx == 1; syncSpecPill(); return
        }
        applySpec()
    }

    private var pendingLensTarget: CGFloat?
    @objc private func toggleDolby() {
        guard !engine.isRecording, !recUI, !reconfiguring, ready else { say("录像中或正在切换，稍后再试", 2); return }
        guard !engine.dual else { say("杜比视界只在单摄录像时可用", 3); return }
        st.dolby.toggle()
        syncButtons()
        say(st.dolby ? "正在检查 10 位 HLG 支持。该模式不写入滤镜、影调和数码裁切" : "杜比视界已关", 3)
        applySpec()
    }
    private func applySpec(keepZoom: CGFloat? = nil) {
        guard ready, !engine.isRecording, !recUI, !reconfiguring else { return }
        reconfiguring = true
        if keepZoom == nil { spinner.startAnimating() }
        let spec = currentSpec()
        engine.reconfigure(spec,targetBackZoom:keepZoom) { [weak self] note, err in
            guard let self = self else { return }
            self.reconfiguring = false; self.spinner.stopAnimating()
            if err != nil {
                self.st.hdr = self.engine.spec.hdr
                if self.mode == .video && !self.engine.dual { self.st.dolby = self.engine.spec.dolby }
            }
            self.specSegs[4].select(self.st.hdr ? 1 : 0)
            self.syncButtons()
            if let e = err { self.say("切换失败：\(e)", 4); self.wantUW = self.engine.spec.ultraWide; self.wantTele = self.engine.spec.tele }
            else if !note.isEmpty { self.say(note, 4.5) }
            self.wantUW = self.engine.spec.ultraWide; self.wantTele = self.engine.spec.tele
            let next = self.pendingLensTarget
            self.pendingLensTarget = nil
            if keepZoom != nil, err == nil, self.mainIsBack {
                // 重配期间手指可能已经反向，继续当前手势，不把转盘拉回过期目标。
                self.engine.setZoom(back:true,self.zoomCtl.zoom)
                if let next = next, next == self.zoomCtl.zoom { self.zoomSettled(next) }
            } else { self.syncZoomRange(resetTo:nil) }
            self.syncSpecPill()
            self.specSegs[0].select([720, 1080, 2160].firstIndex(of: self.st.res) ?? 1)
            self.specSegs[1].select([24, 30, 60].firstIndex(of: self.st.fps) ?? 1)
            self.engine.liveEnabled = self.st.liveOn && self.mode == .photo
        }
    }

    /// 变焦停稳：需要的话在这时切换后置镜头（广角 ⇄ 超广角）
    private func zoomSettled(_ z: CGFloat) {
        guard ready, mainIsBack, !engine.isRecording, !recUI else { return }
        if reconfiguring { pendingLensTarget = z; return }
        guard engine.needsLensSwitch(forBackZoom:z) else { return }
        let lens = engine.lensFor(z)
        wantUW = lens == 0; wantTele = lens == 2
        applySpec(keepZoom: z)
    }

    private func activatePlan(_ runtime:PlanRuntime,done:@escaping (Bool,String?)->Void) {
        guard ready, !reconfiguring, !engine.isRecording, !recUI, !counting, saving == 0, engine.photoPending == 0 else {
            done(false,"请待拍摄、保存和相机切换结束后重试。"); return
        }
        let oldLayout = engine.layout, oldDual = engine.dual
        let oldPro = UserDefaults.standard.data(forKey:"lucida.pro.preset")
        let original:PlanRuntime
        do { original = try PlanRuntime.snapshot("应用前") }
        catch { done(false,error.localizedDescription); return }
        reconfiguring = true
        if torchOn { torchOn = false; engine.setTorch(false) }
        runtime.apply()
        engine.dual = st.dualOn
        var layout = oldLayout
        layout.backIsMain = engine.dual ? st.backIsMain : !st.singleFront
        layout.style = st.pipStyleSplit ? .split : .pip
        layout.border = st.border; layout.mirrorFront = st.mirror
        engine.layout = layout
        wantUW = false; wantTele = false
        view.setNeedsLayout(); view.layoutIfNeeded()
        engine.reconfigure(currentSpec(),revert:{ [weak self] in
            self?.engine.dual = oldDual; self?.engine.layout = oldLayout
        }) { [weak self] note,error in
            guard let self = self else { done(false,"相机已关闭"); return }
            if error != nil {
                original.apply()
                UserDefaults.standard.set(oldPro,forKey:"lucida.pro.preset")
            }
            self.reconfiguring = false
            self.wantUW = self.engine.spec.ultraWide; self.wantTele = self.engine.spec.tele
            self.engine.liveEnabled = self.st.liveOn && self.mode == .photo
            self.engine.fullRate = self.st.fullRate; self.engine.applyStabilization(change: .reset)
            self.specSegs[0].select([720,1080,2160].firstIndex(of:self.st.res) ?? 1)
            self.specSegs[1].select([24,30,60].firstIndex(of:self.st.fps) ?? 1)
            self.specSegs[2].select(self.st.heif ? 1 : 0)
            self.specSegs[4].select(self.st.hdr ? 1 : 0)
            self.specSegs[3].select(["16:9","4:3","1:1"].firstIndex(of:self.st.ratio) ?? 0)
            self.applySkin(); self.applyGlass(); self.refreshStudio(); self.syncButtons(); self.syncOverlays()
            self.syncZoomRange(resetTo:nil); self.syncSpecPill(); self.updateIsland()
            self.view.setNeedsLayout(); self.view.layoutIfNeeded()
            if let failure = error { done(false,"已恢复原设置。\n"+failure) }
            else { self.undoPlan = (original,oldPro); done(true,note.isEmpty ? nil : note) }
        }
    }

    @objc private func openSettings() {
        setSpecPanel(false)
        let v = DualSettingsViewController()
        v.applyPlan = { [weak self] runtime,done in
            guard let self = self else { done(false,"相机已关闭"); return }
            self.activatePlan(runtime,done:done)
        }
        v.onChange = { [weak self] recfg in
            guard let self = self else { return }
            var l = self.engine.layout; l.border = self.st.border; l.mirrorFront = self.st.mirror; self.engine.layout = l
            self.engine.fullRate = self.st.fullRate
            self.applySkin(); self.applyGlass(); self.refreshStudio(); self.syncSpecPill(); self.syncButtons(); self.syncOverlays()
            self.syncZoomRange(resetTo: nil)          // 变焦倍率扩充改了，变焦条马上跟上
            self.updateIsland()                       // 灵动岛样式改了，马上生效
            if recfg { self.view.setNeedsLayout(); self.view.layoutIfNeeded(); self.applySpec() }
        }
        v.modalPresentationStyle = .pageSheet
        present(v, animated: true)
    }

    @objc private func openMore() {
        guard presentedViewController == nil else { return }          // 防重入：动画中连点不叠第二个面板
        setSpecPanel(false)
        let v = FunctionsViewController()
        v.sourceRadius = btnMore.bounds.height / 2                     // 面板从这个按钮弹性展开、关闭时缩回
        v.sourceRect = { [weak self] in
            guard let b = self?.btnMore else { return .zero }
            return b.convert(b.bounds, to: nil)                        // 窗口坐标（面板是 overFullScreen，和窗口对齐）
        }
        v.onOpenSettings = { [weak self] in self?.openSettings() }
        v.dualOn = engine.dual
        v.onToggleDual = { [weak self] on, done in self?.setDual(on, done) }
        v.onOpenPalette = { [weak self] in self?.setPalette(true) }
        v.onOpenAppleStyle = { [weak self] in
            guard let self = self else { return }
            guard !self.engine.isRecording, !self.recUI, !self.counting, !self.nightBusy else {
                self.say("请在拍摄结束后使用苹果摄影风格", 3)
                return
            }
            let panel = UINavigationController(rootViewController: AppleStylePanel())
            panel.isModalInPresentation = true
            self.present(panel, animated: true)
        }
        v.onOpenRatio = { [weak self] in self?.setSpecPanel(true) }
        v.onOpenFilter = { [weak self] in self?.openFilter() }
        v.onOpenPano = { [weak self] in self?.openPano() }
        v.onStudio = { [weak self] skins in
            guard let self = self else { return }
            let tools = StudioPanel(style:.insetGrouped)
            tools.skins = skins
            tools.camera = self.engine
            tools.changed = { [weak self] in
                self?.applySkin(); self?.applyGlass(); self?.syncButtons(); self?.engine.applyStabilization()
            }
            let panel = UINavigationController(rootViewController:tools)
            panel.isModalInPresentation = true
            self.present(panel,animated:true)
        }
        v.onOpenPro = { [weak self] in self?.openProMode() }
        v.onOpenCine = { [weak self] in self?.openProMode(cinema: true) }
        v.onOpenLUT = { [weak self] in
            // 当前已经套了影调时，取景截图带着效果，缩略图改用固定色样
            let sample = Cinema.choice == Cinema.stock[0] ? PlanTools.preview?() : nil
            self?.present(LUTStripViewController(sample: sample), animated: true)
        }
        v.timerSec = st.timerSec
        v.onCycleTimer = { [weak self] in
            guard let self = self else { return 0 }
            let seq = [0, 3, 5, 10]
            self.st.timerSec = seq[((seq.firstIndex(of: self.st.timerSec) ?? 0) + 1) % seq.count]
            self.syncSpecPill()
            return self.st.timerSec
        }
        v.flashMode = st.flashMode
        v.onCycleFlash = { [weak self] in
            guard let self = self else { return 0 }
            self.st.flashMode = (self.st.flashMode + 1) % 3
            self.syncSpecPill()
            return self.st.flashMode
        }
        v.modalPresentationStyle = .overFullScreen
        present(v, animated: false)
    }

    /// 滤镜影调卡片：选中的滤镜并进调色（GradeState），预览 / 拍照 / 录像一起生效；录制中不让改
    private func openFilter() {
        guard !engine.isRecording, !recUI else { say("录制中无法使用滤镜", 3); return }
        let v = FilterSheetViewController()
        v.onPick = { [weak self] i in self?.say(i == 0 ? "已关闭滤镜" : "滤镜：" + FilterStore.items[i].name) }
        v.isBusy = { [weak self] in self?.engine.isRecording ?? false }
        v.modalPresentationStyle = .overFullScreen
        present(v, animated: false)
    }

    /// 全景、专业和电影模式都要独占相机。先结束原会话和取景缓存，再允许新页面配置设备。
    private func leaveCamera(_ show: @escaping (DualCamViewController) -> Void) {
        guard ready, !reconfiguring, !engine.isRecording, !recUI, !counting, !flashBusy,
              !nightBusy, engine.photoPending == 0, !liveTasks.contains(where: { $0.phase == 0 }) else {
            say("请等待拍摄或切换结束后再试", 3)
            return
        }
        ready = false
        focusBox.hide()
        if motion.isDeviceMotionActive { motion.stopDeviceMotionUpdates() }
        engine.stop { [weak self] in
            guard let self = self, !self.finished else { return }
            guard self.presentedViewController == nil else { self.resumeCamera(); return }
            show(self)
        }
    }

    private func resumeCamera() {
        guard !finished else { return }
        ready = true
        engine.start()
        syncOverlays()
        applyWidget()
    }

    private func openPano() {
        leaveCamera { camera in
            camera.panoOpened = true
            camera.present(PanoListViewController(), animated: true)
        }
    }

    private func openProMode(cinema: Bool = false) {
        leaveCamera { camera in
            let v = ProModeViewController(cinema: cinema)
            v.onFinish = { [weak camera] in camera?.resumeCamera() }
            camera.present(v, animated: true)
        }
    }

    @objc private func openAlbum() {
        let a = DualAlbumViewController(); a.items = items
        a.onClose = { [weak self] in self?.refreshThumb() }
        a.modalPresentationStyle = .fullScreen
        present(a, animated: true)
    }

    // MARK: - 调色

    @objc private func togglePalette() { setPalette(!paletteOpen) }
    // 调色盘滑入 / 滑出（按「调色盘丝滑动画说明」）：只改 transform 的 ty 和 alpha，不弹簧、不改布局；
    // 展开 0.42s 曲线 (0.32,0.72)-(0,1)，收起 0.32s 曲线 (0.4,0)-(1,1)；中途再点就从「当前位置」反向，不叠加、不闪回。
    private var paletteMove: UIViewPropertyAnimator?
    private var paletteFade: UIViewPropertyAnimator?
    private var paletteGen = 0
    private func setPalette(_ on: Bool) {
        paletteOpen = on
        timerTop.constant = on ? 44 : 10
        UIView.animate(withDuration: 0.2) { self.stage.layoutIfNeeded() }
        if on { focusBox.hide() }
        if on { palette.setSingle(!engine.dual, front: !mainIsBack); palette.syncFromState(); paletteChanged() }
        syncButtons()

        paletteGen += 1
        let gen = paletteGen
        let slide: [UIView] = [palette, presetLabel, pageDots]          // 跟着面板一起滑
        let fadeOnly: [UIView] = [readout]                              // 顶部读数只淡入淡出
        let bars: [UIView] = [bottomBar, zoomCtl]                       // 原来的底栏 / 变焦条淡出再藏起来
        // 先把正在跑的动画停在「当前位置」，新动画从这里开始（互斥）
        // 只有「还在跑」的动画才能停：对已经结束的动画调用 finishAnimation 会直接崩溃，所以必须先看 state
        for a in [paletteMove, paletteFade] {
            if let a = a, a.state == .active { a.stopAnimation(false); a.finishAnimation(at: .current) }
        }
        paletteMove = nil; paletteFade = nil

        if StudioProfile.current.reduced {                      // 减少动态效果：直接切换
            for v in slide + fadeOnly { v.isHidden = !on; v.transform = .identity; v.alpha = 1 }
            for v in bars { v.isHidden = on; v.alpha = 1 }
            return
        }
        // 面板顶边（含上方的预设名 / 圆点）整体移到屏幕底部之下需要的位移
        let top = palette.center.y - palette.bounds.height / 2 - 62
        let off = CGAffineTransform(translationX: 0, y: view.bounds.height - top)
        if on {
            if palette.isHidden {                                       // 全新出现：先放到屏幕底部之下，再开始动画（不闪现）
                for v in slide { v.transform = off; v.alpha = 0 }
                readout.alpha = 0
            }
            for v in slide + fadeOnly { v.isHidden = false }
        }
        let move = UIViewPropertyAnimator(duration: on ? 0.42 : 0.32,
                                          controlPoint1: on ? CGPoint(x: 0.32, y: 0.72) : CGPoint(x: 0.4, y: 0),
                                          controlPoint2: on ? CGPoint(x: 0, y: 1) : CGPoint(x: 1, y: 1)) {
            for v in slide { v.transform = on ? .identity : off }
        }
        move.addCompletion { [weak self] pos in
            guard let self = self, pos == .end, self.paletteGen == gen, !on else { return }
            for v in slide + fadeOnly { v.isHidden = true; v.transform = .identity; v.alpha = 1 }
        }
        // 透明度：展开时前 0.2 秒 0→1；收起时后 0.2 秒 1→0
        let fade = UIViewPropertyAnimator(duration: 0.2, curve: .linear) {
            for v in slide + fadeOnly { v.alpha = on ? 1 : 0 }
        }
        paletteMove = move; paletteFade = fade
        move.startAnimation()
        fade.startAnimation(afterDelay: on ? 0 : 0.12)
        // 底栏 / 变焦条
        if on {
            UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState], animations: {
                for v in bars { v.alpha = 0 }
            }, completion: { [weak self] _ in
                guard let self = self, self.paletteGen == gen else { return }
                for v in bars { v.isHidden = true; v.alpha = 1 }
            })
        } else {
            for v in bars { if v.isHidden { v.alpha = 0 }; v.isHidden = false }
            UIView.animate(withDuration: 0.25, delay: 0.12, options: [.beginFromCurrentState], animations: {
                for v in bars { v.alpha = 1 }
            })
        }
    }
    /// 正在显示 / 修改的那套调色（前置选「前置」，其余显示后置的）
    private var shownGrade: GradeState { st.gradeTarget == 1 ? st.gradeFront : st.gradeBack }
    private var gradeTargets: [GradeState] {
        switch st.gradeTarget { case 0: return [st.gradeBack]; case 1: return [st.gradeFront]; default: return [st.gradeBack, st.gradeFront] }
    }
    /// 数值显示（和主页面一样：0 显示成「00」，负数带负号）
    private static func sgn(_ v: Double) -> String {
        let n = Int((v * 100).rounded()); return n == 0 ? "00" : "\(n)"
    }
    private func updatePaletteGlyph() {
        let s = shownGrade.snapshot()
        btnPalette.setImage(PaletteGlyph.image(size: 26, x: s.x, y: s.y), for: .normal)
    }
    // Extra entry in the unused margin. Leave the base panel, preset pad and tabs intact.
    private let advancedColor = UIButton(type:.system)
    private func installAdvancedColor() {
        advancedColor.setTitle("高级",for:.normal)
        advancedColor.cameraSurface(19)
        advancedColor.titleLabel?.font = .systemFont(ofSize:14,weight:.semibold)
        advancedColor.accessibilityLabel = "高级调色"
        advancedColor.accessibilityHint = "在原有调色之后叠加，适用于合成后的整幅画面"
        advancedColor.addTarget(self,action:#selector(openAdvancedColor),for:.touchUpInside)
        advancedColor.translatesAutoresizingMaskIntoConstraints = false
        palette.addSubview(advancedColor)
        let width = advancedColor.widthAnchor.constraint(equalToConstant:46)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([width,advancedColor.heightAnchor.constraint(equalToConstant:44),
            advancedColor.topAnchor.constraint(equalTo:palette.topAnchor,constant:8),
            advancedColor.leadingAnchor.constraint(greaterThanOrEqualTo:palette.centerXAnchor,constant:110),
            advancedColor.trailingAnchor.constraint(equalTo:palette.trailingAnchor,constant:-4)])
    }
    @objc private func openAdvancedColor() {
        guard !recUI,!reconfiguring,saving == 0 else { say("请等拍摄和保存结束"); return }
        advancedColor.isEnabled = false
        engine.palettePreview { [weak self] base in
            guard let self = self else { return }
            self.advancedColor.isEnabled = true
            guard self.paletteOpen,self.presentedViewController == nil,!self.recUI,self.saving == 0 else { return }
            self.openLiveGrade(base)
        }
    }
    private var liveGrade: UIViewController?
    private func openLiveGrade(_ base:UIImage?) {
        guard liveGrade == nil else { return }
        let before = StudioProfile.current.look
        let child = liveColorCard(look:before,image:base,shutter:{ [weak self] look in
            self?.finishLiveGrade(look, shoot:true)
        },finish:{ [weak self] look in
            self?.finishLiveGrade(look ?? before, shoot:false)
        })
        liveGrade = child
        addChild(child)
        let card = child.view!
        card.translatesAutoresizingMaskIntoConstraints = false
        card.layer.cornerRadius = 26; card.layer.cornerCurve = .continuous; card.clipsToBounds = true
        view.addSubview(card)
        let height = min(view.bounds.height * 0.49, 420)
        NSLayoutConstraint.activate([card.bottomAnchor.constraint(equalTo:view.safeAreaLayoutGuide.bottomAnchor,constant:-4),
            card.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:6),
            card.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-6),
            card.heightAnchor.constraint(equalToConstant:height)])
        child.didMove(toParent:self)
        view.layoutIfNeeded()
        card.transform = CGAffineTransform(translationX:0,y:height+54)
        UIView.animate(withDuration:StudioProfile.current.reduced ? 0:0.4,delay:0,options:.curveEaseOut) {
            card.transform = .identity
            self.palette.alpha = 0; self.presetLabel.alpha = 0; self.pageDots.alpha = 0
        }
    }

    private func finishLiveGrade(_ look:StudioProfile,shoot:Bool) {
        guard let child = liveGrade else { return }
        liveGrade = nil
        child.view.isUserInteractionEnabled = false
        StudioProfile.commitLook(look)
        paletteChanged()
        child.willMove(toParent:nil)
        UIView.animate(withDuration:StudioProfile.current.reduced ? 0:0.26,delay:0,options:.curveEaseIn,animations:{
            child.view.transform = CGAffineTransform(translationX:0,y:child.view.bounds.height+54)
            self.palette.alpha = 1; self.presetLabel.alpha = 1; self.pageDots.alpha = 1
        },completion:{ _ in child.view.removeFromSuperview(); child.removeFromParent() })
        if shoot { shutterTapped() }
    }
    private func paletteChanged() {
        advancedColor.tintColor = StudioProfile.current.look.values.isEmpty ? .white:dualYellow
        let s = shownGrade.snapshot()
        readout.text = "色调 \(Self.sgn(s.y))   颜色 \(Self.sgn(s.x))   调色盘 \(Int((s.str * 100).rounded()))"
        let i = shownGrade.presetIndex
        presetLabel.text = "  \(s.preset.name)  "
        pageDots.set(index: PresetOrder.indices.firstIndex(of: i) ?? 0, count: PresetOrder.indices.count)
        updatePaletteGlyph()
    }
    @objc private func swipePreset(_ g: UISwipeGestureRecognizer) {
        if paletteOpen {
            // 调色盘开着：左右滑动按「更多设置 → 调色盘预设顺序」里排好的顺序切换
            let order = PresetOrder.indices, n = order.count, pos = order.firstIndex(of: shownGrade.presetIndex) ?? 0
            // 首尾断开：「标准」是左头，最后一个是右头，到头了不再循环
            let np = g.direction == .left ? pos + 1 : pos - 1
            guard np >= 0, np < n else { return }
            let ni = order[np]
            gradeTargets.forEach { $0.selectPreset(ni) }
            palette.syncFromState(); paletteChanged()
            return
        }
        // 调色盘没开：取景框左右滑动 = 切换 视频 / 照片（iPhone 相机同款；录像中不能切，胶囊弹回）
        guard !minimal else { return }
        let target = min(2, max(0, modeIndex + (g.direction == .left ? -1 : 1)))
        guard target != modeIndex else { return }
        modeSliderChanged(target)
    }

    // MARK: - 小窗：拖动 / 点按互换

    private func pipRect() -> CGRect {
        let L = engine.layout; guard engine.dual, L.style == .pip else { return .zero }
        return L.rects(stage.bounds.width, stage.bounds.height).second
    }
    /// 主画面占取景框的哪一块（画中画 = 整个取景框；上下分屏 = 上半）
    private func mainRect() -> CGRect { if !engine.dual { return stage.bounds }; return engine.layout.rects(stage.bounds.width, stage.bounds.height).main }

    private func inPip(_ p: CGPoint) -> Bool { engine.dual && engine.layout.style == .pip && pipRect().insetBy(dx: -10, dy: -10).contains(p) }

    // 拖小窗时按设置的帧率（60 / 120）重画取景：摄像头只有 30 / 60 帧，不重画的话小窗只能跟着摄像头一格一格地动
    private var dragLink: CADisplayLink?
    private var dragGap: Double = 0
    private func startDragLink() {
        let fps = DualSettings.shared.pipDragFps
        guard fps > 30, dragLink == nil, engine.dual else { return }
        engine.setPipDragging(true)
        dragGap = 0.6 / Double(fps)
        let l = CADisplayLink(target: DragLinkTarget(self), selector: #selector(DragLinkTarget.tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: Float(fps) / 2, maximum: Float(fps), preferred: Float(fps))
        l.add(to: .main, forMode: .common)
        dragLink = l
    }
    private func stopDragLink() {
        dragLink?.invalidate(); dragLink = nil
        engine.setPipDragging(false)
    }
    fileprivate func dragTick() { engine.redrawForDrag(minGap: dragGap) }

    /// 拖动：落在小窗上 = 移动小窗；已经有对焦框时 = 上下拖动调曝光
    @objc private func panStage(_ g: UIPanGestureRecognizer) {
        let W = stage.bounds.width, H = stage.bounds.height
        switch g.state {
        case .began:
            let p = g.location(in: stage)
            pipDragging = inPip(p); exposureDragging = !pipDragging && focusBox.isVisible
            if pipDragging { startDragLink() }
            if exposureDragging { biasBase = focusBox.bias; focusBox.keepAlive() }
        case .changed:
            if pipDragging {
                let t = g.translation(in: stage); g.setTranslation(.zero, in: stage)
                var l = engine.layout
                let w = (W * l.pipW).rounded(), h = (w * 4 / 3).rounded(), m = (W * 0.04).rounded()
                let rx = max(1, W - w - 2 * m), ry = max(1, H - h - 2 * m)
                l.pipX = min(1, max(0, l.pipX + t.x / rx)); l.pipY = min(1, max(0, l.pipY + t.y / ry))
                engine.layout = l
            } else if exposureDragging {
                // 上拉 = 变亮，下拉 = 变暗
                let (lo, hi) = engine.biasRange(back: focusBack)
                let dy = Float(-g.translation(in: stage).y / (H * 0.4))
                let v = min(hi, max(lo, biasBase + dy * (hi - lo)))
                focusBox.bias = v; focusBox.range = (lo, hi); focusBox.setNeedsDisplay()
                engine.setBias(back: focusBack, v)
                focusBox.keepAlive()
            }
        case .ended, .cancelled, .failed:
            if exposureDragging { focusBox.keepAlive() }
            if pipDragging { stopDragLink() }
            pipDragging = false; exposureDragging = false
        default: break
        }
    }

    /// 单点：点小窗 = 互换主 / 小窗；点主画面 = 对焦 + 测光
    @objc private func tapStage(_ g: UITapGestureRecognizer) {
        setSpecPanel(false)
        let p = g.location(in: stage)
        if engine.dual && engine.layout.style == .pip && pipRect().contains(p) { swapMain(); return }
        guard !paletteOpen else { return }
        focusAt(p, lock: false)
    }

    /// 双击小窗：放大 / 缩小
    @objc private func doubleTapStage(_ g: UITapGestureRecognizer) {
        let p = g.location(in: stage)
        guard engine.dual, engine.layout.style == .pip, pipRect().contains(p) else { swapMain(); return }
        var l = engine.layout
        l.pipW = l.pipW > 0.4 ? 0.32 : 0.55
        engine.layout = l
        say(l.pipW > 0.4 ? "小窗已放大" : "小窗已缩小")
    }

    /// 长按：锁定对焦和曝光（再长按 / 再点一下解除）
    @objc private func longPressStage(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, !paletteOpen else { return }
        let p = g.location(in: stage)
        if inPip(p) { return }
        StudioProfile.current.feedback()
        focusAt(p, lock: true)
    }

    private func focusAt(_ p: CGPoint, lock: Bool) {
        let r = mainRect()
        guard r.contains(p), ready else { return }
        focusBack = mainIsBack
        let nx = (p.x - r.minX) / r.width, ny = (p.y - r.minY) / r.height
        let dp = engine.devicePoint(back: focusBack, nx: nx, ny: ny, rectAspect: r.width / r.height)
        engine.focus(back: focusBack, at: dp, lock: lock)
        let (lo, hi) = engine.biasRange(back: focusBack)
        focusBox.range = (lo, hi)
        focusBox.show(at: p, in: stage.bounds, locked: lock)
        if !lock { engine.setBias(back: focusBack, 0) }
        say(lock ? "已锁定对焦和曝光（再点一下解除）" : "对焦 · 上下拖动调曝光", 1.6)
    }

    // MARK: - 拍摄

    private var minimal = false
    private var hiddenBefore = [UIView]()
    private let repeatGuide = RepeatOverlay()
    private let stats = UIButton(type:.system)
    private var meterReport = ""
    private var monitor:Timer?
    @objc private func accessibilityChanged() {
        applyGlass(); refreshStudio()
    }
    private func installCaptureTools() {
        for name in [UIAccessibility.reduceMotionStatusDidChangeNotification,UIAccessibility.reduceTransparencyStatusDidChangeNotification] {
            NotificationCenter.default.addObserver(self,selector:#selector(accessibilityChanged),name:name,object:nil)
        }
        let gesture = UITapGestureRecognizer(target:self,action:#selector(leaveMinimal))
        gesture.numberOfTouchesRequired = 2; stage.addGestureRecognizer(gesture)
        repeatGuide.snapshot = PlanTools.preview
        repeatGuide.exportFrame = { [weak self] in
            guard let buffer = self?.engine.snapshotPreview() else { return nil }
            let frame = CIImage(cvPixelBuffer:buffer)
            return StudioColor.context.createCGImage(frame,from:frame.extent)
        }
        repeatGuide.onAligned = { [weak self] in
            guard let self = self,self.mode == .photo,self.presentedViewController == nil,
                  self.view.window != nil,UIApplication.shared.applicationState == .active,!self.recUI,
                  !self.counting,!self.engine.isRecording else { return }
            self.shutterTapped()
        }
        stage.addSubview(repeatGuide.image); stage.addSubview(repeatGuide.hint); repeatGuide.stop()
        stats.titleLabel?.font = .monospacedDigitSystemFont(ofSize:11,weight:.semibold)
        stats.setTitleColor(.white,for:.normal)
        stats.titleLabel?.adjustsFontSizeToFitWidth = true
        stats.accessibilityLabel = "拍摄性能，点按查看详情"
        stats.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.panoAlert("拍摄性能",self.meterReport)
        },for:.touchUpInside)
        stats.isHidden = true; stage.addSubview(stats)
        stats.cameraSurface(12)
    }
    @objc private func leaveMinimal() {
        guard minimal else { return }
        minimal = false; shutter.accessibilityCustomActions = nil; hiddenBefore.forEach { $0.isHidden = false }; hiddenBefore.removeAll()
        syncButtons(); syncOverlays(); refreshStudio()
    }
    private func enterMinimal() {
        guard !minimal,!recUI,!paletteOpen else { return }
        setSpecPanel(false); minimal = true
        let extras:[UIView] = [specPill,dolbyPill,quick,thumb,zoomCtl,zoomMini,modeSlider,gridView,levelView,stats,repeatGuide.image,repeatGuide.hint]
        hiddenBefore = (extras+roundBtns.map { $0 as UIView }+floating.map { $0 as UIView }).filter { !$0.isHidden }
        hiddenBefore.forEach { $0.isHidden = true }
        shutter.accessibilityCustomActions = [UIAccessibilityCustomAction(name:"恢复拍摄工具") { [weak self] _ in
            self?.leaveMinimal(); return true
        }]
        say("双指轻点取景框恢复工具",3)
    }
    private func refreshStudio() {
        let p = StudioProfile.current
        for b in floating {
            b.isHidden = minimal || p["浮动按钮"] == 1 || !UserDefaults.standard.bool(forKey:"floating.\(b.tag)")
        }
        for b in roundBtns {
            b.motionEffects.forEach { b.removeMotionEffect($0) }
            b.layer.shadowOpacity = 0
            if !p.reduced,!UIAccessibility.isReduceTransparencyEnabled,p["高光跟随"] == 1,st.glass {
                b.layer.shadowColor = UIColor.white.cgColor; b.layer.shadowOpacity = 0.22
                b.layer.shadowRadius = 1.5; b.layer.shadowOffset = .zero
                let light = UIInterpolatingMotionEffect(keyPath:"layer.shadowOffset",type:.tiltAlongHorizontalAxis)
                light.minimumRelativeValue = NSValue(cgSize:CGSize(width:-2,height:-1))
                light.maximumRelativeValue = NSValue(cgSize:CGSize(width:2,height:1))
                b.addMotionEffect(light)
            }
        }
        syncTabs(); view.setNeedsLayout()
    }
    private func toggleMeter(stress:Bool) {
        if monitor != nil { monitor?.invalidate(); monitor = nil; stats.isHidden = true; return }
        let begin = Date()
        stats.isHidden = false
        meterReport = stress ? "开始 30 秒实况编码负载检测":"正在测量…"
        stats.setTitle(stress ? "检测 0/30 秒":"正在测量…",for:.normal)
        monitor = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            let seconds = Int(Date().timeIntervalSince(begin))
            self.stats.setTitle(stress ? "检测 \(seconds)/30 秒" : self.engine.meter.compactText,for:.normal)
            self.meterReport = self.engine.meter.text+"\n保存 \(self.saving) · 排队 \(CaptureQueue.shared.waiting)"+(stress ? " · \(seconds)/30 秒":"")
            if stress && (seconds >= 30 || CaptureQueue.capacity == 1) {
                let report = self.meterReport
                self.toggleMeter(stress:false)
                self.panoAlert(seconds >= 30 ? "实况编码检测结束":"资源紧张，检测已结束",report)
            }
        }
    }
    private func repeatActions() {
        let guide = repeatGuide
        var list:[(String,()->Void)] = []
        if guide.place != nil { list.append(("在地图查看拍摄点",{ guide.openMap() })) }
        if let focal = guide.mm,focal > 0 {
            list.append(("匹配约 \(focal) mm 视角",{
                let back = self.mainIsBack
                guard let camera = back ? self.engine.backDevice:self.engine.frontDevice else { return }
                let fov = Double(camera.activeFormat.videoFieldOfView)
                let now = 18*Double(camera.videoZoomFactor)/tan(max(1,fov) * .pi/360)
                let z = self.engine.currentZoom(back:back)*CGFloat(Double(focal)/max(1,now))
                self.engine.setZoom(back:back,z)
                let actual = self.engine.currentZoom(back:back)
                self.syncZoomRange(resetTo:actual); self.zoomSettled(actual)
            }))
        }
        if let id = guide.id,let plan = CaptureNote.read(id)?.plan {
            list.append(("恢复本机拍摄方案和调色",{
                do {
                    let runtime = try PlanRuntime.resolve(plan)
                    self.activatePlan(runtime) { ok,note in self.say(note ?? (ok ? "已应用":"恢复失败")) }
                } catch { self.say(error.localizedDescription) }
            }))
        }
        if mode == .photo {
            list.append((guide.armed ? "取消自动快门":"连续对齐后拍一张",{ guide.armed.toggle() }))
        }
        list += [("参考与当前取景 · 拼图",{ guide.compare(self,movie:false) }),
                 ("参考与当前取景 · 渐变视频",{ guide.compare(self,movie:true) }),
                 ("更换参考照片",{ guide.choose(self) })]
        toolsMenu("时光复拍","位置与焦距按照片可用信息提供。自动快门仅对下一张生效。",options:list)
    }
    private func cameraChecks() {
        let text = SessionHealth.report(engine.meter.text,seconds:liveSeconds)
        toolsMenu("拍摄检查",text,options:[
            ("判断当前场景与镜头清晰度",{
                guard let a = PlanTools.preview?()?.cgImage else { self.say("请在取景稳定后重试"); return }
                DispatchQueue.main.asyncAfter(deadline:.now()+0.36) {
                    guard let b = PlanTools.preview?()?.cgImage else { return }
                    self.work("分析取景") { SceneCheck.inspect(a,b) } done:{ self.panoAlert("场景建议 · 仅供参考",$0) }
                }
            }),
            ("查看镜头能力",{
                self.work("读取相机规格") { SessionHealth.spec() } done:{ self.panoAlert("格式上限 · 实际以当前会话为准",$0) }
            }),
            ("分享性能报告",{
                self.work("生成报告") {
                    let url = AlbumMedia.temp("json")
                    let report = ["运行":text,"镜头":SessionHealth.spec(),"机型":CaptureOrigin.deviceName]
                    try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:url,options:.atomic)
                    return url
                } done:{ self.shareResult($0) }
            })
        ])
    }
    private func addCaptureTools(_ box:UIAlertController) {
        func add(_ title:String,_ f:@escaping ()->Void) {
            box.addAction(UIAlertAction(title:title,style:.default) { _ in f() })
        }
        add("拍摄工作室 · 参数与界面") {
            guard !self.recUI,self.saving == 0 else { self.say("请等拍摄和保存结束"); return }
            self.studio(image:PlanTools.preview?()) { p in
                let old = StudioProfile.current; StudioProfile.current = p
                self.refreshStudio(); self.applyGlass()
                if StudioProfile.sections[3].1.contains(where:{ old[$0] != p[$0] }) { self.applySpec() }
            }
        }
        add("场景建议、镜头能力与成片检测") { self.cameraChecks() }
        if self.repeatGuide.image.image != nil { add("复拍 · 匹配、自动拍摄与对比") { self.repeatActions() } }
        add("极简取景 · 双指轻点恢复") { self.enterMinimal() }
        add(monitor == nil ? "显示性能仪表盘":"隐藏性能仪表盘") { self.toggleMeter(stress:false) }
        add(self.repeatGuide.image.image == nil ? "时光复拍 · 选择参考照片":"结束时光复拍") {
            if self.repeatGuide.image.image == nil { self.repeatGuide.choose(self) } else { self.repeatGuide.stop() }
        }
        if engine.liveEnabled {
            if monitor == nil { add("30 秒实况编码负载检测") { self.toggleMeter(stress:true) } }
            add("回溯 · 选择刚才的画面") {
                self.engine.rewind { url,error in
                    guard let url = url else { self.say(error ?? "缓存不足"); return }
                    let clip = AVURLAsset(url:url)
                    guard clip.duration.seconds.isFinite,clip.duration.seconds > 0.1 else { try? FileManager.default.removeItem(at:url); self.say("缓存不足"); return }
                    self.present(MotionTrim(asset:clip,file:url),animated:true)
                }
            }
        }
    }
    private func saveSeparate(_ t:LiveTask,_ video:URL) {
        var pending = t.output == 2 ? 2:1, failures = 0
        func saveOne(_ file:URL,_ isVideo:Bool) {
            CaptureQueue.shared.save(file,movie:isVideo) { ok,_,id in
                DualLibrary.record(id)
                if !isVideo || t.output == 3 { OriginalVault.bind(t.photo,id) }
                if !ok { failures += 1 }
                self.items.append(Item(kind:isVideo ? "video":"photo",url:file,saved:ok))
                pending -= 1
                if pending == 0 {
                    self.saving -= 1; t.phase = failures == 0 ? 2:3
                    self.updateThumb(t.photo)
                    self.liveTaskEnded(t,msg:failures == 0 ? MediaAudit.report(AVURLAsset(url:video)):"有 \(failures) 项未能保存")
                }
            }
        }
        saveOne(video,true)
        if t.output == 2 { saveOne(t.photo,false) }
    }
    private let quick = UIButton(type:.system)
    private var undoPlan:(PlanRuntime,Data?)?
    private var selectedFile:URL?
    private var keyTimer:Timer?
    private var keyHeld = false
    private var floating:[UIButton] = []
    private func setupShortcuts() {
        PlanTools.preview = { [weak self] in
            guard let buffer = self?.engine.snapshotPreview() else { return nil }
            let image = CIImage(cvPixelBuffer:buffer)
            let k = 320/max(image.extent.width,image.extent.height)
            let small = image.transformed(by:CGAffineTransform(scaleX:k,y:k))
            guard let cg = CIContext().createCGImage(small,from:small.extent) else { return nil }
            return UIImage(cgImage:cg)
        }
        quick.tintColor = yellow; quick.cameraSurface(18)
        quick.layer.cornerRadius = 18; quick.titleLabel?.font = .systemFont(ofSize:12,weight:.semibold)
        quick.addTarget(self,action:#selector(shortcutMenu),for:.touchUpInside)
        quick.accessibilityLabel = "方案与拍摄状态"
        view.insertSubview(quick,aboveSubview:stage)
        for dir in [UISwipeGestureRecognizer.Direction.left,.right] {
            let swipe = UISwipeGestureRecognizer(target:self,action:#selector(shiftPlan(_:)))
            swipe.direction = dir; quick.addGestureRecognizer(swipe)
        }
        for (i,symbol) in ["camera.fill","arrow.triangle.2.circlepath","circle.hexagongrid.fill","bolt.fill"].enumerated() {
            let b = UIButton(type:.system); b.tag = i
            b.setImage(UIImage(systemName:symbol),for:.normal)
            b.tintColor = .white; b.backgroundColor = UIColor.black.withAlphaComponent(0.52); b.layer.cornerRadius = 22
            b.bounds.size = CGSize(width:44,height:44)
            b.accessibilityLabel = ["快门","切换镜头","调色盘","手电筒"][i]
            b.addTarget(self,action:[#selector(shutterTapped),#selector(swapMain),#selector(togglePalette),#selector(toggleTorch)][i],for:.touchUpInside)
            b.addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(dragShortcut(_:))))
            b.isHidden = !UserDefaults.standard.bool(forKey:"floating.\(i)")
            view.insertSubview(b,aboveSubview:stage); floating.append(b)
        }
        let nc = NotificationCenter.default
        nc.addObserver(self,selector:#selector(statusChanged),name:CaptureQueue.changed,object:nil)
        nc.addObserver(self,selector:#selector(statusChanged),name:UIDevice.orientationDidChangeNotification,object:nil)
        nc.addObserver(self,selector:#selector(thermal),name:ProcessInfo.thermalStateDidChangeNotification,object:nil)
        nc.addObserver(self,selector:#selector(disarmRepeat),name:UIApplication.willResignActiveNotification,object:nil)
        nc.addObserver(self,selector:#selector(cancelKey),name:UIApplication.willResignActiveNotification,object:nil)
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        if #available(iOS 17.2, *) {
            let interaction = AVCaptureEventInteraction { [weak self] event in
                guard let self = self else { return }
                switch event.phase {
                case .began:
                    guard self.presentedViewController == nil,self.ready,self.keyTimer == nil,!self.keyHeld else { return }
                    self.keyTimer = Timer.scheduledTimer(withTimeInterval:0.4,repeats:false) { [weak self] _ in
                        guard let self = self,self.presentedViewController == nil,self.mode == .photo else { return }
                        self.keyHeld = true; self.beginBurst()
                    }
                case .ended:
                    let take = self.keyTimer != nil && !self.keyHeld && self.presentedViewController == nil
                    self.cancelKey()
                    if take { self.shutterTapped() }
                default: self.cancelKey()
                }
            }
            view.addInteraction(interaction)
        }
        statusChanged()
    }
    @objc private func disarmRepeat() { repeatGuide.armed = false }
    @objc private func cancelKey() {
        keyTimer?.invalidate(); keyTimer = nil
        if keyHeld { keyHeld = false; engine.endSeries() }
    }
    private func layoutShortcuts() {
        quick.frame = CGRect(x:stageFrame.maxX-114,y:stageFrame.minY+9,width:106,height:36)
        for b in floating {
            let pos = UserDefaults.standard.array(forKey:"position.\(b.tag)") as? [Double]
            let edge = StudioProfile.current["手持"] == 1 ? 0.14 : 0.86
            let x = (pos?.count == 2 ? pos![0] : edge)
            let y = (pos?.count == 2 ? pos![1] : 0.25+0.14*Double(b.tag))
            guard stageFrame.width > 44,stageFrame.height > 100 else { continue }
            b.center = CGPoint(x:stageFrame.minX+min(stageFrame.width-22,max(22,CGFloat(x)*stageFrame.width)),
                               y:stageFrame.minY+min(stageFrame.height-22,max(70,CGFloat(y)*stageFrame.height)))
        }
    }
    @objc private func dragShortcut(_ g:UIPanGestureRecognizer) {
        guard let b = g.view,stageFrame.width > 44,stageFrame.height > 100 else { return }
        let p = g.location(in:view)
        let x = max(stageFrame.minX+22,min(stageFrame.maxX-22,p.x))
        let y = max(stageFrame.minY+70,min(stageFrame.maxY-22,p.y))
        b.center = CGPoint(x:x,y:y)
        UserDefaults.standard.set([Double((x-stageFrame.minX)/stageFrame.width),Double((y-stageFrame.minY)/stageFrame.height)],forKey:"position.\(b.tag)")
    }
    @objc private func thermal() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.thermal() }
            return
        }
        if ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
            say("设备发热 · 已限制连拍并发，可点「方案」调整满帧策略",4)
        }
    }
    @objc private func statusChanged() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.statusChanged() }
            return
        }
        let waiting = CaptureQueue.shared.waiting
        quick.setTitle(saving+waiting > 0 ? "处理 \(max(0,saving-waiting)) · 排队 \(waiting)" : "‹  方案  ›",for:.normal)
        let o = UIDevice.current.orientation
        let angle:CGFloat = o == .landscapeLeft ? .pi/2 : (o == .landscapeRight ? -.pi/2 : 0)
        for b in roundBtns { b.imageView?.transform = CGAffineTransform(rotationAngle:angle) }
        for b in floating { b.imageView?.transform = CGAffineTransform(rotationAngle:angle) }
        readout.transform = CGAffineTransform(rotationAngle:angle)
        timerLabel.transform = readout.transform
        quick.titleLabel?.transform = CGAffineTransform(rotationAngle:angle == 0 ? 0 : angle).scaledBy(x:angle == 0 ? 1:0.65,y:angle == 0 ? 1:0.65)
    }
    func applyWidget() {
        guard ready,let slot = PlanTools.slot,presentedViewController == nil else { return }
        PlanTools.slot = nil
        guard let name = UserDefaults.standard.string(forKey:"plan.slot.\(slot)"),
              let entry = try? PlanRuntime.library.all().first(where:{ $0.file.lastPathComponent == name }) else {
            say("在「个人方案」中为入口 \(slot) 绑定方案",3); return
        }
        use(entry)
    }
    private func use(_ item:PlanLibrary.Entry) {
        do {
            let runtime = try PlanRuntime.resolve(item.plan)
            let apply = {
                self.activatePlan(runtime) { ok,note in
                    if ok { self.selectedFile = item.file; PlanWorks.select(item) }
                    self.say(note ?? (ok ? item.plan.name : "未切换"),3)
                }
            }
            if runtime.caveats.isEmpty { apply() }
            else {
                let box = UIAlertController(title:item.plan.name,message:runtime.caveats.joined(separator:"\n"),preferredStyle:.alert)
                box.addAction(UIAlertAction(title:"取消",style:.cancel))
                box.addAction(UIAlertAction(title:"应用",style:.default) { _ in apply() })
                present(box,animated:true)
            }
        } catch { say(error.localizedDescription) }
    }
    @objc private func shiftPlan(_ g:UISwipeGestureRecognizer) {
        guard let list = try? PlanRuntime.library.all(),!list.isEmpty else { say("请先到设置保存个人方案"); return }
        let delta = g.direction == .left ? 1 : -1
        let current = list.firstIndex { $0.file == selectedFile } ?? (delta == 1 ? -1:0)
        use(list[(current+list.count+delta)%list.count])
    }
    @objc private func shortcutMenu() {
        let cam = mainIsBack ? engine.backDevice : engine.frontDevice
        let fov = Double(cam?.activeFormat.videoFieldOfView ?? 0)
        let z = Double(cam?.videoZoomFactor ?? 1)
        let focal = fov > 0 ? String(format:"约 %.0f mm（按水平视角）",18*z/tan(fov * .pi/360)) : ""
        let s = engine.canvas
        let specs = "当前输出 \(Int(s.width)) × \(Int(s.height)) · \(engine.actualBackFps) fps\n\(focal)\n左右滑动「方案」可切换，浮钮可拖动"
        let box = UIAlertController(title:"拍摄控制",message:specs,preferredStyle:.actionSheet)
        addCaptureTools(box)
        if let old = undoPlan {
            box.addAction(UIAlertAction(title:"撤销上次应用方案",style:.default) { _ in
                self.activatePlan(old.0) { ok,note in
                    if ok {
                        UserDefaults.standard.set(old.1,forKey:"lucida.pro.preset")
                        self.undoPlan = nil; self.selectedFile = nil; PlanWorks.active = nil
                    }
                    self.say(note ?? (ok ? "已恢复设置":"未恢复"))
                }
            })
        }
        for item in (try? PlanRuntime.library.all()) ?? [] {
            box.addAction(UIAlertAction(title:item.plan.name,style:.default) { _ in self.use(item) })
        }
        box.addAction(UIAlertAction(title:st.fullRate ? "改为发热自动降帧":"改为优先满帧",style:.default) { _ in
            self.st.fullRate.toggle(); self.engine.fullRate = self.st.fullRate
        })
        if StudioProfile.current["浮动按钮"] == 1 {
            box.addAction(UIAlertAction(title:"恢复浮钮显示设置",style:.default) { _ in
                var profile = StudioProfile.current; profile["浮动按钮"] = 0
                StudioProfile.current = profile; self.refreshStudio()
            })
        }
        for b in floating where StudioProfile.current["浮动按钮"] == 0 {
            box.addAction(UIAlertAction(title:(b.isHidden ? "添加浮钮 · ":"隐藏浮钮 · ")+(b.accessibilityLabel ?? ""),style:.default) { _ in
                b.isHidden.toggle(); UserDefaults.standard.set(!b.isHidden,forKey:"floating.\(b.tag)")
            })
        }
        box.addAction(UIAlertAction(title:"取消",style:.cancel))
        box.popoverPresentationController?.sourceView = quick
        present(box,animated:true)
    }
    @objc private func smartSeries(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began { beginBurst() }
        else if [.ended,.cancelled,.failed].contains(recognizer.state) { engine.endSeries() }
    }
    private func beginBurst() {
            guard !CaptureQueue.lowSpace,!reconfiguring,ready,mode == .photo,!counting,!memoryLow,!engine.isRecording,engine.photoPending == 0 else { return }
            say("智能连拍 · 松手保留最清晰的一帧",2)
            let url = newFile("jpg")
            saving += 1
            engine.beginSeries(url) { [weak self] count in
                guard let self = self else { return }
                self.saving -= 1
                if count > 0 { self.store(url,isVideo:false); self.say("从 \(count) 帧选出最清晰的一张",2) }
                else { self.say("连拍未得到可用画面") }
            }

    }

    @objc private func shutterTapped() {
        // A stop is always accepted, including before the first encoded frame.
        if recUI { stopRecording(); return }
        if engine.isRecording { return }   // stop already queued, don't enqueue another one
        guard ready, !reconfiguring, !flashBusy else { return }
        if counting { cancelCountdown(); return }
        if st.timerSec > 0 && !engine.isRecording && !recUI {
            startCountdown(st.timerSec) { [weak self] in self?.fireShutter() }
            return
        }
        fireShutter()
    }

    private func fireShutter() {
        guard ready, !reconfiguring, !flashBusy else { return }
        if !engine.isRecording && !recUI && CaptureQueue.lowSpace { say("剩余空间不足 180 MB，请先清理存储"); return }
        if mode == .night {
            guard !nightBusy, engine.photoPending == 0 else { say("正在处理上一张照片"); return }
            nightBusy = true
            view.isUserInteractionEnabled = false
            say("夜景合成中，请保持稳定", 3)
            let url = newFile("jpg")
            engine.takeNight(to: url) { [weak self] count, error in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.nightBusy = false
                    self.view.isUserInteractionEnabled = true
                    if let message = error { self.say(message); return }
                    self.store(url, isVideo: false)
                    self.say(count > 1 ? "夜景 · \(count) 帧合成" : "夜景 · 单帧降噪")
                }
            }
        }
        else if mode == .photo { takePhoto() }
        else if recUI { stopRecording() }
        else if engine.isRecording { return }
        else if liveTasks.contains(where: { $0.phase < 2 }) { say("还有实况在拍 / 合成，等它们完成再录像") }
        else { startRecording() }
    }

    private func newFile(_ ext: String) -> URL {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd_HHmmss"
        return AppDirs.outDir.appendingPathComponent("澄影双摄_\(f.string(from: Date()))_\(UUID().uuidString.prefix(8)).\(ext)")
    }

    // MARK: - 闪光灯

    private var flashBusy = false, screenFlashOn = false, flashLiveNoted = false
    private var savedBrightness: CGFloat = 0.5
    private let screenFlashView = UIView()

    /// 前置屏幕补光：整个屏幕变白 + 亮度拉满
    private func screenFlash(_ on: Bool) {
        if on {
            guard !screenFlashOn else { return }
            screenFlashOn = true
            savedBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 1
            screenFlashView.backgroundColor = UIColor(white: 1, alpha: 0.96)
            screenFlashView.frame = view.bounds
            view.addSubview(screenFlashView)
        } else {
            guard screenFlashOn else { return }
            screenFlashOn = false
            UIScreen.main.brightness = savedBrightness
            screenFlashView.removeFromSuperview()
        }
    }

    /// 拍照：开了闪光灯（且需要）就先补光，等曝光适应再拍；否则直接拍
    private func takePhoto() {
        let mode = st.flashMode
        if mode == 0 || torchOn { doTakePhoto(); return }
        if st.liveOn {
            if !flashLiveNoted { flashLiveNoted = true; say("拍实况时闪光灯不起作用，要补光请用下面的手电筒按钮", 3.5) }
            doTakePhoto(); return
        }
        let useScreen = !engine.dual && !mainIsBack
        let useTorch = !useScreen && engine.hasBackTorch
        guard useScreen || useTorch else { doTakePhoto(); return }
        if mode == 1 && !engine.sceneIsDark(back: !useScreen) { doTakePhoto(); return }
        flashBusy = true
        if useTorch { engine.setTorch(true) } else { screenFlash(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (useTorch ? 0.45 : 0.35)) { [weak self] in
            guard let self = self else { return }
            self.doTakePhoto()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self = self else { return }
                if useTorch { self.engine.setTorch(false) } else { self.screenFlash(false) }
                self.flashBusy = false
            }
        }
    }

    /// 系统给本 App 剩下的可用内存不多了（连拍太多时实况缓冲会占满内存，容易卡 / 闪退）
    private var memoryLow: Bool {
        guard #available(iOS 13.0, *) else { return false }
        return os_proc_available_memory() < 250 * 1024 * 1024
    }

    private func doTakePhoto() {
        let live = st.liveOn
        if live,let free = SessionHealth.available(),free < 180+SessionHealth.estimate(seconds:liveSeconds)*(saving+1) {
            say("预估剩余空间不足以完成这组实况，请先释放存储",2); return
        }
        let policy = StudioProfile.current["照片策略"]
        if !live,policy >= 2 {
            guard !nightBusy,engine.photoPending == 0,!memoryLow else { say("请等上一组合成完成"); return }
            nightBusy = true; view.isUserInteractionEnabled = false
            StudioProfile.current.feedback()
            let file = newFile(st.heif ? "heic":"jpg")
            say("多帧合成中，请保持稳定")
            engine.takeNight(to:file,strategy:policy,heif:st.heif) { n,error in
                DispatchQueue.main.async {
                    self.nightBusy = false; self.view.isUserInteractionEnabled = true
                    if let error = error { self.say(error); return }
                    self.store(file,isVideo:false); self.say("已合成 \(n) 帧")
                }
            }; return
        }
        if live && (memoryLow || liveTasks.filter({ $0.phase < 2 }).count >= CaptureQueue.capacity) {
            say("实况正在处理，请稍后再拍",1.6); return
        }
        if memoryLow { say("内存快满 慢点拍哦", 2.0) }
        // 连拍太快：上一批 4K 照片还没处理完就别再堆（堆多了摄像头缓冲被占满，画面会卡死）
        if saving >= CaptureQueue.capacity + 2 || engine.photoPending >= min(2,CaptureQueue.capacity) { say("上一张还在处理，稍等一下再拍", 1.4); return }
        let heif = st.heif && !live
        let url = newFile(heif ? "heic" : "jpg")
        StudioProfile.current.feedback()
        let flash = UIView(frame: stage.bounds); flash.backgroundColor = .white; stage.addSubview(flash)
        UIView.animate(withDuration: 0.25, animations: { flash.alpha = 0 }) { _ in flash.removeFromSuperview() }
        var task: LiveTask?
        if live {
            // 实况可以连拍：上一张还没拍完 / 合成完，也可以继续按快门，每张各自排队，左上角各有一行进度
            liveSeq += 1
            let t = LiveTask(n: liveSeq, total: max(1.0, liveSeconds), photo: url)
            task = t; liveTasks.append(t); saving += 1
            addLiveRow(t)
            engine.captureLive(totalSeconds: liveSeconds, contentID: t.cid) { [weak self] mov, still, dur, err, tagged in
                DispatchQueue.main.async { self?.liveCaptured(t, mov, still, dur, err, tagged) }
            }
        }
        engine.takePhoto(to: url, heif: heif, contentID: task?.cid) { [weak self] ok, err, tagged in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if !ok { self.say("拍照失败：\(err ?? "未知错误")") }
                if let t = task { t.stillDone = true; t.stillOK = ok; t.photoTagged = tagged; self.liveTryFinish(t) }
                else if ok { self.store(url, isVideo: false) }
            }
        }
    }

    /// 实况视频收完（或失败）
    private func liveCaptured(_ t: LiveTask, _ mov: URL?, _ still: Double, _ dur: Double, _ err: String?, _ tagged: Bool) {
        t.liveDone = true; t.mov = mov; t.stillAt = still; t.actualDur = dur; t.err = err; t.movTagged = tagged
        if mov != nil { t.phase = 1 } else { t.note = err ?? "" }
        refreshLiveRows()
        liveTryFinish(t)
    }

    /// 静态照片和实况视频都有结果之后，才一起存进系统相册
    private func liveTryFinish(_ t: LiveTask) {
        guard t.liveDone, t.stillDone else { return }
        guard t.stillOK else {
            t.phase = 3; t.note = "照片没拍成"; saving -= 1
            liveTaskEnded(t, msg: "实况失败：照片没拍成"); return
        }
        guard let mov = t.mov else {
            // 实况没录成：退回存一张静态照片
            t.phase = 3; t.note = "\(t.err ?? "")，已存静态照片"
            store(t.photo, isVideo: false)
            saving -= 1
            liveTaskEnded(t, msg: "实况失败：\(t.err ?? "")，已保存静态照片"); return
        }
        t.phase = 1; refreshLiveRows()
        if !t.rendered, var recipe = OriginalVault.read(OriginalVault.pending(t.photo)) {
            t.rendered = true; recipe.still = t.stillAt
            OriginalVault.bake(mov,owner:t.photo,recipe:recipe) { [weak self] new,error in
                DispatchQueue.main.async {
                    t.mov = new; t.movTagged = false
                    if error != nil { self?.say("实况调色失败，保留原色视频",3) }
                    self?.liveTryFinish(t)
                }
            }
            return
        }
        if t.output >= 2 { saveSeparate(t,mov); return }
        CaptureQueue.shared.save(t.photo, pair: mov, duration: t.actualDur > 0 ? t.actualDur : t.total, still: t.stillAt,
                                  tag: (t.photoTagged && t.movTagged) ? t.cid : nil, photoID:t.photoTagged ? t.cid : nil) { [weak self] ok, msg, id in
            OriginalVault.bind(t.photo,id)
            AppLog.info("实况", "第 \(t.n)：从快门到\(ok ? "存入相册" : "失败")共 \(String(format: "%.1f", Date().timeIntervalSince(t.t0))) 秒")
            guard let self = self else { return }
            self.saving -= 1
            self.items.append(Item(kind: "photo", url: t.photo, saved: ok))
            DualLibrary.record(id)
            self.updateThumb(t.photo)
            t.phase = ok ? 2 : 3; if !ok { t.note = msg ?? "" }
            self.liveTaskEnded(t, msg: ok ? "实况 · "+MediaAudit.report(AVURLAsset(url:mov)) : "实况没存进系统相册：\(msg ?? "")")
        }
    }

    // MARK: - 实况进度（取景框左上角）

    private func addLiveRow(_ t: LiveTask) {
        t.row.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold); t.row.textColor = .white
        t.row.layer.cornerRadius = 12; t.row.clipsToBounds = true
        liveStack.addArrangedSubview(t.row)
        liveHideToken += 1                                   // 又来了新的一张，先别收
        refreshLiveRows()
        if liveTick == nil {
            liveTick = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.refreshLiveRows() }
        }
    }

    /// 灵动岛：按最新一张实况的状态显示文字；设置关掉或没有实况在进行时隐藏。
    /// 宽度自适应：文字有多宽，岛就撑多宽（72 ~ 268pt），超过最大宽度再换行加高，内容永远完整显示。
    private func updateIsland() {
        guard dualIslandOn, liveTimerOn, let t = liveTasks.last(where: { $0.phase < 2 }) else {
            islandView.isHidden = true
            timerTop.constant = 10            // 灵动岛不在了，计时胶囊回到原位
            return
        }
        let text: String
        if t.phase == 0 {
            let e = min(t.total, t.before + Date().timeIntervalSince(t.t0))
            text = e >= t.total ? "◐ 实况 #\(t.n) 收尾中…" : String(format: "● 实况 #%d  %.1f / %.0f 秒", t.n, e, t.total)
        } else {
            text = "◐ 实况 #\(t.n) 合成保存中…"
        }
        if islandLabel.text != text { islandLabel.text = text }
        // 按文字实际大小算岛需要的宽高：宽 = 文字宽 + 左右各 12pt 内边距（比左右约束的 10pt 稍紧，免得频繁换行）
        let pad: CGFloat = 12
        let fit = islandLabel.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        let w = max(dualIslandMinWidth, min(dualIslandMaxWidth, ceil(fit.width) + pad * 2))
        let h = max(37, ceil(fit.height) + 14)
        if let cw = islandWidthC?.constant, abs(cw - w) > 0.5 { islandWidthC?.constant = w }
        if let ch = islandHeightC?.constant, abs(ch - h) > 0.5 { islandHeightC?.constant = h }
        islandView.layer.cornerRadius = min(18.5, h / 2)      // 变高时圆角跟着变，保持胶囊形状
        islandView.isHidden = false
        view.bringSubviewToFront(islandView)        // 取景区不能盖住它
        timerTop.constant = 53           // 灵动岛在顶部中间，计时胶囊让出一行
    }

    private func refreshLiveRows() {
        let show = liveTimerOn
        liveStack.isHidden = !show || liveTasks.isEmpty
        for (idx, t) in liveTasks.enumerated() {
            t.row.isHidden = idx < liveTasks.count - 6        // 连拍很多张时只显示最新 6 行，免得铺满取景框
            switch t.phase {
            case 0:
                let e = min(t.total, t.before + Date().timeIntervalSince(t.t0))
                t.row.text = e >= t.total ? "◐ 实况 #\(t.n)  收尾中…" : String(format: "● 实况 #%d  录制 %.1f / %.1f 秒", t.n, e, t.total)
                t.row.backgroundColor = UIColor(red: 0.9, green: 0.15, blue: 0.15, alpha: 0.9)
            case 1:
                t.row.text = "◐ 实况 #\(t.n)  合成保存中…"
                t.row.backgroundColor = UIColor(red: 0.85, green: 0.5, blue: 0.1, alpha: 0.92)
            case 2:
                t.row.text = "✓ 实况 #\(t.n)  已存入"
                t.row.backgroundColor = UIColor(red: 0.1, green: 0.6, blue: 0.3, alpha: 0.92)
            default:
                t.row.text = "✕ 实况 #\(t.n)  失败" + (t.note.isEmpty ? "" : "：\(t.note)")
                t.row.backgroundColor = UIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 0.92)
            }
        }
        if !liveTasks.contains(where: { $0.phase == 0 }) { liveTick?.invalidate(); liveTick = nil }
        updateIsland()
        if !islandView.isHidden { liveStack.isHidden = true }     // 灵动岛在显示进度，左上角的进度行就收起来
    }

    /// 一张实况收尾。所有实况都完成了，进度条才一起收起来
    private func liveTaskEnded(_ t: LiveTask, msg: String) {
        refreshLiveRows()
        if !liveTimerOn || t.phase == 3 { say(msg, 2.6) }
        guard !liveTasks.contains(where: { $0.phase < 2 }) else { return }
        liveHideToken += 1
        let tok = liveHideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            guard let self = self, self.liveHideToken == tok, !self.liveTasks.contains(where: { $0.phase < 2 }) else { return }
            for x in self.liveTasks { self.liveStack.removeArrangedSubview(x.row); x.row.removeFromSuperview() }
            self.liveTasks.removeAll()
            self.liveStack.isHidden = true
        }
    }

    // MARK: - 手势代理：拖动只在需要的时候才接管

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g.view === shutter, g is UILongPressGestureRecognizer { return mode == .photo }
        guard g is UIPanGestureRecognizer else { return true }
        if paletteOpen { return false }
        let p = g.location(in: stage)
        return inPip(p) || focusBox.isVisible
    }

    /// 录像从「按下开始」到「按下停止」的界面状态（引擎的 isRecording 要等第一帧到了才变真，中间有一小段空档）
    private var recUI = false
    private var recordingGeneration = 0

    // 实况的三项设置：双摄用「双摄设置」里的，单摄用「拍照与实况」里的
    private var liveSeconds: Double {
        let cfg = StudioProfile.current
        if cfg["快门后"] > 0 { return cfg.before+Double(cfg["快门后"]) }
        return max(cfg.before+1,engine.dual ? st.liveDur:(st.sLiveDur > 0 ? st.sLiveDur:3))
    }

    private var liveTimerOn: Bool { engine.dual ? st.liveTimer : st.sLiveTimer }

    private func startRecording() {
        recUI = true
        engine.liveEnabled = false
        recordingGeneration &+= 1
        let generation = recordingGeneration
        engine.startRecording(to: newFile("mov"), audio: st.audio) { [weak self] in
            guard let self = self, self.recUI, self.recordingGeneration == generation else { return }
            self.stopRecording()
        }
        recStart = Date(); timerLabel.isHidden = false; timerLabel.text = "● 00:00"
        recTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let s = Int(Date().timeIntervalSince(self.recStart)); self.timerLabel.text = String(format: "● %02d:%02d", s / 60, s % 60)
        }
        layoutBottom(); syncTabs()
        say(engine.hasAudio && st.audio ? "开始录像（带声音）" : "开始录像（只录画面）")
    }

    private func stopRecording() {
        guard recUI else { return }
        recTimer?.invalidate(); recTimer = nil; timerLabel.isHidden = true
        recUI = false
        layoutBottom(); syncTabs()
        saving += 1
        engine.stopRecording { [weak self] url, err in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.saving -= 1; self.layoutBottom(); self.syncTabs()
                if let u = url { self.store(u, isVideo: true); if err != nil { self.say("调色导出失败，已保留原色视频",3) } }
                else if let err = err { self.say("录像失败：\(err)", 3) }
            }
        }
    }

    private func store(_ url: URL, isVideo: Bool) {
        saving += 1
        CaptureQueue.shared.save(url, movie:isVideo) { [weak self] ok, msg, id in
            OriginalVault.bind(url,id)
            guard let self = self else { return }
            self.saving -= 1
            self.items.append(Item(kind: isVideo ? "video" : "photo", url: url, saved: ok))
            DualLibrary.record(id)
            self.updateThumb(url)
            self.say(ok ? (isVideo ? MediaAudit.report(AVURLAsset(url:url)) : "照片已存入系统相册") : "没存进系统相册：\(msg ?? "")（仍会导入澄影相册）")
        }
    }

    /// 相册入口的缩略图 = 系统相册里最近一张双摄拍的（重开 App 也在；删掉后自动换成上一张）
    private func refreshThumb() {
        guard PhotoSaver.canRead else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let latest = DualLibrary.fetch(limit:1).first
            guard let a = latest else {
                DispatchQueue.main.async { self?.thumb.setImage(UIImage(systemName: "photo.on.rectangle"), for: .normal) }
                return
            }
            let o = PHImageRequestOptions(); o.isSynchronous = true; o.deliveryMode = .highQualityFormat; o.resizeMode = .fast
            PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: 180, height: 180), contentMode: .aspectFill, options: o) { im, _ in
                DispatchQueue.main.async { if let im = im { self?.thumb.setImage(im, for: .normal) } }
            }
        }
    }

    private func updateThumb(_ u: URL) {
        guard let it = items.last else { return }
        DispatchQueue.global(qos: .utility).async {
            let im = DualAlbumViewController.thumb(it)
            DispatchQueue.main.async { if let im = im { self.thumb.setImage(im, for: .normal) } }
        }
    }

    /// 提示一律出现在取景框左上角
    private func say(_ t: String, _ sec: Double = 2.2) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.say(t,sec) }
            return
        }
        toastBox.show(t)
        let token = Int(Date().timeIntervalSince1970 * 1000); toastBox.tag = token
        DispatchQueue.main.asyncAfter(deadline: .now() + sec) { [weak self] in
            guard let self = self, self.toastBox.tag == token else { return }
            self.toastBox.hide()
        }
    }

    // MARK: - 关闭

    @objc private func closeTapped() {
        if recUI {
            recUI = false
            recTimer?.invalidate(); recTimer = nil
            engine.stopRecording { [weak self] url, _ in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if let u = url {
                        self.saving += 1
                        PhotoSaver.saveWithID(file: u, isVideo: true, capture: true,fix:CapturePreferences.shared.fix) { ok, _, id in
                            OriginalVault.bind(u,id)
                            self.saving -= 1; self.items.append(Item(kind: "video", url: u, saved: ok)); DualLibrary.record(id); self.finish(code: nil, msg: nil)
                        }
                    } else { self.finish(code: nil, msg: nil) }
                }
            }
            return
        }
        if saving > 0 { say("还有 \(saving) 项在合成保存，稍等一下再关闭…", 3) }
        finish(code: nil, msg: nil)
    }

    private func finish(code: String?, msg: String?) {
        guard !finished else { return }
        if let code = code {
            // 重构版：没有上一级可退，直接告诉用户原因
            spinner.stopAnimating()
            let a = UIAlertController(title: code == "denied" ? "没有相机权限" : "无法打开相机", message: code == "denied" ? "请到 设置 → 澄影重构版 → 相机 里打开权限。" : msg, preferredStyle: .alert)
            if code == "denied" { a.addAction(UIAlertAction(title: "去设置", style: .default) { _ in if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }) }
            a.addAction(UIAlertAction(title: "好", style: .cancel))
            present(a, animated: true)
            return
        }
        if saving > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.finish(code: code, msg: msg) }; return }
        finished = true
        if torchOn { engine.setTorch(false) }
        screenFlash(false)
        cancelCountdown(say: false)
        if motion.isDeviceMotionActive { motion.stopDeviceMotionUpdates() }
        engine.liveEnabled = false
        engine.stop()
        let result = items
        // 这个界面里的相册 / 设置如果还开着，先一起收掉
        let root = presentingViewController
        (root ?? self).dismiss(animated: true) { [weak self] in
            self?.onFinish?(result, result.isEmpty ? code : nil, result.isEmpty ? msg : nil)
        }
    }

    // MARK: - 系统事件

    @objc private func runtimeError(_ n: Notification) {
        guard let failed = n.object as? AVCaptureSession else { return }
        engine.start(recovering: failed)
    }
    @objc private func interrupted(_ n: Notification) { DispatchQueue.main.async { self.say("相机被系统暂时占用…") } }
    @objc private func interruptionEnded(_ n: Notification) { DispatchQueue.main.async { self.say("相机已恢复") } }
}

/// 预设页码圆点：最多显示 5 个，当前的白色放大；窗口没到头时，边上的点缩小，表示后面还有（和主页面同款）
final class PresetDots: UIView {
    private var index = 0, count = 1
    func set(index: Int, count: Int) { self.index = index; self.count = max(1, count); setNeedsDisplay() }
    override init(frame: CGRect) { super.init(frame: frame); backgroundColor = .clear; isOpaque = false }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let n = min(5, count), s0 = max(0, min(count - n, index - 2)), gap: CGFloat = 14
        let x0 = (bounds.width - gap * CGFloat(n - 1)) / 2
        for k in 0..<n {
            let i = s0 + k, on = i == index
            let edge = (k == 0 && s0 > 0) || (k == n - 1 && s0 + n < count)
            let r: CGFloat = on ? 4 : (edge ? 2.2 : 3)
            c.setFillColor(UIColor(white: 1, alpha: on ? 1 : 0.4).cgColor)
            c.fillEllipse(in: CGRect(x: x0 + gap * CGFloat(k) - r, y: bounds.height / 2 - r, width: r * 2, height: r * 2))
        }
    }
}


/// 带内边距的标签（取景框左上角的实况进度条用）
final class PaddedLabel: UILabel {
    var inset = UIEdgeInsets(top: 4, left: 11, bottom: 4, right: 11)
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: inset)) }
    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: s.width + inset.left + inset.right, height: s.height + inset.top + inset.bottom)
    }
}

/// CADisplayLink 会强引用 target：用一个弱引用的小对象中转，界面才能正常释放
private final class DragLinkTarget: NSObject {
    private weak var vc: DualCamViewController?
    init(_ vc: DualCamViewController) { self.vc = vc }
    @objc func tick() { vc?.dragTick() }
}

extension DualCamViewController {
    @objc func greetMascot(_ tap:UITapGestureRecognizer) {
        guard let character = tap.view else { return }
        if SettingsStore.bool("mascotBuzz") { UIImpactFeedbackGenerator(style:.light).impactOccurred() }
        let tilt = CGFloat.random(in:-0.34...0.34)
        UIView.animateKeyframes(withDuration:0.65,delay:0,options:.beginFromCurrentState) {
            UIView.addKeyframe(withRelativeStartTime:0,relativeDuration:0.34) { character.transform = CGAffineTransform(translationX:0,y:-28).rotated(by:tilt).scaledBy(x:1.16,y:1.16) }
            UIView.addKeyframe(withRelativeStartTime:0.34,relativeDuration:0.66) { character.transform = .identity }
        }
        for i in 0..<6 {
            let star = UIImageView(image:UIImage(systemName:i%2 == 0 ? "heart.fill" : "sparkle"))
            star.tintColor = i%2 == 0 ? .systemPink : dualYellow
            character.superview?.addSubview(star); star.center = character.center
            UIView.animate(withDuration:0.8,delay:0,options:.curveEaseOut,animations:{
                star.center.x += CGFloat.random(in:-48...48); star.center.y -= CGFloat.random(in:36...105)
                star.alpha = 0
            },completion:{ _ in star.removeFromSuperview() })
        }
    }
}
