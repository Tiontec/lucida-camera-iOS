import UIKit
import AVFoundation
import CoreMotion

/// 专业模式（4.0.0）——多功能面板 →「专业模式」进入的全屏取景 + 手动参数面板。
/// 由 DualCamViewController.openProMode() 先停掉相机引擎的会话再 present；退出（onFinish）后由相机页重启引擎。
///
/// 功能（P0+P1+P2 全量；不支持的项灰掉并提示，不崩溃）：
///   P0  模式 P/A/S/M · 手动白平衡（色温+色调） · 手动曝光（ISO/快门/EV） · 手动对焦 · 对焦峰值 · 斑马纹 · 直方图（亮度/RGB） · 网格 + 俯仰仪
///   P1  图片格式 JPEG/HEIF/RAW · 编码 H.264/HEVC · 测光模式 · 包围曝光 · 间隔拍摄 · 预设保存/载入 · 信息栏（ISO/快门/WB）
///   P2  LOG 曲线（软件近似，拍照时套） · 慢动作 120fps · 过曝闪烁警告
final class ProModeViewController: UIViewController, AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate {
    var onFinish: (() -> Void)?

    // 相机
    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private var device: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private let sessionQueue = DispatchQueue(label: "pro.session")

    // 帧分析
    private var frameBusy = false
    private var zebraOn = false, peakOn = false, histogramOn = false, blinkOn = false
    private var histogramKind = 0
    private var blinkFrames = 0
    private let analysisQueue = DispatchQueue(label: "pro.analysis", qos: .utility)

    // 模式与参数
    enum Mode { case p, a, s, m }
    private var mode: Mode = .p
    private var kelvin: Double = 6500
    private var tint: Float = 0
    private var iso: Float = 400
    private var shutter: Double = 1.0 / 60.0
    private var evBias: Float = 0
    private var focusPos: Float = 0.5
    private var photoFormat = 0
    private var bracketMode = false
    private var logOn = false
    private var micDB: Float = -120                    // 麦克风电平（dBFS），由音频输出回调更新
    private var micText = ""
    private let audioOutput = AVCaptureAudioDataOutput()
    private static let logCtx = CIContext()
    private var slowMo = false
    private weak var intervalSwitch: UISwitch?
    private var seriesKind = 0
    private var skyMode = 0
    private var appleLog = false
    private var megapixels = 0
    private var magnifier = false
    private var lookPreview = false
    private var simulatedEV:Float = 0
    private let assist = UIImageView()
    private let levels = UIProgressView(progressViewStyle:.bar)
    private let lab = ExposureLab()
    private var mergeSeries = false
    private var focusFrames = [Data]()
    private var brackets = [Int64:[Data]]()
    private var intervalMovie = false
    private var collecting = false
    private var intervalIDs = Set<Int64>()
    private var seriesBusy = false
    private var sequenceNumber = 0
    private var focusSteps = [Float]()
    private var focusID:Int64?
    private var stackExposure:LightStack?
    private var wasManual = false
    private var oldPosition:Float = 0
    private func advancedPhoto() {
        guard !intervalMode,!bracketMode,photoFormat == 0 else { setInterval(false); panoAlert("请先选择 JPEG","关闭间隔拍摄与包围曝光后再试。"); return }
        sequenceNumber += 1
        let sessionNumber = sequenceNumber
        if seriesKind == 1 {
            guard let d = device,d.isLockingFocusWithCustomLensPositionSupported else { panoAlert("不可用","当前镜头不支持手动对焦。"); return }
            focusFrames.removeAll(); wasManual = focusManual; oldPosition = focusPos
            let p = d.lensPosition
            let lo = min(0.7,max(0,p-0.15))
            focusSteps = [lo,lo+0.15,min(1,lo+0.30)]
            seriesBusy = true; view.isUserInteractionEnabled = false; advanceFocus()
        } else {
            let trails = seriesKind == 3 || skyMode == 2
            let sky = skyMode != 0
            let seconds = sky ? (trails ? 60:12):(trails ? 8:3)
            seriesBusy = true; panelStack.isUserInteractionEnabled = false
            mediaMode.isEnabled = false; resetButton.isEnabled = false
            infoLabel.text = "合成中 · \(seconds)s · 再按快门提前完成"
            analysisQueue.async {
                let batch = LightStack(trails:trails,sky:sky)
                self.stackExposure = batch
                self.analysisQueue.asyncAfter(deadline:.now()+Double(seconds)) {
                    if self.stackExposure === batch { self.finishLight() }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+14) { [weak self] in
            if self?.sequenceNumber == sessionNumber && self?.seriesBusy == true && self?.seriesKind == 1 { self?.endSequence() }
        }
    }
    private func finishLight() {
        guard let stack = stackExposure else { return }
        stackExposure = nil
        let result = Result { try stack.finish() }
        DispatchQueue.main.async {
            self.endSequence()
            do {
                let file = try result.get()
                CaptureQueue.shared.save(file) { ok,msg,id in
                    DualLibrary.record(id); try? FileManager.default.removeItem(at:file)
                    if !ok { self.panoAlert("保存失败",msg ?? "") }
                }
            } catch { self.panoAlert("合成失败",error.localizedDescription) }
        }
    }
    private func endSequence() {
        panelStack.isUserInteractionEnabled = true
        focusFrames.removeAll()
        seriesBusy = false; view.isUserInteractionEnabled = true; focusID = nil; syncCaptureButton()
        if seriesKind == 1 {
            focusSteps.removeAll(); focusPos = oldPosition
            if wasManual { applyFocus() } else { restoreAuto(wb:false,focus:true) }
        }
    }
    private func advanceFocus() {
        guard ready,!stopping,seriesBusy,let d = device,!focusSteps.isEmpty else { endSequence(); return }
        let f = focusSteps.removeFirst(),sessionNumber = sequenceNumber
        sessionQueue.async {
            do {
                try d.lockForConfiguration(); defer { d.unlockForConfiguration() }
                d.setFocusModeLocked(lensPosition:f) { _ in
                    DispatchQueue.main.async {
                        guard self.sequenceNumber == sessionNumber else { return }
                        guard self.seriesBusy,self.ready,!self.stopping else { self.endSequence(); return }
                        let shot = AVCapturePhotoSettings(format:[AVVideoCodecKey:AVVideoCodecType.jpeg])
                        self.focusID = shot.uniqueID; self.captureProPhoto(shot)
                    }
                }
            } catch { DispatchQueue.main.async { self.endSequence() } }
        }
    }
    private var intervalMode = false
    private var intervalSec = 5
    private var intervalTimer: Timer?

    private var ready = false
    private var recording = false
    private var recordingFix: CaptureFix?
    private var stopRequested = false
    private var heldShutter = false
    private var lastAnalysisTime: TimeInterval = 0

    // 陀螺仪
    private let motion = CMMotionManager()

    // 界面
    private let stage = UIView()
    private let proZoom = DualZoomControl()
    private let proZoomRequests = ZoomMailbox()
    private var ultraDevice: AVCaptureDevice?
    private var wideDevice: AVCaptureDevice?
    private var multiDevice: AVCaptureDevice?
    private var switchingLens = false
    private var applyingLens = false
    private let toolsBar = UIStackView()
    private let mediaMode = ProChoice(items: ["照片", "视频"])
    private var toolRows: [Int: [UIView]] = [:]
    private var openGroup: Int?
    private let mint = UIColor(red: 0.46, green: 0.94, blue: 0.78, alpha: 1)
    private var panelHeight: NSLayoutConstraint!
    private var configured = false
    private var stopping = false
    private let zebraOverlay = ProZebraOverlay()
    private let peakOverlay = ProPeakOverlay()
    private let histogramView = ProHistogramView()
    private let gridOverlay = ProGridView()
    private let pitchLabel = UILabel()
    private let infoLabel = UILabel()
    private let tabBar = ProChoice(items: ["P", "EV", "S", "M"])   // A 档实际只调曝光补偿（iPhone 不能手动设光圈），标签如实写 EV
    private let panelScroll = UIScrollView()
    private let proPanelBackground = DualBackdrop(radius:22)
    private let panelStack = UIStackView()
    private let shutterBtn = UIButton(type: .custom)
    private let shutterRing = UIView()
    private let closeBtn = UIButton(type: .system)
    private var sliderDisplays: [(UISlider, (Float) -> Void)] = []
    private var segments = [String:ProChoice]()
    private var switches = [String:UISwitch]()
    private var wbManual = false, focusManual = false
    private var metering = 0
    private var lastISOTime: TimeInterval = 0
    private var captureOptions = [Int64:(Int,Bool)]()
    private let optionLock = NSLock()
    private let resetButton = UIButton(type:.system)
    private var configuringRate = false

    // 参数拨盘与电影模式
    let cinema: Bool
    private var dials = [String: ProDial]()
    private var rulers = [Int: (ruler: ProRuler, slider: Int)]()
    private var hudTimer: Timer?
    private var hudTicks = 0
    private var cineFPS = 24
    private var cineHigh = false
    private var cineAngle = 180.0
    private var cineBurn = true
    private var cineMonitor = true
    private var cineReady = false
    private var cineTurn = AVCaptureVideoOrientation.portrait
    private let timeLabel = UILabel()
    private let frameGuide = ProFrameGuide()
    private static let angles = CinemaFormatPolicy.angles
    private static let rates = CinemaFormatPolicy.rates

    override var prefersStatusBarHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override var shouldAutorotate: Bool { false }

    init(cinema: Bool = false) {
        self.cinema = cinema
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        overrideUserInterfaceStyle = .dark
        if cinema { loadCine() }
        buildUi()
        syncLook()
        for button in [closeBtn, resetButton] { button.cameraSurface(20) }
        for button in toolsBar.arrangedSubviews { button.cameraSurface(12) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        CapturePreferences.shared.refresh()
        UIApplication.shared.isIdleTimerDisabled = true
        startMotion()
        if configured { startPreview() } else { ensurePermission() }
        hudTimer?.invalidate()
        let timer = Timer(timeInterval: cinema ? 1.0 / 24 : 0.25, repeats: true) { [weak self] _ in self?.hudTick() }
        hudTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        motion.stopDeviceMotionUpdates()
        hudTimer?.invalidate(); hudTimer = nil
        setInterval(false)
        if seriesBusy && seriesKind != 1 { analysisQueue.async { self.finishLight() } }
        ready = false
        cineReady = false
        if recording { stopRecording() }
        sessionQueue.async { [session] in if session.isRunning { session.stopRunning() } }
    }

    private func ensurePermission() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: setupCamera()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async { ok ? self?.setupCamera() : self?.fail("没有相机权限，无法使用专业模式。") }
            }
        default: fail("没有相机权限，无法使用专业模式。")
        }
    }

    private func fail(_ msg: String) {
        let a = UIAlertController(title: cinema ? "无法进入电影模式" : "无法进入专业模式", message: msg, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "好", style: .default) { [weak self] _ in
            self?.closeTapped()
        })
        present(a, animated: true)
    }

    // MARK: - 相机搭建

    private func setupCamera() {
        sessionQueue.async(execute: DispatchWorkItem(block: { [weak self] in
            guard let self = self else { return }
            guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: dev) else {
                DispatchQueue.main.async { self.fail("找不到后置摄像头") }
                return
            }
            self.wideDevice = dev
            self.ultraDevice = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
            self.multiDevice = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
            self.device = dev; self.input = input
            self.session.beginConfiguration()
            self.session.sessionPreset = self.cinema ? .high : .photo
            guard self.session.canAddInput(input) else {
                self.session.commitConfiguration()
                DispatchQueue.main.async { self.fail("相机输入不可用，请重新打开专业模式。") }
                return
            }
            self.session.addInput(input)
            // 电影模式先接入真正的录像输出，避免照片 / ProRAW 或分析输出占用录制规格。
            let primary: AVCaptureOutput = self.cinema ? self.movieOutput : self.photoOutput
            guard self.session.canAddOutput(primary) else {
                self.session.commitConfiguration()
                DispatchQueue.main.async { self.fail(self.cinema ? "无法配置录像输出" : "无法配置照片输出") }
                return
            }
            self.session.addOutput(primary)
            if !self.cinema && self.photoOutput.isAppleProRAWSupported { self.photoOutput.isAppleProRAWEnabled = true }
            self.videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            self.videoOutput.alwaysDiscardsLateVideoFrames = true
            self.videoOutput.setSampleBufferDelegate(self, queue: self.analysisQueue)
            if self.session.canAddOutput(self.videoOutput) { self.session.addOutput(self.videoOutput) }
            // 麦克风电平：加一路音频输入 + 音频输出（只用来算音量，不录音）。没有麦克风权限就跳过，不影响拍照。
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
               let mic = AVCaptureDevice.default(for: .audio), let mi = try? AVCaptureDeviceInput(device: mic),
               self.session.canAddInput(mi) {
                self.session.addInput(mi)
                self.audioOutput.setSampleBufferDelegate(self, queue: self.analysisQueue)
                if self.session.canAddOutput(self.audioOutput) { self.session.addOutput(self.audioOutput) }
            }
            self.session.commitConfiguration()
            DispatchQueue.main.async {
                guard !self.stopping else { return }
                let pl = AVCaptureVideoPreviewLayer(session: self.session)
                pl.videoGravity = self.cinema ? .resizeAspect : .resizeAspectFill
                pl.frame = self.stage.bounds
                self.stage.layer.insertSublayer(pl, at: 0)
                self.previewLayer = pl
                self.configured = true
                if let c = pl.connection, c.isVideoOrientationSupported { c.videoOrientation = .portrait }
                self.syncProZoom(reset: true)
                self.startPreview()
            }
        }))
    }

    private func startPreview() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if !self.session.isRunning { self.session.startRunning() }
            let running = self.session.isRunning
            DispatchQueue.main.async {
                guard !self.stopping, self.view.window != nil else { return }
                guard running, self.previewLayer?.connection != nil else {
                    self.fail("取景启动失败，请检查相机权限或稍后重试。")
                    return
                }
                self.ready = true
                self.syncCapabilities()
                self.updateInfo()
                if self.cinema { self.applyCine() }
            }
        }
    }

    // 手动控制保留单颗物理镜头。常规自动录像可以交给系统虚拟多摄做跨镜头变焦。
    private func zoomBase(_ d: AVCaptureDevice) -> CGFloat {
        if d.deviceType == .builtInUltraWideCamera { return 2 }
        if d.isVirtualDevice, let wide = d.virtualDeviceSwitchOverVideoZoomFactors.first { return CGFloat(truncating: wide) }
        return 1
    }

    private var canChangePhysicalLens: Bool {
        !recording && !configuringRate && !seriesBusy && !intervalMode && !slowMo && !appleLog && megapixels == 0 && photoFormat < 2
    }

    private func syncProZoom(reset: Bool = false) {
        guard let d = device else { return }
        let base = zoomBase(d)
        let canSwap = canChangePhysicalLens && ultraDevice != nil
        let lower = canSwap ? CGFloat(0.5) : max(0.5, d.minAvailableVideoZoomFactor / base)
        let upper = min(30, canSwap ? (wideDevice?.maxAvailableVideoZoomFactor ?? 1) : d.maxAvailableVideoZoomFactor / base)
        let value = min(max(lower, upper), max(lower, reset ? 1 : proZoom.zoom))
        if reset || proZoom.lo != lower || proZoom.hi != max(lower, upper) {
            proZoom.setRange(lo: lower, hi: upper, current: value)
        }
        updateProZoom(value)
    }

    private var hasPendingPhoto: Bool {
        optionLock.lock(); defer { optionLock.unlock() }
        return !captureOptions.isEmpty
    }

    private func updateProZoom(_ value: CGFloat) {
        guard !switchingLens, let d = device else { return }
        if !d.isVirtualDevice, canChangePhysicalLens, ultraDevice != nil, !hasPendingPhoto,
           let next = value < 1 ? ultraDevice : wideDevice, next !== d {
            switchProLens(next)
            return
        }
        let base = zoomBase(d)
        proZoomRequests.send(value, on: sessionQueue) { [weak d] z in
            guard let d = d, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            d.videoZoomFactor = min(d.maxAvailableVideoZoomFactor, max(d.minAvailableVideoZoomFactor, z * base))
        }
    }

    private func switchProLens(_ next: AVCaptureDevice, completion: (() -> Void)? = nil) {
        guard let old = input, !switchingLens, !recording, !configuringRate else { return }
        switchingLens = true
        panelScroll.isUserInteractionEnabled = false
        tabBar.isEnabled = false
        shutterBtn.isEnabled = false; resetButton.isEnabled = false; mediaMode.isEnabled = false
        let requested = proZoom.zoom, base = zoomBase(next)
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            var replacement: AVCaptureDeviceInput?
            if let candidate = try? AVCaptureDeviceInput(device: next) {
                self.session.beginConfiguration()
                self.session.removeInput(old)
                if self.session.canAddInput(candidate) {
                    self.session.addInput(candidate)
                    replacement = candidate
                    if (try? next.lockForConfiguration()) != nil {
                        next.videoZoomFactor = max(next.minAvailableVideoZoomFactor, min(next.maxAvailableVideoZoomFactor, requested * base))
                        next.unlockForConfiguration()
                    }
                } else if self.session.canAddInput(old) { self.session.addInput(old) }
                self.session.commitConfiguration()
            }
            let connected = replacement
            DispatchQueue.main.async {
                self.switchingLens = false
                self.panelScroll.isUserInteractionEnabled = true
                self.tabBar.isEnabled = true
                guard let connected = connected else {
                    if next === self.ultraDevice || next === self.wideDevice { self.ultraDevice = nil }
                    if let d = self.device { self.proZoom.jump(to: d.videoZoomFactor / self.zoomBase(d)) }
                    self.syncCaptureButton()
                    self.infoLabel.text = "当前配置无法切换镜头"
                    if next.isVirtualDevice { completion?() }
                    return
                }
                self.input = connected; self.device = next
                guard !self.stopping else { return }
                if self.cinema { self.cineReady = false }
                if let c = self.previewLayer?.connection, c.isVideoOrientationSupported { c.videoOrientation = .portrait }
                self.applyingLens = true
                self.syncCapabilities()
                self.applyingLens = false
                if !self.cinema { self.applyExposure() }
                if self.focusManual { self.applyFocus() } else { self.restoreAuto(wb:false,focus:true) }
                if self.wbManual { self.applyWB() } else { self.restoreAuto(wb:true,focus:false) }
                self.updateProZoom(self.proZoom.zoom)
                if self.cinema { self.applyCine() }
                completion?()
            }
        }
    }

    private func buildUi() {
        let g = view.safeAreaLayoutGuide
        let album = UIButton(type: .system)
        let options = UIButton(type: .system)
        let controls: [(UIButton, String, String)] = [
            (closeBtn, "chevron.left", "返回"), (album, "photo.on.rectangle", "相册"),
            (options, "slider.horizontal.3", "格式、测光与拍摄选项")]
        for (b, icon, title) in controls {
            b.setImage(UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)), for: .normal)
            b.accessibilityLabel = title
            b.cameraSurface(22)
            b.tintColor = .white
            b.backgroundColor = .clear
            b.layer.cornerRadius = 22
            b.widthAnchor.constraint(equalToConstant: 44).isActive = true
            b.heightAnchor.constraint(equalToConstant: 44).isActive = true
        }
        closeBtn.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        album.addAction(UIAction { [weak self] _ in
            guard let self = self, self.ready, !self.recording else { return }
            self.setInterval(false)
            let a = DualAlbumViewController()
            a.modalPresentationStyle = .fullScreen
            self.present(a, animated: true)
        }, for: .touchUpInside)
        options.addAction(UIAction { [weak self] _ in self?.toggleGroup(5) }, for: .touchUpInside)
        stage.backgroundColor = UIColor(white: 0.06, alpha: 1)
        stage.clipsToBounds = true
        stage.layer.cornerRadius = 14
        stage.layer.cornerCurve = .continuous
        assist.contentMode = .scaleAspectFill; assist.clipsToBounds = true
        if cinema { assist.contentMode = .scaleAspectFit }
        stage.addSubview(assist)
        levels.isHidden = true; stage.addSubview(levels)
        lab.report = { [weak self] title in self?.infoLabel.text = title }
        for v in [zebraOverlay, peakOverlay, gridOverlay, histogramView] as [UIView] {
            v.isUserInteractionEnabled = false; v.isHidden = true; v.backgroundColor = .clear
            stage.addSubview(v)
        }
        stage.addSubview(frameGuide)
        histogramView.backgroundColor = UIColor(white: 0.05, alpha: 0.5)
        histogramView.layer.cornerRadius = 8
        proZoom.glass = DualSettings.shared.glass
        stage.addSubview(proZoom)
        proZoom.onZoom = { [weak self] z in self?.updateProZoom(z) }
        proZoom.onSettle = { [weak self] z in self?.updateProZoom(z) }
        mediaMode.selectedSegmentIndex = cinema ? 1 : 0
        tabBar.isHidden = cinema; mediaMode.isHidden = cinema
        tabBar.addTarget(self, action: #selector(modeChanged), for: .valueChanged)
        mediaMode.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            if self.mediaMode.selectedSegmentIndex == 0 && self.appleLog { self.setAppleLog(false) }
            if self.mediaMode.selectedSegmentIndex == 0 && self.slowMo { self.setSlowMo(false) }
            self.setInterval(false); self.syncCaptureButton()
        }, for: .valueChanged)
        infoLabel.textColor = .white
        infoLabel.text = cinema ? "正在启动电影相机…" : "正在启动专业相机…"
        pitchLabel.textColor = mint
        for l in [infoLabel, pitchLabel] {
            l.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            l.adjustsFontSizeToFitWidth = true; l.minimumScaleFactor = 0.65
            l.textAlignment = .center
        }
        pitchLabel.backgroundColor = UIColor(white: 0, alpha: 0.4)
        pitchLabel.layer.cornerRadius = 10; pitchLabel.clipsToBounds = true
        stage.addSubview(pitchLabel)
        resetButton.setTitle("↺ 重置",for:.normal)
        resetButton.accessibilityLabel = "重置全部专业参数"
        resetButton.backgroundColor = UIColor(white:0,alpha:0.65)
        resetButton.tintColor = .white; resetButton.layer.cornerRadius = 20
        resetButton.addAction(UIAction { [weak self] _ in self?.resetAll() },for:.touchUpInside)
        stage.addSubview(resetButton)
        let meterTap = UITapGestureRecognizer(target:self,action:#selector(pointMeter(_:)))
        meterTap.cancelsTouchesInView = false
        stage.addGestureRecognizer(meterTap)
        toolsBar.distribution = .fillEqually
        toolsBar.spacing = 3
        // 参数条：名称 + 实时读数，点一下展开对应拨盘
        let cells: [(String, Int)] = cinema
            ? [("帧率", 8), ("快门角", 9), ("ISO", 6), ("白平衡", 1), ("对焦", 0), ("影调", 10), ("辅助", 3)]
            : [("ISO", 6), ("快门", 7), ("EV", 2), ("白平衡", 1), ("对焦", 0), ("辅助", 3), ("拍摄", 4)]
        for (title, group) in cells {
            let cell = ProDial(title)
            cell.tag = group
            cell.addAction(UIAction { [weak self] _ in self?.toggleGroup(group) }, for: .touchUpInside)
            dials[title] = cell
            toolsBar.addArrangedSubview(cell)
        }
        panelScroll.backgroundColor = .clear
        proPanelBackground.apply(glass:cameraGlassEnabled,flat:UIColor(white:0.085,alpha:0.97))
        proPanelBackground.isHidden = true
        panelScroll.layer.cornerRadius = 22
        panelScroll.contentInsetAdjustmentBehavior = .never
        panelScroll.isHidden = true
        panelStack.axis = .vertical; panelStack.spacing = 10
        panelStack.translatesAutoresizingMaskIntoConstraints = false
        panelScroll.addSubview(panelStack)
        buildPanel()
        // 按 buildPanel 里的添加顺序分组；-1 是只当数据用的滑块行，界面上改用刻度尺
        let groups = [2,-1,1,-1,-1,-1,-1,0,3,3,3,3,3,4,4,4,4,4,4,5,1,0,2,4,0,0,3,3,4,4,4,4,4]
        for (row, group) in zip(panelStack.arrangedSubviews, groups) {
            row.isHidden = true
            if group >= 0 { toolRows[group, default: []].append(row) }
        }
        if cinema, let monitor = switches["监看电影 LUT"]?.superview {
            toolRows[3]?.removeAll { $0 === monitor }
        }
        buildRulers()
        if cinema { buildCineRows() }
        shutterRing.layer.borderColor = UIColor.white.cgColor; shutterRing.layer.borderWidth = 3
        shutterRing.layer.cornerRadius = 34; shutterRing.isUserInteractionEnabled = false
        shutterBtn.addTarget(self, action: #selector(shutterTapped), for: .touchUpInside)
        shutterBtn.accessibilityLabel = "快门"
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(shutterLongPress(_:)))
        lp.minimumPressDuration = 0.5
        lp.isEnabled = !cinema                                     // 电影模式点按开始 / 停止
        shutterBtn.addGestureRecognizer(lp)
        timeLabel.text = "00:00:00:00"
        timeLabel.textColor = .white; timeLabel.textAlignment = .center
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
        timeLabel.isHidden = !cinema
        options.isHidden = cinema
        syncCaptureButton()
        for v in [stage, closeBtn, tabBar, mediaMode, infoLabel, toolsBar, album, options, shutterRing, shutterBtn, proPanelBackground, panelScroll, timeLabel] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        panelHeight = panelScroll.heightAnchor.constraint(equalToConstant: 170)
        let content = panelScroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            closeBtn.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 8),
            closeBtn.topAnchor.constraint(equalTo: g.topAnchor, constant: 4),
            timeLabel.centerXAnchor.constraint(equalTo: g.centerXAnchor),
            timeLabel.centerYAnchor.constraint(equalTo: closeBtn.centerYAnchor),
            mediaMode.leadingAnchor.constraint(equalTo: closeBtn.trailingAnchor, constant: 8),
            mediaMode.centerYAnchor.constraint(equalTo: closeBtn.centerYAnchor),
            mediaMode.widthAnchor.constraint(equalTo: g.widthAnchor, multiplier: 0.29),
            tabBar.leadingAnchor.constraint(equalTo: mediaMode.trailingAnchor, constant: 8),
            tabBar.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -10),
            tabBar.centerYAnchor.constraint(equalTo: closeBtn.centerYAnchor),
            infoLabel.topAnchor.constraint(equalTo: closeBtn.bottomAnchor, constant: 2),
            infoLabel.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12),
            infoLabel.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            infoLabel.heightAnchor.constraint(equalToConstant: 20),
            stage.topAnchor.constraint(equalTo: infoLabel.bottomAnchor, constant: 5),
            stage.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 6),
            stage.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -6),
            stage.bottomAnchor.constraint(equalTo: toolsBar.topAnchor, constant: -4),
            toolsBar.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 8),
            toolsBar.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -8),
            toolsBar.heightAnchor.constraint(equalToConstant: 56),
            toolsBar.bottomAnchor.constraint(equalTo: shutterRing.topAnchor, constant: -6),
            shutterRing.centerXAnchor.constraint(equalTo: g.centerXAnchor),
            shutterRing.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8),
            shutterRing.widthAnchor.constraint(equalToConstant: 68), shutterRing.heightAnchor.constraint(equalToConstant: 68),
            shutterBtn.centerXAnchor.constraint(equalTo: shutterRing.centerXAnchor),
            shutterBtn.centerYAnchor.constraint(equalTo: shutterRing.centerYAnchor),
            shutterBtn.widthAnchor.constraint(equalToConstant: 54), shutterBtn.heightAnchor.constraint(equalToConstant: 54),
            album.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 26),
            album.centerYAnchor.constraint(equalTo: shutterRing.centerYAnchor),
            options.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -26),
            options.centerYAnchor.constraint(equalTo: shutterRing.centerYAnchor),
            proPanelBackground.leadingAnchor.constraint(equalTo:panelScroll.leadingAnchor),
            proPanelBackground.trailingAnchor.constraint(equalTo:panelScroll.trailingAnchor),
            proPanelBackground.topAnchor.constraint(equalTo:panelScroll.topAnchor),
            proPanelBackground.bottomAnchor.constraint(equalTo:panelScroll.bottomAnchor),
            panelScroll.leadingAnchor.constraint(equalTo: stage.leadingAnchor, constant: 6),
            panelScroll.trailingAnchor.constraint(equalTo: stage.trailingAnchor, constant: -6),
            panelScroll.bottomAnchor.constraint(equalTo: stage.bottomAnchor, constant: -4), panelHeight,
            panelStack.topAnchor.constraint(equalTo: content.topAnchor, constant: 13),
            panelStack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -13),
            panelStack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            panelStack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            panelStack.widthAnchor.constraint(equalTo: panelScroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])
    }

    private func toggleGroup(_ group: Int) {
        if let old = openGroup { rulers[old]?.ruler.stopScrolling() }
        openGroup = openGroup == group ? nil : group
        for (index, rows) in toolRows { rows.forEach { $0.isHidden = index != openGroup } }
        for case let cell as ProDial in toolsBar.arrangedSubviews { cell.isSelected = cell.tag == openGroup }
        let extra: CGFloat = rulers[group] == nil ? 0 : 18
        panelHeight.constant = min(stage.bounds.height * 0.58, 28 + CGFloat(toolRows[group]?.count ?? 1) * 44 + extra)
        proPanelBackground.isHidden = openGroup == nil
        panelScroll.isHidden = openGroup == nil
        panelScroll.contentOffset = .zero
        proZoom.isHidden = openGroup != nil
        pitchLabel.isHidden = openGroup != nil
        if openGroup == 2 { updateInfo() }
        if let open = openGroup { loadRuler(open) }
        refreshDials()
    }

    private func syncCaptureButton() {
        if !switchingLens, !applyingLens, !configuringRate, ready { syncProZoom() }
        intervalSwitch?.isEnabled = !recording && mediaMode.selectedSegmentIndex == 0
        let available = ready && !stopping && !configuringRate && !switchingLens
        mediaMode.isEnabled = available && !recording && !seriesBusy
        resetButton.isEnabled = available && !recording && !seriesBusy
        shutterBtn.isEnabled = available && (!cinema || cineReady) && !stopRequested
        if cinema {
            let canChange = available && !recording
            for name in ["帧率", "规格"] { segments[name]?.isEnabled = canChange }
            for row in toolRows[10] ?? [] where row !== switches["监看影调"]?.superview {
                row.isUserInteractionEnabled = canChange
                row.alpha = canChange ? 1 : 0.45
            }
            segments["快门角"]?.isEnabled = available && cineReady && device?.isExposureModeSupported(.custom) == true
        }
        let photo = mediaMode.selectedSegmentIndex == 0 && !recording
        segments["格式"]?.isEnabled = photo
        switches["包围曝光"]?.isEnabled = photo && photoFormat < 2 && mode != .m && mode != .s && photoOutput.maxBracketedCapturePhotoCount >= 3
        switches["照片 LOG"]?.isEnabled = photo && photoFormat == 0
        switches["120 fps"]?.isEnabled = !recording && !configuringRate && !appleLog
        switches["Apple Log"]?.isEnabled = !recording && !configuringRate && !slowMo
        segments["像素"]?.isEnabled = photo && !configuringRate && !intervalMode
        levels.isHidden = (!recording && !cinema) || micText.isEmpty
        if switches["包围曝光"]?.isEnabled == false { bracketMode = false; switches["包围曝光"]?.isOn = false }
        if switches["照片 LOG"]?.isEnabled == false { logOn = false; switches["照片 LOG"]?.isOn = false }
        shutterBtn.backgroundColor = mediaMode.selectedSegmentIndex == 1 || recording ? .systemRed : .white
        shutterBtn.layer.cornerRadius = recording ? 12 : 27
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = stage.bounds.width, h = stage.bounds.height
        CATransaction.begin(); CATransaction.setDisableActions(true)
        previewLayer?.frame = stage.bounds
        CATransaction.commit()
        assist.frame = stage.bounds
        levels.frame = CGRect(x:20,y:12,width:max(1,stage.bounds.width-40),height:5)
        for v in [zebraOverlay, peakOverlay, gridOverlay, frameGuide] as [UIView] { v.frame = stage.bounds }
        updateOverlays()
        resetButton.frame = CGRect(x:w-94,y:10,width:84,height:42)
        histogramView.frame = CGRect(x: 10, y: 10, width: min(132, w * 0.36), height: 75)
        proZoom.frame = CGRect(x: 0, y: max(0, h - 160), width: w, height: 160)
        pitchLabel.frame = CGRect(x: (w - 150)/2, y: h - 85, width: 150, height: 21)
    }

    // MARK: - 面板控件

    private func buildPanel() {
        addSeg("测光", ["中央", "点按取景"], 0) { [weak self] i in self?.setMeter(i) }
        addSlider("色温", 2000...8000, Float(kelvin), "K") { [weak self] v in self?.kelvin = Double(v); self?.applyWB() }
        addSlider("色调", -100...100, tint, "") { [weak self] v in self?.tint = v; self?.applyWB() }
        addSlider("ISO", 50...4000, iso, "") { [weak self] v in self?.iso = v; self?.exposureChanged(.m) }
        let shutterIdx = shutter > 0 ? Float(Foundation.log2(1 / shutter)) : 0
        addSlider("快门", 0...10, shutterIdx, "s") { [weak self] v in
            self?.shutter = pow(2.0, -Double(v)); self?.exposureChanged(self?.mode == .m ? .m : .s)
        }
        addSlider("EV", -3...3, evBias, "") { [weak self] v in self?.evBias = v; self?.exposureChanged(.a) }
        addSlider("对焦", 0...1, focusPos, "") { [weak self] v in self?.focusPos = v; self?.applyFocus() }
        addToggle("对焦峰值", false) { [weak self] on in self?.peakOn = on; self?.peakOverlay.isHidden = !on }
        addToggle("斑马纹", false) { [weak self] on in self?.zebraOn = on; self?.zebraOverlay.isHidden = !on }
        addToggle("直方图", false) { [weak self] on in self?.histogramOn = on; self?.histogramView.isHidden = !on }
        addSeg("直方图", ["亮度", "RGB"], 0) { [weak self] i in self?.histogramKind = i }
        addToggle("网格线", false) { [weak self] on in self?.gridOverlay.isHidden = !on }
        addToggle("过曝闪烁", false) { [weak self] on in self?.blinkOn = on; if !on { self?.blinkFrames = 0 } }
        addSeg("格式", ["JPEG", "HEIF", "RAW","ProRAW"], 0) { [weak self] i in self?.photoFormat = i; self?.syncCaptureButton() }
        addToggle("包围曝光", false) { [weak self] on in self?.bracketMode = on }
        addToggle("间隔拍摄", false) { [weak self] on in self?.setInterval(on) }
        addSlider("间隔秒", 1...60, Float(intervalSec), "秒") { [weak self] v in self?.intervalSec = Int(v.rounded()); if self?.intervalMode == true { self?.setInterval(true) } }
        addToggle("照片 LOG", false) { [weak self] on in self?.logOn = on }
        addToggle("120 fps", false) { [weak self] on in self?.setSlowMo(on) }
        let presetRow = UIStackView(); presetRow.axis = .horizontal; presetRow.spacing = 10
        let saveBtn = proButton("存预设") { [weak self] in self?.savePreset() }
        let loadBtn = proButton("载预设") { [weak self] in self?.loadPreset() }
        let resetBtn = proButton("恢复自动") { [weak self] in self?.resetAll() }
        for b in [saveBtn, loadBtn, resetBtn] {
            presetRow.addArrangedSubview(b)
            b.heightAnchor.constraint(equalToConstant: 36).isActive = true
        }
        panelStack.addArrangedSubview(presetRow)
        panelStack.addArrangedSubview(proButton("自动白平衡") { [weak self] in self?.restoreAuto(wb:true,focus:false) })
        panelStack.addArrangedSubview(proButton("自动对焦") { [weak self] in self?.restoreAuto(wb:false,focus:true) })
        let help = UILabel()
        help.font = .systemFont(ofSize:12); help.numberOfLines = 0; help.textColor = mint
        help.text = "P 自动曝光   EV 调补偿   S 固定快门、自动 ISO   M 手调快门与 ISO"
        panelStack.addArrangedSubview(help)
        addSeg("合成",["单张","焦点×3","柔水3s","光轨8s"],0) { [weak self] i in self?.seriesKind = i; self?.skyMode = 0; self?.segments["星空"]?.selectedSegmentIndex = 0 }
        addToggle("中央放大 2.5×",false) { [weak self] in self?.magnifier = $0 }
        addSeg("峰值",["薄荷","黄","红","蓝"],0) { [weak self] i in self?.peakOverlay.ink = [UIColor.systemMint,.systemYellow,.systemRed,.systemBlue][i] }
        addToggle("监看电影 LUT",false) { [weak self] in self?.lookPreview = $0 }
        addSlider("预览 EV",-3...3,0,"EV") { [weak self] in self?.simulatedEV = $0 }
        addSeg("像素",["自动","24 MP","48 MP"],0) { [weak self] in self?.changeSize($0) }
        addToggle("Apple Log",false) { [weak self] in self?.setAppleLog($0) }
        addToggle("曝光或焦点合成",false) { [weak self] in self?.mergeSeries = $0 }
        addToggle("间隔另存视频",false) { [weak self] in self?.intervalMovie = $0 }
        addSeg("星空",["关","星夜 12s","星轨 60s"],0) { [weak self] i in
            self?.skyMode = i; self?.seriesKind = 0; self?.segments["合成"]?.selectedSegmentIndex = 0
        }
    }

    private func proButton(_ title: String, _ action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal); b.tintColor = dualYellow
        b.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        b.backgroundColor = UIColor(white: 1, alpha: 0.08)
        b.layer.cornerRadius = 18; b.layer.cornerCurve = .continuous
        b.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return b
    }

    private func proLabel(_ text: String, width: CGFloat) -> UILabel {
        let l = UILabel(); l.text = text
        l.textColor = UIColor(white: 1, alpha: 0.8)
        l.font = .systemFont(ofSize: 13)
        l.translatesAutoresizingMaskIntoConstraints = false
        l.widthAnchor.constraint(equalToConstant: width).isActive = true
        return l
    }

    private func addSeg(_ title: String, _ items: [String], _ sel: Int, _ change: @escaping (Int) -> Void) {
        let l = proLabel(title, width: 64)
        let s = ProChoice(items: items)
        segments[title] = s
        s.selectedSegmentIndex = sel
        s.addAction(UIAction { [weak s] _ in change(s?.selectedSegmentIndex ?? sel) }, for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [l, s])
        row.axis = .horizontal; row.spacing = 10; row.alignment = .center
        panelStack.addArrangedSubview(row)
    }

    private func addSlider(_ title: String, _ range: ClosedRange<Float>, _ value: Float, _ unit: String, _ change: @escaping (Float) -> Void) {
        let l = proLabel(title, width: 64)
        let s = UISlider()
        s.minimumValue = range.lowerBound; s.maximumValue = range.upperBound; s.value = value
        s.minimumTrackTintColor = mint
        s.maximumTrackTintColor = UIColor(white: 1, alpha: 0.2)

        let v = UILabel()
        v.textColor = UIColor(white: 1, alpha: 0.6)
        v.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        v.textAlignment = .right
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: 56).isActive = true
        v.text = fmt(value, unit)
        let display: (Float) -> Void = { [weak self, weak v] value in v?.text = self?.fmt(value, unit) }
        sliderDisplays.append((s, display))
        s.addAction(UIAction { [weak s, weak v] _ in
            guard let slider = s else { return }
            display(slider.value)
            slider.accessibilityValue = v?.text
            change(slider.value)
        }, for: .valueChanged)
        let reset = sliderReset(s, name:title, initial:value)
        let row = UIStackView(arrangedSubviews: [l, s, v, reset])
        row.axis = .horizontal; row.spacing = 10; row.alignment = .center
        panelStack.addArrangedSubview(row)
    }

    private func addToggle(_ title: String, _ on: Bool, _ change: @escaping (Bool) -> Void) {
        let l = proLabel(title, width: 110)
        let sw = UISwitch(); sw.isOn = on; sw.onTintColor = mint
        switches[title] = sw
        if title == "间隔拍摄" { intervalSwitch = sw }
        sw.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        sw.addAction(UIAction { [weak sw] _ in change(sw?.isOn ?? on) }, for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [l, sw])
        row.axis = .horizontal; row.spacing = 10; row.alignment = .center
        panelStack.addArrangedSubview(row)
    }

    private func fmt(_ v: Float, _ unit: String) -> String {
        if unit == "K" { return "\(Int(v))K" }
        if unit == "s" {
            let sh = pow(2.0, -Double(v))
            return sh >= 1 ? String(format: "%.1fs", sh) : String(format: "1/%.0f", 1 / sh)
        }
        if abs(v) < 10 && v != v.rounded() { return String(format: "%.2f", v) }
        return "\(Int(v.rounded()))\(unit)"
    }

    // MARK: - 刻度尺拨盘

    private func buildRulers() {
        // (分组, 对应滑块, 「自动」做什么)。滑块仍是数值来源，刻度尺只负责操作
        let list: [(Int, Int, () -> Void)] = [
            (0, 5, { [weak self] in self?.restoreAuto(wb: false, focus: true) }),
            (1, 0, { [weak self] in self?.restoreAuto(wb: true, focus: false) }),
            (2, 4, { [weak self] in self?.autoBias() }),
            (6, 2, { [weak self] in self?.autoExposure() }),
            (7, 3, { [weak self] in self?.autoExposure() })
        ]
        for (group, index, auto) in list {
            let ruler = ProRuler()
            ruler.onChange = { [weak self] value in
                guard let self = self, self.openGroup == group, self.ready, !self.stopping,
                      !self.configuringRate, !self.switchingLens else { return }
                let slider = self.sliderDisplays[index].0
                slider.value = value
                slider.sendActions(for: .valueChanged)
            }
            let button = proButton("自动") { [weak ruler] in
                ruler?.stopScrolling()
                auto()
            }
            let name = [0:"对焦", 1:"白平衡", 2:"EV", 6:"ISO", 7:"快门"][group] ?? ""
            ruler.accessibilityLabel = name
            button.accessibilityLabel = "自动" + name
            button.widthAnchor.constraint(equalToConstant: 52).isActive = true
            button.heightAnchor.constraint(equalToConstant: 36).isActive = true
            ruler.heightAnchor.constraint(equalToConstant: 52).isActive = true
            let row = UIStackView(arrangedSubviews: [ruler, button])
            row.spacing = 8; row.alignment = .center
            row.isHidden = true
            panelStack.insertArrangedSubview(row, at: 0)
            toolRows[group, default: []].insert(row, at: 0)
            rulers[group] = (ruler, index)
        }
    }

    private func autoExposure() {
        guard ready, !switchingLens, !configuringRate else { return }
        if cinema { mode = .s; tabBar.selectedSegmentIndex = 2; applyAngle(); return }
        tabBar.selectedSegmentIndex = 0; modeChanged()
    }

    private func autoBias() {
        evBias = 0; syncParameterSliders(); applyExposure()
    }

    private func loadRuler(_ group: Int) {
        guard let item = rulers[group] else { return }
        let slider = sliderDisplays[item.slider].0
        let lo = slider.minimumValue, hi = slider.maximumValue
        guard hi > lo else { return }
        let values: [Float]
        switch item.slider {
        case 0: values = ProStops.fit(Swift.stride(from: 2000, through: 8000, by: 100).map { Float($0) }, lo, hi)
        case 2: values = ProStops.fit(ProStops.iso, lo, hi)
        case 3: values = ProStops.fit(ProStops.speeds.map { Foundation.log2($0) }, lo, hi)
        case 4: values = ProStops.fit((-12...12).map { Float($0) / 3 }, lo, hi)
        default: values = (0...50).map { Float($0) / 50 }
        }
        let every = item.slider == 5 ? 5 : 3
        let titles = values.enumerated().map { i, v -> String in i % every == 0 ? self.rulerTitle(item.slider, v) : "" }
        item.ruler.load(values, titles: titles, value: slider.value)
    }

    private func rulerTitle(_ slider: Int, _ v: Float) -> String {
        switch slider {
        case 0, 2: return "\(Int(v.rounded()))"
        case 3:
            let s = pow(2.0, -Double(v))
            return s >= 1 ? String(format: "%.0fs", s) : String(format: "1/%.0f", 1 / s)
        case 4: return String(format: "%+.1f", v)
        default: return String(format: "%.1f", v)
        }
    }

    private func refreshDials() {
        guard let d = device else { return }
        func show(_ key: String, _ text: String, _ manual: Bool = false) {
            dials[key]?.set(text); dials[key]?.manual = manual
        }
        let seconds = d.exposureDuration.seconds
        show("ISO", d.iso.isFinite ? String(format: "%.0f", d.iso) : "--", mode == .m)
        show("快门", seconds > 0 && seconds < 1 ? String(format: "1/%.0f", 1 / seconds) : String(format: "%.1fs", seconds),
             mode == .s || mode == .m)
        let offset = d.exposureTargetOffset
        if mode == .m { show("EV", offset.isFinite ? String(format: "测%+.1f", offset) : "--") }   // M 档显示测光偏差
        else { show("EV", String(format: "%+.1f", evBias), abs(evBias) > 0.05) }
        show("白平衡", wbManual ? "\(Int(kelvin))K" : "AWB", wbManual)
        show("对焦", focusManual ? String(format: "MF%.2f", focusPos) : "AF", focusManual)
        let assisting = peakOn || zebraOn || histogramOn || blinkOn || magnifier
        show("辅助", assisting ? "开" : "关", assisting)
        show("拍摄", ["JPEG", "HEIF", "RAW", "ProRAW"][min(3, max(0, photoFormat))])
        show("帧率", cineReady ? "\(cineFPS)" + (cineHigh ? "·4K" : "") : "—")
        show("快门角", cineReady && d.isExposureModeSupported(.custom) ? angleTitle(cineAngle) : "—")
        show("影调", String(Cinema.choice.prefix(4)), Cinema.choice != Cinema.stock[0])
        for (group, item) in rulers {
            let usable: Bool
            switch item.slider {
            case 0: usable = d.isWhiteBalanceModeSupported(.locked)
            case 2, 3: usable = d.isExposureModeSupported(.custom)
            case 4: usable = mode != .m
            default: usable = d.isLockingFocusWithCustomLensPositionSupported
            }
            item.ruler.isUserInteractionEnabled = usable && !configuringRate && !switchingLens
            item.ruler.alpha = usable ? 1 : 0.45
            if group == openGroup {
                let value = sliderDisplays[item.slider].0.value
                item.ruler.show(value)
                if value.isFinite { item.ruler.accessibilityValue = rulerTitle(item.slider, value) }
            }
        }
    }

    private func hudTick() {
        hudTicks += 1
        if cinema {
            let seconds = movieOutput.isRecording ? movieOutput.recordedDuration.seconds : 0
            timeLabel.text = ProStops.timecode(seconds.isFinite ? seconds : 0, fps: cineFPS)
            timeLabel.textColor = recording ? .systemRed : .white
            if hudTicks % 6 != 0 { return }
        }
        // 某些系统开始录像后暂停分析帧回调。不能让最后一帧 LUT 图像挡住实时取景。
        if recording && ProcessInfo.processInfo.systemUptime - lastAnalysisTime > 0.5 {
            assist.image = nil
            peakOverlay.isHidden = true; zebraOverlay.isHidden = true; histogramView.isHidden = true
        }
        updateOverlays()
        updateInfo()
    }

    /// 峰值、网格和画幅线跟着实际画面区域走，而不是整个取景框
    private func updateOverlays() {
        guard let pl = previewLayer else { return }
        let video = pl.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard video.width > 1, video.height > 1 else { return }
        if peakOverlay.frame != video { peakOverlay.frame = video; peakOverlay.setNeedsDisplay() }
        if cinema {
            if zebraOverlay.frame != video { zebraOverlay.frame = video; zebraOverlay.setNeedsDisplay() }
            if gridOverlay.frame != video { gridOverlay.frame = video; gridOverlay.setNeedsDisplay() }
            frameGuide.video = video
        }
    }

    // MARK: - 电影模式

    private func loadCine() {
        let saved = UserDefaults.standard
        if ProModeViewController.rates.contains(saved.integer(forKey: "cine.fps")) { cineFPS = saved.integer(forKey: "cine.fps") }
        if ProModeViewController.angles.contains(saved.double(forKey: "cine.angle")) { cineAngle = saved.double(forKey: "cine.angle") }
        cineHigh = saved.bool(forKey: "cine.high")
        cineBurn = saved.object(forKey: "cine.burn") as? Bool ?? true
    }

    private func saveCine() {
        let saved = UserDefaults.standard
        saved.set(cineFPS, forKey: "cine.fps"); saved.set(cineAngle, forKey: "cine.angle")
        saved.set(cineHigh, forKey: "cine.high"); saved.set(cineBurn, forKey: "cine.burn")
    }

    private func angleTitle(_ a: Double) -> String { a == a.rounded() ? "\(Int(a))°" : "\(a)°" }

    private func buildCineRows() {
        func add(_ group: Int, _ build: () -> Void) {
            build()
            if let row = panelStack.arrangedSubviews.last { row.isHidden = true; toolRows[group, default: []].append(row) }
        }
        let rates = ProModeViewController.rates, angles = ProModeViewController.angles
        add(8) {
            addSeg("帧率", rates.map { "\($0)" }, rates.firstIndex(of: cineFPS) ?? 0) { [weak self] i in
                self?.cineFPS = rates[i]; self?.applyCine()
            }
        }
        add(8) {
            addSeg("规格", ["1080p", "4K"], cineHigh ? 1 : 0) { [weak self] i in
                self?.cineHigh = i == 1; self?.applyCine()
            }
        }
        add(9) {
            addSeg("快门角", angles.map { angleTitle($0) }, angles.firstIndex(of: cineAngle) ?? 3) { [weak self] i in
                self?.cineAngle = angles[i]; self?.saveCine(); self?.applyAngle()
            }
        }
        add(10) { panelStack.addArrangedSubview(proButton("选择影调") { [weak self] in self?.pickLook() }) }
        add(10) { addToggle("监看影调", cineMonitor) { [weak self] on in self?.cineMonitor = on; self?.syncLook() } }
        add(10) { addToggle("成片带影调", cineBurn) { [weak self] on in self?.cineBurn = on; self?.saveCine() } }
        add(10) { panelStack.addArrangedSubview(proButton("影调强度、导入 LUT、防抖") { [weak self] in self?.openLookSettings() }) }
        add(3) {
            addSeg("画幅线", ["关", "1.85", "2.39", "1:1"], 0) { [weak self] i in
                self?.frameGuide.ratio = ([0, 1.85, 2.39, 1] as [CGFloat])[i]
            }
        }
    }

    /// 在会话队列验证实际配置，不用用户点击的值冒充设备生效的规格。
    private func configureCinema(_ d: AVCaptureDevice, width: Int32, fps: Int) -> Bool {
        let matches = d.formats.filter { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return size.width == width && size.height * 16 == width * 9
                && format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(fps) && $0.maxFrameRate >= Double(fps) }
        }
        guard let format = matches.first(where: { !$0.isVideoBinned }) ?? matches.first,
              session.canSetSessionPreset(.inputPriority) else { return false }
        let period = CMTime(value: 1, timescale: CMTimeScale(fps))
        session.beginConfiguration()
        guard (try? d.lockForConfiguration()) != nil else { session.commitConfiguration(); return false }
        session.sessionPreset = .inputPriority
        d.activeFormat = format
        d.activeVideoMinFrameDuration = period
        d.activeVideoMaxFrameDuration = period
        d.unlockForConfiguration()
        session.commitConfiguration()
        return cinemaMatches(d, width: width, fps: fps)
    }

    private func cinemaMatches(_ d: AVCaptureDevice, width: Int32, fps: Int) -> Bool {
        let size = CMVideoFormatDescriptionGetDimensions(d.activeFormat.formatDescription)
        let period = 1 / Double(fps)
        return size.width == width && size.height * 16 == width * 9
            && abs(d.activeVideoMinFrameDuration.seconds - period) < 0.00001
            && abs(d.activeVideoMaxFrameDuration.seconds - period) < 0.00001
            && movieOutput.connection(with: .video) != nil
    }

    private func applyCine() {
        guard cinema, ready, !recording, !configuringRate, !switchingLens, !stopping, let d = device else { return }
        cineReady = false
        configuringRate = true; syncCaptureButton()
        let candidates = CinemaFormatPolicy.candidates(high: cineHigh, fps: cineFPS)
        sessionQueue.async {
            let actual = candidates.first { self.configureCinema(d, width: $0.width, fps: $0.fps) }
            DispatchQueue.main.async {
                self.configuringRate = false
                guard self.ready, !self.stopping, self.device === d else { return }
                guard let actual = actual else {
                    self.segments["帧率"]?.selectedSegmentIndex = -1
                    self.segments["规格"]?.selectedSegmentIndex = -1
                    self.syncCaptureButton(); self.refreshDials()
                    self.panoAlert("电影规格不可用", "未能配置所选规格和备用规格。请更换镜头、分辨率或帧率后再录制。")
                    return
                }
                let fallback = self.cineFPS != actual.fps || self.cineHigh != (actual.width == 3840)
                self.cineFPS = actual.fps; self.cineHigh = actual.width == 3840
                self.segments["帧率"]?.selectedSegmentIndex = ProModeViewController.rates.firstIndex(of: actual.fps) ?? -1
                self.segments["规格"]?.selectedSegmentIndex = self.cineHigh ? 1 : 0
                self.cineReady = true
                self.saveCine(); self.applyAngle()
                self.updateProZoom(self.proZoom.zoom)
                self.updateOverlays()
                if fallback {
                    self.panoAlert("当前规格不可用", "已切换到这颗镜头支持的 1080p \(actual.fps) 帧。")
                }
            }
        }
    }

    private func applyAngle() {
        guard cinema, ready, cineReady, let d = device else { return }
        shutter = CinemaFormatPolicy.shutterSeconds(angle: cineAngle, fps: cineFPS)
        if !d.isExposureModeSupported(.custom) { mode = .p; tabBar.selectedSegmentIndex = 0 }
        else if mode != .m { mode = .s; tabBar.selectedSegmentIndex = 2 }
        syncCapabilities()
        applyExposure()
        refreshDials()
    }

    private func syncLook() {
        guard cinema else { return }
        lookPreview = cineMonitor && Cinema.choice != Cinema.stock[0]
        refreshDials()
    }

    private func pickLook() {
        guard !recording else { return }
        let sheet = UIAlertController(title: "影调", message: nil, preferredStyle: .actionSheet)
        for name in Cinema.stock + Cinema.files {
            sheet.addAction(UIAlertAction(title: (Cinema.choice == name ? "✓ " : "") + name, style: .default) { [weak self] _ in
                Cinema.choice = name; self?.syncLook()
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let anchor = dials["影调"] {
            sheet.popoverPresentationController?.sourceView = anchor
            sheet.popoverPresentationController?.sourceRect = anchor.bounds
        }
        present(sheet, animated: true)
    }

    private func openLookSettings() {
        guard !recording else { return }
        let tools = StudioPanel(style: .insetGrouped)
        tools.changed = { [weak self] in self?.syncLook() }
        let nav = UINavigationController(rootViewController: tools)
        nav.isModalInPresentation = true
        present(nav, animated: true)
    }

    /// 电影模式按「成片带影调」把影调写进成片；原色素材留在澄影里，相册可以还原
    private func finishMovie(_ file: URL) {
        let context = CaptureQueue.Context(fix: recordingFix)
        guard cinema, cineBurn, Cinema.choice != Cinema.stock[0] || Cinema.sharp else {
            Self.enqueueMovie(file, context: context, renderFailed: false, presenter: self)
            return
        }
        var plan = AlbumEditPlan()
        plan.values = AlbumEditPlan.defaultValues
        plan.film = Cinema.choice
        plan["电影强度"] = Cinema.amount
        plan["锐化"] = Cinema.sharp ? 1 : 0
        infoLabel.text = "正在写入影调…"
        OriginalVault.bake(file, owner: file, recipe: CaptureRecipe(edit: plan)) { [weak self] output, problem in
            DispatchQueue.main.async {
                Self.enqueueMovie(output ?? file, context: context, renderFailed: problem != nil, presenter: self)
            }
        }
    }

    // 即使已经返回相机首页也要继续入库。系统相册拒绝写入时由原有暂存队列提供重试。
    private static func enqueueMovie(_ file: URL, context: CaptureQueue.Context, renderFailed: Bool, presenter: UIViewController?) {
        CaptureQueue.shared.save(file, movie: true, context: context) { [weak presenter] ok, msg, id in
            if ok {
                OriginalVault.bind(file, id)
                DualLibrary.record(id)
                try? FileManager.default.removeItem(at: file)
            } else {
                AppLog.error("录像", msg ?? "写入系统相册失败")
            }
            guard let vc = presenter, vc.viewIfLoaded?.window != nil, vc.presentedViewController == nil else { return }
            if !ok {
                vc.panoAlert("保存失败", (msg ?? "无法保存视频") + "\n请检查相册权限和可用空间。重新打开澄影时，若有暂存提示，请选择重试保存。")
            } else if renderFailed {
                vc.panoAlert("影调写入失败", "原色视频已存入系统相册。")
            }
        }
    }

    // MARK: - 应用参数

    @objc private func modeChanged() {
        mode = [.p, .a, .s, .m][tabBar.selectedSegmentIndex]
        applyMode()
    }

    private func applyMode() {
        guard ready, let d = device else { return }
        if mode != .a { evBias = 0 }
        if mode == .m || mode == .s { iso = d.iso }
        syncParameterSliders()
        syncCapabilities()
        applyExposure()
    }

    private func restoreAuto(wb:Bool,focus:Bool) {
        guard let d = device else { return }
        if wb { wbManual = false }
        if focus { focusManual = false }
        sessionQueue.async {
            guard (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            if wb && d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
            if focus && d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
        }
    }

    private func applyWB() {
        guard let d = device, d.isWhiteBalanceModeSupported(.locked) else { return }
        wbManual = true
        let value = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature:Float(kelvin),tint:tint)
        sessionQueue.async {
            guard (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            let gains = d.deviceWhiteBalanceGains(for:value)
            guard gains.redGain.isFinite,gains.greenGain.isFinite,gains.blueGain.isFinite else { return }
            func clip(_ x:Float)->Float { min(d.maxWhiteBalanceGain,max(1,x)) }
            let safe = AVCaptureDevice.WhiteBalanceGains(redGain:clip(gains.redGain),greenGain:clip(gains.greenGain),blueGain:clip(gains.blueGain))
            d.setWhiteBalanceModeLocked(with:safe,completionHandler:nil)
        }
    }

    private func exposureChanged(_ target: Mode) {
        if mode != target {
            mode = target
            tabBar.selectedSegmentIndex = mode == .m ? 3 : (mode == .s ? 2 : 1)
            syncCapabilities()
        }
        applyExposure()
    }

    private func applyExposure() {
        guard let d = device else { return }
        let m = mode, ev = evBias, sh = shutter, isov = iso
        sessionQueue.async(execute: DispatchWorkItem(block: {
            do {
                try d.lockForConfiguration()
                switch m {
                case .p, .a:
                    if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
                    d.setExposureTargetBias(min(d.maxExposureTargetBias, max(d.minExposureTargetBias, ev)), completionHandler: nil)
                case .s, .m:
                    if d.isExposureModeSupported(AVCaptureDevice.ExposureMode.custom) {
                        let want = CMTime(seconds: sh, preferredTimescale: 1000000000)
                        let dur = (want > d.activeFormat.maxExposureDuration) ? d.activeFormat.maxExposureDuration : ((want < d.activeFormat.minExposureDuration) ? d.activeFormat.minExposureDuration : want)
                        d.setExposureModeCustom(duration: dur, iso: min(d.activeFormat.maxISO, max(d.activeFormat.minISO, isov)), completionHandler: nil)
                    }
                }
                d.unlockForConfiguration()
            } catch {}
        }))
    }

    private func applyFocus() {
        guard let d = device else { return }
        focusManual = true
        let f = focusPos
        sessionQueue.async(execute: DispatchWorkItem(block: {
            guard d.isLockingFocusWithCustomLensPositionSupported else { return }
            do {
                try d.lockForConfiguration()
                d.setFocusModeLocked(lensPosition: max(0, min(1, f)), completionHandler: nil)
                d.unlockForConfiguration()
            } catch {}
        }))
    }

    @objc private func pointMeter(_ tap:UITapGestureRecognizer) {
        let p = tap.location(in:stage)
        guard (mode == .p || mode == .a), metering == 1, !resetButton.frame.contains(p),
              proZoom.hitTest(stage.convert(p, to: proZoom), with: nil) == nil, let preview = previewLayer else { return }
        let normalized = preview.captureDevicePointConverted(fromLayerPoint:p)
        setMeter(1,point:normalized)
        let box = UIView(frame:CGRect(x:p.x-23,y:p.y-23,width:46,height:46))
        box.layer.borderColor = mint.cgColor; box.layer.borderWidth = 1.5
        box.isUserInteractionEnabled = false
        stage.addSubview(box)
        UIView.animate(withDuration:0.55,delay:0.4,options:[],animations:{ box.alpha = 0 },completion:{ _ in box.removeFromSuperview() })
    }

    private func setMeter(_ i:Int,point:CGPoint = CGPoint(x:0.5,y:0.5)) {
        guard let d = device else { return }
        metering = i
        if mode == .s || mode == .m { mode = .p; tabBar.selectedSegmentIndex = 0; applyMode() }
        sessionQueue.async {
            guard d.isExposurePointOfInterestSupported, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            d.exposurePointOfInterest = point
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
        }
    }

    private func finishIntervalIfReady() {
        if collecting && intervalIDs.isEmpty && !intervalMode {
            collecting = false; lab.finishInterval()
        }
    }
    private func changeSize(_ index:Int) {
        guard #available(iOS 16.0,*),let d = device,ready,!recording,!configuringRate,!intervalMode else {
            segments["像素"]?.selectedSegmentIndex = megapixels
            infoLabel.text = "高像素需 iOS 16 及可用的拍照配置"; return
        }
        let options = d.activeFormat.supportedMaxPhotoDimensions.sorted { $0.width < $1.width }
        guard let size = options.first(where:{ dim in
            let mp = Int(dim.width)*Int(dim.height)/1000000
            return index == 0 || (index == 1 ? (21...27).contains(mp):mp >= 44)
        }) else {
            segments["像素"]?.selectedSegmentIndex = megapixels
            let sizes = options.map { "\($0.width) × \($0.height)" }.joined(separator:"、")
            panoAlert("此镜头不支持该规格","单张 JPEG / HEIF 可用尺寸 "+sizes)
            return
        }
        configuringRate = true; syncCaptureButton()
        sessionQueue.async {
            self.session.beginConfiguration()
            guard d.activeFormat.supportedMaxPhotoDimensions.contains(where:{ $0.width == size.width && $0.height == size.height }) else {
                self.session.commitConfiguration()
                DispatchQueue.main.async {
                    self.segments["像素"]?.selectedSegmentIndex = self.megapixels
                    self.configuringRate = false; self.syncCaptureButton()
                }
                return
            }
            self.photoOutput.maxPhotoDimensions = size
            self.session.commitConfiguration()
            DispatchQueue.main.async {
                self.megapixels = index; self.configuringRate = false; self.syncCaptureButton()
                self.infoLabel.text = "单张上限 \(size.width) × \(size.height)"
            }
        }
    }
    private func setAppleLog(_ on:Bool) {
        guard #available(iOS 17.0,*),!recording,!configuringRate,!slowMo,ready,let d = device else {
            switches["Apple Log"]?.isOn = appleLog; infoLabel.text = "Apple Log 需 iOS 17 和兼容设备"; return
        }
        configuringRate = true; setInterval(false); syncCaptureButton()
        sessionQueue.async {
            let supported = d.formats.filter { format in
                let dim = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return dim.width <= 3840 && dim.height <= 2160 && format.supportedColorSpaces.contains(.appleLog)
                    && format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }
            }.sorted { CMVideoFormatDescriptionGetDimensions($0.formatDescription).width > CMVideoFormatDescriptionGetDimensions($1.formatDescription).width }
            self.session.beginConfiguration()
            if on && !self.session.outputs.contains(where:{ $0 === self.movieOutput }) && self.session.canAddOutput(self.movieOutput) {
                self.session.addOutput(self.movieOutput)
            }
            var success = false
            if on,let format = supported.first,self.session.canSetSessionPreset(.inputPriority),
               let connection = self.movieOutput.connection(with:.video),self.movieOutput.availableVideoCodecTypes.contains(.hevc),
               (try? d.lockForConfiguration()) != nil {
                self.session.automaticallyConfiguresCaptureDeviceForWideColor = false
                self.session.sessionPreset = .inputPriority
                d.activeFormat = format
                d.activeColorSpace = .appleLog
                d.activeVideoMinFrameDuration = CMTime(value:1,timescale:30)
                d.activeVideoMaxFrameDuration = CMTime(value:1,timescale:30)
                self.movieOutput.setOutputSettings([AVVideoCodecKey:AVVideoCodecType.hevc],for:connection)
                d.unlockForConfiguration(); success = true
            } else if !on {
                if (try? d.lockForConfiguration()) != nil {
                    if d.activeFormat.supportedColorSpaces.contains(.sRGB) { d.activeColorSpace = .sRGB }
                    d.unlockForConfiguration()
                }
                self.session.automaticallyConfiguresCaptureDeviceForWideColor = true
                if self.session.canSetSessionPreset(.photo) { self.session.sessionPreset = .photo }
            }
            self.session.commitConfiguration()
            let enabled = success && d.activeColorSpace == .appleLog
            DispatchQueue.main.async {
                self.appleLog = enabled; self.configuringRate = false
                self.switches["Apple Log"]?.isOn = enabled
                if enabled { self.mediaMode.selectedSegmentIndex = 1; self.infoLabel.text = "Apple Log · HEVC · 30 fps" }
                if on && !enabled { self.panoAlert("Apple Log 不可用","请检查镜头、系统和 HEVC 录像支持。") }
                self.syncCapabilities(); self.syncCaptureButton()
            }
        }
    }
    private func updateAssist(_ buffer:CVPixelBuffer) {
        let zoom = magnifier,ev = simulatedEV,lut = lookPreview
        guard zoom || ev != 0 || lut else {
            DispatchQueue.main.async { if self.assist.image != nil { self.assist.image = nil } }
            return
        }
        var input = CIImage(cvPixelBuffer:buffer).oriented(.right)
        if zoom {
            let box = input.extent
            input = input.cropped(to:box.insetBy(dx:box.width*0.3,dy:box.height*0.3))
        }
        let k = min(1,960/max(1,input.extent.height))
        input = input.transformed(by:CGAffineTransform(scaleX:k,y:k))
        if lut { input = Cinema.process(input,name:Cinema.choice,amount:Cinema.amount,sharpen:false) }
        if ev != 0 { input = input.applyingFilter("CIExposureAdjust",parameters:["inputEV":ev]) }
        guard let cg = StudioColor.context.createCGImage(input,from:input.extent) else { return }
        DispatchQueue.main.async { self.assist.image = UIImage(cgImage:cg) }
    }
    private func setInterval(_ on: Bool) {
        intervalTimer?.invalidate(); intervalTimer = nil
        intervalMode = on && mediaMode.selectedSegmentIndex == 0 && !recording && ready
        intervalSwitch?.isOn = intervalMode
        segments["像素"]?.isEnabled = !intervalMode && !recording && !configuringRate
        finishIntervalIfReady()
        guard intervalMode else { return }
        let sec = max(1, intervalSec)
        intervalTimer = Timer.scheduledTimer(withTimeInterval: Double(sec), repeats: true) { [weak self] _ in
            self?.shutterTapped()
        }
    }

    /// 慢动作 120fps：选 1080p 且支持 120fps 的格式。这种格式要求会话预设为 .inputPriority（.photo 预设会覆盖格式），
    /// 所以开启时切到 .inputPriority，关闭时切回 .photo 并恢复原来的格式。开启期间拍照不可用，只录像（长按快门）。
    private func setSlowMo(_ on: Bool) {
        guard !recording, !configuringRate, let d = device else { return }
        configuringRate = true; setInterval(false); syncCaptureButton()
        sessionQueue.async {
            let candidate = d.formats.first { f in
                let size = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
                return size.width == 1920 && size.height == 1080 && f.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 120 && $0.maxFrameRate >= 120 }
            }
            self.session.beginConfiguration()
            var enabled = false
            if on, let fmt = candidate, self.session.canSetSessionPreset(.inputPriority), (try? d.lockForConfiguration()) != nil {
                self.session.sessionPreset = .inputPriority
                d.activeFormat = fmt
                d.activeVideoMinFrameDuration = CMTime(value:1,timescale:120)
                d.activeVideoMaxFrameDuration = CMTime(value:1,timescale:120)
                d.unlockForConfiguration()
                enabled = true
            } else if self.session.canSetSessionPreset(.photo) { self.session.sessionPreset = .photo }
            self.session.commitConfiguration()
            let highRate = enabled
            DispatchQueue.main.async {
                self.configuringRate = false; self.slowMo = highRate
                self.switches["120 fps"]?.isOn = highRate
                if highRate { self.mediaMode.selectedSegmentIndex = 1 }
                self.syncCapabilities(); self.applyExposure()
                if on && !highRate { self.panoAlert("当前规格不可用","此机型或当前相机配置不支持 1080p 120 fps。") }
            }
        }
    }

    private func syncCapabilities() {
        guard let d = device else { return }
        let wbOK = d.isWhiteBalanceModeSupported(AVCaptureDevice.WhiteBalanceMode.locked)
        let customOK = d.isExposureModeSupported(AVCaptureDevice.ExposureMode.custom)
        let focusOK = d.isLockingFocusWithCustomLensPositionSupported
        let fmt = d.activeFormat
        let controls = sliderDisplays.map { $0.0 }
        let limit = cinema ? 1.0 / Double(cineFPS) : (slowMo ? 1.0/120 : 1)
        let maximum = max(fmt.minExposureDuration.seconds, min(fmt.maxExposureDuration.seconds, limit))
        controls[2].minimumValue = fmt.minISO; controls[2].maximumValue = fmt.maxISO
        controls[3].minimumValue = Float(Foundation.log2(1/maximum))
        controls[3].maximumValue = Float(Foundation.log2(1/max(0.000001,fmt.minExposureDuration.seconds)))
        controls[4].minimumValue = max(-4,d.minExposureTargetBias)
        controls[4].maximumValue = min(4,d.maxExposureTargetBias)
        iso = min(fmt.maxISO,max(fmt.minISO,iso))
        shutter = min(maximum,max(fmt.minExposureDuration.seconds,shutter))
        for i in [2,3] { tabBar.setEnabled(customOK,forSegmentAt:i) }
        for (i,ok) in [wbOK,wbOK,customOK,customOK,mode != .m,focusOK].enumerated() {
            controls[i].isEnabled = ok
            controls[i].superview?.alpha = ok ? 1 : 0.54
        }
        if !cinema {
            segments["格式"]?.setEnabled(photoOutput.availablePhotoCodecTypes.contains(.hevc),forSegmentAt:1)
            for i in [2,3] {
                segments["格式"]?.setEnabled(photoOutput.availableRawPhotoPixelFormatTypes.contains { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) == (i == 3) },forSegmentAt:i)
            }
        }
        segments["测光"]?.isEnabled = d.isExposurePointOfInterestSupported && (mode == .p || mode == .a)
        syncParameterSliders(); syncCaptureButton()
        if let open = openGroup { loadRuler(open) }          // 换镜头 / 换规格后档位范围会变
    }

    /// LOG 近似：用色调曲线把暗部抬起、高光压下，留出后期空间。只作用于拍照的 JPEG（取景和视频未接入）。
    static func applyLog(_ data: Data) -> Data? {
        guard let ci = CIImage(data: data, options: [.applyOrientationProperty: true]), let f = CIFilter(name: "CIToneCurve") else { return nil }
        f.setValue(ci, forKey: kCIInputImageKey)
        let pts: [(CGFloat, CGFloat)] = [(0, 0.10), (0.25, 0.36), (0.5, 0.56), (0.75, 0.74), (1, 0.90)]
        for (i, p) in pts.enumerated() {
            f.setValue(CIVector(x: p.0, y: p.1), forKey: "inputPoint\(i)")
        }
        guard let out = f.outputImage, let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return logCtx.jpegRepresentation(of: out.settingProperties(CaptureOrigin.properties()), colorSpace: cs, options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95])
    }

    private func updateInfo() {
        guard let d = device else { return }
        guard ready, !stopping, !switchingLens, !configuringRate else { return }
        // Automatic values are live readouts. Never rewrite a slider under the user's finger.
        func display(_ i:Int,_ v:Float) {
            let (s,show) = sliderDisplays[i]
            if !s.isTracking && v.isFinite { s.value = v; show(v) }
        }
        if !wbManual && d.maxWhiteBalanceGain > 1 {
            let g = d.deviceWhiteBalanceGains
            if [g.redGain,g.greenGain,g.blueGain].allSatisfy({ $0 >= 1 && $0 <= d.maxWhiteBalanceGain }) {
                let actual = d.temperatureAndTintValues(for:g)
                if actual.temperature.isFinite && actual.tint.isFinite {
                    kelvin = Double(min(8000,max(2000,actual.temperature))); tint = min(100,max(-100,actual.tint))
                    display(0,Float(kelvin)); display(1,tint)
                }
            }
        }
        if !focusManual { focusPos = d.lensPosition; display(5,focusPos) }
        if mode == .p || mode == .a {
            iso = d.iso; display(2,iso)
            if d.exposureDuration.seconds > 0 {
                shutter = d.exposureDuration.seconds; display(3,Float(Foundation.log2(1/shutter)))
            }
        } else if mode == .s {
            let now = ProcessInfo.processInfo.systemUptime
            if now-lastISOTime > 0.28 && d.exposureMode == .custom {
                lastISOTime = now
                let offset = d.exposureTargetOffset
                if offset.isFinite && abs(offset) > 0.12 {
                    let factor = powf(2,min(0.7,max(-0.7,-offset*0.65)))
                    let next = min(d.activeFormat.maxISO,max(d.activeFormat.minISO,d.iso*factor))
                    if abs(next-d.iso) > 1 { iso = next; applyExposure() }
                }
            }
            display(2,d.iso)
        }
        refreshDials()
        let mm = 18*Double(d.videoZoomFactor)/tan(max(1,Double(d.activeFormat.videoFieldOfView)) * .pi/360)
        if seriesBusy && seriesKind != 1 { return }
        let isoT = String(format:"≈%.0fmm  ISO %.0f", mm,d.iso)
        let sh = d.exposureDuration.seconds
        let shT = sh > 0 && sh < 1 ? String(format: "1/%.0fs", 1 / sh) : String(format: "%.1fs", sh)
        let wbT = d.whiteBalanceMode == AVCaptureDevice.WhiteBalanceMode.locked ? String(format: "%.0fK", kelvin) : "AWB"
        if blinkOn && blinkFrames >= 2 { infoLabel.text = "画面大面积过曝，请降低曝光"; return }
        infoLabel.text = "\(isoT)  \(shT)  \(wbT)" + (micText.isEmpty ? "" : "  \(micText)")
    }

    // MARK: - 拍照

    @objc private func shutterTapped() {
        guard ready,!configuringRate else { return }
        if seriesBusy && seriesKind != 1 { analysisQueue.async { self.finishLight() }; return }
        if recording { stopRecording(); return }
        if mediaMode.selectedSegmentIndex == 1 { recordTapped(); return }
        guard photoOutput.connection(with: .video)?.isActive == true else { return }
        if appleLog { infoLabel.text = "Apple Log 仅录像"; return }
        if slowMo { infoLabel.text = "慢动作模式只录像：长按快门录制"; return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if photoFormat == 1 && !photoOutput.availablePhotoCodecTypes.contains(.hevc) {
            infoLabel.text = "当前配置不支持 HEIF，请选择 JPEG"
            return
        }
        if seriesBusy { return }
        if CaptureQueue.lowSpace { setInterval(false); panoAlert("空间不足","请先清理手机存储。"); return }
        if seriesKind != 0 || skyMode != 0 { advancedPhoto(); return }
        if bracketMode {
            // 包围曝光：一次快门连拍 -2 / 0 / +2 三张。只能在自动曝光下做（P / A 档）；RAW 下不做。
            if mode == .m || mode == .s {
                infoLabel.text = "包围曝光需要 P 或 EV 档（M / S 档曝光不自动），已单张拍"
            } else if photoFormat == 2 {
                infoLabel.text = "包围曝光暂不支持 RAW，已单张拍"
            } else if photoOutput.maxBracketedCapturePhotoCount < 3 {
                infoLabel.text = "此设备不支持包围曝光，已单张拍"
            } else {
                let biases: [Float] = [-2, 0, 2]
                let bracketed = biases.map { AVCaptureAutoExposureBracketedStillImageSettings.autoExposureSettings(exposureTargetBias: $0) }
                let codec: AVVideoCodecType = photoFormat == 1 ? .hevc : .jpeg
                let bs = AVCapturePhotoBracketSettings(rawPixelFormatType: 0, processedFormat: [AVVideoCodecKey: codec], bracketedSettings: bracketed)
                if mergeSeries { brackets[bs.uniqueID] = [] }
                captureProPhoto(bs)
                return
            }
        }
        let settings: AVCapturePhotoSettings
        switch photoFormat {
        case 1: settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
        case 2,3:
            if let t = photoOutput.availableRawPhotoPixelFormatTypes.first(where:{ AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) == (photoFormat == 3) }) {
                settings = AVCapturePhotoSettings(rawPixelFormatType: t, processedFormat: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            } else {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                infoLabel.text = "此设备不支持 RAW，已用 JPEG"
            }
        default: settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        }
        if #available(iOS 16.0,*),photoFormat < 2,megapixels > 0,let d = device {
            let limit = photoOutput.maxPhotoDimensions
            if d.activeFormat.supportedMaxPhotoDimensions.contains(where:{ $0.width == limit.width && $0.height == limit.height }) {
                settings.maxPhotoDimensions = limit
            }
        }
        captureProPhoto(settings)
    }

    private func captureProPhoto(_ settings:AVCapturePhotoSettings) {
        if intervalMode && intervalMovie { collecting = true; intervalIDs.insert(settings.uniqueID) }
        optionLock.lock()
        captureOptions[settings.uniqueID] = (photoFormat,logOn)
        optionLock.unlock()
        photoOutput.capturePhoto(with:settings,delegate:self)
    }

    func photoOutput(_ output:AVCapturePhotoOutput,didFinishCaptureFor resolvedSettings:AVCaptureResolvedPhotoSettings,error:Error?) {
        optionLock.lock(); captureOptions[resolvedSettings.uniqueID] = nil; optionLock.unlock()
        DispatchQueue.main.async {
            let id = resolvedSettings.uniqueID
            self.intervalIDs.remove(id); self.finishIntervalIfReady()
            self.brackets[id] = nil
            if self.focusID == resolvedSettings.uniqueID {
                self.focusID = nil
                if error != nil { self.endSequence() } else { self.advanceFocus() }
            }
        }
        if let e = error { DispatchQueue.main.async { self.panoAlert("拍摄失败",e.localizedDescription) } }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation(with: CaptureOrigin.stamp) ?? photo.fileDataRepresentation() else { return }
        // 按照片本身决定后缀：RAW 连拍时系统会同时给 RAW 和 JPEG 两张，以前两张都存成 .dng（JPEG 那张后缀是错的）
        var outData = data
        optionLock.lock(); let options = captureOptions[photo.resolvedSettings.uniqueID]; optionLock.unlock()
        if options?.1 == true, !photo.isRawPhoto, options?.0 == 0, let logged = ProModeViewController.applyLog(data) { outData = logged }
        let ext = photo.isRawPhoto ? "dng" : (options?.0 == 1 ? "heic" : "jpg")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pro-\(UUID().uuidString).\(ext)")
        if !photo.isRawPhoto, UserDefaults.standard.bool(forKey:"captureMark"),
           let image = CIImage(data:outData,options:[.applyOrientationProperty:true]) {
            do {
                try CaptureOrigin.write(CapturePreferences.mark(image),context:StudioColor.context,url:tmp,heif:ext == "heic",metadata:photo.metadata)
            } catch { try? outData.write(to:tmp) }
        } else { try? outData.write(to:tmp) }
        DispatchQueue.main.async {
            let key = photo.resolvedSettings.uniqueID
            if !photo.isRawPhoto {
                if self.intervalIDs.contains(key) { self.lab.addInterval(data) }
                if self.focusID == key && self.mergeSeries {
                    self.focusFrames.append(data)
                    if self.focusFrames.count == 3 { self.lab.fuse(self.focusFrames,focus:true) }
                }
                self.brackets[key]?.append(data)
                if let batch = self.brackets[key],batch.count == 3 { self.lab.fuse(batch,focus:false) }
            }
            CaptureQueue.shared.save(tmp) { ok, msg, id in
                if ok { DualLibrary.record(id) } else { self.panoAlert("保存失败", msg ?? "无法保存照片") }
                try? FileManager.default.removeItem(at: tmp)
            }
        }
    }

    // MARK: - 录像（AVCaptureMovieFileOutput；慢动作帧率跟 activeFormat 走）

    /// 长按快门：开始录像；松手停止（手指没松之前一直录）
    @objc private func shutterLongPress(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            guard ready,!recording,!seriesBusy,!configuringRate,!switchingLens else { return }
            heldShutter = true
            infoLabel.text = "● 录像中…（松手结束）"
            recordTapped()
        case .ended, .cancelled, .failed:
            guard heldShutter else { return }
            heldShutter = false
            stopRecording()
        default: break
        }
    }

    private func recordTapped() {
        guard ready,!recording,!seriesBusy,!configuringRate,!switchingLens else { return }
        setInterval(false)
        if !cinema, !heldShutter, canChangePhysicalLens, !wbManual, !focusManual, mode == .p || mode == .a,
           let multi = multiDevice, device !== multi {
            switchProLens(multi) { [weak self] in self?.startProRecording() }
        } else { startProRecording() }
    }

    private func startProRecording(allowSilent: Bool = false) {
        guard ready, !stopping, !recording, !configuringRate, !switchingLens, !cinema || cineReady else { return }
        guard !CaptureQueue.lowSpace else {
            endProRecording()
            panoAlert("空间不足", "请清理手机存储后再录制。")
            return
        }
        recordingFix = CapturePreferences.shared.fix
        stopRequested = false
        recording = true; syncCaptureButton()
        let turn = cinema ? cineTurn : AVCaptureVideoOrientation.portrait
        let fps = cineFPS, width: Int32 = cineHigh ? 3840 : 1920
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if !self.session.outputs.contains(where: { $0 === self.movieOutput }) {
                self.session.beginConfiguration()
                if self.session.canAddOutput(self.movieOutput) { self.session.addOutput(self.movieOutput) }
                self.session.commitConfiguration()
            }
            guard let connection = self.movieOutput.connection(with: .video), connection.isActive, connection.isEnabled else {
                DispatchQueue.main.async { self.endProRecording(); self.panoAlert("无法录像", "当前相机配置不支持录像") }
                return
            }
            if self.cinema, let d = self.device, !self.cinemaMatches(d, width: width, fps: fps) {
                DispatchQueue.main.async {
                    self.endProRecording()
                    self.applyCine()
                    self.infoLabel.text = "录像规格已变化，正在重新配置，请稍后再录制。"
                }
                return
            }
            let sound = self.movieOutput.connection(with: .audio)
            if !allowSilent, let sound = sound, !sound.isEnabled { sound.isEnabled = true }
            let canRecordAudio = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized && sound?.isActive == true
            if !canRecordAudio && !allowSilent {
                DispatchQueue.main.async {
                    self.recording = false; self.heldShutter = false; self.stopRequested = false
                    self.syncCaptureButton()
                    guard self.ready, !self.stopping else { self.endProRecording(); return }
                    let alert = UIAlertController(title: "麦克风不可用", message: "这次录像将没有声音。可在系统设置中开启澄影的麦克风权限。", preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in self?.endProRecording() })
                    alert.addAction(UIAlertAction(title: "无声录制", style: .default) { [weak self] _ in self?.startProRecording(allowSilent: true) })
                    self.present(alert, animated: true)
                }
                return
            }
            if let sound = sound { sound.isEnabled = !allowSilent }
            if connection.isVideoOrientationSupported { connection.videoOrientation = turn }
            if self.cinema, connection.isVideoStabilizationSupported, let d = self.device {
                let format = d.activeFormat
                let level = (VideoStabilization(rawValue: Cinema.stabilizer) ?? .off).choose { candidate in
                    guard let mode = candidate.systemMode else { return false }
                    return format.isVideoStabilizationModeSupported(mode)
                }
                connection.preferredVideoStabilizationMode = level.systemMode ?? .off
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("pro-\(UUID().uuidString).mov")
            self.movieOutput.metadata = CaptureOrigin.movieTags(self.device)
            self.movieOutput.startRecording(to: url, recordingDelegate: self)

        }
    }

    private func stopRecording() {
        guard recording, !stopRequested else { return }
        stopRequested = true
        shutterBtn.isEnabled = false
        sessionQueue.async {
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
        }
    }

    // 快速连按可能在录像真正开始之前松手。保留停止请求，避免录像持续到下一次点击。
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            if self.stopRequested {
                self.sessionQueue.async { if self.movieOutput.isRecording { self.movieOutput.stopRecording() } }
            }
        }
    }

    private func endProRecording() {
        recording = false; heldShutter = false; stopRequested = false
        if device?.isVirtualDevice == true, let next = proZoom.zoom < 1 ? ultraDevice : wideDevice {
            switchProLens(next) { [weak self] in self?.syncProZoom() }
        } else { syncCaptureButton() }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: (any Error)?) {
        let u = outputFileURL
        DispatchQueue.main.async {
            if let failure = error as NSError?, failure.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true {
                self.endProRecording()
                self.panoAlert("录像失败", failure.localizedDescription)
                try? FileManager.default.removeItem(at: u)
                return
            }
            self.finishMovie(u)
            self.endProRecording()
        }
    }

    // MARK: - 帧分析

    static let peakCols = 27, peakRows = 48
    /// 对焦峰值用的开关快照（在分析线程上读）
    private var peakWanted: Bool { peakOn }

    /// 在分析帧上找清晰边缘：每个采样点算水平 + 竖直方向的亮度变化（用绿色通道，人眼最敏感），
    /// 变化超过阈值的算「边缘点」；每个格子里边缘点够多才标亮，去掉零星噪点。
    private func computePeakCells(_ base: UnsafeMutableRawPointer, _ W: Int, _ H: Int, _ rowBytes: Int) -> [Bool] {
        let cols = ProModeViewController.peakCols, rows = ProModeViewController.peakRows
        var counts = [Int](repeating: 0, count: cols * rows)
        let step = max(2, W / 200)
        let thr = 45
        @inline(__always) func g(_ x: Int, _ y: Int) -> Int {
            Int(base.advanced(by: y * rowBytes + x * 4 + 1).assumingMemoryBound(to: UInt8.self).pointee)
        }
        var y = step
        while y < H - step {
            var x = step
            while x < W - step {
                let gx = abs(g(x + step, y) - g(x - step, y))
                let gy = abs(g(x, y + step) - g(x, y - step))
                if gx + gy > thr {
                    let cx = min(cols - 1, (H - 1 - y) * cols / H), cy = min(rows - 1, x * rows / W)
                    counts[cy * cols + cx] += 1
                }
                x += step
            }
            y += step
        }
        return counts.map { $0 >= 2 }
    }

    private func analyzeFrame(_ pb: CVPixelBuffer) {
        let W = CVPixelBufferGetWidth(pb), H = CVPixelBufferGetHeight(pb)
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let rowBytes = CVPixelBufferGetBytesPerRow(pb)
        let step = max(1, W / 96)
        var hist = [Float](repeating: 0, count: 64)
        var rh = hist, gh = hist, bh = hist
        var overCount = 0, totalCount = 0
        for y in Swift.stride(from: 0, to: H, by: step) {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
            for x in Swift.stride(from: 0, to: W, by: step) {
                let b = row[x * 4], g = row[x * 4 + 1], r = row[x * 4 + 2]
                let luma = Float(max(r, max(g, b)))
                hist[min(63, Int(luma / 4))] += 1
                rh[min(63, Int(Float(r) / 4))] += 1
                gh[min(63, Int(Float(g) / 4))] += 1
                bh[min(63, Int(Float(b) / 4))] += 1
                totalCount += 1
                if luma > 250 { overCount += 1 }
            }
        }
        let overRatio = totalCount > 0 ? Float(overCount) / Float(totalCount) : 0
        let l = hist, r = rh, g = gh, b = bh
        let peak = peakWanted ? computePeakCells(base, W, H, rowBytes) : []
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.lastAnalysisTime = ProcessInfo.processInfo.systemUptime
            self.peakOverlay.isHidden = !self.peakOn
            self.zebraOverlay.isHidden = !self.zebraOn
            self.histogramView.isHidden = !self.histogramOn
            if self.histogramOn { self.histogramView.update(luma: l, r: self.histogramKind == 1 ? r : nil, g: self.histogramKind == 1 ? g : nil, b: self.histogramKind == 1 ? b : nil) }
            if self.zebraOn { self.zebraOverlay.ratio = overRatio }
            if self.blinkOn {
                if overRatio > 0.25 { self.blinkFrames += 1 } else { self.blinkFrames = 0 }
                if self.blinkFrames == 2 { self.infoLabel.text = "⚠️ 画面大面积过曝，请降低曝光" }
            }
            if self.peakOn, !peak.isEmpty { self.peakOverlay.setCells(peak, cols: ProModeViewController.peakCols, rows: ProModeViewController.peakRows) }
        }
    }

    // MARK: - 俯仰仪

    private func startMotion() {
        guard motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 15.0
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] dm, _ in
            guard let self = self, let dm = dm else { return }
            let pitch = dm.attitude.pitch * 180 / .pi
            let roll = dm.attitude.roll * 180 / .pi
            self.pitchLabel.text = String(format: "俯仰 %+.0f°   水平 %+.1f°", pitch, roll)
            if self.cinema && !self.recording {
                let x = dm.gravity.x
                self.cineTurn = x <= -0.7 ? .landscapeRight : (x >= 0.7 ? .landscapeLeft : .portrait)
                self.frameGuide.sideways = self.cineTurn != .portrait
            }
        }
    }

    // MARK: - 预设

    private func savePreset() {
        let d: [String: Any] = ["mode": tabBar.selectedSegmentIndex, "kelvin": kelvin, "tint": tint, "iso": iso,
                                "shutter": shutter, "ev": evBias, "focus": focusPos, "format":photoFormat, "wbManual":wbManual, "focusManual":focusManual]
        if let data = try? JSONSerialization.data(withJSONObject: d) {
            UserDefaults.standard.set(data, forKey: "lucida.pro.preset")
            infoLabel.text = "预设已保存"
        }
    }

    private func loadPreset() {
        guard let data = UserDefaults.standard.data(forKey: "lucida.pro.preset"),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            infoLabel.text = "还没有保存的预设"; return
        }
        if let m = d["mode"] as? Int, m >= 0, m < 4 { tabBar.selectedSegmentIndex = m; mode = [.p, .a, .s, .m][m] }
        kelvin = d["kelvin"] as? Double ?? kelvin
        tint = Float(d["tint"] as? Double ?? Double(tint))
        iso = Float(d["iso"] as? Double ?? Double(iso))
        shutter = d["shutter"] as? Double ?? shutter
        evBias = Float(d["ev"] as? Double ?? Double(evBias))
        focusPos = Float(d["focus"] as? Double ?? Double(focusPos))
        let saved = d["format"] as? Int ?? ((d["hevc"] as? Bool) == true ? 1 : 0)
        if (0...3).contains(saved), let formats = segments["格式"] {
            photoFormat = formats.isEnabledForSegment(at:saved) ? saved : 0
            formats.selectedSegmentIndex = photoFormat
        }
        let wb = d["wbManual"] as? Bool ?? false, focus = d["focusManual"] as? Bool ?? false
        restoreAuto(wb:!wb,focus:!focus)
        if wb { applyWB() }
        if focus { applyFocus() }
        syncCapabilities(); applyExposure()
        infoLabel.text = "预设已载入"
    }

    private func syncParameterSliders() {
        let values: [Float] = [Float(kelvin), tint, iso, Float(Foundation.log2(1 / max(0.00001,shutter))), evBias, focusPos]
        for (pair, value) in zip(sliderDisplays, values) {
            pair.0.value = value; pair.1(pair.0.value)
        }
    }

    private func resetAll() {
        guard ready, !recording, !configuringRate, !switchingLens, device != nil else { return }
        setInterval(false)
        if appleLog { setAppleLog(false) }
        if slowMo { setSlowMo(false) }
        if megapixels > 0 && !configuringRate { changeSize(0) }
        magnifier = false; lookPreview = false; simulatedEV = 0; skyMode = 0; mergeSeries = false; intervalMovie = false
        peakOverlay.ink = .systemMint
        for sw in switches.values { sw.isOn = false }
        for control in segments.values { control.selectedSegmentIndex = 0 }
        seriesKind = 0; bracketMode = false; logOn = false; photoFormat = 0; intervalSec = 5
        sliderDisplays[6].0.value = 5; sliderDisplays[6].1(5)
        sliderDisplays[7].0.value = 0; sliderDisplays[7].1(0)
        peakOn = false; zebraOn = false; histogramOn = false; blinkOn = false
        blinkFrames = 0; histogramKind = 0
        for v in [zebraOverlay,peakOverlay,gridOverlay,histogramView] as [UIView] { v.isHidden = true }
        mode = .p; tabBar.selectedSegmentIndex = 0
        evBias = 0; restoreAuto(wb:true,focus:true); setMeter(0)
        syncProZoom(reset: true)
        applyMode()
        if cinema {
            mediaMode.selectedSegmentIndex = 1
            cineFPS = 24; cineHigh = false; cineAngle = 180; cineBurn = true; cineMonitor = true
            segments["快门角"]?.selectedSegmentIndex = 3
            switches["监看影调"]?.isOn = true; switches["成片带影调"]?.isOn = true
            frameGuide.ratio = 0
            saveCine(); syncLook(); applyCine()
        }
        infoLabel.text = "已恢复自动"
    }

    @objc private func closeTapped() {
        guard !recording, !stopping else { return }
        stopping = true
        setInterval(false)
        let finish = onFinish
        // 先把这边的会话停干净再退场，相机页随后才能把同一颗摄像头的规格改回去
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
            DispatchQueue.main.async { self.dismiss(animated: true, completion: finish) }
        }
    }
}

// MARK: - 帧代理

extension ProModeViewController: AVCaptureAudioDataOutputSampleBufferDelegate {}

/// 音频电平（RMS → dBFS）：由下面的 captureOutput 分发进来
extension ProModeViewController {
    private func handleAudio(_ sampleBuffer: CMSampleBuffer) {
        guard let bb = CMSampleBufferGetDataBuffer(sampleBuffer),
              let fd = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee else { return }
        var len = 0
        var ptr: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == noErr, let raw = ptr, len > 0 else { return }
        var sum: Double = 0, n = 0
        if asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0 {
            let fp = UnsafeRawPointer(raw).bindMemory(to: Float.self, capacity: len / 4)
            for i in 0..<(len / 4) { sum += Double(fp[i]) * Double(fp[i]); n += 1 }
        } else {
            let ip = UnsafeRawPointer(raw).bindMemory(to: Int16.self, capacity: len / 2)
            for i in 0..<(len / 2) { let v = Double(ip[i]) / 32768; sum += v * v; n += 1 }
        }
        guard n > 0 else { return }
        let rms = sqrt(sum / Double(n))
        let db = Float(20 * log10(max(rms, 1e-6)))
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.micDB = self.micDB * 0.7 + db * 0.3                        // 平滑，数字不乱跳
            let v = max(-60, min(0, self.micDB))
            self.levels.progressTintColor = v > -3 ? .systemRed:(v > -12 ? .systemYellow:.systemGreen)
            self.levels.progress = (v+60)/60
            self.micText = String(format: "🎙 %.0f dB", v)
            self.levels.isHidden = !self.cinema && !self.recording
        }
    }
}

extension ProModeViewController: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput { handleAudio(sampleBuffer); return }
        guard !frameBusy, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if let stack = stackExposure { stack.add(pb,at:CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds); return }
        frameBusy = true
        updateAssist(pb)
        analyzeFrame(pb)
        analysisQueue.asyncAfter(deadline: .now() + 0.08) { [weak self] in self?.frameBusy = false }
    }
}

// MARK: - 叠加层

/// 斑马纹：过曝比例越高，斜线越明显
final class ProZebraOverlay: UIView {
    var ratio: Float = 0 { didSet { setNeedsDisplay() } }
    override init(frame: CGRect) { super.init(frame: frame); backgroundColor = .clear; isOpaque = false }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ rect: CGRect) {
        guard ratio > 0.001, let c = UIGraphicsGetCurrentContext() else { return }
        UIColor(red: 1, green: 0.85, blue: 0.1, alpha: 0.25 + CGFloat(min(0.5, ratio)) * 0.45).setStroke()
        c.setLineWidth(2)
        let step: CGFloat = 12
        var x = -bounds.height
        while x < bounds.width {
            c.move(to: CGPoint(x: x, y: bounds.height))
            c.addLine(to: CGPoint(x: x + bounds.height, y: 0))
            x += step
        }
        c.strokePath()
    }
}

/// 对焦峰值：在分析帧里找「亮度变化剧烈」的地方（对焦清楚的边缘梯度大，没对焦的边缘发虚、梯度小），
/// 把这些地方画成青色小格子。cells 是 cols × rows 的网格，每格是否有清晰边缘。
final class ProPeakOverlay: UIView {
    var ink = UIColor.systemMint { didSet { setNeedsDisplay() } }
    private var cells: [Bool] = []
    private var cols = 0, rows = 0
    override init(frame: CGRect) { super.init(frame: frame); backgroundColor = .clear; isOpaque = false }
    required init?(coder: NSCoder) { fatalError() }
    func setCells(_ c: [Bool], cols: Int, rows: Int) {
        guard c.count == cols * rows else { return }
        cells = c; self.cols = cols; self.rows = rows
        setNeedsDisplay()
    }
    override func draw(_ rect: CGRect) {
        guard cols > 0, rows > 0, cells.count == cols * rows, let c = UIGraphicsGetCurrentContext() else { return }
        let cw = bounds.width / CGFloat(cols), ch = bounds.height / CGFloat(rows)
        c.setFillColor(ink.withAlphaComponent(0.85).cgColor)
        for y in 0..<rows {
            for x in 0..<cols where cells[y * cols + x] {
                c.fill(CGRect(x: CGFloat(x) * cw, y: CGFloat(y) * ch, width: cw, height: ch).insetBy(dx: cw * 0.2, dy: ch * 0.2))
            }
        }
    }
}

/// 网格线（三分）
final class ProGridView: UIView {
    override init(frame: CGRect) { super.init(frame: frame); backgroundColor = .clear; isOpaque = false }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        UIColor(white: 1, alpha: 0.35).setStroke()
        c.setLineWidth(0.8)
        for i in 1...2 {
            let x = bounds.width * CGFloat(i) / 3, y = bounds.height * CGFloat(i) / 3
            c.move(to: CGPoint(x: x, y: 0)); c.addLine(to: CGPoint(x: x, y: bounds.height))
            c.move(to: CGPoint(x: 0, y: y)); c.addLine(to: CGPoint(x: bounds.width, y: y))
        }
        c.strokePath()
    }
}

/// 直方图（64 桶：亮度或 RGB 三通道叠加）
final class ProHistogramView: UIView {
    private var luma: [Float] = []
    private var r: [Float]?, g: [Float]?, b: [Float]?
    var rgb = false
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0, alpha: 0.55)
        layer.cornerRadius = 12; clipsToBounds = true
        isOpaque = false
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(luma: [Float], r: [Float]?, g: [Float]?, b: [Float]?) {
        self.luma = luma; self.r = r; self.g = g; self.b = b
        setNeedsDisplay()
    }
    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext(), !luma.isEmpty else { return }
        if rgb, let r = r, let g = g, let b = b {
            drawSet(r, UIColor.red.withAlphaComponent(0.5), rect)
            drawSet(g, UIColor.green.withAlphaComponent(0.5), rect)
            drawSet(b, UIColor.blue.withAlphaComponent(0.5), rect)
        } else {
            drawSet(luma, UIColor(white: 1, alpha: 0.85), rect)
        }
    }
    private func drawSet(_ data: [Float], _ color: UIColor, _ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let mx = max(1, data.max() ?? 1)
        color.setFill()
        let buckets = data.count
        let w = rect.width / CGFloat(buckets)
        for (i, v) in data.enumerated() {
            let h = rect.height * CGFloat(v / mx) * 0.9
            c.fill(CGRect(x: CGFloat(i) * w, y: rect.height - h, width: max(0.5, w - 0.5), height: h))
        }
    }
}
