import UIKit
import AVFoundation
import CoreImage
import ImageIO
import VideoToolbox

/// 原生双摄引擎（11.1.8 重写，11.2.0 扩展）：AVCaptureMultiCamSession 同时开前后摄像头（可选麦克风），
/// 每一帧用 CoreImage 合成「画中画 / 上下分屏」+ 调色，同一份合成结果用来：
///   · 预览（AVSampleBufferDisplayLayer，所见即所得：小窗圆角、边框、调色都在预览里）
///   · 拍照（JPEG / HEIF）
///   · 录像（AVAssetWriter，H.264 / HEVC + AAC，帧率跟随设置，最高 60）
///   · 实况照片（环形缓存最近 1.5 秒，快门后继续收，合成 MOV 后配对存入系统相册）
/// 规格：分辨率 720p / 1080p / 4K × 帧率 24 / 30 / 60，前后摄各自挑「系统允许同时工作」的最合适规格；
/// 系统带宽不够时自动逐级降档并告诉界面实际用了什么。

struct DualLayout {
    enum Style { case pip, split }
    var style: Style = .pip
    var backIsMain = true
    var mirrorFront = false
    var pipX: CGFloat = 0      // 0…1：小窗在可移动范围里的水平位置（0 = 最左，默认在左边）
    var pipY: CGFloat = 0      // 0…1：垂直位置（0 = 最上）
    var pipW: CGFloat = 0.32   // 小窗宽度 / 画面宽度
    var border: PipBorder = .none
    var pipRadius: CGFloat = 0.14   // 小窗圆角 / 小窗宽度（0 = 直角，0.3 = 大圆角）

    /// 画面（宽 W、高 H，左上角为原点）里的两个矩形：主画面、副画面
    func rects(_ W: CGFloat, _ H: CGFloat) -> (main: CGRect, second: CGRect) {
        switch style {
        case .split:
            return (CGRect(x: 0, y: 0, width: W, height: H / 2), CGRect(x: 0, y: H / 2, width: W, height: H / 2))
        case .pip:
            let w = (W * pipW).rounded(), h = (w * 4 / 3).rounded(), m = (W * 0.04).rounded()
            let x = m + max(0, W - w - 2 * m) * pipX, y = m + max(0, H - h - 2 * m) * pipY
            return (CGRect(x: 0, y: 0, width: W, height: H), CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h))
        }
    }
}

enum DualError: Error {
    case unsupported(String)
    case failed(String)
    var message: String {
        switch self { case .unsupported(let s): return s; case .failed(let s): return s }
    }
}

/// 一次生效的规格请求
struct DualSpec: Equatable {
    var res = 1080          // 720 / 1080 / 2160
    var fps = 30            // 24 / 30 / 60
    var full = false        // 片门全开
    var ultraWide = false   // 后置用超广角镜头
    var tele = false        // 后置用长焦镜头
    var aspect: CGFloat = 9.0 / 16.0   // 成品画面宽 / 高（竖屏），和取景框一致；片门全开固定 3:4
    var hdr = true          // 支持的规格上打开视频 HDR
    var dolby = false       // 单摄录像：10 位 HLG，成片带杜比视界

    var bound: Int32 { res == 720 ? 1280 : (res == 1080 ? 1920 : 4300) }
    var label: String { (res == 2160 ? "4K" : "\(res)p") + "·\(fps)" }
}

final class DualCamEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    /// 双摄时是 AVCaptureMultiCamSession；单摄时是普通 AVCaptureSession（不需要设备支持双摄）。切换模式时重新建
    private(set) var session: AVCaptureSession = AVCaptureSession()
    /// 双摄开关：false = 单摄（用 layout.backIsMain 决定是后置还是前置）
    var dual = false
    /// 单摄模式下是否由前置摄像头出画面（= !layout.backIsMain）
    private var singleFront: Bool { !layout.backIsMain }
    let sessionQueue = DispatchQueue(label: "lucida.dual.session")
    private let dataQueue = DispatchQueue(label: "lucida.dual.data", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "lucida.dual.audio", qos: .userInitiated)
    /// 前置画面单独一条队列：后置那条队列在「合成 + 调色」时会被占住，前置帧排不上队就被系统当成迟到丢掉，小窗里的前置画面就卡
    private let frontQueue = DispatchQueue(label: "lucida.dual.front", qos: .userInitiated)
    /// 拍照合成 + 写文件单独一条队列：以前占着 dataQueue，连拍时取景帧和实况帧全被堵住，摄像头缓冲池耗尽后画面就死了
    private let photoQueue = DispatchQueue(label: "lucida.dual.photo", qos: .userInitiated)
    private var _photoPending = 0
    /// 还没处理完的照片张数（连拍太快时界面据此拦住，别无限堆）
    var photoPending: Int { lock.lock(); defer { lock.unlock() }; return _photoPending }
    private let writeQueue = DispatchQueue(label: "lucida.dual.write", qos: .utility)
    /// 实况收尾用的并行队列：每张实况各自收尾、写文件，前一张慢不挡后一张
    private let liveWriteQ = DispatchQueue(label: "lucida.dual.livewrite", qos: .utility)

    /// 预览显示层（界面把它放进取景区）
    let previewLayer = AVSampleBufferDisplayLayer()

    private(set) var backDevice: AVCaptureDevice?
    private(set) var frontDevice: AVCaptureDevice?
    // Read and write the temporary override only on sessionQueue. Keep the
    // underlying film/plan setting intact when leaving the video view.
    private var motionReportGeneration = 0
    private var quickMotion: Bool?
    var onMotionState: ((_ requested: Bool, _ available: Bool, _ actual: String) -> Void)?
    private var stabilizationPreference: VideoStabilization {
        (VideoStabilization(rawValue: Cinema.stabilizer) ?? .off).forVideo(quickMotion: quickMotion)
    }

    private var stabilizationObservers = [NSKeyValueObservation]()
    private var backOut = AVCaptureVideoDataOutput()
    private var frontOut = AVCaptureVideoDataOutput()
    private var audioOut = AVCaptureAudioDataOutput()
    private(set) var hasAudio = false
    private var wantAudioSaved = false

    /// 成品画面尺寸（竖屏，宽 × 高）
    private(set) var canvas = CGSize(width: 1080, height: 1920)
    private var pvSize = CGSize(width: 608, height: 1080)
    private var liveSize = CGSize(width: 540, height: 960)
    /// 当前实际在用的规格（可能比请求的低）
    private(set) var spec = DualSpec()
    private(set) var actualBackFps = 30
    private(set) var info = ""
    /// 这台设备能不能「超广角 + 前置」同时工作
    private(set) var hasUltraWide = false
    private(set) var hasTele = false
    /// 长焦相对广角的倍数（iPhone 14 Pro = 3；用视场角算出来，取最近的 0.5）
    private(set) var teleRatio: CGFloat = 3
    /// 单摄后置用「虚拟多摄像头」（三摄 / 双广角 / 双摄）：镜头在系统里无缝切换，不用重配会话，变焦丝滑不转圈
    private(set) var backVirtual = false
    private var virtualWideAt: CGFloat = 1

    // 每个摄像头各记各的变焦倍数（等效倍数：后置 1× = 广角；超广角 0.5×）
    private let backRequests = ZoomMailbox(), frontRequests = ZoomMailbox()
    private var backZoom: CGFloat {
        get { backRequests.value }
        set { backRequests.value = newValue }
    }
    private var frontZoom: CGFloat {
        get { frontRequests.value }
        set { frontRequests.value = newValue }
    }

    // 最新一帧（数据队列写、其它线程读）
    private let lock = NSLock()
    private var lastBack: CVPixelBuffer?
    private var lastFront: CVPixelBuffer?
    private var _layout = DualLayout()
    var layout: DualLayout {
        get { lock.lock(); defer { lock.unlock() }; return _layout }
        set { lock.lock(); _layout = newValue; lock.unlock() }
    }

    var gradeBack: GradeState { DualSettings.shared.gradeBack }
    var gradeFront: GradeState { DualSettings.shared.gradeFront }
    var liveEnabled = false
    let meter = CaptureMeter()
    private var appended = false
    private var sampleTarget = 0.0

    private let ci = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: NSNull()])
    /// 照片专用上下文：4K 合成和写 JPEG / HEIF 不和取景、实况共用同一个上下文（否则连拍时实况编码会被拖慢）
    private let ciPhoto = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: NSNull()])
    private let rgb = CGColorSpaceCreateDeviceRGB()
    /// 杜比视界取景用：开着色彩管理，HLG 画面换算到屏幕色域
    private lazy var ciHDR = CIContext(options: [.cacheIntermediates: false])
    private var hdrWanted = true
    /// 当前会话是否真的在用杜比视界规格
    private(set) var dolbyActive = false

    // 预览 / 实况缓冲池
    private var pvPool: CVPixelBufferPool?
    private var livePool: CVPixelBufferPool?
    private var pvFrameN = 0
    private var previewN = 0
    // 小窗拖动：按设置的帧率（60 / 120）重画取景
    private var dragOn = false, dragBusy = false           // lock 保护
    private var dragBase: CVPixelBuffer?                     // 主画面（已调色、不含小窗），每来一帧新画面算一次，拖动中的每次重画都复用它
    private var dragBaseN = -1, dragBaseF = -1
    private var lastPvPTS = CMTime.zero
    /// 最后一次送去预览层的合成帧（开屏截图折射用它截相机画面）
    private var lastPreviewPB: CVPixelBuffer?
    private var lastPvTime: CFTimeInterval = 0
    private var frontSeq = 0, pvFrontSeq = 0     // 前置来了第几帧 / 取景已经画到第几帧（前置帧率比后置低时，取景跟着前置帧走，小窗才不会一顿一顿）
    private var actualFrontFps = 30

    // 录像
    private var writer: AVAssetWriter?
    private var vIn: AVAssetWriterInput?
    private var aIn: AVAssetWriterInput?
    private var pendingAudio: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var wantRecord = false
    private var recordAudio = false
    private var recURL: URL?
    private var started = false
    private var startPTS = CMTime.invalid   // 和 aIn 一样，仅在 audioQueue 读写
    private var recording = false
    private(set) var isRecording: Bool {
        get { lock.lock(); defer { lock.unlock() }; return recording }
        set { lock.lock(); recording = newValue; lock.unlock() }
    }
    private var recordingFailed: (() -> Void)?
    private var failMsg: String?

    // 实况：一路连续编码 + 压缩样本库（见 LiveEncoder.swift），每张实况只是库里的一个时间窗口
    private var liveEnc: LiveEncoder?
    private var liveLastPTS = CMTime.invalid

    static var isSupported: Bool { AVCaptureMultiCamSession.isMultiCamSupported }

    override init() {
        super.init()
        previewLayer.videoGravity = .resizeAspect
        previewLayer.backgroundColor = UIColor.black.cgColor
    }

    // MARK: - 配置

    /// 在 sessionQueue 上调用。成功返回「实际规格与请求不一致」时的说明（一致则空串）；失败抛 DualError。
    @discardableResult
    func configure(_ want: DualSpec, wantAudio: Bool) throws -> String {
        wantAudioSaved = wantAudio
        if !dual { return try configureSingle(want, wantAudio: wantAudio) }
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw DualError.unsupported("这台 iPhone 不支持前后摄像头同时工作（需要 iPhone XS / XR 及以后的机型）")
        }
        backVirtual = false
        hasUltraWide = Self.lensWorksWithFront(.builtInUltraWideCamera)
        hasTele = Self.lensWorksWithFront(.builtInTelephotoCamera)
        if hasTele { teleRatio = Self.teleOverride() ?? Self.computeTeleRatio() }
        if Self.uwOff() { hasUltraWide = false }
        var w = want
        if w.ultraWide && !hasUltraWide { w.ultraWide = false }
        if w.tele && !hasTele { w.tele = false }
        if w.tele { w.ultraWide = false }
        let backType: AVCaptureDevice.DeviceType = w.tele ? .builtInTelephotoCamera : (w.ultraWide ? .builtInUltraWideCamera : .builtInWideAngleCamera)
        guard let back = AVCaptureDevice.default(backType, for: .video, position: .back),
              let front = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            throw DualError.unsupported("没有找到前置或后置摄像头")
        }
        backDevice = back; frontDevice = front

        // 降档顺序：先降帧率（60 → 30），再降分辨率（4K → 1080p → 720p）
        var resList = [w.res]
        for r in [2160, 1080, 720] where r < w.res { resList.append(r) }
        var lastWhy = "系统不允许这两颗摄像头同时以可用规格工作"
        for r in resList {
            var fpsList = [w.fps]
            if w.fps > 30 { fpsList.append(30) }
            if w.fps == 30 { fpsList.append(24) }
            for f in fpsList {
                var s = w; s.res = r; s.fps = f
                resetSession()
                do {
                    try build(back: back, front: front, spec: s, wantAudio: wantAudio)
                    if let ms = session as? AVCaptureMultiCamSession, ms.hardwareCost <= 1.0 && ms.systemPressureCost <= 1.0 {
                        spec = s
                        watchPressure()
                        backZoom = 1; frontZoom = 1
                        if s.ultraWide { backZoom = 0.5 }
                        if s.tele { backZoom = teleRatio }
                        if s == w { return "" }
                        var parts: [String] = []
                        if s.res != w.res { parts.append("分辨率 \(w.res == 2160 ? "4K" : "\(w.res)p") → \(s.res == 2160 ? "4K" : "\(s.res)p")") }
                        if s.fps != w.fps { parts.append("帧率 \(w.fps) → \(s.fps)") }
                        return "两颗摄像头同时工作时，系统带宽撑不住所选规格，已自动调整：" + parts.joined(separator: "，")
                    }
                    lastWhy = "硬件负载过高（\(String(format: "%.2f", (session as? AVCaptureMultiCamSession)?.hardwareCost ?? 0))）"
                } catch let e as DualError {
                    lastWhy = e.message
                }
            }
        }
        throw DualError.unsupported(lastWhy)
    }

    /// 单摄：普通会话，一颗摄像头（后置 / 前置）。规格逐级降（帧率 → 分辨率），一般不会失败。
    private func configureSingle(_ want: DualSpec, wantAudio: Bool) throws -> String {
        let useFront = singleFront
        // 先试虚拟多摄像头（后置）；任何一步不行就退回单颗物理镜头的老办法
        if !useFront, let v = Self.virtualBackDevice() {
            backVirtual = true
            let consts = v.constituentDevices.map { $0.deviceType }
            hasUltraWide = consts.contains(.builtInUltraWideCamera)
            hasTele = consts.contains(.builtInTelephotoCamera)
            let sw = v.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
            virtualWideAt = hasUltraWide ? (sw.first ?? 2) : 1
            // 虚拟设备按 constituentDevices 顺序给出切换倍率。以主摄归一化，保留手动指定。
            let nativeTele: CGFloat? = hasTele ? sw.last.map { $0 / virtualWideAt } : nil
            if let t = Self.teleOverride() ?? nativeTele ?? Self.computeTeleRatioOptional() { teleRatio = t }
            if Self.uwOff() { hasUltraWide = false }
            var wv = want; wv.ultraWide = false; wv.tele = false
            backDevice = v; frontDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            do { return try configureSingleLoop(wv, dev: v, wantAudio: wantAudio, virtual: true) }
            catch { AppLog.warn("变焦", "虚拟多摄像头配置失败，退回单镜头：\(error)"); backVirtual = false }
        }
        backVirtual = false
        let uwDev = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
        hasUltraWide = uwDev != nil
        hasTele = AVCaptureDevice.default(.builtInTelephotoCamera, for: .video, position: .back) != nil
        if hasTele { teleRatio = Self.teleOverride() ?? Self.computeTeleRatio() }
        if Self.uwOff() { hasUltraWide = false }
        var w = want
        if (w.ultraWide && !hasUltraWide) || useFront { w.ultraWide = false }
        if (w.tele && !hasTele) || useFront { w.tele = false }
        if w.tele { w.ultraWide = false }
        let backType: AVCaptureDevice.DeviceType = w.tele ? .builtInTelephotoCamera : (w.ultraWide ? .builtInUltraWideCamera : .builtInWideAngleCamera)
        let backDev = AVCaptureDevice.default(backType, for: .video, position: .back)
        let frontDev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        backDevice = backDev; frontDevice = frontDev
        guard let dev = useFront ? frontDev : backDev else { throw DualError.unsupported(useFront ? "没有找到前置摄像头" : "没有找到后置摄像头") }
        return try configureSingleLoop(w, dev: dev, wantAudio: wantAudio, virtual: false)
    }

    private func configureSingleLoop(_ w: DualSpec, dev: AVCaptureDevice, wantAudio: Bool, virtual: Bool) throws -> String {
        var resList = [w.res]
        for r in [2160, 1080, 720] where r < w.res { resList.append(r) }
        var lastWhy = "摄像头没有可用的规格"
        for r in resList {
            var fpsList = [w.fps]
            if w.fps > 30 { fpsList.append(30) }
            if w.fps >= 30 { fpsList.append(24) }
            for f in fpsList {
                var s = w; s.res = r; s.fps = f
                if session is AVCaptureMultiCamSession { if session.isRunning { session.stopRunning() }; session = AVCaptureSession() }
                resetSession()
                do {
                    do {
                        try buildSingle(device: dev, spec: s, wantAudio: wantAudio)
                    } catch where s.dolby && dolbyActive {
                        // A 10-bit sensor format alone does not guarantee a matching data output.
                        resetSession()
                        var fallback = s
                        fallback.dolby = false
                        try buildSingle(device: dev, spec: fallback, wantAudio: wantAudio)
                    }
                    spec = s
                    backZoom = 1; frontZoom = 1
                    if s.ultraWide { backZoom = 0.5 }
                    if s.tele { backZoom = teleRatio }
                    if virtual { applyZoom(back: true) }          // 虚拟镜头默认是超广角视野，要先拨到 1×
                    let noDolby = w.dolby && !dolbyActive ? "当前镜头或规格不支持杜比视界，按普通视频录制" : ""
                    if s == w { return noDolby }
                    var parts: [String] = []
                    if s.res != w.res { parts.append("分辨率 \(w.res == 2160 ? "4K" : "\(w.res)p") → \(s.res == 2160 ? "4K" : "\(s.res)p")") }
                    if s.fps != w.fps { parts.append("帧率 \(w.fps) → \(s.fps)") }
                    if !noDolby.isEmpty { parts.append(noDolby) }
                    return "这颗摄像头不支持所选规格，已自动调整：" + parts.joined(separator: "，")
                } catch let e as DualError { lastWhy = e.message }
            }
        }
        throw DualError.unsupported(lastWhy)
    }

    private func buildSingle(device: AVCaptureDevice, spec s: DualSpec, wantAudio: Bool) throws {
        hdrWanted = s.hdr
        var chosen = s.dolby ? pickFormat(device, bound: s.bound, fps: s.fps, full: s.full, multi: false, dolby: true) : nil
        dolbyActive = chosen != nil
        if chosen == nil { chosen = pickFormat(device, bound: s.bound, fps: s.fps, full: s.full, multi: false) }
        guard let fmt = chosen else {
            throw DualError.unsupported("这颗摄像头没有 \(s.label) 的规格")
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .inputPriority
        session.automaticallyConfiguresCaptureDeviceForWideColor = !dolbyActive
        let input: AVCaptureDeviceInput
        do { input = try AVCaptureDeviceInput(device: device) } catch { throw DualError.failed("无法打开摄像头：\(error.localizedDescription)") }
        guard session.canAddInput(input) else { throw DualError.unsupported("系统不允许添加这颗摄像头") }
        session.addInput(input)
        try setFormat(device, fmt, fps: s.fps)
        actualBackFps = s.fps; actualFrontFps = s.fps
        let pixels = dolbyActive ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
        backOut.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(backOut) else { throw DualError.failed("无法添加视频输出") }
        session.addOutput(backOut)
        if dolbyActive && !backOut.availableVideoPixelFormatTypes.contains(pixels) {
            throw DualError.unsupported("当前输出不支持 10 位 HLG")
        }
        backOut.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: pixels]
        backOut.setSampleBufferDelegate(self, queue: dataQueue)
        if let c = backOut.connection(with: .video) {
            c.videoOrientation = .portrait
            if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = false }
        }
        if wantAudio, let mic = AVCaptureDevice.default(for: .audio), let micIn = try? AVCaptureDeviceInput(device: mic), session.canAddInput(micIn) {
            session.addInput(micIn)
            if session.canAddOutput(audioOut) {
                session.addOutput(audioOut)
                audioOut.setSampleBufferDelegate(self, queue: audioQueue)
                hasAudio = true
            }
        }
        sizeCanvas(dim: CMVideoFormatDescriptionGetDimensions(fmt.formatDescription), spec: s)
        info = "\(singleFront ? "前置" : "后置") \(CMVideoFormatDescriptionGetDimensions(fmt.formatDescription).width)×\(CMVideoFormatDescriptionGetDimensions(fmt.formatDescription).height)@\(s.fps)"
    }

    private static func virtualBackDevice() -> AVCaptureDevice? {
        for t in [AVCaptureDevice.DeviceType.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera] {
            if let d = AVCaptureDevice.default(t, for: .video, position: .back) { return d }
        }
        return nil
    }

    private static func computeTeleRatioOptional() -> CGFloat? {
        guard let w = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let t = AVCaptureDevice.default(.builtInTelephotoCamera, for: .video, position: .back) else { return nil }
        let fw = Double(w.activeFormat.videoFieldOfView) * .pi / 360, ft = Double(t.activeFormat.videoFieldOfView) * .pi / 360
        guard ft > 0.01 else { return nil }
        let r = tan(fw) / tan(ft)
        return CGFloat(max(2, (r * 2).rounded() / 2))
    }
    /// 设置「长焦镜头倍数」：auto = 按视场角自动算；否则用设置的数
    private static func teleOverride() -> CGFloat? {
        let v = DualSettings.shared.teleScale
        return v == "auto" ? nil : Double(v).map { CGFloat($0) }
    }
    /// 设置「超广角倍数」= 关闭 0.5×
    /// 设置「超广角倍数」开启 0.6× 时，转盘最小倍数是 0.6（用超广角裁出来）
    private static func uwMin() -> CGFloat { Double(DualSettings.shared.uwScale).map { CGFloat($0) } ?? 0.5 }
    private static func uwOff() -> Bool { DualSettings.shared.uwScale == "off" }

    private static func computeTeleRatio() -> CGFloat { computeTeleRatioOptional() ?? 3 }

    private static func lensWorksWithFront(_ type: AVCaptureDevice.DeviceType) -> Bool {
        guard let uw = AVCaptureDevice.default(type, for: .video, position: .back),
              let fr = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else { return false }
        let ds = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera],
                                                  mediaType: .video, position: .unspecified)
        return ds.supportedMultiCamDeviceSets.contains { $0.contains(uw) && $0.contains(fr) }
    }

    private func resetSession() {
        stabilizationObservers.removeAll()
        pressureObs.removeAll()
        throttled = false
        pinned.removeAll()
        if dual && !(session is AVCaptureMultiCamSession) {
            if session.isRunning { session.stopRunning() }
            session = AVCaptureMultiCamSession()
        }
        session.beginConfiguration()
        for c in session.connections { session.removeConnection(c) }
        for o in session.outputs { session.removeOutput(o) }
        for i in session.inputs { session.removeInput(i) }
        session.commitConfiguration()
        backOut = AVCaptureVideoDataOutput(); frontOut = AVCaptureVideoDataOutput(); audioOut = AVCaptureAudioDataOutput()
        hasAudio = false
    }

    /// 在设备所有「支持同时工作」的规格里，挑最合适的一个。
    /// 片门全开偏好 4:3（整块传感器），否则偏好 16:9；长边不超过 bound；必须支持目标帧率。
    private func pickFormat(_ d: AVCaptureDevice, bound: Int32, fps: Int, full: Bool, multi: Bool = true, dolby: Bool = false) -> AVCaptureDevice.Format? {
        var best: AVCaptureDevice.Format?
        var bestScore = -1
        for f in d.formats where !multi || f.isMultiCamSupported {
            let dim = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            guard dim.width <= bound else { continue }
            if dolby {
                guard CMFormatDescriptionGetMediaSubType(f.formatDescription) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                      f.supportedColorSpaces.contains(.HLG_BT2020) else { continue }
            }
            guard f.videoSupportedFrameRateRanges.contains(where: { $0.maxFrameRate >= Double(fps) && $0.minFrameRate <= Double(fps) }) else { continue }
            let ar = Double(dim.width) / Double(dim.height)
            let is169 = abs(ar - 16.0 / 9.0) < 0.02, is43 = abs(ar - 4.0 / 3.0) < 0.02
            let pref = full ? is43 : is169
            // 同样尺寸时，开着 HDR 就优先支持视频 HDR 的规格
            let score = (Int(dim.width) + (pref ? 1_000_000 : 0)) * 2 + (hdrWanted && f.isVideoHDRSupported ? 1 : 0)
            if score > bestScore { bestScore = score; best = f }
        }
        return best
    }

    // 只在 sessionQueue 上读写。交出硬件后，旧会话的错误和延迟任务不能抢回相机。
    private var wantsRunning = false
    private var lastRecovery = -Double.infinity
    private var sessionGeneration = 0
    private var focusGeneration = 0

    /// 每颗摄像头最后一次由本引擎设定的规格（只在 sessionQueue 上读写）
    private var pinned: [String: (format: AVCaptureDevice.Format, fps: Int)] = [:]

    /// 专业模式、360° 全景会用同一颗摄像头，并改掉它的规格和手动参数。本引擎用 .inputPriority，
    /// 会话重新启动时系统不会替我们改回来：专业模式的 .photo 预设留下 1200 万像素规格，取景逐帧合成就会很卡。
    private func restoreDevices() {
        let used = session.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device }.filter { $0.hasMediaType(.video) }
        guard !used.isEmpty else { return }
        session.beginConfiguration()
        for d in used {
            if let want = pinned[d.uniqueID] {
                let fps = throttled && want.fps > 30 && supportsThirty(want.format) ? 30 : want.fps
                let t = CMTime(value: 1, timescale: CMTimeScale(fps))
                if d.activeFormat != want.format || d.activeVideoMinFrameDuration != t || d.activeVideoMaxFrameDuration != t {
                    AppLog.info("相机", "恢复取景规格 \(fps) 帧")
                    do { try setFormat(d, want.format, fps: fps, remember: false) }
                    catch { AppLog.warn("相机", "恢复取景规格失败：\(error.localizedDescription)") }
                }
            }
            guard (try? d.lockForConfiguration()) != nil else { continue }
            let center = CGPoint(x: 0.5, y: 0.5)
            if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = center }
            if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = center }
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            d.setExposureTargetBias(0, completionHandler: nil)
            if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
            if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
            d.unlockForConfiguration()
        }
        session.commitConfiguration()
        for device in used { applyZoom(back: device.position == .back) }
    }

    /// 双摄开起来后看一眼前置画面，把实际规格和画面情况记进故障日记。
    /// 整幅几乎是同一个颜色时提示用户：多半是镜头被挡住（手指透光呈暗红色），也可能是前置没有正常出图。
    private func checkFrontPicture() {
        guard let multi = session as? AVCaptureMultiCamSession else { return }
        let generation = sessionGeneration
        let cost = multi.hardwareCost
        let spec = info
        sessionQueue.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self, self.sessionGeneration == generation, self.session.isRunning,
                  !self.session.isInterrupted else { return }
            self.lock.lock(); let f = self.lastFront; self.lock.unlock()
            guard let front = f else {
                AppLog.warn("双摄", "\(spec)，负载 \(cost)，前置没有画面")
                DispatchQueue.main.async { self.onPressure?("前置摄像头没有出图，请关闭双摄后重试；仍然如此请导出故障日记") }
                return
            }
            guard let (mean, spread) = Self.lumaSpread(front) else {
                AppLog.warn("双摄", "前置帧不可读取，跳过亮度检测")
                return
            }
            AppLog.info("双摄", "\(spec)，负载 \(cost)，前置亮度 \(Int(mean))，起伏 \(Int(spread))")
            if spread < 6 {
                DispatchQueue.main.async { self.onPressure?("前置画面几乎是单一颜色，请检查前摄是否被手指、贴膜或手机壳挡住") }
            }
        }
    }

    /// BGRA 画面抽样 16×16 点：亮度平均值和标准差
    private static func lumaSpread(_ pb: CVPixelBuffer) -> (Double, Double)? {
        guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(pb, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
        guard w > 0, h > 0, row >= w * 4, let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        var values = [Double]()
        for j in 0..<16 {
            for i in 0..<16 {
                let p = base.advanced(by: (h * (2 * j + 1) / 32) * row + (w * (2 * i + 1) / 32) * 4).assumingMemoryBound(to: UInt8.self)
                values.append(0.114 * Double(p[0]) + 0.587 * Double(p[1]) + 0.299 * Double(p[2]))
            }
        }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        return (mean, variance.squareRoot())
    }

    private func setFormat(_ d: AVCaptureDevice, _ f: AVCaptureDevice.Format, fps: Int, remember: Bool = true) throws {
        try d.lockForConfiguration()
        defer { d.unlockForConfiguration() }
        d.activeFormat = f
        if d.isGeometricDistortionCorrectionSupported { d.isGeometricDistortionCorrectionEnabled = true }
        let t = CMTime(value: 1, timescale: CMTimeScale(fps))
        d.activeVideoMinFrameDuration = t
        d.activeVideoMaxFrameDuration = t
        if dolbyActive, f.supportedColorSpaces.contains(.HLG_BT2020) {
            d.activeColorSpace = .HLG_BT2020
        } else if d.activeColorSpace == .HLG_BT2020, f.supportedColorSpaces.contains(.sRGB) {
            d.activeColorSpace = .sRGB
        }
        if !dolbyActive, f.isVideoHDRSupported {
            d.automaticallyAdjustsVideoHDREnabled = false
            d.isVideoHDREnabled = hdrWanted
        }
        if remember { pinned[d.uniqueID] = (f, fps) }
    }

    private func build(back: AVCaptureDevice, front: AVCaptureDevice, spec s: DualSpec, wantAudio: Bool) throws {
        hdrWanted = s.hdr; dolbyActive = false
        guard let bf = pickFormat(back, bound: s.bound, fps: s.fps, full: s.full) else {
            throw DualError.unsupported("后置摄像头没有 \(s.label) 的「同时工作」规格")
        }
        // 前置：先按同样帧率找，没有就逐级降（前置往往到不了 60）
        var ffps = s.fps
        var ffOpt = pickFormat(front, bound: s.bound, fps: ffps, full: s.full)
        for f in [30, 24] where ffOpt == nil && f < s.fps { ffps = f; ffOpt = pickFormat(front, bound: s.bound, fps: f, full: s.full) }
        guard let ff = ffOpt else { throw DualError.unsupported("前置摄像头没有可用的「同时工作」规格") }
        try setFormat(back, bf, fps: s.fps); try setFormat(front, ff, fps: ffps)
        actualBackFps = s.fps; actualFrontFps = ffps

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        let backIn: AVCaptureDeviceInput, frontIn: AVCaptureDeviceInput
        do { backIn = try AVCaptureDeviceInput(device: back); frontIn = try AVCaptureDeviceInput(device: front) }
        catch { throw DualError.failed("无法打开摄像头：\(error.localizedDescription)") }
        for i in [backIn, frontIn] {
            guard session.canAddInput(i) else { throw DualError.unsupported("系统不允许同时添加这两颗摄像头") }
            session.addInputWithNoConnections(i)
        }
        guard let bPort = backIn.ports(for: .video, sourceDeviceType: back.deviceType, sourceDevicePosition: back.position).first,
              let fPort = frontIn.ports(for: .video, sourceDeviceType: front.deviceType, sourceDevicePosition: front.position).first else {
            throw DualError.failed("找不到摄像头的视频端口")
        }
        let settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        for (out, port) in [(backOut, bPort), (frontOut, fPort)] {
            out.videoSettings = settings
            out.alwaysDiscardsLateVideoFrames = true
            guard session.canAddOutput(out) else { throw DualError.failed("无法添加视频输出") }
            session.addOutputWithNoConnections(out)
            out.setSampleBufferDelegate(self, queue: out === frontOut ? frontQueue : dataQueue)
            let c = AVCaptureConnection(inputPorts: [port], output: out)
            guard session.canAddConnection(c) else { throw DualError.failed("无法连接视频输出") }
            session.addConnection(c)
            c.videoOrientation = .portrait
            if c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = false }
        }
        // 麦克风（可选：没有权限就只录画面）
        if wantAudio, let mic = AVCaptureDevice.default(for: .audio), let micIn = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(micIn) {
            session.addInputWithNoConnections(micIn)
            let port = micIn.ports(for: .audio, sourceDeviceType: mic.deviceType, sourceDevicePosition: back.position).first
                ?? micIn.ports.first(where: { $0.mediaType == .audio })
            if let port = port, session.canAddOutput(audioOut) {
                session.addOutputWithNoConnections(audioOut)
                audioOut.setSampleBufferDelegate(self, queue: audioQueue)
                let ac = AVCaptureConnection(inputPorts: [port], output: audioOut)
                if session.canAddConnection(ac) { session.addConnection(ac); hasAudio = true }
            }
        }
        sizeCanvas(dim: CMVideoFormatDescriptionGetDimensions(bf.formatDescription), spec: s)
        let dim = CMVideoFormatDescriptionGetDimensions(bf.formatDescription)
        let fdim = CMVideoFormatDescriptionGetDimensions(ff.formatDescription)
        info = "后置 \(dim.width)×\(dim.height)@\(s.fps)  前置 \(fdim.width)×\(fdim.height)@\(ffps)"
    }

    /// 成品尺寸：在「摄像头规格竖过来」的画面里，取出和取景框同比例的最大矩形，长边不超过档位（720→1280，1080→1920，4K→3840）
    private func sizeCanvas(dim: CMVideoDimensions, spec s: DualSpec) {
        let sw = CGFloat(dim.height), sh = CGFloat(dim.width)
        let asp = s.full ? CGFloat(dim.height) / CGFloat(dim.width) : max(0.4, min(1, s.aspect))
        var cw: CGFloat, ch: CGFloat
        if asp <= sw / sh { ch = sh; cw = sh * asp } else { cw = sw; ch = sw / asp }
        let cap: CGFloat = s.res == 720 ? 1280 : (s.res == 1080 ? 1920 : 3840)
        let k = min(1, cap / max(cw, ch)); cw *= k; ch *= k
        canvas = CGSize(width: (cw / 2).rounded() * 2, height: (ch / 2).rounded() * 2)
        let pk = min(1, 1080 / max(canvas.width, canvas.height))
        pvSize = CGSize(width: ((canvas.width * pk) / 2).rounded() * 2, height: ((canvas.height * pk) / 2).rounded() * 2)
        let lk = min(1, CGFloat(StudioProfile.current.edge) / max(canvas.width, canvas.height))
        liveSize = CGSize(width: ((canvas.width * lk) / 2).rounded() * 2, height: ((canvas.height * lk) / 2).rounded() * 2)
        pvPool = makePool(pvSize); livePool = makePool(liveSize)
    }

    private func makePool(_ size: CGSize) -> CVPixelBufferPool? {
        var pool: CVPixelBufferPool?
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
        return pool
    }

    // MARK: - 变焦（等效倍数：后置 1× = 广角，0.5× = 超广角）

    func zoomRange(back: Bool) -> (CGFloat, CGFloat) {
        if back, backVirtual, let d = backDevice {
            let lo = max(0.5, d.minAvailableVideoZoomFactor / virtualWideAt)
            // 上限按设置的「变焦倍率扩充」（最低 30）。硬件到顶后的部分用软件裁剪放大（见 digitalCrop）
            let hi = CGFloat(max(30, DualSettings.shared.zoomRange))
            return (hasUltraWide ? max(lo, Self.uwMin()) : 1, max(1, hi))
        }
        if back {
            let hi = CGFloat(max(30, DualSettings.shared.zoomRange))
            return (hasUltraWide ? Self.uwMin() : 1, max(1, hi))
        }
        let hi = min(10, frontDevice?.activeFormat.videoMaxZoomFactor ?? 1)
        return (1, max(1, hi))
    }

    func currentZoom(back: Bool) -> CGFloat { back ? backZoom : frontZoom }

    /// 虚拟多摄的手势已由转盘限幅。按采集节拍提交，主线程无需每帧等待设备锁。
    /// 回退到单颗物理镜头时，仍由界面在松手后判断是否重配。
    func setZoom(back: Bool, _ ez: CGFloat, animated: Bool = false) {
        guard ez.isFinite else { return }
        if animated, back, backVirtual, hasUltraWide {
            backRequests.follow(ez)
            return
        }
        let (lo, hi) = zoomRange(back: back)
        let v = min(hi, max(lo, ez))
        let requests = back ? backRequests : frontRequests
        requests.send(v, on: sessionQueue) { [weak self] value in
            self?.applyZoom(back: back, value: value)
        }
    }

    @discardableResult
    private func applyZoom(back: Bool, value: CGFloat? = nil, paced: Bool = false) -> Bool {
        guard let d = back ? backDevice : frontDevice else { return false }
        let ez = value ?? currentZoom(back: back)
        let unit: CGFloat
        if !back { unit = 1 }
        else if backVirtual { unit = virtualWideAt }
        else if d.deviceType == .builtInUltraWideCamera { unit = 2 }
        else if d.deviceType == .builtInTelephotoCamera { unit = 1 / max(1,teleRatio) }
        else { unit = 1 }
        let threshold = back ? CGFloat(Double(DualSettings.shared.zoomFrame) ?? 10) : 1000
        do {
            try d.lockForConfiguration()
            defer { d.unlockForConfiguration() }
            let upper = min(d.activeFormat.videoMaxZoomFactor, d.maxAvailableVideoZoomFactor)
            let lower = d.minAvailableVideoZoomFactor
            guard upper >= lower, ez.isFinite else { return false }
            let plan = ZoomFraming(zoom:ez,hardwarePerUnit:unit,threshold:threshold,
                                   minimum:lower,maximum:upper)
            let current = d.videoZoomFactor
            var next = plan.hardware
            if paced, backVirtual, unit > 1 {
                let step = WideZoom.next(current: current / unit, target: next / unit, fps: actualBackFps)
                next = min(upper, max(lower, step * unit))
            }
            if abs(current - next) > 0.00001 { d.videoZoomFactor = next }
            let again = abs(next - plan.hardware) > 0.00001
            if back {
                lock.lock()
                digitalFactor = again ? 1 : plan.crop
                overviewActive = !again && plan.overview
                lock.unlock()
            }
            return again
        } catch { return paced }
    }

    /// 硬件变焦到顶后，剩下的倍数由这里补上（后置画面中心裁剪再放大回原尺寸）。1 = 不裁剪
    private var digitalFactor: CGFloat = 1
    private var overviewActive = false
    private var overviewTime: CFTimeInterval = 0
    private let overviewQueue = DispatchQueue(label:"lucida.cam.overview",qos:.utility)
    private var overviewBusy = false
    var onOverview: ((CGImage, CGFloat) -> Void)?
    var backDigital: CGFloat { lock.lock(); defer { lock.unlock() }; return digitalFactor }

    private func sendOverview(_ buffer: CVPixelBuffer) {
        let now = CACurrentMediaTime()
        guard now - overviewTime >= 1.0 / 15, layout.backIsMain, !singleFront else { return }
        lock.lock()
        guard overviewActive, !overviewBusy, let receive = onOverview else { lock.unlock(); return }
        let factor = digitalFactor
        overviewBusy = true
        lock.unlock()
        overviewTime = now
        // 只借一帧，主线程忙时不再排队。不要在录像和取景共用的数据队列做缩略图渲染。
        overviewQueue.async { [weak self] in
            guard let self = self else { return }
            let img = CIImage(cvPixelBuffer:buffer)
            let scale = min(1, 360 / max(img.extent.width, img.extent.height))
            let thumb = img.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
            let frame = self.ci.createCGImage(thumb,from:thumb.extent)
            DispatchQueue.main.async {
                self.lock.lock()
                self.overviewBusy = false
                let active = self.overviewActive
                self.lock.unlock()
                if active, let frame = frame { receive(frame,factor) }
            }
        }
    }

    private func digitalCrop(_ img: CIImage, _ f: CGFloat) -> CIImage {
        guard f > 1.0001 else { return img }
        let e = img.extent
        let r = CGRect(x: e.midX - e.width / (2 * f), y: e.midY - e.height / (2 * f), width: e.width / f, height: e.height / f)
        let t = CGAffineTransform(translationX: -r.minX, y: -r.minY)
            .concatenating(CGAffineTransform(scaleX: f, y: f))
            .concatenating(CGAffineTransform(translationX: e.minX, y: e.minY))
        return img.cropped(to: r).transformed(by: t)
    }

    /// 当前后置镜头能不能表达这个倍数；不能就说明需要换镜头
    func needsLensSwitch(forBackZoom ez: CGFloat) -> Bool {
        guard !backVirtual else { return false }               // 虚拟镜头由系统自己无缝切
        return lensFor(ez) != currentLens
    }

    /// 0 = 超广角，1 = 广角，2 = 长焦。留 0.03 的余量：点「1×」时弹簧停在 0.998 也算 1×（以前就是因为这个没切回主摄）
    func lensFor(_ ez: CGFloat) -> Int {
        if hasUltraWide && ez < 0.97 { return 0 }
        if hasTele && ez >= teleRatio - 0.03 { return 2 }
        return 1
    }

    private var currentLens: Int {
        switch backDevice?.deviceType {
        case .some(.builtInUltraWideCamera): return 0
        case .some(.builtInTelephotoCamera): return 2
        default: return 1
        }
    }

    // MARK: - 重配（设置里改了规格 / 切换镜头）

    /// 停掉会话 → 按新规格重配 → 重新开始。完成时回到主线程：
    /// (说明文字, 错误)。出错时已退回原来的规格。
    func reconfigure(_ want: DualSpec, targetBackZoom: CGFloat? = nil, revert: (() -> Void)? = nil, completion: @escaping (String, String?) -> Void) {
        sessionQueue.async {
            let old = self.spec
            self.pauseCapture()
            // 物理镜头回退路径：只清待显示帧，保持上一帧直至新相机有图。
            self.previewLayer.flush()
            let keepBack = self.backZoom, keepFront = self.frontZoom
            do {
                let note = try self.configure(want, wantAudio: self.wantAudioSaved)
                // 首帧之前就配置目标视场，避免短暂露出新镜头的默认倍率。
                if let target = targetBackZoom {
                    self.backZoom = target
                    self.frontZoom = keepFront
                } else if self.spec.ultraWide == old.ultraWide && self.spec.tele == old.tele {
                    self.backZoom = keepBack
                    self.frontZoom = keepFront
                }
                self.applyZoom(back:true)
                self.applyZoom(back:false)
                self.session.startRunning(); self.applyStabilization()
                self.checkFrontPicture()
                DispatchQueue.main.async { completion(note, nil) }
            } catch {
                let msg = (error as? DualError)?.message ?? error.localizedDescription
                revert?()          // 换模式（单摄 ⇄ 双摄）失败：先把模式改回去，再按原规格重配
                _ = try? self.configure(old, wantAudio: self.wantAudioSaved)
                self.backZoom = keepBack; self.frontZoom = keepFront
                self.applyZoom(back:true); self.applyZoom(back:false)
                self.session.startRunning(); self.applyStabilization()
                self.checkFrontPicture()
                DispatchQueue.main.async { completion("", msg) }
            }
        }
    }

    /// Both lenses use backOut in single-camera mode. Ask the device feeding this
    /// connection, without lowering the frame rate or changing the active format.
    enum MotionChange { case keep, reset, set(Bool) }
    func applyStabilization(change: MotionChange = .keep, report: ((String) -> Void)? = nil) {
        sessionQueue.async {
            self.stabilizationObservers.removeAll()
            switch change {
            case .keep: break
            case .reset: self.quickMotion = nil
            case .set(let enabled): self.quickMotion = enabled
            }
            let preference = self.stabilizationPreference
            let outputs = self.dual ? [self.backOut, self.frontOut] : [self.backOut]
            for output in outputs {
                guard let connection = output.connection(with: .video),
                      let input = connection.inputPorts.first?.input as? AVCaptureDeviceInput else { continue }
                if connection.isVideoStabilizationSupported {
                    let format = input.device.activeFormat
                    let level = preference.choose { candidate in
                        guard let mode = candidate.systemMode else { return false }
                        return format.isVideoStabilizationModeSupported(mode)
                    }
                    let mode = level.systemMode ?? .off
                    if connection.preferredVideoStabilizationMode != mode {
                        connection.preferredVideoStabilizationMode = mode
                    }
                }
                // The active setting can change after a lens switch or warm-up.
                if report != nil || preference == .motion {
                    let watcher = connection.observe(\.activeVideoStabilizationMode, options: [.new]) { [weak self] _, _ in
                        self?.sessionQueue.async { [weak self] in self?.reportStabilization(report) }
                    }
                    self.stabilizationObservers.append(watcher)
                }
            }
            self.reportStabilization(report)
        }
    }

    private func reportStabilization(_ notify: ((String) -> Void)?, afterWarmup: Bool = false) {
        motionReportGeneration &+= 1
        let generation = motionReportGeneration
        let preference = stabilizationPreference
        var available = false, waiting = false
        let outputs = dual ? [backOut, frontOut] : [backOut]
        var lines = [String]()
        for output in outputs {
            guard let connection = output.connection(with: .video),
                  let input = connection.inputPorts.first?.input as? AVCaptureDeviceInput else { continue }
            let lens = input.device.position == .front ? "前置" : "后置"
            let actual = connection.activeVideoStabilizationMode
            if connection.isVideoStabilizationSupported && connection.preferredVideoStabilizationMode != .off {
                if actual == .off { waiting = true } else { available = true }
            }
            let active = VideoStabilization.Level.actual(actual)
            let status = active.map(preference.status) ?? "系统防抖"
            lines.append(lens + " · " + status)
        }
        let message = session.isRunning && !lines.isEmpty ? lines.joined(separator: "\n") : "相机会话未就绪，暂时无法确认实际档位。"
        // Preferred is only a request. Allow the capture pipeline to settle,
        // then report the actual mode. A newer KVO event supersedes this probe.
        if preference == .motion && waiting && !available && !afterWarmup {
            sessionQueue.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self = self, generation == self.motionReportGeneration else { return }
                self.reportStabilization(notify, afterWarmup: true)
            }
            return
        }
        let supported = session.isRunning && available
        DispatchQueue.main.async { [weak self] in
            self?.onMotionState?(preference == .motion, supported, message)
            notify?(message)
        }
    }

    func start(recovering failedSession: AVCaptureSession? = nil) {
        sessionQueue.async {
            if let failed = failedSession {
                guard self.wantsRunning, failed === self.session, !self.session.isRunning else { return }
                let now = CACurrentMediaTime()
                guard now - self.lastRecovery > 2 else {
                    DispatchQueue.main.async { self.onPressure?("相机未能恢复，请关闭后重新打开") }
                    return
                }
                self.lastRecovery = now
                self.pauseCapture()
            } else { self.lastRecovery = -Double.infinity }
            self.wantsRunning = true
            if !self.session.isRunning {
                self.restoreDevices()
                self.session.startRunning()
                self.checkFrontPicture()
            }
            self.applyStabilization()
        }
    }

    private func pauseCapture() {
        sessionGeneration &+= 1
        focusGeneration &+= 1
        if session.isRunning { session.stopRunning() }
        // 等旧回调退场后再清空，避免回到拍照页拍到上次的前置小窗或实况片段。
        frontQueue.sync {}
        dataQueue.sync {
            flushLiveJobs()
            liveEnc?.shutdown()
            liveEnc = nil
            liveLastPTS = .invalid
            dragBase = nil
            lock.lock(); lastBack = nil; lastFront = nil; lock.unlock()
        }
    }

    func stop(completion: (() -> Void)? = nil) {
        sessionQueue.async {
            self.wantsRunning = false
            self.pauseCapture()
            if let done = completion { DispatchQueue.main.async(execute: done) }
        }
    }

    var hasBackTorch: Bool { backDevice?.hasTorch ?? false }

    /// 现在的环境暗不暗（自动闪光灯用）：自动曝光已经把感光度拉高 / 快门拖慢，说明光线不够
    func sceneIsDark(back: Bool) -> Bool {
        guard let d = back ? backDevice : frontDevice else { return false }
        let s = CMTimeGetSeconds(d.exposureDuration)
        return d.iso >= 640 || (s.isFinite && s >= 1.0 / 24.0)
    }

    func setTorch(_ on: Bool) {
        guard let d = backDevice, d.hasTorch else { return }
        guard d.isTorchModeSupported(on ? .on : .off), (try? d.lockForConfiguration()) != nil else { return }
        d.torchMode = on ? .on : .off
        d.unlockForConfiguration()
    }

    // MARK: - 对焦 / 曝光

    private func dev(_ back: Bool) -> AVCaptureDevice? { back ? backDevice : frontDevice }

    /// 主画面里某点（0…1，已按取景框裁切后的坐标）→ 该摄像头传感器的对焦点（横屏坐标）
    func devicePoint(back: Bool, nx: CGFloat, ny: CGFloat, rectAspect: CGFloat) -> CGPoint {
        var x = nx
        if !back && layout.mirrorFront { x = 1 - x }
        guard let d = dev(back) else { return CGPoint(x: 0.5, y: 0.5) }
        let dim = CMVideoFormatDescriptionGetDimensions(d.activeFormat.formatDescription)
        let sw = CGFloat(dim.height), sh = CGFloat(dim.width)          // 竖屏后的源尺寸
        let srcA = sw / sh
        var vw: CGFloat = 1, vh: CGFloat = 1
        if rectAspect > srcA { vh = srcA / rectAspect } else { vw = rectAspect / srcA }
        let sx = 0.5 + (x - 0.5) * vw, sy = 0.5 + (ny - 0.5) * vh
        return CGPoint(x: min(1, max(0, sy)), y: min(1, max(0, 1 - sx)))
    }

    /// 对焦 + 测光到某点；lock = true 时锁定对焦和曝光
    func focus(back: Bool, at p: CGPoint, lock: Bool) {
        sessionQueue.async {
            guard self.wantsRunning, let d = self.dev(back) else { return }
            self.focusGeneration &+= 1
            let generation = self.focusGeneration
            do {
                try d.lockForConfiguration()
                if d.isFocusPointOfInterestSupported {
                    d.focusPointOfInterest = p
                    if d.isFocusModeSupported(lock ? .autoFocus : .continuousAutoFocus) { d.focusMode = lock ? .autoFocus : .continuousAutoFocus }
                }
                if d.isExposurePointOfInterestSupported {
                    d.exposurePointOfInterest = p
                    if d.isExposureModeSupported(lock ? .autoExpose : .continuousAutoExposure) { d.exposureMode = lock ? .autoExpose : .continuousAutoExposure }
                }
                d.unlockForConfiguration()
                if lock {
                    // 对完焦、测完光后再锁定
                    self.sessionQueue.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                        guard let self = self, self.focusGeneration == generation, self.session.isRunning,
                              (try? d.lockForConfiguration()) != nil else { return }
                        if d.isFocusModeSupported(.locked) { d.focusMode = .locked }
                        if d.isExposureModeSupported(.locked) { d.exposureMode = .locked }
                        d.unlockForConfiguration()
                    }
                }
            } catch {}
        }
    }

    func resetFocus(back: Bool) {
        sessionQueue.async {
            self.focusGeneration &+= 1
            guard self.wantsRunning, let d = self.dev(back), (try? d.lockForConfiguration()) != nil else { return }
            if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            d.setExposureTargetBias(0, completionHandler: nil)
            d.unlockForConfiguration()
        }
    }

    func biasRange(back: Bool) -> (Float, Float) {
        guard let d = dev(back) else { return (-2, 2) }
        return (max(-4, d.minExposureTargetBias), min(4, d.maxExposureTargetBias))
    }

    func setBias(back: Bool, _ v: Float) {
        sessionQueue.async {
            guard self.wantsRunning, v.isFinite, let d = self.dev(back), (try? d.lockForConfiguration()) != nil else { return }
            // 曝光已锁定时，先让它重新收敛一次再自动锁回，否则曝光补偿不生效
            if d.exposureMode == .locked, d.isExposureModeSupported(.autoExpose) { d.exposureMode = .autoExpose }
            d.setExposureTargetBias(max(d.minExposureTargetBias, min(d.maxExposureTargetBias, v)), completionHandler: nil)
            d.unlockForConfiguration()
        }
    }

    // MARK: - 过热 / 系统压力：自动降到 30 帧，保持流畅不卡死

    /// 系统压力或温度升高、已自动降帧时回调（主线程）
    var onPressure: ((String) -> Void)?
    private var pressureObs: [NSKeyValueObservation] = []
    private var thermalObs: NSObjectProtocol?
    private var throttled = false
    /// 满帧画面运行录制（设置里的开关）：开 = 不因发烫降帧、取景每一帧都渲染；关 = 发烫自动降到 30 帧，60 帧时取景隔帧刷新
    var fullRate = false

    private func watchPressure() {
        pressureObs.removeAll()
        for d in [backDevice, frontDevice].compactMap({ $0 }) {
            pressureObs.append(d.observe(\.systemPressureState, options: [.new]) { [weak self] dev, _ in
                let lv = dev.systemPressureState.level
                if lv == .serious || lv == .critical || lv == .shutdown { self?.throttle("系统压力升高") }
            })
        }
        if thermalObs == nil {
            thermalObs = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { [weak self] _ in
                let t = ProcessInfo.processInfo.thermalState
                if t == .serious || t == .critical { self?.throttle("手机温度升高") }
            }
        }
        throttled = false
    }

    private func supportsThirty(_ format: AVCaptureDevice.Format) -> Bool {
        format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }
    }

    private func throttle(_ why: String) {
        sessionQueue.async {
            guard self.wantsRunning, self.session.isRunning, !self.fullRate, !self.throttled,
                  self.actualBackFps > 30, self.session is AVCaptureMultiCamSession else { return }
            let t = CMTime(value: 1, timescale: 30)
            for d in [self.backDevice, self.frontDevice].compactMap({ $0 }) {
                guard self.supportsThirty(d.activeFormat), (try? d.lockForConfiguration()) != nil else { continue }
                if d.activeVideoMaxFrameDuration < t { d.activeVideoMaxFrameDuration = t }
                if d.activeVideoMinFrameDuration < t { d.activeVideoMinFrameDuration = t }
                if d.position == .back { self.throttled = true }
                d.unlockForConfiguration()
            }
            guard self.throttled else { return }
            self.dataQueue.sync { self.actualBackFps = 30 }
            DispatchQueue.main.async { self.onPressure?("\(why)，已自动降到 30 帧，防止掉帧卡住") }
        }
    }

    // MARK: - 采集回调

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOut { appendAudio(sampleBuffer); return }
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if output === frontOut {
            lock.lock(); lastFront = pb; frontSeq &+= 1; lock.unlock()
            return
        }
        guard output === backOut else { return }
        // One request per new capture. Never wait on the camera lock from this queue.
        let zooming = backRequests.frame(on: sessionQueue) { [weak self] value in
            self?.applyZoom(back: true, value: value, paced: true) ?? false
        }
        lock.lock(); lastBack = pb; let f = lastFront; let fSeq = frontSeq; lock.unlock()
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        sendOverview(pb)
        previewN += 1
        // 双摄高帧率仍跟随前摄节拍；单摄变焦期间以及已有录像成品帧时不再机械隔帧。
        let frontDriven = actualBackFps > 35 && actualFrontFps <= 35 && !fullRate
        var wantPv: Bool
        if fullRate || actualBackFps <= 35 || (!dual && zooming && actualBackFps <= 60) { wantPv = true }
        else if frontDriven { wantPv = fSeq != pvFrontSeq || previewN % 4 == 0 }
        else { wantPv = previewN % 2 == 0 }
        // 实况从采集帧独立取样，取景限帧不影响编码。
        var shown: CVPixelBuffer?
        appended = false
        if wantRecord || isRecording {
            if dolbyActive { recordDolby(sampleBuffer, frame: pb, pts: pts) }
            else { shown = recordFrame(pts, back: pb, front: f) }
        }
        if !dual, shown != nil { wantPv = true }
        // Never queue a backlog of preview frames behind a busy compositor. Keep
        // recording independently and allow display() to recover a failed layer.
        if !previewLayer.isReadyForMoreMediaData, previewLayer.status != .failed { wantPv = false }
        if wantPv {
            pvFrontSeq = fSeq
            if let s = shown { display(s, pts: pts) }
            else { shown = renderPreview(back: pb, front: f, pts: pts) }
        }
        meter.tick(pts.seconds,expected:actualBackFps,drew:wantPv && shown != nil,wrote:appended,encoder:liveEnabled ? liveEnc:nil,estimate:Double(canvas.width*canvas.height)*Double(actualBackFps)*0.1)
        if !wantRecord && !isRecording { collectLive(from:pb,front:f,pts:pts) }
    }

    // MARK: - 预览

    /// 最后一帧送去显示的合成画面（线程安全）；还没有画面时返回 nil
    func snapshotPreview() -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        return lastPreviewPB
    }

    /// 合成一帧取景画面（pvSize），送去显示，并把这张缓冲返回（实况从它缩小得到）
    @discardableResult
    private func renderPreview(back: CVPixelBuffer, front: CVPixelBuffer?, pts: CMTime) -> CVPixelBuffer? {
        guard let pool = pvPool else { return nil }
        lock.lock(); let dragging = dragOn; lock.unlock()
        if dragging, dual, layout.style == .pip, let f = front { return renderPreviewDrag(back: back, front: f, pts: pts) }
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let dst = out else { return nil }
        let img = compose(back: back, front: front, size: pvSize)
        (dolbyActive ? ciHDR : ci).render(img, to: dst, bounds: CGRect(origin: .zero, size: pvSize), colorSpace: rgb)
        display(dst, pts: pts)
        return dst
    }

    // MARK: - 小窗拖动高帧率重绘

    /// 界面开始 / 结束拖小窗时调用。拖动期间界面用 CADisplayLink 按 60 / 120 的节拍调 redrawForDrag()
    func setPipDragging(_ on: Bool) {
        lock.lock(); dragOn = on; lock.unlock()
        if !on { dataQueue.async { [weak self] in self?.dragBase = nil } }
    }

    /// 显示器节拍来一次：用最新一帧摄像头画面 + 最新的小窗位置重画一次取景。
    /// minGap：离上一次取景刷新不到这么久就不画（摄像头刚送来新画面时已经画过了）。上一次还没画完也直接跳过，不会堆积。
    func redrawForDrag(minGap: Double) {
        lock.lock()
        if !dragOn || dragBusy { lock.unlock(); return }
        dragBusy = true
        lock.unlock()
        dataQueue.async { [weak self] in
            guard let self = self else { return }
            defer { self.lock.lock(); self.dragBusy = false; self.lock.unlock() }
            guard CACurrentMediaTime() - self.lastPvTime >= minGap else { return }
            self.lock.lock(); let b = self.lastBack, f = self.lastFront; self.lock.unlock()
            guard let back = b, let front = f, self.dual, self.layout.style == .pip else { return }
            self.renderPreviewDrag(back: back, front: front, pts: self.lastPvPTS)
        }
    }

    /// 拖动中的取景：主画面（含调色）每来一帧新画面只算一次存进 dragBase，之后每次重画只是「底图 + 小窗」，开销很小
    @discardableResult
    private func renderPreviewDrag(back: CVPixelBuffer, front: CVPixelBuffer, pts: CMTime) -> CVPixelBuffer? {
        guard let pool = pvPool else { return nil }
        lock.lock(); let fs = frontSeq; lock.unlock()
        let okSize = dragBase.map { CVPixelBufferGetWidth($0) == Int(pvSize.width) && CVPixelBufferGetHeight($0) == Int(pvSize.height) } ?? false
        if !okSize || dragBaseN != previewN || dragBaseF != fs {
            var bo: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &bo) == kCVReturnSuccess, let nb = bo else { return nil }
            let m = composeMain(back: back, front: front, size: pvSize)
            ci.render(m, to: nb, bounds: CGRect(origin: .zero, size: pvSize), colorSpace: rgb)
            dragBase = nb; dragBaseN = previewN; dragBaseF = fs
        }
        guard let base = dragBase else { return nil }
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let dst = out else { return nil }
        let img = compose(back: back, front: front, size: pvSize, base: CIImage(cvPixelBuffer: base))
        ci.render(img, to: dst, bounds: CGRect(origin: .zero, size: pvSize), colorSpace: rgb)
        display(dst, pts: pts)
        return dst
    }

    /// 把一张已经画好的缓冲送进取景层（录像时直接用录像那一帧，不再另外合成一遍）
    private func display(_ dst: CVPixelBuffer, pts: CMTime) {
        lock.lock(); lastPreviewPB = dst; lock.unlock()   // 缓存最后一帧，开屏截图用
        var fd: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: dst, formatDescriptionOut: &fd)
        guard let fmt = fd else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: dst, formatDescription: fmt, sampleTiming: &timing, sampleBufferOut: &sb)
        guard let sample = sb else { return }
        lastPvTime = CACurrentMediaTime(); if pts.isValid { lastPvPTS = pts }
        if let arr = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(arr) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        if previewLayer.status == .failed { previewLayer.flush() }
        previewLayer.enqueue(sample)
    }

    // MARK: - 合成

    private var ovKey = ""
    private var maskImg: CIImage?
    private var ringImg: CIImage?

    /// 小窗的圆角遮罩（和边框）：只生成小窗那么大的一张，再平移到位置上
    private func overlays(_ rect: CGRect, _ size: CGSize, border: PipBorder, pipRadius: CGFloat) -> (CIImage, CIImage?) {
        let radius = rect.width * pipRadius, lw = max(2, size.width * 0.007)
        let key = "\(Int(rect.width))x\(Int(rect.height))r\(Int(radius))b\(border.rawValue)"
        if key != ovKey || maskImg == nil {
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
            let rs = CGSize(width: rect.width, height: rect.height)
            let rend = UIGraphicsImageRenderer(size: rs, format: fmt)
            let mask = rend.image { _ in
                UIColor.white.setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: rs), cornerRadius: radius).fill()
            }
            maskImg = CIImage(cgImage: mask.cgImage!)
            if border == .none { ringImg = nil } else {
                let ring = rend.image { _ in
                    let p = UIBezierPath(roundedRect: CGRect(origin: .zero, size: rs).insetBy(dx: lw / 2, dy: lw / 2), cornerRadius: radius - lw / 2)
                    p.lineWidth = lw
                    (border == .white ? UIColor(white: 1, alpha: 0.95) : UIColor(white: 0, alpha: 0.9)).setStroke()
                    p.stroke()
                }
                ringImg = CIImage(cgImage: ring.cgImage!)
            }
            ovKey = key
        }
        return (maskImg!, ringImg)
    }

    /// 把 img 等比铺满 r（r 以左上角为原点），多出的部分裁掉
    private func fill(_ img: CIImage, _ r: CGRect, _ H: CGFloat, mirror: Bool) -> CIImage {
        var im = img
        let e = im.extent
        if mirror { im = im.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: e.width + 2 * e.origin.x, ty: 0)) }
        let e2 = im.extent
        let k = max(r.width / e2.width, r.height / e2.height)
        let sw = e2.width * k, sh = e2.height * k
        let cy = H - r.midY
        let moved = im.transformed(by: CGAffineTransform(scaleX: k, y: k))
            .transformed(by: CGAffineTransform(translationX: r.midX - sw / 2 - e2.origin.x * k, y: cy - sh / 2 - e2.origin.y * k))
        return moved.cropped(to: CGRect(x: r.minX, y: H - r.maxY, width: r.width, height: r.height))
    }

    /// 画中画的「主画面层」：主摄像头画面铺满 + 调色（不含小窗）。拖动小窗时每帧只算一次，拿去当底图
    func composeMain(back: CVPixelBuffer, front: CVPixelBuffer, size: CGSize) -> CIImage {
        let L = layout, W = size.width, H = size.height
        let (mr, _) = L.rects(W, H)
        let mainIsBack = L.backIsMain
        let mainImg = mainIsBack ? digitalCrop(CIImage(cvPixelBuffer: back), backDigital) : CIImage(cvPixelBuffer: front)
        let g = mainIsBack ? gradeBack : gradeFront
        var m = fill(mainImg, mr, H, mirror: !mainIsBack && L.mirrorFront)
        if !g.isNeutral { m = g.apply(m) }
        let bg = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        return m.composited(over: bg).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// base：已经算好的主画面层（只在画中画时用）；不给就从头算
    func compose(back: CVPixelBuffer, front: CVPixelBuffer?, size: CGSize, base: CIImage? = nil, raw: Bool = false, includeStudio: Bool = true) -> CIImage {
        let L = layout, W = size.width, H = size.height
        let bk = digitalCrop(CIImage(cvPixelBuffer: back), backDigital)
        let ft = front.map { CIImage(cvPixelBuffer: $0) }
        let bg = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        var out: CIImage
        if let f = ft {
            let (mr, sr) = L.rects(W, H)
            let mainIsBack = L.backIsMain
            let mainImg = mainIsBack ? bk : f, secImg = mainIsBack ? f : bk
            let mainMirror = !mainIsBack && L.mirrorFront, secMirror = mainIsBack && L.mirrorFront
            let gMain = mainIsBack ? gradeBack : gradeFront, gSec = mainIsBack ? gradeFront : gradeBack
            if let b = base, L.style == .pip {
                out = b
            } else {
                var mainF = fill(mainImg, mr, H, mirror: mainMirror)
                if !raw && !gMain.isNeutral { mainF = gMain.apply(mainF) }
                out = mainF.composited(over: bg)
            }
            var sec = fill(secImg, sr, H, mirror: secMirror)
            if !raw && !gSec.isNeutral { sec = gSec.apply(sec) }
            switch L.style {
            case .split:
                out = sec.composited(over: out)
            case .pip:
                let (mask, ring) = overlays(sr, size, border: L.border, pipRadius: L.pipRadius)
                let place = CGAffineTransform(translationX: sr.minX, y: H - sr.maxY)
                let blended = sec.applyingFilter("CIBlendWithAlphaMask", parameters: [
                    kCIInputBackgroundImageKey: out, kCIInputMaskImageKey: mask.transformed(by: place)])
                out = ring.map { $0.transformed(by: place).composited(over: blended) } ?? blended
            }
        } else {
            let isFront = !dual && !L.backIsMain
            var one = fill(bk, CGRect(x: 0, y: 0, width: W, height: H), H, mirror: isFront && L.mirrorFront)
            let g1 = isFront ? gradeFront : gradeBack
            if !raw && !dolbyActive && !g1.isNeutral { one = g1.apply(one) }
            out = one.composited(over: bg)
        }
        let image = out.cropped(to: CGRect(origin: .zero, size: size))
        if raw || dolbyActive { return image }          // 杜比视界成片是摄像头原始画面，取景保持一致
        let baseColor = Cinema.process(image,name:Cinema.choice,amount:Cinema.amount,sharpen:Cinema.sharp)
        return includeStudio ? StudioColor.process(baseColor,StudioProfile.current) : baseColor
    }

    /// Keep the original per-lens palette in the preview. The editor applies its own look once.
    func palettePreview(_ completed:@escaping (UIImage?)->Void) {
        dataQueue.async {
            self.lock.lock()
            let b = self.lastBack, f = self.lastFront
            self.lock.unlock()
            let size = self.pvSize
            guard let back = b,size.width > 0,size.height > 0 else {
                DispatchQueue.main.async { completed(nil) }; return
            }
            let frame = self.compose(back:back,front:self.dual ? f:nil,size:size,includeStudio:false)
            let k = min(1,540/max(size.width,size.height))
            let small = frame.transformed(by:CGAffineTransform(scaleX:k,y:k))
            let cg = self.ci.createCGImage(small,from:small.extent.integral)
            DispatchQueue.main.async { completed(cg.map { UIImage(cgImage:$0) }) }
        }
    }

    private var hasMovieLook: Bool {
        let main = layout.backIsMain ? gradeBack : gradeFront
        let second = layout.backIsMain ? gradeFront : gradeBack
        return !StudioProfile.current.look.values.isEmpty || !main.isNeutral || (dual && !second.isNeutral)
            || Cinema.choice != Cinema.stock[0] || Cinema.sharp
    }

    private var recipe: CaptureRecipe? {
        guard !dolbyActive, hasMovieLook else { return nil }
        let main = layout.backIsMain ? gradeBack : gradeFront
        let second = layout.backIsMain ? gradeFront : gradeBack
        var snap = CaptureRecipe(main,secondary:dual ? second : nil)
        if dual {
            let r = layout.rects(canvas.width,canvas.height).second
            snap.inset = [r.minX/canvas.width,1-r.maxY/canvas.height,r.width/canvas.width,
                          r.height/canvas.height,layout.style == .pip ? layout.pipRadius : 0]
        }
        return snap
    }
    private var movieRecipe: CaptureRecipe?
    private var seriesActive = false
    func endSeries() { lock.lock(); seriesActive = false; lock.unlock() }
    func beginSeries(_ url:URL, done:@escaping(Int)->Void) {
        lock.lock(); seriesActive = true; _photoPending += 1; lock.unlock()
        let saveHDR = spec.hdr
        photoQueue.async {
            var winner: (CVPixelBuffer,CVPixelBuffer?)?
            var previous: CVPixelBuffer?
            var top = -1, count = 0
            for index in 0..<15 {
                self.lock.lock()
                let b = self.lastBack, f = self.lastFront, active = self.seriesActive
                self.lock.unlock()
                if index > 0 && !active { break }
                if let back = b, back !== previous {
                    previous = back
                    autoreleasepool {
                        let frame = CIImage(cvPixelBuffer:back)
                        let scale = 256/max(frame.extent.width,frame.extent.height)
                        let edges = frame.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
                            .applyingFilter("CIEdges",parameters:["inputIntensity":1.5])
                        let mean = edges.applyingFilter("CIAreaAverage",parameters:[kCIInputExtentKey:CIVector(cgRect:edges.extent)])
                        var pixel = [UInt8](repeating:0,count:4)
                        self.ciPhoto.render(mean,toBitmap:&pixel,rowBytes:4,bounds:CGRect(x:0,y:0,width:1,height:1),format:.RGBA8,colorSpace:self.rgb)
                        let score = Int(pixel[0])+2*Int(pixel[1])+Int(pixel[2])
                        if score > top { top = score; winner = (back,f) }
                        count += 1
                    }
                }
                Thread.sleep(forTimeInterval:0.085)
            }
            if let (b,f) = winner {
                let snap = self.recipe
                let image = self.compose(back:b,front:f,size:self.canvas)
                let original = snap == nil ? image : self.compose(back:b,front:f,size:self.canvas,raw:true)
                do { try OriginalVault.savePhoto(url,master:original,processed:image,recipe:snap,heif:false,id:nil,ci:self.ciPhoto,metadata:CaptureOrigin.parameters(self.layout.backIsMain ? self.backDevice : self.frontDevice),hdr:saveHDR) }
                catch { count = 0 }
            }
            self.lock.lock(); self._photoPending -= 1; self.seriesActive = false; self.lock.unlock()
            let result = count
            DispatchQueue.main.async { done(result) }
        }
    }

    func takeNight(to url: URL, strategy:Int = 0,heif:Bool = false, completion: @escaping (Int, String?) -> Void) {
        let saveHDR = spec.hdr
        photoQueue.async {
            let fusion = NightFusion(daytime:strategy > 0,fine:strategy == 3)
            let limit = strategy == 0 ? 6 : (strategy == 3 ? 8:4)
            let dim = self.backDevice.map { $0.iso > 480 } ?? false
            let target = CaptureQueue.capacity < 3 ? 2 : (dim ? limit:min(5,limit))
            var previous: CVPixelBuffer?
            for _ in 0..<(target+2) {
                autoreleasepool {
                    self.lock.lock(); let b = self.lastBack, f = self.lastFront; self.lock.unlock()
                    guard let back = b, back !== previous else { return }
                    previous = back
                    fusion.append(self.compose(back:back,front:f,size:self.canvas,raw:true))
                }
                if fusion.count >= target || (fusion.count >= 2 && CaptureQueue.capacity == 1) { break }
                Thread.sleep(forTimeInterval: 0.075)
            }
            do {
                let original = try fusion.result(), snap = self.recipe
                let result = snap.map { $0.plan.render(original,grade:$0.plan.grade(),still:true) } ?? original
                try OriginalVault.savePhoto(url,master:original,processed:result,recipe:snap,heif:heif,id:nil,ci:self.ciPhoto,metadata:CaptureOrigin.parameters(self.layout.backIsMain ? self.backDevice : self.frontDevice),hdr:saveHDR)
                LensInfo.record(self.layout.backIsMain ? self.backDevice:self.frontDevice,to:url)
                completion(fusion.count,nil)
            }
            catch { completion(0, error.localizedDescription) }
        }
    }

    // MARK: - 拍照

    /// 把当前一帧合成并存成 JPEG / HEIF 文件
    /// contentID 不为空（实况）时，拍照这一刻就把「实况标识」写进照片（MakerApple 17），存相册时不用再把整张 4K 照片
    /// 解码、重新压缩一遍（以前这一步又慢、又占几十 MB 内存、还让画质多损失一次）。completion 的第三个值：标识是否已写进照片。
    func takePhoto(to url: URL, heif: Bool, contentID: String? = nil, completion: @escaping (Bool, String?, Bool) -> Void) {
        // 按下快门这一刻的画面，立刻在这里取走；合成和写文件交给 photoQueue
        lock.lock(); let b = lastBack, f = lastFront; if b != nil { _photoPending += 1 }; lock.unlock()
        guard let back = b else { completion(false, "还没有画面", false); return }
        let saveHDR = spec.hdr
        photoQueue.async {
            autoreleasepool {
            let p = StudioProfile.current
            let plain = p["照片策略"] == 1 && contentID == nil
            do {
                let snap = plain ? nil : self.recipe
                let img = self.compose(back:back,front:f,size:self.canvas,raw:plain)
                let master = snap == nil ? img : self.compose(back:back,front:f,size:self.canvas,raw:true)
                let final = snap != nil && [2,4].contains(p["区域"]) && contentID == nil ? snap!.plan.render(master,grade:snap!.plan.grade(),still:true) : img
                try OriginalVault.savePhoto(url,master:master,processed:final,recipe:snap,heif:heif,id:contentID,ci:self.ciPhoto,metadata:CaptureOrigin.parameters(self.layout.backIsMain ? self.backDevice : self.frontDevice),hdr:saveHDR)
                LensInfo.record(self.layout.backIsMain ? self.backDevice : self.frontDevice,to:url)
                completion(true, nil, contentID != nil)
            } catch { completion(false, error.localizedDescription, false) }
            self.lock.lock(); self._photoPending -= 1; let idle = self._photoPending <= 0; self.lock.unlock()
            if idle { self.ciPhoto.clearCaches() }   // 连拍时 4K 调色的中间结果别越攒越多
            }
        }
    }

    // MARK: - 录像

    func startRecording(to url: URL, audio: Bool, failed: @escaping () -> Void) {
        dataQueue.async {
            self.movieRecipe = self.recipe
            self.recURL = url; self.recordAudio = audio && self.hasAudio
            self.started = false; self.failMsg = nil; self.recordingFailed = failed
            // Prepare the encoder before taking the first frame's timestamp. Otherwise
            // the whole writer setup cost is baked into the interval after frame one.
            self.lock.lock(); let hdr = self.dolbyActive ? self.lastBack : nil; self.lock.unlock()
            if !self.dolbyActive || hdr != nil {
                guard self.prepareWriter(dolbyFrame: hdr) else {
                    self.notifyRecordingError(self.failMsg ?? "视频写入器启动失败")
                    return
                }
            }
            self.wantRecord = true
            self.dataQueue.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self = self, self.recURL == url, self.wantRecord else { return }
                self.wantRecord = false
                self.notifyRecordingError("没有收到相机画面，请稍后重试")
            }
        }
    }

    private func prepareWriter(dolbyFrame: CVPixelBuffer?) -> Bool {
        guard let url = recURL else { return false }
        try? FileManager.default.removeItem(at: url)
        do {
            // 机型、镜头属于 QuickTime 元数据，写成 .mov（和系统相机一致），.mp4 里系统「照片」读不到机型
            let w = try AVAssetWriter(outputURL: url, fileType: .mov)
            let lensDevice = layout.backIsMain ? backDevice : frontDevice
            w.metadata = CaptureOrigin.movieTags(lensDevice)
            // 杜比视界按摄像头原始帧的尺寸写
            let size = dolbyFrame.map { CGSize(width: CVPixelBufferGetWidth($0), height: CVPixelBufferGetHeight($0)) } ?? canvas
            let big = max(size.width, size.height) > 2600
            let fps = actualBackFps
            let bitrate = Int(size.width * size.height * CGFloat(fps) * (big ? 0.07 : 0.1))
            var compression: [String: Any] = [AVVideoAverageBitRateKey: max(6_000_000, min(bitrate, 80_000_000)),
                                              AVVideoExpectedSourceFrameRateKey: fps]
            if dolbyFrame == nil { compression[AVVideoAllowFrameReorderingKey] = false }
            var vs: [String: Any] = [
                AVVideoCodecKey: big || dolbyFrame != nil ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
                AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)
            ]
            if dolbyFrame != nil {
                // HEVC Main10 + HLG/BT.2020：支持的机型上系统编码器会写入杜比视界 8.4 元数据
                compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
                vs[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                                                 AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                                                 AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
            }
            vs[AVVideoCompressionPropertiesKey] = compression
            guard w.canApply(outputSettings: vs, forMediaType: .video) else {
                failMsg = dolbyFrame == nil ? "不支持当前编码规格" : "当前编码器无法录制 10 位 HLG，请关闭杜比视界或降低规格"
                return false
            }
            let vi = AVAssetWriterInput(mediaType: .video, outputSettings: vs)
            vi.expectsMediaDataInRealTime = true
            vi.metadata = CaptureOrigin.lensTags(lensDevice)
            if dolbyFrame != nil && size.width > size.height {
                vi.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.height, ty: 0)
            }
            let ad: AVAssetWriterInputPixelBufferAdaptor? = dolbyFrame != nil ? nil : AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vi, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(canvas.width), kCVPixelBufferHeightKey as String: Int(canvas.height),
                kCVPixelBufferMetalCompatibilityKey as String: true
            ])
            guard w.canAdd(vi) else { failMsg = "无法创建视频轨道"; return false }
            w.add(vi)
            var audioInput: AVAssetWriterInput?
            if recordAudio {
                let aset: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1,
                                           AVSampleRateKey: 44100, AVEncoderBitRateKey: 96000]
                let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: aset)
                ai.expectsMediaDataInRealTime = true
                guard w.canAdd(ai) else { failMsg = "无法创建音轨，请重试或关闭录音"; return false }
                w.add(ai)
                audioInput = ai
            }
            guard w.startWriting() else { failMsg = w.error?.localizedDescription; return false }
            writer = w; vIn = vi; adaptor = ad; pendingAudio = audioInput
            return true
        } catch { failMsg = error.localizedDescription; return false }
    }

    private func beginWriter(firstPTS: CMTime, dolbyFrame: CVPixelBuffer? = nil) -> Bool {
        if writer == nil && !prepareWriter(dolbyFrame: dolbyFrame) { return false }
        guard let w = writer, w.status == .writing else { return false }
        w.startSession(atSourceTime: firstPTS)
        started = true
        let audio = pendingAudio
        pendingAudio = nil
        // 开始和结束都在同一条音频队列交接，避免 append 和 markAsFinished 并发。
        audioQueue.sync { aIn = audio; startPTS = firstPTS }
        return true
    }

    /// 杜比视界：10 位原始帧直接交给编码器，不经过合成，滤镜和影调不写入
    private func recordDolby(_ sample: CMSampleBuffer, frame: CVPixelBuffer, pts: CMTime) {
        if !started {
            guard wantRecord else { return }
            if !beginWriter(firstPTS: pts, dolbyFrame: frame) {
                wantRecord = false; isRecording = false
                notifyRecordingError(failMsg ?? "视频写入器启动失败")
                return
            }
            isRecording = true; wantRecord = false
        }
        if writer?.status == .failed {
            notifyRecordingError(writer?.error?.localizedDescription ?? "视频写入失败")
            return
        }
        guard isRecording, let vi = vIn, vi.isReadyForMoreMediaData else { return }
        appended = vi.append(sample)
        if !appended { failMsg = writer?.error?.localizedDescription }
    }

    /// 合成并写入一帧录像；返回这一帧的成品缓冲（取景直接拿它显示）。这一帧没写成（写入器忙等）时返回 nil。
    @discardableResult
    private func recordFrame(_ pts: CMTime, back: CVPixelBuffer, front: CVPixelBuffer?) -> CVPixelBuffer? {
        if !started {
            guard wantRecord else { return nil }
            if !beginWriter(firstPTS: pts) {
                wantRecord = false; isRecording = false
                notifyRecordingError(failMsg ?? "视频写入器启动失败")
                return nil
            }
            isRecording = true; wantRecord = false
        }
        if writer?.status == .failed {
            notifyRecordingError(writer?.error?.localizedDescription ?? "视频写入失败")
            return nil
        }
        guard isRecording, let vi = vIn, let ad = adaptor, vi.isReadyForMoreMediaData else { return nil }
        // The connection has already rotated the image. When the source canvas is
        // identical, pass it straight to the encoder instead of rendering a full
        // resolution BGRA copy synchronously on the camera callback queue.
        let raw = movieRecipe != nil
        if !dual, front == nil, !singleFront, backDigital <= 1.0001,
           CVPixelBufferGetPixelFormatType(back) == kCVPixelFormatType_32BGRA,
           CVPixelBufferGetWidth(back) == Int(canvas.width),
           CVPixelBufferGetHeight(back) == Int(canvas.height), raw || !hasMovieLook {
            appended = ad.append(back,withPresentationTime:pts)
            if !appended { failMsg = writer?.error?.localizedDescription }
            return raw ? nil : back
        }
        guard let pool = ad.pixelBufferPool else { return nil }
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let dst = out else { return nil }
        let img = compose(back:back,front:front,size:canvas,raw:raw)
        ci.render(img, to: dst, bounds: CGRect(origin: .zero, size: canvas), colorSpace: rgb)
        appended = ad.append(dst,withPresentationTime:pts)
        if !appended { failMsg = writer?.error?.localizedDescription }
        return movieRecipe == nil ? dst : nil
    }

    private func notifyRecordingError(_ message: String) {
        guard let failed = recordingFailed else { return }
        failMsg = message
        recordingFailed = nil
        DispatchQueue.main.async { failed() }
    }

    private func appendAudio(_ sb: CMSampleBuffer) {
        // 实况：把麦克风声音也留一份（实况打开时才留；放到数据线程上，和视频样本保持同一个顺序）
        if liveEnabled && StudioProfile.current["实况音频"] == 0 { dataQueue.async { [weak self] in self?.liveEnc?.appendAudio(sb) } }
        guard let ai = aIn, ai.isReadyForMoreMediaData else { return }
        if CMSampleBufferGetPresentationTimeStamp(sb) < startPTS { return }
        ai.append(sb)
    }

    func stopRecording(completion: @escaping (URL?, String?) -> Void) {
        dataQueue.async {
            self.wantRecord = false
            self.recordingFailed = nil
            guard self.isRecording, let w = self.writer else {
                if let w = self.writer, w.status == .writing { w.cancelWriting() }
                self.writer = nil; self.vIn = nil; self.adaptor = nil; self.pendingAudio = nil
                self.isRecording = false; self.started = false; self.movieRecipe = nil
                completion(nil, self.failMsg); return
            }
            self.isRecording = false; self.started = false
            self.audioQueue.sync {
                if w.status == .writing { self.aIn?.markAsFinished() }
                self.aIn = nil; self.startPTS = .invalid
            }
            if w.status == .writing { self.vIn?.markAsFinished() }
            let url = self.recURL, snap = self.movieRecipe
            self.writer = nil; self.vIn = nil; self.adaptor = nil; self.movieRecipe = nil
            guard w.status == .writing else {
                completion(nil, w.error?.localizedDescription ?? self.failMsg ?? "录像写入失败")
                return
            }
            w.finishWriting {
                if w.status == .completed, let file = url, let recipe = snap {
                    OriginalVault.bake(file,owner:file,recipe:recipe,completion:completion)
                } else if w.status == .completed { completion(url, nil) }
                else { completion(nil, w.error?.localizedDescription ?? "录像写入失败") }
            }
        }
    }

    // MARK: - 实况照片

    /// 一张还没收完的实况：窗口 = [快门前 1.5 秒, 起点 + 总时长]。同时可以有任意多张（连拍）
    private struct LiveJob {
        let id: UUID, enc: LiveEncoder
        let start: CMTime, shutter: CMTime, end: CMTime
        let total: Double
        let t0: Date                                   // 快门时间（算耗时用）
        let contentID: String?                         // 实况标识：写视频时就一起写进去（照片拍摄时也写了同一个）
        let done: (URL?, Double, Double, String?, Bool) -> Void   // (MOV, 静帧所在秒, 实际录到的秒数, 错误, 标识是否已经写进视频)
    }
    private var liveJobs: [LiveJob] = []
    private var cachedLiveFps = 30

    /// 所有连拍共享一路原色实况编码器，后期再按每次快门的参数合成。
    private func collectLive(from src: CVPixelBuffer, front:CVPixelBuffer?, pts: CMTime) {
        guard liveEnabled || !liveJobs.isEmpty, !isRecording, let pool = livePool else { return }
        pvFrameN += 1
        if liveEnc == nil || (pvFrameN % 90 == 1 && liveJobs.isEmpty) {
            let requested = StudioProfile.current.fps
            cachedLiveFps = min(max(1,actualBackFps),requested > 0 ? requested : (dual ? 60 : max(15,min(60,DualSettings.shared.sLiveFps))))
        }
        let now = pts.seconds
        if abs(sampleTarget-now) > 0.5 { sampleTarget = now }
        if now+0.002 < sampleTarget { return }
        sampleTarget = max(now,sampleTarget+1/Double(cachedLiveFps))
        if liveEnc == nil || liveEnc!.size != liveSize || liveEnc!.fps != cachedLiveFps { liveEnc = LiveEncoder(size: liveSize, fps: cachedLiveFps) }   // 帧率变了：码率要跟着变，重建（正在等的实况仍用旧的，不受影响）
        guard let enc = liveEnc else { return }
        // 画面断过（录像期间 / 刚把实况打开）：旧样本接不上新画面，清掉重来
        if liveLastPTS.isValid, CMTimeGetSeconds(CMTimeSubtract(pts, liveLastPTS)) > 0.5, liveJobs.isEmpty { enc.reset() }
        var out: CVPixelBuffer?
        let limit = [kCVPixelBufferPoolAllocationThresholdKey as String:8] as CFDictionary
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil,pool,limit,&out) == kCVReturnSuccess, let dst = out else { return }
        let img = compose(back:src,front:front,size:liveSize,raw:true)
        ci.render(img, to: dst, bounds: CGRect(origin: .zero, size: liveSize), colorSpace: rgb)
        enc.encode(dst, pts: pts)
        liveLastPTS = pts
        // 收到点的实况收尾
        if !liveJobs.isEmpty {
            let fin = liveJobs.filter { CMTimeCompare(pts, $0.end) >= 0 }
            if !fin.isEmpty {
                let ids = Set(fin.map { $0.id })
                liveJobs.removeAll { ids.contains($0.id) }
                fin.forEach { finishJob($0) }
            }
        }
    }

    /// 在写文件的线程里：等编码器吐完 → 取窗口里的压缩样本 → 直通写成 MOV。一次只写一张，排队，不占额外编码器
    private func finishJob(_ j: LiveJob) {
        liveWriteQ.async {
            j.enc.finish(until: j.end)
            let waited = Date().timeIntervalSince(j.t0)
            let clip = j.enc.clip(from: j.start, until: j.end)
            let aclip = j.enc.audioClip(from: clip.first?.pts ?? j.start, until: j.end)
            j.enc.release(j.id)
            let tag = String(j.id.uuidString.prefix(4))
            guard let first = clip.first, let last = clip.last else {
                AppLog.error("实况", "第 \(tag)：实况缓存里没有画面（\(j.enc.diag)）"); j.done(nil, 0, 0, "实况缓存里没有画面（\(j.enc.diag)）", false); return
            }
            // 实际时长 = 最后一帧 + 一帧 - 第一帧（按 30 帧 / 秒计）
            let real = max(0, CMTimeGetSeconds(CMTimeSubtract(CMTimeAdd(last.pts, CMTime(value: 1, timescale: Int32(j.enc.fps))), first.pts)))
            AppLog.info("实况", "第 \(tag)：取到 \(clip.count) 帧 ≈ \(String(format: "%.2f", real)) 秒（目标 \(String(format: "%.1f", j.total)) 秒）")
            if real < j.total - 0.4 { AppLog.warn("实况", "第 \(tag)：录短了（\(String(format: "%.2f", real)) 秒 < 目标 \(String(format: "%.1f", j.total)) 秒，\(j.enc.diag)）") }
            let url = AppDirs.outDir.appendingPathComponent("澄影双摄_实况_\(UUID().uuidString).mov")
            let w0 = Date()
            let stillAt = max(0, CMTimeGetSeconds(CMTimeSubtract(j.shutter, first.pts)))
            var werr = LiveEncoder.writeMOV(clip, audio: aclip, fps: j.enc.fps, contentID: j.contentID, stillAt: stillAt, to: url)
            var tagged = j.contentID != nil
            if werr != nil, j.contentID != nil {
                // 带标识写失败：退回普通写法（之后存相册时再补标识，慢一点，但不丢这张实况）
                AppLog.warn("实况", "第 \(tag)：带标识写入失败（\(werr ?? "")），退回普通写法")
                werr = LiveEncoder.writeMOV(clip, audio: aclip, fps: j.enc.fps, to: url)
                tagged = false
            }
            AppLog.info("实况", "第 \(tag)：快门后 \(String(format: "%.1f", waited)) 秒取齐画面，写文件用 \(String(format: "%.2f", Date().timeIntervalSince(w0))) 秒")
            if let e = werr {
                try? FileManager.default.removeItem(at: url)
                AppLog.error("实况", "第 \(tag)：实况合成失败：\(e)（\(j.enc.diag)）"); j.done(nil, 0, 0, e, false)
            } else {
                j.done(url, stillAt, real, nil, tagged)
            }
        }
    }

    /// 取景停了 / 要重配规格：把还没收完的实况按现有的画面立刻收尾
    private func flushLiveJobs() {
        let all = liveJobs; liveJobs.removeAll()
        all.forEach { finishJob($0) }
    }

    /// 按下快门：登记一个窗口（快门前 1.5 秒 → 总长 totalSeconds），到点后自动合成 MOV。可以连续按任意多次。
    /// done(MOV 文件, 静帧所在秒数, 错误)
    func rewind(_ done:@escaping (URL?,String?)->Void) {
        dataQueue.async {
            guard self.liveEnabled,let enc = self.liveEnc,self.liveLastPTS.isValid else { DispatchQueue.main.async { done(nil,"请先打开实况缓存") }; return }
            let end = self.liveLastPTS
            let start = CMTimeSubtract(end,CMTime(seconds:StudioProfile.current.before,preferredTimescale:600))
            let clip = enc.clip(from:start,until:end)
            let audio = enc.audioClip(from:clip.first?.pts ?? start,until:end)
            self.liveWriteQ.async {
                let file = AlbumMedia.temp("mov")
                let error = clip.count < 2 ? "缓存不足，请稍后再试" : LiveEncoder.writeMOV(clip,audio:audio,fps:enc.fps,to:file)
                DispatchQueue.main.async { done(error == nil ? file:nil,error) }
            }
        }
    }
    func captureLive(totalSeconds: Double, contentID: String? = nil, done: @escaping (URL?, Double, Double, String?, Bool) -> Void) {
        dataQueue.async {
            guard let enc = self.liveEnc, self.liveLastPTS.isValid else { done(nil, 0, 0, "实况缓存还没准备好，请稍等一下再拍", false); return }
            let shutter = self.liveLastPTS
            let start = CMTimeSubtract(shutter, CMTime(seconds: StudioProfile.current.before, preferredTimescale: 600))
            let total = max(1.0, totalSeconds)
            let end = CMTimeAdd(start, CMTime(seconds: total, preferredTimescale: 600))
            let id = UUID()
            enc.hold(id, from: start)
            self.liveJobs.append(LiveJob(id: id, enc: enc, start: start, shutter: shutter, end: end, total: total, t0: Date(), contentID: contentID, done: done))
            // 保险：万一画面中途断了，到时间也要收尾，不让这一张一直挂着
            self.dataQueue.asyncAfter(deadline: .now() + total + 4) { [weak self] in
                guard let self = self, let i = self.liveJobs.firstIndex(where: { $0.id == id }) else { return }
                let j = self.liveJobs.remove(at: i)
                self.finishJob(j)
            }
        }
    }
}
