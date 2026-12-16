import UIKit
import AVFoundation
import CoreMotion

/// 360° 全景拍摄（3.11.0，水平一圈 + 天顶 + 天底 = 真正的 360°）。流程：
///   1) 手机竖直握稳，对准起点，点快门拍第一张（这一刻锁定曝光和白平衡，后面每张都一致）；
///   2) 按提示原地慢慢转一圈：屏幕上有 12 个圆圈（每 30° 一个），对准一个并保持稳定，会自动拍下一张；
///   3) 水平拍满后提示「拍天顶」：手机向后仰、镜头朝正上（屏幕朝下），对准画面中间的圆圈稳住约半秒自动拍；
///   4) 再提示「拍天底」：手机向前俯、镜头朝正下（屏幕朝上），同样自动拍；全部拍完自动拼接（随时可以点「完成」，
///      没拍的天顶 / 天底用周围颜色补上）。拼好后存进 360° 全景列表并打开查看。
/// 顶部中间可选镜头：超广角 / 主摄 / 长焦（设备没有的镜头置灰；拍摄开始后不能再换）。
/// 每张照片的朝向来自陀螺仪（CoreMotion，xArbitraryZVertical：不用磁场）；相机视角来自 activeFormat.videoFieldOfView（长边视角）。
/// 坐标约定与网页版 / 安卓一致：相机朝 −z、x 向右、y 向上；世界坐标 = (x, z, −y)（参考系 z 向上 → y 向上）。
/// CoreMotion 的旋转矩阵到底是「参考系→设备」还是「设备→参考系」，运行时用重力方向自动判断（不靠记忆）。
final class PanoCaptureViewController: UIViewController, AVCapturePhotoCaptureDelegate {
    /// 拼接并保存成功：(新全景, 提示)。在本页关闭之后调用
    var onFinished: ((PanoMeta, String?) -> Void)?

    private static let steps = 12                          // 默认水平张数（实际张数见 buildTargets：长焦更多）
    private static let zenithTarget = 3                    // 已不用（目标改为列表），保留避免旧引用
    private static let nadirTarget = 4
    private static let alignDeg = 4.0, speedDegS = 10.0, steadyMs = 450.0
    private static let keepLong = 1280                      // 保存 / 拼接用的照片长边像素

    private struct ShotData { var jpg: Data; var w: Int; var h: Int; var R: [Float]; var target: Int }

    // 相机
    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var fovLong = 67.0, fovKnown = false
    private var cameraReady = false
    private let sessionQueue = DispatchQueue(label: "pano.capture.session")

    // 镜头选择：0 超广角 / 1 主摄 / 2 长焦（默认主摄）
    private var lens = 1
    private var lensButtons: [UIButton] = []
    private let lensBar = UIView()

    // 传感器
    private let motion = CMMotionManager()
    private var curR: [Float] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
    private var haveR = false
    private var ref2dev: Bool? = nil                        // CoreMotion 的矩阵方向（运行时判断）
    private var prevFwd: [Float]? = nil
    private var prevTs: TimeInterval = 0
    private var speed = 0.0                                 // 度 / 秒

    // 状态
    private struct PanoTarget { let offset: Double; let elev: Double; let kind: Int }   // kind: 0 水平 1 仰 45° 2 俯 45° 3 天顶 4 天底
    private var targets: [PanoTarget] = []
    private var captured: [Bool] = []
    private var nHoriz = 12, nRing = 7                // 水平张数 / 每圈 ±45° 张数（随镜头视角变化）

    private var shots: [ShotData] = []

    private var lon0 = 0.0
    private var started = false, capturing = false, stitching = false, finishing = false
    private var steadySince = Date()
    private var steadyTarget = -1
    private var pendingR: [Float] = []
    private var pendingTarget = 0
    private var cancelStitch = false

    // 界面
    private let stage = UIView()
    private let overlay = PanoShootOverlay()
    private let hud = UILabel()
    private let countLabel = UILabel()
    private let shutterRing = UIView(), shutterDot = UIView()
    private let undoBtn = UIButton(type: .system), doneBtn = UIButton(type: .system)
    private var progressAlert: UIAlertController?

    override var prefersStatusBarHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override var shouldAutorotate: Bool { false }

    init() {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        overrideUserInterfaceStyle = .dark
        buildUi()
        refreshUi()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        startMotion()
        ensureCameraPermission()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        motion.stopDeviceMotionUpdates()
        sessionQueue.async { [weak self] in if self?.session.isRunning == true { self?.session.stopRunning() } }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let W = view.bounds.width, H = view.bounds.height
        var w = W, h = W * 4 / 3
        if h > H { h = H; w = H * 3 / 4 }
        stage.frame = CGRect(x: (W - w) / 2, y: (H - h) / 2, width: w, height: h)
        previewLayer?.frame = stage.bounds
        overlay.frame = stage.bounds
    }

    // MARK: - 界面

    private func buildUi() {
        stage.backgroundColor = .black
        stage.clipsToBounds = true
        view.addSubview(stage)
        overlay.backgroundColor = .clear
        overlay.isUserInteractionEnabled = false
        stage.addSubview(overlay)

        let back = UIButton(type: .system)
        back.setImage(UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)), for: .normal)
        back.tintColor = .white; back.backgroundColor = UIColor(white: 0, alpha: 0.45); back.layer.cornerRadius = 22
        back.addTarget(self, action: #selector(backTapped), for: .touchUpInside)

        hud.textColor = .white; hud.font = .systemFont(ofSize: 14); hud.numberOfLines = 0; hud.textAlignment = .center
        hud.backgroundColor = UIColor(white: 0, alpha: 0.55); hud.layer.cornerRadius = 16; hud.clipsToBounds = true

        // 镜头选择（苹果相机同款的一排胶囊按钮）：超广角 / 主摄 / 长焦
        lensBar.backgroundColor = UIColor(white: 0, alpha: 0.45)
        lensBar.layer.cornerRadius = 18.5; lensBar.layer.cornerCurve = .continuous
        lensBar.clipsToBounds = true
        let titles = ["超广角", "主摄", "长焦"]
        for (i, t) in titles.enumerated() {
            let b = UIButton(type: .system)
            b.setTitle(t, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
            b.tintColor = .white
            b.tag = i
            b.addTarget(self, action: #selector(lensTapped(_:)), for: .touchUpInside)
            lensButtons.append(b)
            lensBar.addSubview(b)
            b.translatesAutoresizingMaskIntoConstraints = false
        }
        view.addSubview(lensBar)

        shutterRing.layer.borderColor = UIColor.white.cgColor; shutterRing.layer.borderWidth = 4; shutterRing.layer.cornerRadius = 37
        shutterDot.backgroundColor = .white; shutterDot.layer.cornerRadius = 27
        shutterRing.isUserInteractionEnabled = false; shutterDot.isUserInteractionEnabled = false
        let shutterBtn = UIButton(type: .custom)
        shutterBtn.addTarget(self, action: #selector(shutterTapped), for: .touchUpInside)
        countLabel.textColor = UIColor(red: 0.106, green: 0.082, blue: 0, alpha: 1); countLabel.font = .systemFont(ofSize: 13, weight: .semibold); countLabel.textAlignment = .center

        for (b, t) in [(undoBtn, "撤销"), (doneBtn, "完成")] {
            b.setTitle(t, for: .normal); b.setTitleColor(.white, for: .normal); b.titleLabel?.font = .systemFont(ofSize: 15)
            b.backgroundColor = UIColor(white: 0, alpha: 0.4); b.layer.cornerRadius = 22
        }
        undoBtn.addTarget(self, action: #selector(undoTapped), for: .touchUpInside)
        doneBtn.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        for v in [back, hud, lensBar, shutterRing, shutterDot, countLabel, shutterBtn, undoBtn, doneBtn] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            back.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12), back.topAnchor.constraint(equalTo: g.topAnchor, constant: 10),
            back.widthAnchor.constraint(equalToConstant: 44), back.heightAnchor.constraint(equalToConstant: 44),
            lensBar.centerXAnchor.constraint(equalTo: view.centerXAnchor), lensBar.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            lensBar.heightAnchor.constraint(equalToConstant: 37),
            hud.topAnchor.constraint(equalTo: g.topAnchor, constant: 66), hud.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hud.leadingAnchor.constraint(greaterThanOrEqualTo: g.leadingAnchor, constant: 20), hud.trailingAnchor.constraint(lessThanOrEqualTo: g.trailingAnchor, constant: -20),
            shutterRing.centerXAnchor.constraint(equalTo: view.centerXAnchor), shutterRing.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -22),
            shutterRing.widthAnchor.constraint(equalToConstant: 74), shutterRing.heightAnchor.constraint(equalToConstant: 74),
            shutterDot.centerXAnchor.constraint(equalTo: shutterRing.centerXAnchor), shutterDot.centerYAnchor.constraint(equalTo: shutterRing.centerYAnchor),
            shutterDot.widthAnchor.constraint(equalToConstant: 54), shutterDot.heightAnchor.constraint(equalToConstant: 54),
            countLabel.centerXAnchor.constraint(equalTo: shutterRing.centerXAnchor), countLabel.centerYAnchor.constraint(equalTo: shutterRing.centerYAnchor),
            shutterBtn.centerXAnchor.constraint(equalTo: shutterRing.centerXAnchor), shutterBtn.centerYAnchor.constraint(equalTo: shutterRing.centerYAnchor),
            shutterBtn.widthAnchor.constraint(equalToConstant: 74), shutterBtn.heightAnchor.constraint(equalToConstant: 74),
            undoBtn.centerYAnchor.constraint(equalTo: shutterRing.centerYAnchor), undoBtn.trailingAnchor.constraint(equalTo: shutterRing.leadingAnchor, constant: -28),
            undoBtn.widthAnchor.constraint(equalToConstant: 84), undoBtn.heightAnchor.constraint(equalToConstant: 44),
            doneBtn.centerYAnchor.constraint(equalTo: shutterRing.centerYAnchor), doneBtn.leadingAnchor.constraint(equalTo: shutterRing.trailingAnchor, constant: 28),
            doneBtn.widthAnchor.constraint(equalToConstant: 84), doneBtn.heightAnchor.constraint(equalToConstant: 44),
        ])
        // 三个镜头按钮平均铺在胶囊里
        for (i, b) in lensButtons.enumerated() {
            NSLayoutConstraint.activate([
                b.topAnchor.constraint(equalTo: lensBar.topAnchor), b.bottomAnchor.constraint(equalTo: lensBar.bottomAnchor),
                b.widthAnchor.constraint(equalToConstant: 78),
                i == 0 ? b.leadingAnchor.constraint(equalTo: lensBar.leadingAnchor)
                       : b.leadingAnchor.constraint(equalTo: lensButtons[i - 1].trailingAnchor)])
        }
        lensButtons[2].trailingAnchor.constraint(equalTo: lensBar.trailingAnchor).isActive = true
        view.bringSubviewToFront(hud)
    }

    @objc private func lensTapped(_ sender: UIButton) { switchLens(sender.tag) }

    /// 换镜头：只允许在还没开始拍之前（拍一半换镜头，曝光对不上）
    private func switchLens(_ i: Int) {
        guard !started, !capturing, !stitching, i != lens, let dev = lensDevice(i) else { return }
        lens = i
        updateLensUi()
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.session.beginConfiguration()
            var ok = false
            if let inp = try? AVCaptureDeviceInput(device: dev), self.session.canAddInput(inp) {
                if let old = self.input { self.session.removeInput(old) }
                self.session.addInput(inp)
                self.input = inp; self.device = dev
                let fov = Double(dev.activeFormat.videoFieldOfView)
                if fov > 5 && fov < 140 { self.fovLong = fov; self.fovKnown = true }
                ok = true
            }
            self.session.commitConfiguration()
            DispatchQueue.main.async {
                if !ok { self.lens = 1; }          // 换不成（理论上不会）：退回主摄
                self.updateLensUi()
                self.refreshUi()
            }
        }
    }

    private func lensDevice(_ i: Int) -> AVCaptureDevice? {
        switch i {
        case 0: return AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
        case 1: return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        default: return AVCaptureDevice.default(.builtInTelephotoCamera, for: .video, position: .back)
        }
    }

    private func updateLensUi() {
        let names = ["超广角", "主摄", "长焦"]
        for (i, b) in lensButtons.enumerated() {
            let available = lensDevice(i) != nil
            b.isEnabled = available && !started
            b.alpha = available ? 1 : 0.3
            b.tintColor = (i == lens) ? UIColor(red: 1.0, green: 0.839, blue: 0.039, alpha: 1) : .white
            b.setTitle(names[i], for: .normal)
        }
        lensBar.alpha = started ? 0.4 : 1
    }

    private func refreshUi() {
        updateLensUi()
        let total = captured.count, done = captured.filter { $0 }.count
        countLabel.text = started ? "\(done)/\(total)" : ""
        // 撤销：水平 / 天顶 / 天底任一拍过就能撤（shots 非空即可，撤销逻辑会自己回到对应阶段）
        let canUndo = !shots.isEmpty && !capturing && !stitching
        undoBtn.alpha = canUndo ? 1 : 0.35
        undoBtn.isEnabled = canUndo
        let canDone = shots.count >= 3 && !capturing && !stitching
        doneBtn.alpha = canDone ? 1 : 0.35
        doneBtn.isEnabled = canDone
        shutterDot.alpha = started ? 0.4 : 1
        if !started {
            hud.text = haveR ? "  手机竖直握稳，对准起点，点快门拍第一张\n（当前俯仰 \(Int(pitchDeg().rounded()))°，尽量接近 0°）  " : "  正在读取陀螺仪…\n请把手机竖直握好（屏幕朝向自己）  "
        }
        pushOverlay()
    }

    private func pitchDeg() -> Double {
        let fy = Double(-curR[5])
        return asin(max(-1, min(1, fy))) * 180 / Double.pi
    }

    private func pushOverlay() {
        overlay.R = curR; overlay.lon0 = lon0; overlay.captured = captured; overlay.started = started && haveR
        overlay.steps = nHoriz
        let tanL = tan(fovLong * Double.pi / 360)
        overlay.tanX = tanL * 0.75; overlay.tanY = tanL     // 竖直画面：短边 / 长边 = 3/4（照片是 4:3）
        overlay.setNeedsDisplay()
    }

    // MARK: - 相机

    private func ensureCameraPermission() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: setupCamera()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async { if ok { self?.setupCamera() } else { self?.fail("没有相机权限，无法拍摄全景。请到系统设置里允许澄影使用相机。") } }
            }
        default: fail("没有相机权限，无法拍摄全景。请到系统设置里允许澄影使用相机。")
        }
    }

    private func setupCamera() {
        if device != nil { startSession(); return }
        // 优先用选中的镜头；没有就退到主摄
        let dev = lensDevice(lens) ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        guard let dev = dev, let inp = try? AVCaptureDeviceInput(device: dev) else { fail("找不到后置摄像头"); return }
        device = dev; input = inp
        session.beginConfiguration()
        session.sessionPreset = .photo
        if session.canAddInput(inp) { session.addInput(inp) }
        if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
        session.commitConfiguration()
        let fov = Double(dev.activeFormat.videoFieldOfView)
        if fov > 5 && fov < 140 { fovLong = fov; fovKnown = true }
        let pl = AVCaptureVideoPreviewLayer(session: session)
        pl.videoGravity = .resizeAspect
        stage.layer.insertSublayer(pl, at: 0)
        previewLayer = pl
        view.setNeedsLayout()
        startSession()
    }

    private func startSession() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.cameraReady = true; self.refreshUi() }
        }
    }

    /// 锁定 / 解锁曝光与白平衡：第一张拍之前锁住，后面每张用同样的曝光
    private func setLocks(_ lock: Bool) {
        guard let dev = device, (try? dev.lockForConfiguration()) != nil else { return }
        if lock {
            if dev.isExposureModeSupported(.locked) { dev.exposureMode = .locked }
            if dev.isWhiteBalanceModeSupported(.locked) { dev.whiteBalanceMode = .locked }
        } else {
            if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
            if dev.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { dev.whiteBalanceMode = .continuousAutoWhiteBalance }
        }
        dev.unlockForConfiguration()
    }

    private func fail(_ msg: String) {
        let a = UIAlertController(title: "无法拍摄", message: msg, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "好", style: .default) { [weak self] _ in self?.dismiss(animated: true) })
        present(a, animated: true)
    }

    // MARK: - 陀螺仪

    private func startMotion() {
        guard motion.isDeviceMotionAvailable else { fail("这台设备没有可用的陀螺仪，无法引导拍摄全景。仍可导入全景图查看。"); return }
        motion.deviceMotionUpdateInterval = 1.0 / 30.0
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] dm, _ in
            if let dm = dm { self?.onMotion(dm) }
        }
    }

    private func onMotion(_ dm: CMDeviceMotion) {
        let m = dm.attitude.rotationMatrix
        let M: [Float] = [Float(m.m11), Float(m.m12), Float(m.m13), Float(m.m21), Float(m.m22), Float(m.m23), Float(m.m31), Float(m.m32), Float(m.m33)]
        // 判断矩阵方向：设备坐标系里「向上」= −重力；参考系的 z 轴（向上）换到设备里，应该和它一致
        if ref2dev == nil {
            let g = dm.gravity
            let up: [Float] = [Float(-g.x), Float(-g.y), Float(-g.z)]
            let a = M[2] * up[0] + M[5] * up[1] + M[8] * up[2]            // 假设「参考系→设备」：z 在设备里 = 第 3 列
            let b = M[6] * up[0] + M[7] * up[1] + M[8] * up[2]            // 假设「设备→参考系」：z 在设备里 = 第 3 行
            if abs(a - b) > 0.5 { ref2dev = a > b }
        }
        // 设备 → 参考系（按行）
        var d2r = M
        if ref2dev == true { d2r = [M[0], M[3], M[6], M[1], M[4], M[7], M[2], M[5], M[8]] }
        // 换成网页版的世界坐标：(x, y, z) → (x, z, −y)
        let v: [Float] = [d2r[0], d2r[1], d2r[2], d2r[6], d2r[7], d2r[8], -d2r[3], -d2r[4], -d2r[5]]
        curR = v
        let f: [Float] = [-v[2], -v[5], -v[8]]
        let now = dm.timestamp
        if let p = prevFwd, prevTs > 0 {
            let dot = Double(max(-1, min(1, f[0] * p[0] + f[1] * p[1] + f[2] * p[2])))
            let dt = now - prevTs
            if dt > 1e-4 { speed = speed * 0.7 + 0.3 * (acos(dot) * 180 / Double.pi / dt) }
        }
        prevFwd = f; prevTs = now
        let first = !haveR
        haveR = ref2dev != nil                                  // 矩阵方向判断出来之后才算「陀螺仪就绪」
        if started && !capturing && !stitching && cameraReady && ref2dev != nil { checkAlign(f) }
        if first || !started { refreshUi() } else { pushOverlay() }
    }

    // MARK: - 对准与自动拍（水平 → 天顶 → 天底 三段）

    /// 生成目标列表：水平一圈（张数随视角变化，长焦更多）+ 仰 45° 一圈 + 天顶 + 俯 45° 一圈 + 天底。
    /// 相邻两张约 40% 重叠：张数 = 360° / (视角 × 0.6)，水平至少 12 张（与之前一致），±45° 圈按 cos45 缩短。
    private func buildTargets() {
        let fov = max(20, min(140, fovLong))
        let cover = fov * 0.6
        nHoriz = max(12, min(40, Int(ceil(360 / cover))))
        nRing = max(6, min(20, Int(ceil(360 * cos(Double.pi / 4) / cover))))
        var t: [PanoTarget] = []
        for k in 0..<nHoriz { t.append(PanoTarget(offset: 2 * Double.pi * Double(k) / Double(nHoriz), elev: 0, kind: 0)) }
        for k in 0..<nRing { t.append(PanoTarget(offset: 2 * Double.pi * Double(k) / Double(nRing), elev: Double.pi / 4, kind: 1)) }
        t.append(PanoTarget(offset: 0, elev: Double.pi / 2, kind: 3))
        for k in 0..<nRing { t.append(PanoTarget(offset: 2 * Double.pi * Double(k) / Double(nRing), elev: -Double.pi / 4, kind: 2)) }
        t.append(PanoTarget(offset: 0, elev: -Double.pi / 2, kind: 4))
        targets = t
        captured = [Bool](repeating: false, count: t.count)
    }

    static func roleName(_ kind: Int) -> String {
        switch kind { case 0: return "h"; case 1: return "up45"; case 2: return "down45"; case 3: return "zenith"; default: return "nadir" }
    }

    private func targetDir(_ t: PanoTarget) -> [Double] {
        let lam = lon0 + t.offset
        return [cos(t.elev) * sin(lam), sin(t.elev), -cos(t.elev) * cos(lam)]
    }

    private func centerName(_ kind: Int) -> String {
        switch kind { case 1: return "仰 45°"; case 2: return "俯 45°"; case 3: return "天顶"; default: return "天底" }
    }

    private func checkAlign(_ f: [Float]) {
        if targets.isEmpty { return }
        var best = -1
        var bestAng = 1e9
        for (i, t) in targets.enumerated() where !captured[i] {
            let d = targetDir(t)
            let dot = Double(f[0]) * d[0] + Double(f[1]) * d[1] + Double(f[2]) * d[2]
            let ang = acos(max(-1, min(1, dot))) * 180 / Double.pi
            if ang < bestAng { bestAng = ang; best = i }
        }
        guard best >= 0 else { finishIfAllCaptured(); return }
        alignTick(target: best, ang: bestAng)
        if targets[best].kind == 0 { updateHudHorizon(f, best) } else { updateHudCenter(targets[best].kind, ang: bestAng) }
    }

    /// 对准（ang 小于阈值）且转得够慢，稳定 steadyMs 毫秒就自动拍
    private func alignTick(target: Int, ang: Double) {
        let isH = targets[target].kind == 0
        if ang < PanoCaptureViewController.alignDeg && speed < PanoCaptureViewController.speedDegS {
            if steadyTarget != target { steadyTarget = target; steadySince = Date() }
            let elapsed = Date().timeIntervalSince(steadySince) * 1000
            let prog = CGFloat(min(1, elapsed / PanoCaptureViewController.steadyMs))
            if isH { overlay.progTarget = target } else { overlay.centerTarget = target; overlay.centerLabel = centerName(targets[target].kind) }
            overlay.prog = prog
            if elapsed >= PanoCaptureViewController.steadyMs {
                steadyTarget = -1
                overlay.progTarget = -1; overlay.centerTarget = -1; overlay.prog = 0
                capture(target)
            }
        } else {
            steadyTarget = -1
            overlay.progTarget = -1; overlay.centerTarget = -1; overlay.prog = 0
        }
    }


    private func updateHudHorizon(_ f: [Float], _ best: Int) {
        if best < 0 { return }
        let lam = lon0 + targets[best].offset
        // 水平面内：f 到目标的转向。y 轴朝上的右手系里，cross(f, d).y < 0 表示目标在右边。
        let dx = sin(lam), dz = -cos(lam)
        let crossY = Double(f[2]) * dx - Double(f[0]) * dz
        let dir = crossY < 0 ? "向右转" : "向左转"
        let tilt = Double(f[1]) > 0.35 ? "，镜头略微朝下" : (Double(f[1]) < -0.35 ? "，镜头略微朝上" : "")
        hud.text = "  已拍 \(hCount)/\(nHoriz) · \(dir)\(tilt)  "
    }

    private var hCount: Int { (0..<nHoriz).reduce(0) { $0 + (captured.indices.contains($1) && captured[$1] ? 1 : 0) } }

    private func updateHudCenter(_ kind: Int, ang: Double) {
        let instr: String
        switch kind {
        case 1: instr = "手机向后仰，镜头朝上（屏幕朝下）"
        case 2: instr = "手机向前俯，镜头朝下（屏幕朝上）"
        case 3: instr = "镜头朝正上（屏幕朝下）"
        default: instr = "镜头朝正下（屏幕朝上）"
        }
        let state = ang < PanoCaptureViewController.alignDeg ? "对准了，稳住别动" : "还差 \(Int(ang))°"
        hud.text = "  \(centerName(kind))：\(instr) · \(state)  "
    }

    private func finishIfAllCaptured() {
        if !captured.isEmpty && captured.allSatisfy({ $0 }) { doneTapped() }
    }

    // MARK: - 拍摄

    @objc private func shutterTapped() {
        if started || capturing || stitching || !cameraReady || !haveR || ref2dev == nil { return }
        started = true
        lon0 = atan2(Double(-curR[2]), Double(curR[8]))              // 第一张的朝向：f = (−R2, −R5, −R8)，lon = atan2(fx, −fz)
        buildTargets()
        setLocks(true)
        refreshUi()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.capture(0) }   // 等锁定生效再拍
    }

    private func capture(_ target: Int) {
        if capturing || stitching || !cameraReady { return }
        capturing = true
        pendingR = curR; pendingTarget = target
        if let c = photoOutput.connection(with: .video), c.isVideoOrientationSupported { c.videoOrientation = .portrait }
        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        let R = pendingR, target = pendingTarget
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var sd: ShotData? = nil
            if error == nil, let d = data { sd = PanoCaptureViewController.makeShot(d, R, target) }
            let out = sd
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.capturing = false
                guard let s = out else { self.hud.text = "  这一张没拍成，请再对准一次  "; self.refreshUi(); return }
                self.shots.append(s)
                if s.target < self.captured.count { self.captured[s.target] = true }
                self.overlay.progTarget = -1; self.overlay.centerTarget = -1; self.overlay.prog = 0
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                self.refreshUi()
                self.finishIfAllCaptured()
            }
        }
    }

    /// 照片（已按方向转正）→ 缩到长边 keepLong → 重新压成 JPEG
    private static func makeShot(_ d: Data, _ R: [Float], _ target: Int) -> ShotData? {
        guard let cg = PanoStore.decode(d, maxW: keepLong) else { return nil }
        let img = UIImage(cgImage: cg)
        guard let jpg = img.jpegData(compressionQuality: 0.9) else { return nil }
        return ShotData(jpg: jpg, w: cg.width, h: cg.height, R: R, target: target)
    }

    @objc private func undoTapped() {
        if capturing || stitching || shots.isEmpty { return }
        let s = shots.removeLast()
        if s.target < captured.count { captured[s.target] = false }
        if shots.isEmpty { started = false; setLocks(false) }
        refreshUi()
    }

    @objc private func backTapped() {
        if stitching { return }
        if shots.isEmpty { dismiss(animated: true); return }
        let a = UIAlertController(title: "放弃这次拍摄？", message: "已经拍了 \(shots.count) 张，退出后这些照片不会保留。", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "继续拍", style: .cancel))
        a.addAction(UIAlertAction(title: "放弃", style: .destructive) { [weak self] _ in self?.dismiss(animated: true) })
        present(a, animated: true)
    }

    @objc private func doneTapped() {
        if finishing || capturing || stitching { return }
        if shots.count < 3 { hud.text = "  至少拍 3 张才能拼接  "; return }
        finishing = true
        startStitch()
    }

    // MARK: - 拼接

    private func startStitch() {
        stitching = true; cancelStitch = false
        refreshUi()
        let a = UIAlertController(title: "正在拼接全景", message: "准备拼接…", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "取消", style: .cancel) { [weak self] _ in self?.cancelStitch = true })
        progressAlert = a
        present(a, animated: true)
        let list = shots, fov = fovLong, fovOk = fovKnown, lon = lon0
        let kinds = targets.map { $0.kind }
        let outW = ProcessInfo.processInfo.physicalMemory >= 3_500_000_000 ? 6144 : 4096
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in self?.runStitch(list, kinds, fov, fovOk, lon, outW) }
    }

    private func setProgress(_ f: Float, _ m: String) {
        DispatchQueue.main.async { [weak self] in self?.progressAlert?.message = m + "  \(Int((f * 100).rounded()))%" }
    }

    private func runStitch(_ list: [ShotData], _ kinds: [Int], _ fov: Double, _ fovOk: Bool, _ lon: Double, _ outW: Int) {
        var meta: PanoMeta? = nil, err: String? = nil
        do {
            var input: [PanoShot] = []
            var zenith: PanoShot? = nil, nadir: PanoShot? = nil
            for (i, sd) in list.enumerated() {
                guard let cg = PanoStore.decode(sd.jpg, maxW: PanoCaptureViewController.keepLong) else { throw PanoError.message("第 \(i + 1) 张照片读取失败") }
                guard let px = PanoStore.rgbaBytes(cg) else { throw PanoError.message("第 \(i + 1) 张照片转换失败") }
                let shot = PanoShot(w: cg.width, h: cg.height, rgba: px, R: PanoStitcher.rotateYaw(sd.R, -lon))
                let kind = sd.target < kinds.count ? kinds[sd.target] : 0
                if kind == 3 { zenith = shot } else if kind == 4 { nadir = shot } else { input.append(shot) }
            }
            let res = try PanoStitcher.stitchSpherical(input, fovLongDeg: fov, zenith: zenith, nadir: nadir, outW: outW) { [weak self] f, m in
                self?.setProgress(f * 0.9, m)
                return !(self?.cancelStitch ?? true)
            }
            setProgress(0.93, "压缩 JPEG…")
            guard let img = PanoCaptureViewController.image(res.rgba, res.w, res.h), let pano = img.jpegData(compressionQuality: 0.92) else { throw PanoError.message("压缩失败（内存不足？）") }
            var p = PanoParsed()
            p.name = PanoStore.defName(); p.source = "camera"; p.ext = "jpg"; p.w = res.w; p.h = res.h
            p.pano = pano; p.thumb = try PanoStore.makeThumb(pano); p.created = Int64(Date().timeIntervalSince1970 * 1000); p.coverage = res.coverage
            // 保存拼接信息和原始照片（长边 1280），以后能重新拼接 / 排查问题
            let st: [String: Any] = ["method": "gyro", "platform": "ios", "fovLong": (fov * 100).rounded() / 100, "fovKnown": fovOk,
                                     "outW": res.w, "steps": nHoriz, "rings": nRing, "targets": targets.count,
                                     "zenith": zenith != nil, "nadir": nadir != nil, "lens": lens,
                                     "gains": res.gains.map { (Double($0) * 1000).rounded() / 1000 }]
            var orig: [[String: Any]] = []
            for (i, sd) in list.enumerated() {
                let fn = String(format: "originals/%03d.jpg", i + 1)
                let R2 = PanoStitcher.rotateYaw(sd.R, -lon)
                let role = sd.target < kinds.count ? PanoCaptureViewController.roleName(kinds[sd.target]) : "h"
                orig.append(["file": fn, "width": sd.w, "height": sd.h, "fov": (fov * 100).rounded() / 100, "role": role,
                             "R": R2.map { (Double($0) * 1e6).rounded() / 1e6 }])
                p.extras.append((fn, sd.jpg))
            }
            p.manifest = ["stitch": st, "originals": orig]
            setProgress(0.97, "保存…")
            meta = try PanoStore.shared.add(p)
        } catch is PanoStitchCancelled {
            err = "CANCEL"
        } catch {
            err = error.localizedDescription
        }
        let m = meta, e = err
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.stitching = false; self.finishing = false
            let finish: () -> Void = {
                if let m = m {
                    var warn: String? = nil
                    if !fovOk { warn = "没有读到这台设备的相机参数，拼接用的是默认视角 67°，接缝处可能有错位。" }
                    else if !self.captured.allSatisfy({ $0 }) { warn = "部分方向没有拍全（见上方覆盖缺口说明），那些地方是用周围颜色补的。" }
                    let cb = self.onFinished
                    self.dismiss(animated: true) { cb?(m, warn) }
                } else {
                    self.refreshUi()
                    if let e = e, e != "CANCEL" { self.panoAlert("拼接失败", e) }
                }
            }
            if let a = self.progressAlert { self.progressAlert = nil; a.dismiss(animated: true) { finish() } } else { finish() }
        }
    }

    private static func image(_ rgba: [UInt8], _ w: Int, _ h: Int) -> UIImage? {
        guard let prov = CGDataProvider(data: Data(rgba) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// 取景叠加层：中心十字 + 12 个水平目标圆圈（已拍的变绿打勾，正在对准的黄色带进度圈）
/// + 天顶 / 天底阶段在画面正中画目标圈（镜头指哪圈就在哪，对准正上 / 正下时它就在正中）。
private final class PanoShootOverlay: UIView {
    var R: [Float] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
    var lon0 = 0.0
    var captured: [Bool] = []
    var started = false
    var steps = 12
    var tanX = 0.5, tanY = 0.67
    var progTarget = -1          // 水平目标（正在对准的那一个）
    var centerTarget = -1        // 正在对准的上下目标（索引）
    var centerLabel = ""
    var prog: CGFloat = 0

    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let W = bounds.width, H = bounds.height
        c.setStrokeColor(UIColor(white: 1, alpha: 0.8).cgColor); c.setLineWidth(1.5)
        c.move(to: CGPoint(x: W / 2 - 14, y: H / 2)); c.addLine(to: CGPoint(x: W / 2 + 14, y: H / 2))
        c.move(to: CGPoint(x: W / 2, y: H / 2 - 14)); c.addLine(to: CGPoint(x: W / 2, y: H / 2 + 14))
        c.strokePath()
        if !started { return }
        let yellow = UIColor(red: 1.0, green: 0.839, blue: 0.039, alpha: 1)
        // 水平目标圈
        for k in 0..<steps {
            let lam = lon0 + Double(k) * 2 * Double.pi / Double(steps)
            let dx = Float(sin(lam)), dz = Float(-cos(lam))                      // dy = 0
            let cz = R[2] * dx + R[8] * dz
            if cz >= -0.05 { continue }
            let u = Double(R[0] * dx + R[6] * dz) / Double(-cz) / tanX
            let v = Double(R[1] * dx + R[7] * dz) / Double(-cz) / tanY
            if abs(u) > 1.2 || abs(v) > 1.2 { continue }
            let X = CGFloat((u + 1) / 2) * W, Y = CGFloat((1 - v) / 2) * H
            let r: CGFloat = 16
            if k < captured.count && captured[k] {
                c.setFillColor(UIColor(red: 0.188, green: 0.82, blue: 0.345, alpha: 0.8).cgColor)
                c.fillEllipse(in: CGRect(x: X - r, y: Y - r, width: r * 2, height: r * 2))
                c.setStrokeColor(UIColor.white.cgColor); c.setLineWidth(2.5)
                c.move(to: CGPoint(x: X - r * 0.45, y: Y)); c.addLine(to: CGPoint(x: X - r * 0.1, y: Y + r * 0.4)); c.addLine(to: CGPoint(x: X + r * 0.5, y: Y - r * 0.4))
                c.strokePath()
            } else {
                c.setStrokeColor((k == progTarget ? yellow : UIColor(white: 1, alpha: 0.9)).cgColor); c.setLineWidth(3)
                c.strokeEllipse(in: CGRect(x: X - r, y: Y - r, width: r * 2, height: r * 2))
                if k == progTarget && prog > 0 {
                    progressRing(c, x: X, y: Y, r: r, color: yellow)
                }
            }
        }
        // 天顶 / 天底目标圈（画面中心）
        if centerTarget >= 0 {
            let X = W / 2, Y = H / 2, r: CGFloat = 16
            c.setStrokeColor(yellow.cgColor); c.setLineWidth(3)
            c.strokeEllipse(in: CGRect(x: X - r, y: Y - r, width: r * 2, height: r * 2))
            if prog > 0 { progressRing(c, x: X, y: Y, r: r, color: yellow) }
            let name = centerLabel
            let at = NSAttributedString(string: name, attributes: [
                .font: UIFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: UIColor(white: 1, alpha: 0.9)])
            let sz = at.size()
            at.draw(at: CGPoint(x: X - sz.width / 2, y: Y + r + 12))
        }
    }

    private func progressRing(_ c: CGContext, x: CGFloat, y: CGFloat, r: CGFloat, color: UIColor) {
        c.setStrokeColor(color.cgColor); c.setLineWidth(5)
        c.addArc(center: CGPoint(x: x, y: y), radius: r + 6, startAngle: -CGFloat.pi / 2, endAngle: -CGFloat.pi / 2 + 2 * CGFloat.pi * prog, clockwise: false)
        c.strokePath()
    }
}
