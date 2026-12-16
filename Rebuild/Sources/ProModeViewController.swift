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
    private var originalFormat: AVCaptureDevice.Format?   // 慢动作前的格式，关闭慢动作时恢复
    private let audioOutput = AVCaptureAudioDataOutput()
    private static let logCtx = CIContext()
    private var slowMo = false
    private var intervalMode = false
    private var intervalSec = 5
    private var intervalTimer: Timer?

    private var ready = false
    private var recording = false

    // 陀螺仪
    private let motion = CMMotionManager()

    // 界面
    private let stage = UIView()
    private let zebraOverlay = ProZebraOverlay()
    private let peakOverlay = ProPeakOverlay()
    private let histogramView = ProHistogramView()
    private let gridOverlay = ProGridView()
    private let pitchLabel = UILabel()
    private let infoLabel = UILabel()
    private let tabBar = UISegmentedControl(items: ["P", "EV", "S", "M"])   // A 档实际只调曝光补偿（iPhone 不能手动设光圈），标签如实写 EV
    private let panelScroll = UIScrollView()
    private let panelStack = UIStackView()
    private let shutterBtn = UIButton(type: .custom)
    private let shutterRing = UIView()
    private let closeBtn = UIButton(type: .system)
    private var sliderDisplays: [(UISlider, (Float) -> Void)] = []
    private var segActions: [(UISegmentedControl, (Int) -> Void)] = []

    override var prefersStatusBarHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override var shouldAutorotate: Bool { false }

    init() { super.init(nibName: nil, bundle: nil); modalPresentationStyle = .fullScreen }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        overrideUserInterfaceStyle = .dark
        buildUi()
        ensurePermission()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        startMotion()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        motion.stopDeviceMotionUpdates()
        intervalTimer?.invalidate(); intervalTimer = nil
        sessionQueue.async { [weak self] in
            guard let self = self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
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
        let a = UIAlertController(title: "无法进入专业模式", message: msg, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "好", style: .default) { [weak self] _ in
            self?.dismiss(animated: true) { self?.onFinish?() }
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
            self.device = dev; self.input = input
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            if self.session.canAddInput(input) { self.session.addInput(input) }
            if self.session.canAddOutput(self.photoOutput) { self.session.addOutput(self.photoOutput) }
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
            self.session.startRunning()
            DispatchQueue.main.async {
                let pl = AVCaptureVideoPreviewLayer(session: self.session)
                pl.videoGravity = .resizeAspectFill
                pl.frame = self.stage.bounds
                self.stage.layer.insertSublayer(pl, at: 0)
                self.previewLayer = pl
                self.ready = true
                self.syncCapabilities()
                self.updateInfo()
            }
        }))
    }

    // MARK: - 界面

    private func buildUi() {
        stage.backgroundColor = .black; stage.clipsToBounds = true
        view.addSubview(stage)

        for v in [zebraOverlay, peakOverlay, gridOverlay] as [UIView] {
            v.isUserInteractionEnabled = false; v.isHidden = true
            stage.addSubview(v)
        }
        histogramView.isHidden = true
        view.addSubview(histogramView)

        closeBtn.setImage(UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)), for: .normal)
        closeBtn.tintColor = .white; closeBtn.backgroundColor = UIColor(white: 0, alpha: 0.45)
        closeBtn.layer.cornerRadius = 22
        closeBtn.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        tabBar.selectedSegmentIndex = 0
        tabBar.backgroundColor = UIColor(white: 0, alpha: 0.4)
        tabBar.selectedSegmentTintColor = UIColor(white: 1, alpha: 0.22)
        tabBar.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .normal)
        tabBar.setTitleTextAttributes([.foregroundColor: UIColor.black], for: .selected)
        tabBar.addTarget(self, action: #selector(modeChanged), for: .valueChanged)

        infoLabel.textColor = UIColor(white: 1, alpha: 0.75)
        infoLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        infoLabel.textAlignment = .right; infoLabel.numberOfLines = 2

        pitchLabel.textColor = dualYellow
        pitchLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)

        for v in [closeBtn, tabBar, infoLabel, pitchLabel] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }

        panelScroll.translatesAutoresizingMaskIntoConstraints = false
        panelScroll.showsVerticalScrollIndicator = false
        panelScroll.alwaysBounceVertical = true
        panelScroll.backgroundColor = UIColor(white: 0.04, alpha: 0.94)
        panelScroll.layer.cornerRadius = 22; panelScroll.layer.cornerCurve = .continuous
        view.addSubview(panelScroll)
        panelStack.axis = .vertical; panelStack.spacing = 11
        panelStack.translatesAutoresizingMaskIntoConstraints = false
        panelScroll.addSubview(panelStack)

        shutterRing.layer.borderColor = UIColor.white.cgColor; shutterRing.layer.borderWidth = 4
        shutterRing.layer.cornerRadius = 37; shutterRing.isUserInteractionEnabled = false
        shutterBtn.addTarget(self, action: #selector(shutterTapped), for: .touchUpInside)
        // 长按快门 = 录像（专业模式的录像入口；P/A/S/M 里任何档都能录）
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(shutterLongPress(_:)))
        lp.minimumPressDuration = 0.5
        shutterBtn.addGestureRecognizer(lp)
        for v in [shutterRing, shutterBtn] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }

        buildPanel()

        NSLayoutConstraint.activate([
            stage.topAnchor.constraint(equalTo: view.topAnchor), stage.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stage.leadingAnchor.constraint(equalTo: view.leadingAnchor), stage.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            closeBtn.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            closeBtn.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            closeBtn.widthAnchor.constraint(equalToConstant: 44), closeBtn.heightAnchor.constraint(equalToConstant: 44),
            tabBar.centerYAnchor.constraint(equalTo: closeBtn.centerYAnchor), tabBar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            tabBar.widthAnchor.constraint(equalToConstant: 190), tabBar.heightAnchor.constraint(equalToConstant: 34),
            infoLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            infoLabel.centerYAnchor.constraint(equalTo: closeBtn.centerYAnchor),
            infoLabel.leadingAnchor.constraint(greaterThanOrEqualTo: tabBar.trailingAnchor, constant: 10),
            histogramView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 58),
            histogramView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            histogramView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            histogramView.heightAnchor.constraint(equalToConstant: 56),
            panelScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), panelScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panelScroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            panelScroll.heightAnchor.constraint(equalToConstant: 252),
            panelStack.topAnchor.constraint(equalTo: panelScroll.topAnchor, constant: 14),
            panelStack.bottomAnchor.constraint(equalTo: panelScroll.bottomAnchor, constant: -14),
            panelStack.leadingAnchor.constraint(equalTo: panelScroll.leadingAnchor, constant: 18),
            panelStack.trailingAnchor.constraint(equalTo: panelScroll.trailingAnchor, constant: -18),
            shutterRing.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            shutterRing.bottomAnchor.constraint(equalTo: panelScroll.topAnchor, constant: -18),
            shutterRing.widthAnchor.constraint(equalToConstant: 74), shutterRing.heightAnchor.constraint(equalToConstant: 74),
            shutterBtn.centerXAnchor.constraint(equalTo: shutterRing.centerXAnchor),
            shutterBtn.centerYAnchor.constraint(equalTo: shutterRing.centerYAnchor),
            shutterBtn.widthAnchor.constraint(equalToConstant: 74), shutterBtn.heightAnchor.constraint(equalToConstant: 74),
            pitchLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            pitchLabel.bottomAnchor.constraint(equalTo: shutterRing.topAnchor, constant: -8),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = stage.bounds
        zebraOverlay.frame = stage.bounds
        peakOverlay.frame = stage.bounds
        gridOverlay.frame = stage.bounds
    }

    // MARK: - 面板控件

    private func buildPanel() {
        addSeg("测光", ["中央", "矩阵", "点测"], 0) { [weak self] i in self?.setMeter(i) }
        addSlider("色温", 2000...8000, Float(kelvin), "K") { [weak self] v in self?.kelvin = Double(v); self?.applyWB() }
        addSlider("色调", -1...1, tint, "") { [weak self] v in self?.tint = v; self?.applyWB() }
        addSlider("ISO", 50...4000, iso, "") { [weak self] v in self?.iso = v; self?.applyExposure() }
        let shutterIdx = shutter > 0 ? Float(Foundation.log2(1 / shutter)) : 0
        addSlider("快门", 0...10, shutterIdx, "s") { [weak self] v in
            self?.shutter = pow(2.0, -Double(v)); self?.applyExposure()
        }
        addSlider("EV", -3...3, evBias, "") { [weak self] v in self?.evBias = v; self?.applyExposure() }
        addSlider("对焦", 0...1, focusPos, "") { [weak self] v in self?.focusPos = v; self?.applyFocus() }
        addToggle("对焦峰值", false) { [weak self] on in self?.peakOn = on; self?.peakOverlay.isHidden = !on }
        addToggle("斑马纹", false) { [weak self] on in self?.zebraOn = on; self?.zebraOverlay.isHidden = !on }
        addToggle("直方图", false) { [weak self] on in self?.histogramOn = on; self?.histogramView.isHidden = !on }
        addSeg("直方图", ["亮度", "RGB"], 0) { [weak self] i in self?.histogramKind = i }
        addToggle("网格线", false) { [weak self] on in self?.gridOverlay.isHidden = !on }
        addToggle("过曝闪烁", false) { [weak self] on in self?.blinkOn = on; if !on { self?.blinkFrames = 0 } }
        addSeg("格式", ["JPEG", "HEIF", "RAW"], 0) { [weak self] i in self?.photoFormat = i }
        addToggle("包围曝光", false) { [weak self] on in self?.bracketMode = on }
        addToggle("间隔拍摄", false) { [weak self] on in self?.setInterval(on) }
        addSlider("间隔秒", 1...60, Float(intervalSec), "s") { [weak self] v in self?.intervalSec = Int(v.rounded()) }
        addToggle("LOG 曲线", false) { [weak self] on in self?.logOn = on }
        addToggle("慢动作 120fps", false) { [weak self] on in self?.setSlowMo(on) }
        let presetRow = UIStackView(); presetRow.axis = .horizontal; presetRow.spacing = 10
        let saveBtn = proButton("存预设") { [weak self] in self?.savePreset() }
        let loadBtn = proButton("载预设") { [weak self] in self?.loadPreset() }
        let resetBtn = proButton("恢复自动") { [weak self] in self?.resetAll() }
        for b in [saveBtn, loadBtn, resetBtn] {
            presetRow.addArrangedSubview(b)
            b.heightAnchor.constraint(equalToConstant: 36).isActive = true
        }
        panelStack.addArrangedSubview(presetRow)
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
        let s = UISegmentedControl(items: items)
        s.selectedSegmentIndex = sel
        s.setTitleTextAttributes([.foregroundColor: UIColor.white, .font: UIFont.systemFont(ofSize: 12)], for: .normal)
        s.setTitleTextAttributes([.foregroundColor: UIColor.black, .font: UIFont.systemFont(ofSize: 12, weight: .semibold)], for: .selected)
        s.backgroundColor = UIColor(white: 1, alpha: 0.06)
        s.selectedSegmentTintColor = UIColor(white: 1, alpha: 0.2)
        s.addAction(UIAction { [weak s] _ in change(s?.selectedSegmentIndex ?? sel) }, for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [l, s])
        row.axis = .horizontal; row.spacing = 10; row.alignment = .center
        panelStack.addArrangedSubview(row)
    }

    private func addSlider(_ title: String, _ range: ClosedRange<Float>, _ value: Float, _ unit: String, _ change: @escaping (Float) -> Void) {
        let l = proLabel(title, width: 64)
        let s = UISlider()
        s.minimumValue = range.lowerBound; s.maximumValue = range.upperBound; s.value = value
        s.minimumTrackTintColor = dualYellow
        s.maximumTrackTintColor = UIColor(white: 1, alpha: 0.2)
        s.addAction(UIAction { [weak s] _ in
            guard let sv = s else { return }
            change(sv.value)
            sv.accessibilityValue = self.fmt(sv.value, unit)
        }, for: .valueChanged)
        let v = UILabel()
        v.textColor = UIColor(white: 1, alpha: 0.6)
        v.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        v.textAlignment = .right
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: 56).isActive = true
        v.text = fmt(value, unit)
        sliderDisplays.append((s, { [weak v] val in v?.text = self.fmt(val, unit) }))
        let row = UIStackView(arrangedSubviews: [l, s, v])
        row.axis = .horizontal; row.spacing = 10; row.alignment = .center
        panelStack.addArrangedSubview(row)
    }

    private func addToggle(_ title: String, _ on: Bool, _ change: @escaping (Bool) -> Void) {
        let l = proLabel(title, width: 110)
        let sw = UISwitch(); sw.isOn = on; sw.onTintColor = dualYellow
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

    // MARK: - 应用参数

    @objc private func modeChanged() {
        mode = [.p, .a, .s, .m][tabBar.selectedSegmentIndex]
        applyMode()
    }

    private func applyMode() {
        guard ready, let d = device else { return }
        let m = mode, ev = evBias, sh = shutter, isov = iso, focus = focusPos, k = kelvin
        sessionQueue.async(execute: DispatchWorkItem(block: {
            do {
                try d.lockForConfiguration()
                switch m {
                case .p:
                    if d.isExposureModeSupported(AVCaptureDevice.ExposureMode.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
                    if d.isFocusModeSupported(AVCaptureDevice.FocusMode.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
                    if d.isWhiteBalanceModeSupported(AVCaptureDevice.WhiteBalanceMode.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
                case .a:
                    if d.isExposureModeSupported(AVCaptureDevice.ExposureMode.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
                    d.setExposureTargetBias(ev, completionHandler: nil)
                case .s:
                    if d.isExposureModeSupported(AVCaptureDevice.ExposureMode.custom) {
                        let want = CMTime(seconds: sh, preferredTimescale: 6000)
                        let dur = (want > d.activeFormat.maxExposureDuration) ? d.activeFormat.maxExposureDuration : ((want < d.activeFormat.minExposureDuration) ? d.activeFormat.minExposureDuration : want)
                        d.setExposureModeCustom(duration: dur, iso: AVCaptureDevice.currentISO, completionHandler: nil)
                    }
                case .m:
                    if d.isExposureModeSupported(AVCaptureDevice.ExposureMode.custom) {
                        let want = CMTime(seconds: sh, preferredTimescale: 6000)
                        let dur = (want > d.activeFormat.maxExposureDuration) ? d.activeFormat.maxExposureDuration : ((want < d.activeFormat.minExposureDuration) ? d.activeFormat.minExposureDuration : want)
                        d.setExposureModeCustom(duration: dur, iso: isov, completionHandler: nil)
                    }
                    if d.isFocusModeSupported(AVCaptureDevice.FocusMode.locked) { d.setFocusModeLocked(lensPosition: focus, completionHandler: nil) }
                    if d.isWhiteBalanceModeSupported(AVCaptureDevice.WhiteBalanceMode.locked) {
                        let g = ProModeViewController.wbGains(forKelvin: k)
                        let gains = AVCaptureDevice.WhiteBalanceGains(redGain: g.0, greenGain: g.1, blueGain: g.2)
                        d.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
                    }
                }
                d.unlockForConfiguration()
            } catch {}
        }))
    }

    private static func wbGains(forKelvin k: Double) -> (Float, Float, Float) {
        let t = max(2000, min(8000, k))
        let r = Float(pow(6500 / t, 0.62))
        let b = Float(pow(t / 6500, 0.62))
        return (max(1, r), 1, max(1, b))
    }

    private func applyWB() {
        guard let d = device else { return }
        let k = kelvin, t = tint
        sessionQueue.async(execute: DispatchWorkItem(block: {
            guard d.isWhiteBalanceModeSupported(AVCaptureDevice.WhiteBalanceMode.locked) else { return }
            let g = ProModeViewController.wbGains(forKelvin: k)
            let gg = max(1, g.1 * (1 - t * 0.18))
            let bb = max(1, g.2 * (1 + t * 0.18))
            do {
                try d.lockForConfiguration()
                let gains = AVCaptureDevice.WhiteBalanceGains(redGain: min(d.maxWhiteBalanceGain, g.0),
                                                              greenGain: min(d.maxWhiteBalanceGain, gg),
                                                              blueGain: min(d.maxWhiteBalanceGain, bb))
                d.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
                d.unlockForConfiguration()
            } catch {}
        }))
    }

    private func applyExposure() {
        guard let d = device else { return }
        let m = mode, ev = evBias, sh = shutter, isov = iso
        sessionQueue.async(execute: DispatchWorkItem(block: {
            do {
                try d.lockForConfiguration()
                switch m {
                case .p, .a:
                    d.setExposureTargetBias(ev, completionHandler: nil)
                case .s, .m:
                    if d.isExposureModeSupported(AVCaptureDevice.ExposureMode.custom) {
                        let want = CMTime(seconds: sh, preferredTimescale: 6000)
                        let dur = (want > d.activeFormat.maxExposureDuration) ? d.activeFormat.maxExposureDuration : ((want < d.activeFormat.minExposureDuration) ? d.activeFormat.minExposureDuration : want)
                        d.setExposureModeCustom(duration: dur, iso: m == .m ? isov : AVCaptureDevice.currentISO, completionHandler: nil)
                    }
                }
                d.unlockForConfiguration()
            } catch {}
        }))
    }

    private func applyFocus() {
        guard let d = device else { return }
        let f = focusPos
        sessionQueue.async(execute: DispatchWorkItem(block: {
            guard d.isFocusModeSupported(AVCaptureDevice.FocusMode.locked) else { return }
            do {
                try d.lockForConfiguration()
                d.setFocusModeLocked(lensPosition: max(0, min(1, f)), completionHandler: nil)
                d.unlockForConfiguration()
            } catch {}
        }))
    }

    private func setMeter(_ i: Int) {
        guard let d = device else { return }
        sessionQueue.async(execute: DispatchWorkItem(block: {
            do {
                try d.lockForConfiguration()
                switch i {
                case 1: d.exposureMode = AVCaptureDevice.ExposureMode.continuousAutoExposure        // 矩阵：系统评价
                case 2: d.exposureMode = AVCaptureDevice.ExposureMode.autoExpose                    // 点测：配合点按测光点（这里给居中）
                default: d.exposureMode = AVCaptureDevice.ExposureMode.continuousAutoExposure
                }
                d.unlockForConfiguration()
            } catch {}
        }))
    }

    private func setInterval(_ on: Bool) {
        intervalTimer?.invalidate(); intervalTimer = nil
        intervalMode = on
        guard on else { return }
        let sec = max(1, intervalSec)
        intervalTimer = Timer.scheduledTimer(withTimeInterval: Double(sec), repeats: true) { [weak self] _ in
            self?.shutterTapped()
        }
    }

    /// 慢动作 120fps：选 1080p 且支持 120fps 的格式。这种格式要求会话预设为 .inputPriority（.photo 预设会覆盖格式），
    /// 所以开启时切到 .inputPriority，关闭时切回 .photo 并恢复原来的格式。开启期间拍照不可用，只录像（长按快门）。
    private func setSlowMo(_ on: Bool) {
        slowMo = on
        sessionQueue.async(execute: DispatchWorkItem(block: { [weak self] in
            guard let self = self, let dev = self.device else { return }
            if on {
                let cands = dev.formats.filter { f in
                    let dim = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
                    return dim.width == 1920 && dim.height == 1080 && f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 120 }
                }
                guard let fmt = cands.first else {
                    self.slowMo = false
                    DispatchQueue.main.async { [weak self] in
                        self?.infoLabel.text = "此机型没有 1080p 120fps 格式，慢动作不可用"
                    }
                    return
                }
                if self.originalFormat == nil { self.originalFormat = dev.activeFormat }
                self.session.beginConfiguration()
                self.session.sessionPreset = .inputPriority
                do {
                    try dev.lockForConfiguration()
                    dev.activeFormat = fmt
                    dev.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 120)
                    dev.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 120)
                    dev.unlockForConfiguration()
                } catch {}
                self.session.commitConfiguration()
            } else {
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo          // 预设回到 .photo 时会自动恢复常规格式与帧率
                self.session.commitConfiguration()
                self.originalFormat = nil
            }
        }))
    }

    private func syncCapabilities() {
        guard let d = device else { return }
        let wbOK = d.isWhiteBalanceModeSupported(AVCaptureDevice.WhiteBalanceMode.locked)
        let customOK = d.isExposureModeSupported(AVCaptureDevice.ExposureMode.custom)
        let focusOK = d.isFocusModeSupported(AVCaptureDevice.FocusMode.locked)
        var note = ""
        if !wbOK { note += "此设备不支持手动白平衡 " }
        if !customOK { note += "不支持手动曝光 " }
        if !focusOK { note += "不支持手动对焦" }
        if !note.isEmpty { infoLabel.text = note }
    }

    /// LOG 近似：用色调曲线把暗部抬起、高光压下，留出后期空间。只作用于拍照的 JPEG（取景和视频未接入）。
    static func applyLog(_ data: Data) -> Data? {
        guard let ci = CIImage(data: data), let f = CIFilter(name: "CIToneCurve") else { return nil }
        f.setValue(ci, forKey: kCIInputImageKey)
        let pts: [(CGFloat, CGFloat)] = [(0, 0.10), (0.25, 0.36), (0.5, 0.56), (0.75, 0.74), (1, 0.90)]
        for (i, p) in pts.enumerated() {
            f.setValue(CIVector(x: p.0, y: p.0), forKey: "inputPoint\(i)")
            f.setValue(CIVector(x: p.0, y: p.1), forKey: "inputPoint\(i)".replacingOccurrences(of: "input", with: "output"))
        }
        guard let out = f.outputImage, let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return logCtx.jpegRepresentation(of: out, colorSpace: cs, options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95])
    }

    private func updateInfo() {
        guard let d = device else { return }
        let isoT = String(format: "ISO %d", Int(d.iso))
        let sh = d.exposureDuration.seconds
        let shT = sh > 0 && sh < 1 ? String(format: "1/%.0fs", 1 / sh) : String(format: "%.1fs", sh)
        let wbT = d.whiteBalanceMode == AVCaptureDevice.WhiteBalanceMode.locked ? String(format: "%.0fK", kelvin) : "AWB"
        infoLabel.text = "\(isoT)  \(shT)  \(wbT)" + (micText.isEmpty ? "" : "  \(micText)")
    }

    // MARK: - 拍照

    @objc private func shutterTapped() {
        guard ready, !recording else { return }
        if slowMo { infoLabel.text = "慢动作模式只录像：长按快门录制"; return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if bracketMode {
            // 包围曝光：一次快门连拍 -2 / 0 / +2 三张。只能在自动曝光下做（P / A 档）；RAW 下不做。
            if mode == .m || mode == .s {
                infoLabel.text = "包围曝光需要 P 或 A 档（M / S 档曝光不自动），已单张拍"
            } else if photoFormat == 2 {
                infoLabel.text = "包围曝光暂不支持 RAW，已单张拍"
            } else if photoOutput.maxBracketedCapturePhotoCount < 3 {
                infoLabel.text = "此设备不支持包围曝光，已单张拍"
            } else {
                let biases: [Float] = [-2, 0, 2]
                let bracketed = biases.map { AVCaptureAutoExposureBracketedStillImageSettings.autoExposureSettings(exposureTargetBias: $0) }
                let codec: AVVideoCodecType = photoFormat == 1 ? .hevc : .jpeg
                let bs = AVCapturePhotoBracketSettings(rawPixelFormatType: 0, processedFormat: [AVVideoCodecKey: codec], bracketedSettings: bracketed)
                photoOutput.capturePhoto(with: bs, delegate: self)
                return
            }
        }
        let settings: AVCapturePhotoSettings
        switch photoFormat {
        case 1: settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
        case 2:
            if let t = photoOutput.availableRawPhotoPixelFormatTypes.first {
                settings = AVCapturePhotoSettings(rawPixelFormatType: t, processedFormat: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            } else {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                infoLabel.text = "此设备不支持 RAW，已用 JPEG"
            }
        default: settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        }
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else { return }
        // 按照片本身决定后缀：RAW 连拍时系统会同时给 RAW 和 JPEG 两张，以前两张都存成 .dng（JPEG 那张后缀是错的）
        var outData = data
        if logOn, !photo.isRawPhoto, photoFormat == 0, let logged = ProModeViewController.applyLog(data) { outData = logged }
        let ext = photo.isRawPhoto ? "dng" : (photoFormat == 1 ? "heic" : "jpg")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pro-\(UUID().uuidString).\(ext)")
        try? outData.write(to: tmp)
        DispatchQueue.main.async {
            PhotoSaver.save(file: tmp, isVideo: false) { _, _ in
                try? FileManager.default.removeItem(at: tmp)
            }
        }
    }

    // MARK: - 录像（AVCaptureMovieFileOutput；慢动作帧率跟 activeFormat 走）

    /// 长按快门：开始录像；松手停止（手指没松之前一直录）
    @objc private func shutterLongPress(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            guard ready, !recording else { return }
            infoLabel.text = "● 录像中…（松手结束）"
            recordTapped()
        case .ended, .cancelled, .failed:
            guard recording else { return }
            sessionQueue.async { [weak self] in
                guard let self = self, self.movieOutput.isRecording else { return }
                self.movieOutput.stopRecording()
            }
        default: break
        }
    }

    private func recordTapped() {
        guard ready, !recording else { return }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if !self.session.outputs.contains(where: { $0 === self.movieOutput }) {
                self.session.beginConfiguration()
                if self.session.canAddOutput(self.movieOutput) { self.session.addOutput(self.movieOutput) }
                self.session.commitConfiguration()
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("pro-\(UUID().uuidString).mov")
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
            DispatchQueue.main.async { self.recording = true }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: (any Error)?) {
        let u = outputFileURL
        DispatchQueue.main.async {
            PhotoSaver.save(file: u, isVideo: true) { _, _ in
                try? FileManager.default.removeItem(at: u)
            }
            self.recording = false
        }
    }

    // MARK: - 帧分析

    static let peakCols = 48, peakRows = 27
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
                    let cx = min(cols - 1, x * cols / W), cy = min(rows - 1, y * rows / H)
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
            if self.histogramOn { self.histogramView.update(luma: l, r: self.histogramKind == 1 ? r : nil, g: self.histogramKind == 1 ? g : nil, b: self.histogramKind == 1 ? b : nil) }
            if self.zebraOn { self.zebraOverlay.ratio = overRatio }
            if self.blinkOn {
                if overRatio > 0.25 { self.blinkFrames += 1 } else { self.blinkFrames = 0 }
                if self.blinkFrames == 2 { self.infoLabel.text = "⚠️ 画面大面积过曝，请降低曝光" }
            }
            if self.peakOn, !peak.isEmpty { self.peakOverlay.setCells(peak, cols: ProModeViewController.peakCols, rows: ProModeViewController.peakRows) }
            self.updateInfo()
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
        }
    }

    // MARK: - 预设

    private func savePreset() {
        let d: [String: Any] = ["mode": tabBar.selectedSegmentIndex, "kelvin": kelvin, "tint": tint, "iso": iso,
                                "shutter": shutter, "ev": evBias, "focus": focusPos, "hevc": photoFormat == 1]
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
        applyMode()
        infoLabel.text = "预设已载入"
    }

    private func resetAll() {
        mode = .p; tabBar.selectedSegmentIndex = 0
        kelvin = 6500; tint = 0; iso = 400; shutter = 1.0 / 60.0; evBias = 0; focusPos = 0.5
        applyMode()
        infoLabel.text = "已恢复自动"
    }

    @objc private func closeTapped() {
        dismiss(animated: true) { [weak self] in self?.onFinish?() }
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
            self.micText = String(format: "🎙 %.0f dB", v)
        }
    }
}

extension ProModeViewController: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput { handleAudio(sampleBuffer); return }
        guard !frameBusy, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        frameBusy = true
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
        c.setFillColor(UIColor(red: 0.1, green: 1.0, blue: 0.7, alpha: 0.85).cgColor)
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
