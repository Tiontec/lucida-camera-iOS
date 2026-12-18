import UIKit
import AVFoundation
import CoreMotion
import simd
import os

/// 360° 全景拍摄。首张确定起点，之后可以随时点快门，自动模式还会在对准并稳定后拍摄。
/// 拍满后自动拼接，也可手动完成。每组照片使用同一镜头、曝光和白平衡。
/// 每张照片的朝向来自陀螺仪（CoreMotion，xArbitraryZVertical：不用磁场）；相机视角来自 activeFormat.videoFieldOfView（长边视角）。
/// 坐标约定与网页版 / 安卓一致：相机朝 −z、x 向右、y 向上；世界坐标 = (x, z, −y)（参考系 z 向上 → y 向上）。
/// CoreMotion 的旋转矩阵到底是「参考系→设备」还是「设备→参考系」，运行时用重力方向自动判断（不靠记忆）。
final class PanoCaptureViewController: UIViewController, AVCapturePhotoCaptureDelegate {
    /// 拼接并保存成功：(新全景, 提示)。在本页关闭之后调用
    var onFinished: ((PanoMeta, String?) -> Void)?

    private static let speedDegS = 5.0, steadyMs = 550.0
    private static var keepLong:Int { [1280,2048,2560,3072][StudioProfile.current["拼接上限"]] }                      // 保存 / 拼接用的照片长边像素

    private struct ShotData { var jpg: Data; var w: Int; var h: Int; var R: [Float]; var target: Int?; var name = UUID().uuidString+".jpg"; var soft = false }
    struct Frame:Codable { var name:String; var r:[Float]; var target:Int? }
    struct Draft:Codable {
        var method:Int, lens:Int, fov:Double, lon:Double
        var frames:[Frame]
        var date:Date
    }
    static let drafts = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("SphereDrafts")
    static let io = DispatchQueue(label:"lucida.sphere.draft",qos:.utility)
    static func savedDrafts()->[(URL,Draft)] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at:drafts,includingPropertiesForKeys:nil)) ?? []
        return dirs.compactMap { u -> (URL,Draft)? in
            guard let data = try? Data(contentsOf:u.appendingPathComponent("draft.json")),
                  let d = try? JSONDecoder().decode(Draft.self,from:data),!d.frames.isEmpty else { return nil }
            return (u,d)
        }.sorted { $0.1.date > $1.1.date }
    }
    var directory = PanoCaptureViewController.drafts.appendingPathComponent(UUID().uuidString)
    private var restoring = false
    private let mini = UIButton(type:.custom)
    private let previewOps = OperationQueue()
    private var previewID = 0
    private let localPreview = PanoStitcher.Preview()
    private func persist() {
        mini.isHidden = shots.isEmpty
        let list = shots,dir = directory
        let draft = Draft(method:plan.rawValue,lens:lens,fov:fovLong,lon:lon0,
                          frames:list.map { Frame(name:$0.name,r:$0.R,target:$0.target) },date:Date())
        Self.io.async { [weak self] in
            let fm = FileManager.default
            if list.isEmpty { try? fm.removeItem(at:dir); return }
            do {
                try fm.createDirectory(at:dir,withIntermediateDirectories:true)
                let names = Set(try fm.contentsOfDirectory(atPath:dir.path))
                for s in list where !names.contains(s.name) { try s.jpg.write(to:dir.appendingPathComponent(s.name),options:.atomic) }
                try JSONEncoder().encode(draft).write(to:dir.appendingPathComponent("draft.json"),options:.atomic)
                let used = Set(list.map { $0.name })
                for n in names where n.hasSuffix(".jpg") && !used.contains(n) { try? fm.removeItem(at:dir.appendingPathComponent(n)) }
            } catch {
                DispatchQueue.main.async { self?.notice("草稿保存失败，请检查剩余空间") }
            }
        }
        previewID += 1; let generation = previewID
        previewOps.cancelAllOperations()
        guard !list.isEmpty else { return }
        let op = BlockOperation()
        let cache = localPreview
        op.addExecutionBlock { [weak self,weak op] in
            let poses = list.map { PanoStitcher.rotateYaw($0.R,-draft.lon) }
            guard let result = cache.render(list.map { $0.name },poses:poses,degrees:draft.fov,load:{ i in
                guard op?.isCancelled == false else { return nil }
                return autoreleasepool {
                    guard let im = PanoStore.decode(list[i].jpg,maxW:128),let bytes = PanoStore.rgbaBytes(im) else { return nil }
                    return PanoShot(w:im.width,h:im.height,rgba:bytes,R:poses[i])
                }
            }),op?.isCancelled == false else { return }
            var rgba = result.rgba
            for i in result.known.indices where !result.known[i] {
                rgba[i*4] = 148; rgba[i*4+1] = 36; rgba[i*4+2] = 34
            }
            let image = PanoCaptureViewController.image(rgba,result.w,result.h)
            DispatchQueue.main.async {
                guard let self = self,self.previewID == generation else { return }
                self.mini.setImage(image,for:.normal)
                self.mini.accessibilityLabel = "覆盖 \(Int(result.coverage*100))%，查看或重拍"
            }
        }
        previewOps.addOperation(op)
    }
    func resume(_ url:URL,_ draft:Draft)throws {
        directory = url; lens = draft.lens; plan = PanoramaPlan(rawValue:draft.method) ?? .anchored
        fovLong = draft.fov; lon0 = draft.lon
        guide = PanoGuide(fovLong:fovLong,lon0:lon0)
        for f in draft.frames {
            guard !f.name.contains("/"),f.r.count == 9 else { throw PlanError("草稿损坏") }
            let bytes = try Data(contentsOf:url.appendingPathComponent(f.name),options:.mappedIfSafe)
            guard let size = PanoStore.bounds(bytes) else { throw PlanError("缺少原始帧") }
            shots.append(ShotData(jpg:bytes,w:size.0,h:size.1,R:f.r,target:f.target,name:f.name))
        }
        restoring = true
    }
    func reopen(_ m:PanoMeta)throws {
        let store = PanoStore.shared
        let all = try PanoStore.readZip(Data(contentsOf:store.sphereURL(m.id),options:.mappedIfSafe))
        let error = PlanError("需要澄影拍摄并保留原始帧的全景。")
        guard let meta = PanoStore.parseManifest(all),let st = meta["stitch"] as? [String:Any],
              let fov = st["fovLong"] as? Double,(14...140).contains(fov),
              let index = st["lens"] as? Int,(0...2).contains(index),
              let items = meta["originals"] as? [[String:Any]],(1...800).contains(items.count) else { throw error }
        lens = index; plan = st["method"] as? String == "visual-grid" ? .frames : .anchored
        fovLong = fov; lon0 = 0; guide = PanoGuide(fovLong:fov,lon0:0)
        for item in items {
            guard let name = item["file"] as? String,let bytes = all.first(where:{$0.0 == name})?.1,
                  let r = item["R"] as? [NSNumber],r.count == 9,r.allSatisfy({abs($0.doubleValue) <= 1.01}),
                  let size = PanoStore.bounds(bytes),max(size.0,size.1) <= 3072 else { throw error }
            let rot = r.map { $0.floatValue }
            let i = (item["target"] as? Int) ?? guide.manualTarget(rot)
            guard i == nil || guide.captured.indices.contains(i!) else { throw error }
            if let i = i { guide.captured[i] = true }
            shots.append(ShotData(jpg:bytes,w:size.0,h:size.1,R:rot,target:i))
        }
        restoring = true
    }
    private func rebuildGuide() {
        guide = PanoGuide(fovLong:fovLong,lon0:lon0)
        if plan != .circles { space.prepare(guide,angle:fovLong,framed:plan == .frames) }
        for s in shots {
            if let i = s.target,guide.captured.indices.contains(i) { guide.captured[i] = true }
            if plan != .circles { space.freeze(s.jpg,s.R,s.target) }
        }
        pushOverlay(); refreshUi(); persist()
    }
    private func alignResume() {
        guard restoring,let first = shots.first else { return }
        automatic = false
        let box = UIAlertController(title:"对准第一张的中心",message:"回到原拍摄点，保持手机竖直，对准下图后继续。原全景会保留。\n\n\n\n\n\n\n\n",preferredStyle:.alert)
        let iv = UIImageView(frame:CGRect(x:70,y:100,width:130,height:114))
        iv.contentMode = .scaleAspectFit
        if let cg = PanoStore.decode(first.jpg,maxW:220) {
            iv.image = UIImage(cgImage:cg)
            tracker.match { [weak box] frame in
                let delta = ImageGuide.shift(cg,frame)
                DispatchQueue.main.async {
                    var hint = "纹理不足，请手动对齐"
                    if let d = delta {
                        if hypot(d.x,d.y) < 0.035 { hint = "首帧已基本对齐" }
                        else if abs(d.x)>abs(d.y) { hint = d.x > 0 ? "向右微调 →" : "← 向左微调" }
                        else { hint = d.y > 0 ? "↑ 向上微调" : "↓ 向下微调" }
                    }
                    box?.message = hint+"\n对准原图后确认，原全景会保留。\n\n\n\n\n\n\n\n"
                }
            }
        }
        box.view.addSubview(iv)
        box.addAction(UIAlertAction(title:"已对准",style:.default) { _ in
            guard self.haveR else { self.alignResume(); return }
            let r = self.curR
            let shift = atan2(Double(-r[2]),Double(r[8])) - atan2(Double(-first.R[2]),Double(first.R[8]))
            self.lon0 += shift
            for i in self.shots.indices { self.shots[i].R = PanoStitcher.rotateYaw(self.shots[i].R,shift) }
            self.tracker.match(nil)
            if self.plan != .frames { self.tracker.output.setSampleBufferDelegate(nil,queue:nil) }
            self.restoring = false; self.started = true; self.setLocks(true); self.rebuildGuide()
            self.notice("红色为缺口 · 点小图选帧重拍")
        })
        box.addAction(UIAlertAction(title:"返回",style:.cancel) { _ in self.dismiss(animated:true) })
        present(box,animated:true)
    }
    @objc private func reviewMap() {
        guard !busy,!shots.isEmpty else { return }
        resetSteady()
        let vc = UIViewController()
        vc.modalPresentationStyle = .pageSheet
        vc.view.backgroundColor = UIColor(white:0.07,alpha:1)
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        scroll.frame = vc.view.bounds; scroll.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        vc.view.addSubview(scroll)
        let width = view.bounds.width-32
        let map = UIImageView(image:mini.image(for:.normal))
        map.frame = CGRect(x:16,y:22,width:width,height:width/2)
        scroll.addSubview(map)
        let label = UILabel(frame:CGRect(x:16,y:map.frame.maxY,width:width,height:66))
        label.textColor = .white; label.numberOfLines = 2; label.font = .systemFont(ofSize:14)
        label.text = "红色为缺口，紫色为重叠画面差异较大。\\n点击缩略图可微调方向或移除重拍。".replacingOccurrences(of:"\\n",with:"\n")
        scroll.addSubview(label)
        let w = width/5
        for (i,s) in shots.enumerated() {
            let b = UIButton(type:.custom)
            b.frame = CGRect(x:16+CGFloat(i%5)*w,y:label.frame.maxY+CGFloat(i/5)*w,width:w-3,height:w-3)
            if let cg = PanoStore.decode(s.jpg,maxW:90) { b.setImage(UIImage(cgImage:cg),for:.normal) }
            b.imageView?.contentMode = .scaleAspectFill; b.clipsToBounds = true
            b.addAction(UIAction { [weak vc,weak self] _ in
                guard let self = self,let vc = vc else { return }
                let alert = UIAlertController(title:"调整第 \(i+1) 张",message:"返回取景后可重新对准目标。",preferredStyle:.alert)
                alert.addAction(UIAlertAction(title:"取消",style:.cancel))
                for (label,direction,tilt) in [("向左 1°",-1,0),("向右 1°",1,0),("向上 1°",0,1),("向下 1°",0,-1)] {
                    alert.addAction(UIAlertAction(title:label,style:.default) { _ in
                        vc.dismiss(animated:true) {
                            var r = PanoStitcher.rotateYaw(s.R,Double(direction) * .pi/180)
                            let a = Float(tilt) * .pi/180
                            for row in 0..<3 {
                                let j = row*3+1,y = r[j],z = r[j+1]
                                r[j] = y*cosf(a)+z*sinf(a); r[j+1] = z*cosf(a)-y*sinf(a)
                            }
                            self.shots[i].R = r; self.automatic = false; self.rebuildGuide()
                        }
                    })
                }
                alert.addAction(UIAlertAction(title:"移除",style:.destructive) { _ in
                    vc.dismiss(animated:true) {
                        self.shots.remove(at:i); self.automatic = false
                        if self.shots.isEmpty { self.resetSequence(); self.refreshUi() }
                        else { self.rebuildGuide() }
                    }
                })
                vc.present(alert,animated:true)
            },for:.touchUpInside)
            scroll.addSubview(b)
        }
        scroll.contentSize = CGSize(width:width,height:label.frame.maxY+CGFloat((shots.count+4)/5)*w+28)
        present(vc,animated:true)
    }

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
    private static let lensNames = ["超广角", "主摄", "长焦"]
    private var lens = 1
    private var switchingLens = false
    private var lensButtons: [UIButton] = []
    private let lensBar = UIView()
    private let lensThumb = DualBackdrop()
    private var thumbLeading: NSLayoutConstraint!
    private var trackingLens: Int?

    // 传感器
    private lazy var motion = CMMotionManager()
    var plan = PanoramaPlan.circles
    private lazy var space = PanoramaSpace()
    private lazy var tracker = FrameTracker()
    private var gridYaw = 0.0, gridPitch = 0.0
    private var nextCell: Int? { guide.captured.firstIndex(of:false) }

    private func pointAtCell(_ i:Int) {
        let d = guide.targets[i].direction
        gridYaw = atan2(d.x,-d.z); gridPitch = asin(max(-1,min(1,d.y)))
        curR = PanoramaSpace.pose(d); pushOverlay()
    }
    private func visualShift(_ dx:Double,_ dy:Double) {
        guard plan == .frames, started, canShoot else { return }
        let k = 2*tan(fovLong * .pi/360)
        gridYaw += atan(dx*k)/max(0.35,cos(gridPitch))
        gridPitch = min(Double.pi/2,max(-Double.pi/2,gridPitch + atan(dy*k)))
        curR = PanoramaSpace.pose(yaw:gridYaw,pitch:gridPitch)
        pushOverlay()
        if Date() >= noticeUntil { gridHint() }
    }
    private func gridHint() {
        guard let i = nextCell else { hud.text = "已拍齐，点完成拼接"; return }
        let aligned = guide.manualTarget(curR) == i
        let msg = aligned ? "已对齐，点快门" : turnHint(i) + " · 对齐白框后拍摄"
        hud.text = "第 \(i+1)/\(guide.targets.count) 格 · \(msg)\n画面漂移时请对准实景后点「定位」"
    }
    private var curR: [Float] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
    private var measuredPose:[Float]?
    private var filtered:simd_quatf?
    private var haveR = false
    private var ref2dev: Bool? = nil                        // CoreMotion 的矩阵方向（运行时判断）
    private var prevFwd: [Float]? = nil
    private var prevTs: TimeInterval = 0
    private var speed = 0.0                                 // 度 / 秒

    // 状态
    private var guide = PanoGuide(fovLong: 67, lon0: 0)
    private var automatic = true
    private var noticeUntil = Date.distantPast
    private var shots: [ShotData] = []

    private var lon0 = 0.0
    private var started = false, capturing = false, stitching = false, finishing = false
    private var steadySince = Date()
    private var steadyTarget = -1
    private var undoneTarget: Int?
    private var pendingR: [Float] = []
    private var pendingTarget: Int?
    private var pendingData: Data?
    private let stitchLock = NSLock()
    private var stitchCancelled = false
    private var cancelStitch: Bool {
        get { stitchLock.lock(); defer { stitchLock.unlock() }; return stitchCancelled }
        set { stitchLock.lock(); stitchCancelled = newValue; stitchLock.unlock() }
    }

    // 界面
    private let stage = UIView()
    private let overlay = PanoShootOverlay()
    private let hud = UILabel()
    private let countLabel = UILabel()
    private let shutterBtn = UIButton(type: .custom)
    private let modeBtn = UIButton(type: .system)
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
        previewOps.maxConcurrentOperationCount = 1; previewOps.qualityOfService = .utility
        mini.backgroundColor = .black; mini.layer.cornerRadius = 7; mini.clipsToBounds = true
        mini.layer.borderWidth = 1; mini.layer.borderColor = UIColor.systemYellow.cgColor
        mini.addTarget(self,action:#selector(reviewMap),for:.touchUpInside)
        mini.isHidden = true; view.addSubview(mini)
        refreshUi()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        if plan == .frames {
            haveR = true; automatic = false
            tracker.moved = { [weak self] x,y in self?.visualShift(x,y) }
        } else { startMotion() }
        ensureCameraPermission()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        cameraReady = false
        resetSteady()
        if plan != .frames { motion.stopDeviceMotionUpdates() }
        sessionQueue.async { [weak self] in if self?.session.isRunning == true { self?.session.stopRunning() } }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if thumbLeading != nil { highlightLens(trackingLens ?? lens) }
        let W = view.bounds.width, H = view.bounds.height
        var w = W, h = W * 4 / 3
        if h > H { h = H; w = H * 3 / 4 }
        stage.frame = CGRect(x: (W - w) / 2, y: (H - h) / 2, width: w, height: h)
        previewLayer?.frame = stage.bounds
        mini.frame = CGRect(x:14,y:stage.frame.maxY-80,width:112,height:56)
        overlay.frame = stage.bounds
        if plan != .circles { space.frame = stage.bounds }
    }

    // MARK: - 界面

    private func buildUi() {
        stage.backgroundColor = .black
        stage.clipsToBounds = true
        view.addSubview(stage)
        overlay.backgroundColor = .clear
        overlay.isUserInteractionEnabled = false
        if plan != .circles { stage.addSubview(space) }
        stage.addSubview(overlay)

        let back = UIButton(type: .system)
        back.setImage(UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)), for: .normal)
        back.tintColor = .white; back.backgroundColor = UIColor(white: 0, alpha: 0.45); back.layer.cornerRadius = 22
        back.addTarget(self, action: #selector(backTapped), for: .touchUpInside)

        hud.textColor = .white; hud.font = .systemFont(ofSize: 14); hud.numberOfLines = 0; hud.textAlignment = .center
        hud.backgroundColor = UIColor(white: 0, alpha: 0.55); hud.layer.cornerRadius = 16; hud.clipsToBounds = true

        // 镜头选择（苹果相机同款的一排胶囊按钮）：超广角 / 主摄 / 长焦
        let bg = DualBackdrop()
        bg.capsule = true; bg.apply(glass: true)
        lensThumb.capsule = true; lensThumb.apply(glass: true, interactive: true, tint: UIColor.white.withAlphaComponent(0.2))
        for layer in [bg, lensThumb] {
            lensBar.addSubview(layer); layer.translatesAutoresizingMaskIntoConstraints = false
            layer.isUserInteractionEnabled = false
        }
        thumbLeading = lensThumb.leadingAnchor.constraint(equalTo: lensBar.leadingAnchor)
        NSLayoutConstraint.activate([
            bg.leadingAnchor.constraint(equalTo: lensBar.leadingAnchor), bg.trailingAnchor.constraint(equalTo: lensBar.trailingAnchor),
            bg.topAnchor.constraint(equalTo: lensBar.topAnchor), bg.bottomAnchor.constraint(equalTo: lensBar.bottomAnchor),
            lensThumb.widthAnchor.constraint(equalTo: lensBar.widthAnchor, multiplier: 1.0/3),
            lensThumb.heightAnchor.constraint(equalToConstant: 40), lensThumb.centerYAnchor.constraint(equalTo: lensBar.centerYAnchor),
            thumbLeading
        ])
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(slideLens(_:)))
        hold.minimumPressDuration = 0.18; hold.allowableMovement = 28
        lensBar.addGestureRecognizer(hold)
        lensBar.layer.cornerRadius = 18.5; lensBar.layer.cornerCurve = .continuous
        lensBar.clipsToBounds = true
        for (i, t) in Self.lensNames.enumerated() {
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
        modeBtn.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        modeBtn.backgroundColor = UIColor(white: 0.18, alpha: 0.8)
        modeBtn.layer.cornerRadius = 18
        modeBtn.addTarget(self, action: #selector(modeTapped), for: .touchUpInside)

        shutterRing.layer.borderColor = UIColor.white.cgColor; shutterRing.layer.borderWidth = 4; shutterRing.layer.cornerRadius = 37
        shutterDot.backgroundColor = .white; shutterDot.layer.cornerRadius = 27
        shutterRing.isUserInteractionEnabled = false; shutterDot.isUserInteractionEnabled = false
        shutterBtn.accessibilityLabel = "拍照"
        shutterBtn.addTarget(self, action: #selector(shutterTapped), for: .touchUpInside)
        countLabel.textColor = UIColor(red: 0.106, green: 0.082, blue: 0, alpha: 1); countLabel.font = .systemFont(ofSize: 13, weight: .semibold); countLabel.textAlignment = .center

        countLabel.adjustsFontSizeToFitWidth = true
        countLabel.minimumScaleFactor = 0.7
        for (b, t) in [(undoBtn, "撤销"), (doneBtn, "完成")] {
            b.setTitle(t, for: .normal); b.setTitleColor(.white, for: .normal); b.titleLabel?.font = .systemFont(ofSize: 15)
            b.backgroundColor = UIColor(white: 0, alpha: 0.4); b.layer.cornerRadius = 22
        }
        undoBtn.setImage(UIImage(systemName: "arrow.uturn.backward"), for: .normal)
        undoBtn.accessibilityLabel = "撤销上一张"
        undoBtn.setTitle(" 撤销", for: .normal)
        undoBtn.addTarget(self, action: #selector(undoTapped), for: .touchUpInside)
        doneBtn.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        for v in [back, hud, modeBtn, lensBar, shutterRing, shutterDot, countLabel, shutterBtn, undoBtn, doneBtn] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            back.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 12), back.topAnchor.constraint(equalTo: g.topAnchor, constant: 10),
            back.widthAnchor.constraint(equalToConstant: 44), back.heightAnchor.constraint(equalToConstant: 44),
            modeBtn.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -12),
            modeBtn.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            modeBtn.widthAnchor.constraint(equalToConstant: 48), modeBtn.heightAnchor.constraint(equalToConstant: 44),
            lensBar.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 4),
            lensBar.trailingAnchor.constraint(equalTo: modeBtn.leadingAnchor, constant: -4),
            lensBar.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            lensBar.heightAnchor.constraint(equalToConstant: 44),
            hud.topAnchor.constraint(equalTo: g.topAnchor, constant: 66), hud.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hud.leadingAnchor.constraint(greaterThanOrEqualTo: g.leadingAnchor, constant: 20), hud.trailingAnchor.constraint(lessThanOrEqualTo: g.trailingAnchor, constant: -20),
            shutterRing.centerXAnchor.constraint(equalTo: view.centerXAnchor), shutterRing.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -22),
            shutterRing.widthAnchor.constraint(equalToConstant: 74), shutterRing.heightAnchor.constraint(equalToConstant: 74),
            shutterDot.centerXAnchor.constraint(equalTo: shutterRing.centerXAnchor), shutterDot.centerYAnchor.constraint(equalTo: shutterRing.centerYAnchor),
            shutterDot.widthAnchor.constraint(equalToConstant: 54), shutterDot.heightAnchor.constraint(equalToConstant: 54),
            countLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 49),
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
                b.widthAnchor.constraint(equalTo: lensBar.widthAnchor, multiplier: 1.0 / 3),
                i == 0 ? b.leadingAnchor.constraint(equalTo: lensBar.leadingAnchor)
                       : b.leadingAnchor.constraint(equalTo: lensButtons[i - 1].trailingAnchor)])
        }
        lensButtons[2].trailingAnchor.constraint(equalTo: lensBar.trailingAnchor).isActive = true
        view.bringSubviewToFront(hud)
    }

    private var busy: Bool { capturing || switchingLens || stitching || finishing }

    @objc private func modeTapped() {
        if plan == .frames {
            if canShoot, started, let i = nextCell { pointAtCell(i); gridHint() }
            else if !started { notice("正对前方，拍第一张确定起点") }
            return
        }
        guard !busy else { return }
        automatic.toggle()
        undoneTarget = nil
        resetSteady()
        refreshUi()
        notice(automatic ? "对准稳住自动拍，也可点快门" : "手动模式 · 点快门拍照")
    }

    private func highlightLens(_ index: Int) {
        thumbLeading.constant = CGFloat(index) * lensBar.bounds.width / 3
        for (i, b) in lensButtons.enumerated() { b.tintColor = i == index ? .systemYellow : .white }
    }

    @objc private func slideLens(_ gesture: UILongPressGestureRecognizer) {
        let i = min(2, max(0, Int(gesture.location(in: lensBar).x * 3 / max(1, lensBar.bounds.width))))
        switch gesture.state {
        case .began, .changed:
            guard !busy, cameraReady, trackingLens != i else { return }
            resetSteady(); trackingLens = i
            UISelectionFeedbackGenerator().selectionChanged()
            UIView.animate(withDuration: 0.14) {
                self.highlightLens(i); self.lensBar.layoutIfNeeded()
                self.lensThumb.transform = CGAffineTransform(scaleX: 1.03, y: 1.08)
            }
        default:
            let commit = gesture.state == .ended && trackingLens != nil
            trackingLens = nil
            UIView.animate(withDuration: 0.2) {
                self.highlightLens(self.lens); self.lensBar.layoutIfNeeded(); self.lensThumb.transform = .identity
            }
            if commit && i != lens { lensTapped(lensButtons[i]) }
        }
    }

    @objc private func lensTapped(_ sender: UIButton) {
        let i = sender.tag
        guard cameraReady, !busy, presentedViewController == nil else { return }
        guard let dev = lensDevice(i) else { notice("这台设备没有独立的\(Self.lensNames[i])镜头"); return }
        guard i != lens else { notice("当前已使用\(Self.lensNames[i])"); return }
        if shots.isEmpty { switchLens(i, dev); return }
        resetSteady()
        let alert = UIAlertController(title: "切换到\(Self.lensNames[i])并重拍？",
                                      message: "同一组全景需要使用同一镜头。切换成功后将清除本次的 \(shots.count) 张照片。",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "继续拍", style: .cancel))
        alert.addAction(UIAlertAction(title: "切换并重拍", style: .destructive) { [weak self] _ in
            self?.switchLens(i, dev)
        })
        present(alert, animated: true)
    }

    private func switchLens(_ i: Int, _ dev: AVCaptureDevice) {
        guard !busy, cameraReady, let old = input else { return }
        switchingLens = true
        resetSteady()
        refreshUi()
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            // 单摄会话只能容纳一个视频输入。先创建新输入，再在同一个事务里移除、尝试、回滚。
            var installed: AVCaptureDeviceInput? = old
            if let next = try? AVCaptureDeviceInput(device: dev) {
                self.session.beginConfiguration()
                self.session.removeInput(old)
                if self.session.canAddInput(next) {
                    self.session.addInput(next)
                    installed = next
                } else if self.session.canAddInput(old) {
                    self.session.addInput(old)
                } else {
                    installed = nil
                }
                self.session.commitConfiguration()
                // 不以按钮点击作为切换成功的依据。提交后必须还有可用的照片通道。
                if installed === next && self.photoOutput.connection(with: .video) == nil {
                    self.session.beginConfiguration()
                    self.session.removeInput(next)
                    installed = nil
                    if self.session.canAddInput(old) {
                        self.session.addInput(old)
                        installed = old
                    }
                    self.session.commitConfiguration()
                }
            }
            let result = installed
            DispatchQueue.main.async {
                self.switchingLens = false
                guard let actual = result else {
                    self.cameraReady = false
                    self.refreshUi()
                    self.hud.text = "  无法恢复相机，请重新进入。已拍满 3 张可点完成。  "
                    return
                }
                if actual !== old {
                    self.resetSequence()
                    self.input = actual
                    self.device = actual.device
                    self.lens = i
                    self.readFieldOfView(actual.device)
                }
                self.refreshUi()
                self.notice(actual === old ? "切换失败，仍使用\(Self.lensNames[self.lens])" : "已切换至\(Self.lensNames[i])")
            }
        }
    }

    private func readFieldOfView(_ dev: AVCaptureDevice) {
        let fov = Double(dev.activeFormat.videoFieldOfView)
        fovKnown = fov > 5 && fov < 140
        fovLong = fovKnown ? fov : 67
        guide = PanoGuide(fovLong: fovLong, lon0: 0)
    }

    private func lensDevice(_ i: Int) -> AVCaptureDevice? {
        switch i {
        case 0: return AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
        case 1: return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        default: return AVCaptureDevice.default(.builtInTelephotoCamera, for: .video, position: .back)
        }
    }

    private func refreshUi() {
        highlightLens(trackingLens ?? lens)
        for (i, b) in lensButtons.enumerated() {
            let available = lensDevice(i) != nil
            b.isEnabled = cameraReady && !busy
            b.alpha = available ? 1 : 0.4
            b.tintColor = i == lens ? .systemYellow : .white
            b.backgroundColor = .clear
            b.accessibilityValue = !available ? "不可用" : (i == lens ? "当前镜头" : nil)
        }
        modeBtn.setTitle(plan == .frames ? "定位" : (automatic ? "自动" : "手动"), for: .normal)
        modeBtn.tintColor = automatic ? .white : .systemYellow
        modeBtn.isEnabled = !busy
        let count = guide.captured.filter { $0 }.count
        countLabel.text = started ? "\(count)/\(guide.targets.count)" : ""
        undoBtn.isEnabled = !shots.isEmpty && !busy
        doneBtn.isEnabled = shots.count >= 3 && !busy
        undoBtn.alpha = undoBtn.isEnabled ? 1 : 0.45
        undoBtn.tintColor = .systemYellow
        undoBtn.setTitleColor(.systemYellow, for: .normal)
        undoBtn.backgroundColor = UIColor(white: 0.08, alpha: 0.82)
        doneBtn.alpha = doneBtn.isEnabled ? 1 : 0.35
        shutterBtn.accessibilityValue = "已拍 \(shots.count) 张，完成 \(count) 个目标"
        shutterBtn.isEnabled = haveR && cameraReady && !busy
        shutterDot.alpha = shutterBtn.isEnabled ? 1 : 0.4
        if switchingLens { hud.text = "  正在切换镜头…  " }
        else if !started { updateStartHint() }
        pushOverlay()
    }

    private func notice(_ message: String) {
        noticeUntil = Date().addingTimeInterval(1.6)
        hud.text = "  \(message)  "
    }

    private func updateStartHint() {
        guard !switchingLens, Date() >= noticeUntil else { return }
        if !cameraReady { hud.text = "  正在启动相机…  "; return }
        if plan == .frames { hud.text = "无陀螺仪 · 正对前方，竖握并拍第一张"; return }
        hud.text = haveR ? "  \(Self.lensNames[lens]) · 共 \(guide.targets.count) 个目标，拍满 3 张可完成\n竖直握稳，点快门开始（俯仰 \(Int(pitchDeg().rounded()))°）  " : "  正在读取陀螺仪…\n请把手机竖直握好（屏幕朝向自己）  "
    }

    private func pitchDeg() -> Double {
        let fy = Double(-curR[5])
        return asin(max(-1, min(1, fy))) * 180 / Double.pi
    }

    private func pushOverlay() {
        if plan != .circles { space.look(curR) }
        overlay.R = curR
        overlay.guide = started && haveR && plan != .frames ? guide : nil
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
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(inp) else {
            session.commitConfiguration()
            fail("无法连接后置摄像头")
            return
        }
        session.addInput(inp)
        guard session.canAddOutput(photoOutput) else {
            session.removeInput(inp)
            session.commitConfiguration()
            fail("无法配置照片输出")
            return
        }
        session.addOutput(photoOutput)
        if plan == .frames || restoring { tracker.attach(to:session) }
        session.commitConfiguration()
        device = dev; input = inp
        if !restoring { readFieldOfView(dev) }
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
            let running = self.session.isRunning
            DispatchQueue.main.async {
                guard self.viewIfLoaded?.window != nil else { return }
                self.cameraReady = running
                if running && self.restoring { self.alignResume() }
                self.refreshUi()
                if !running { self.fail("相机启动失败，请重新打开全景拍摄。") }
            }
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
        measuredPose = nil; filtered = nil; prevTs = 0; prevFwd = nil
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
        measuredPose = v
        // Smooth only the viewfinder. Exposure metadata uses the unfiltered pose.
        let sample = simd_quatf(simd_float3x3(rows:[
            SIMD3(v[0],v[1],v[2]),SIMD3(v[3],v[4],v[5]),SIMD3(v[6],v[7],v[8])]))
        if let previous = filtered, dm.timestamp-prevTs < 0.25 {
            let distance = simd_length(previous.act(SIMD3<Float>(0,0,-1))-sample.act(SIMD3<Float>(0,0,-1)))
            let alpha = min(Float(0.94),0.18+distance*11)
            filtered = simd_slerp(previous,sample,alpha)
        } else { filtered = sample }
        let mat = simd_float3x3(filtered ?? sample)
        curR = (0..<9).map { mat[$0%3][$0/3] }
        let f: [Float] = [-v[2], -v[5], -v[8]]
        let now = dm.timestamp
        if let p = prevFwd, prevTs > 0 {
            let dot = Double(max(-1, min(1, f[0] * p[0] + f[1] * p[1] + f[2] * p[2])))
            let dt = now - prevTs
            if dt > 1e-4 { speed = speed * 0.7 + 0.3 * (acos(dot) * 180 / Double.pi / dt) }
        }
        prevFwd = f; prevTs = now
        let first = !haveR
        haveR = ref2dev != nil
        if first && haveR { refreshUi() }
        if !started { if cameraReady { updateStartHint() }; return }
        if canShoot { checkAlign() }
        pushOverlay()
    }

    // MARK: - 对准与拍摄

    private var canShoot: Bool {
        !restoring && trackingLens == nil && haveR && cameraReady && !busy && presentedViewController == nil && !isBeingDismissed
    }

    private func resetSteady() {
        steadyTarget = -1
        overlay.progTarget = -1
        overlay.prog = 0
    }

    private func checkAlign() {
        guard let aim = guide.nearest(curR) else { hud.text = "  目标已拍全，可点完成重新拼接  "; return }
        let tolerance = guide.autoTolerance*(steadyTarget == aim.index ? 1.12 : 0.8)
        let aligned = aim.angle < tolerance
        if !aligned || aim.index != undoneTarget { undoneTarget = nil }
        let auto = automatic && undoneTarget == nil
        if Date() >= noticeUntil {
            let name = guide.targets[aim.index].band.title
            let hint = aligned ? (auto ? "稳住自动拍，或点快门" : "已对准，点快门") : "还差 \(Int(ceil(aim.angle)))° · \(turnHint(aim.index))"
            hud.text = "  \(name) · \(hint)  "
        }
        guard auto, aligned, speed < Self.speedDegS else { resetSteady(); return }
        if steadyTarget != aim.index { steadyTarget = aim.index; steadySince = Date() }
        let elapsed = Date().timeIntervalSince(steadySince) * 1000
        overlay.progTarget = aim.index
        overlay.prog = CGFloat(min(1, elapsed / Self.steadyMs))
        if elapsed >= Self.steadyMs { capture(aim.index) }
    }

    private func turnHint(_ index: Int) -> String {
        let d = guide.targets[index].direction
        let right = d.x * Double(curR[0]) + d.y * Double(curR[3]) + d.z * Double(curR[6])
        let up = d.x * Double(curR[1]) + d.y * Double(curR[4]) + d.z * Double(curR[7])
        if abs(up) > abs(right) { return up > 0 ? "镜头向上" : "镜头向下" }
        return right >= 0 ? "向右转" : "向左转"
    }

    @objc private func shutterTapped() {
        guard canShoot else { return }
        if started {
            if plan == .frames {
                guard let i = nextCell else { capture(nil); return }
                guard guide.manualTarget(curR) == i else { gridHint(); notice("请\(turnHint(i))，对齐后点定位校正"); return }
                pointAtCell(i); capture(i)
            } else { capture(guide.manualTarget(curR)) }
            return
        }
        // 锁定等待也算拍摄中，防止首张和自动快门、连点、换镜头争用。
        capturing = true
        setLocks(true)
        refreshUi()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self = self else { return }
            self.capturing = false
            guard self.canShoot else { self.setLocks(false); self.refreshUi(); return }
            self.lon0 = atan2(Double(-self.curR[2]), Double(self.curR[8]))
            self.guide = PanoGuide(fovLong: self.fovLong, lon0: self.lon0)
            if self.plan != .circles {
                self.space.prepare(self.guide,angle:self.fovLong,framed:self.plan == .frames)
                self.space.look(self.curR)
            }
            self.started = true
            self.capture(self.guide.manualTarget(self.curR))
        }
    }

    private func capture(_ target: Int?) {
        guard canShoot else { return }
        resetSteady()
        guard let c = photoOutput.connection(with: .video), c.isActive else {
            if shots.isEmpty { resetSequence() }
            refreshUi()
            notice("相机暂不可用，请重试")
            return
        }
        capturing = true
        pendingR = plan == .frames ? curR : (measuredPose ?? curR); pendingTarget = target; pendingData = nil
        refreshUi()
        if c.isVideoOrientationSupported { c.videoOrientation = .portrait }
        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    func photoOutput(_ output:AVCapturePhotoOutput,willCapturePhotoFor resolvedSettings:AVCaptureResolvedPhotoSettings) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.capturing, self.plan != .frames, let r = self.measuredPose else { return }
            self.pendingR = r
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        DispatchQueue.main.async { [weak self] in self?.pendingData = data }
    }

    // AVFoundation 出错时可能跳过处理回调。统一在最终回调中结束本次快门。
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let R = self.pendingR, target = self.pendingTarget
            let data = self.pendingData
            self.pendingData = nil
            guard error == nil, let d = data else { self.completeShot(nil); return }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let shot = PanoCaptureViewController.makeShot(d, R, target)
                DispatchQueue.main.async { self?.completeShot(shot) }
            }
        }
    }

    private func completeShot(_ shot: ShotData?) {
        capturing = false
        guard let s = shot else {
            if shots.isEmpty { resetSequence() }
            refreshUi()
            notice("这一张没拍成，请重试")
            return
        }
        if s.soft && presentedViewController == nil {
            automatic = false; capturing = true
            let alert = UIAlertController(title:"这张细节较少",message:"可能有抖动，或画面本身缺少纹理。",preferredStyle:.alert)
            alert.addAction(UIAlertAction(title:"保留",style:.default) { _ in
                var kept = s; kept.soft = false; self.completeShot(kept)
            })
            alert.addAction(UIAlertAction(title:"重拍",style:.cancel) { _ in
                self.capturing = false; if self.shots.isEmpty { self.resetSequence() }; self.refreshUi()
            })
            present(alert,animated:true); return
        }
        undoneTarget = nil
        shots.append(s); persist()
        if plan != .circles { space.freeze(s.jpg,s.R,s.target) }
        if let i = s.target { guide.captured[i] = true }
        else { notice("已补拍 · 共 \(shots.count) 张，未占用目标圈") }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        refreshUi()
        if plan == .frames { gridHint() }
        if guide.captured.allSatisfy({ $0 }) { notice("目标已拍齐，可撤销最后一张或点完成拼接") }
    }

    private static func makeShot(_ d: Data, _ R: [Float], _ target: Int?) -> ShotData? {
        guard let cg = PanoStore.decode(d, maxW: keepLong) else { return nil }
        let img = UIImage(cgImage: cg)
        guard let jpg = img.jpegData(compressionQuality: 0.9) else { return nil }
        return ShotData(jpg: jpg, w: cg.width, h: cg.height, R: R, target: target,soft:StudioProfile.current["模糊提示"] == 0 && ImageGuide.sharpness(cg) < 3.2)
    }

    private func resetSequence() {
        if started { setLocks(false) }
        guide = PanoGuide(fovLong: fovLong, lon0: 0)
        started = false
        undoneTarget = nil
        shots.removeAll(); persist()
        if plan != .circles { space.clear() }
        if plan == .frames { gridYaw = 0; gridPitch = 0; curR = PanoramaSpace.pose(yaw:0,pitch:0) }
        resetSteady()
        noticeUntil = .distantPast
    }

    @objc private func undoTapped() {
        guard !busy, let shot = shots.popLast() else { return }
        resetSteady()
        if plan != .circles { space.undo() }
        if let i = shot.target {
            guide.captured[i] = false
            undoneTarget = i    // 停在刚撤销的位置时不立即自动重拍
        }
        if shots.isEmpty { resetSequence() } else { persist() }
        refreshUi()
        notice("已撤销 · 剩余 \(shots.count) 张")
    }

    @objc private func backTapped() {
        guard !busy else { return }
        if shots.isEmpty { dismiss(animated: true); return }
        resetSteady()
        let a = UIAlertController(title: "结束本次拍摄？", message: "已经拍了 \(shots.count) 张，可保存草稿后继续。", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "继续拍", style: .cancel))
        a.addAction(UIAlertAction(title:"保存草稿并退出",style:.default) { _ in
            let dir = self.directory,expected = self.shots.map { $0.name }
            self.automatic = false
            Self.io.async {
                let bytes = try? Data(contentsOf:dir.appendingPathComponent("draft.json"))
                let record = bytes.flatMap { try? JSONDecoder().decode(Draft.self,from:$0) }
                let saved = record?.frames.map { $0.name } == expected
                DispatchQueue.main.async { if saved { self.dismiss(animated:true) } else { self.notice("未能保存草稿") } }
            }
        })
        a.addAction(UIAlertAction(title: "放弃", style: .destructive) { _ in
            self.automatic = false
            let dir = self.directory; Self.io.async { try? FileManager.default.removeItem(at:dir) }
            self.dismiss(animated:true)
        })
        present(a, animated: true)
    }

    @objc private func doneTapped() {
        if busy { return }
        if shots.count < 3 { notice("至少拍 3 张才能拼接"); return }
        resetSteady()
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
        let kinds = guide.targets.map { $0.band }
        let auto = ProcessInfo.processInfo.physicalMemory >= 3_500_000_000 ? 6144 : 4096
        let limit = [auto,8192,12288,16384][StudioProfile.current["拼接上限"]]
        let room = Double(os_proc_available_memory())
        let outputLimit = room > 3.4e9 ? 16384 : (room > 2.2e9 ? 12288 : (room > 1.25e9 ? 8192 : (room > 7.5e8 ? 6144:4096)))
        let budget = min(limit > 6144 ? 850e6:201_326_592,room*0.23)
        let side = min(Double(list.map { max($0.w,$0.h) }.min() ?? 1280),sqrt(budget/(4*Double(max(1,list.count)))))
        let detailLimit = Int(side * .pi / tan(max(10,fov) * .pi/360))
        let outW = [16384,12288,8192,6144,4096,3072,2048].first { $0 <= min(limit,outputLimit,max(4096,detailLimit)) } ?? 2048
        a.message = "输出 \(outW) × \(outW/2) · 根据原片细节与内存调整"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in self?.runStitch(list, kinds, fov, fovOk, lon, outW) }
    }

    private func setProgress(_ f: Float, _ m: String) {
        DispatchQueue.main.async { [weak self] in self?.progressAlert?.message = m + "  \(Int((f * 100).rounded()))%" }
    }

    private func runStitch(_ list: [ShotData], _ kinds: [PanoGuide.Band], _ fov: Double, _ fovOk: Bool, _ lon: Double, _ outW: Int) {
        var meta: PanoMeta? = nil, err: String? = nil
        do {
            var input: [PanoShot] = []
            var zenith: PanoShot? = nil, nadir: PanoShot? = nil
            // 长焦可能有数百张。只限制拼接时的 RGBA 工作图，.sphere 内仍保留原始 JPEG。
            let memoryBudgetBytes = min(outW > 6144 ? 850e6:201_326_592,Double(os_proc_available_memory())*0.23)
            let photoCount = max(list.count, 1)
            let bytesPerPixelAcrossPhotos = 4.0 * Double(photoCount)
            let maxDecodeSide = Int(sqrt(memoryBudgetBytes / bytesPerPixelAcrossPhotos))
            let decodeLong = min(3072, maxDecodeSide)
            for (i, sd) in list.enumerated() {
                if cancelStitch { throw PanoStitchCancelled() }
                if i % 8 == 0 { setProgress(0.1 * Float(i) / Float(list.count), "读取照片…") }
                guard let cg = PanoStore.decode(sd.jpg, maxW: decodeLong) else { throw PanoError.message("第 \(i + 1) 张照片读取失败") }
                guard let px = PanoStore.rgbaBytes(cg) else { throw PanoError.message("第 \(i + 1) 张照片转换失败") }
                let shot = PanoShot(w: cg.width, h: cg.height, rgba: px, R: PanoStitcher.rotateYaw(sd.R, -lon))
                let kind = sd.target.map { kinds[$0] }
                if kind == .zenith { zenith = shot } else if kind == .nadir { nadir = shot } else { input.append(shot) }
            }
            let res = try PanoStitcher.stitchSpherical(input, fovLongDeg: fov, zenith: zenith, nadir: nadir, outW: outW) { [weak self] f, m in
                self?.setProgress(0.1 + f * 0.8, m)
                return !(self?.cancelStitch ?? true)
            }
            setProgress(0.93, "压缩 JPEG…")
            guard let img = PanoCaptureViewController.image(res.rgba, res.w, res.h), let pano = img.jpegData(compressionQuality: 0.92) else { throw PanoError.message("压缩失败（内存不足？）") }
            var p = PanoParsed()
            p.name = PanoStore.defName(); p.source = "camera"; p.ext = "jpg"; p.w = res.w; p.h = res.h
            p.pano = pano; p.thumb = try PanoStore.makeThumb(pano); p.created = Int64(Date().timeIntervalSince1970 * 1000); p.coverage = res.coverage
            // 保存拼接信息和原始照片（使用选定的长边上限），以后能重新拼接 / 排查问题
            let st: [String: Any] = ["method": plan == .frames ? "visual-grid" : "gyro", "platform": "ios", "fovLong": (fov * 100).rounded() / 100, "fovKnown": fovOk,
                                     "outW": res.w, "steps": guide.horizontalCount, "rings": guide.ringCount, "targets": kinds.count,
                                     "zenith": zenith != nil, "nadir": nadir != nil, "lens": lens,
                                     "gains": res.gains.map { (Double($0) * 1000).rounded() / 1000 }]
            var orig: [[String: Any]] = []
            for (i, sd) in list.enumerated() {
                let fn = String(format: "originals/%03d.jpg", i + 1)
                let R2 = PanoStitcher.rotateYaw(sd.R, -lon)
                let role = sd.target.map { kinds[$0].role } ?? "manual"
                orig.append(["file": fn, "width": sd.w, "height": sd.h, "fov": (fov * 100).rounded() / 100, "role": role, "target": sd.target.map { $0 as Any } ?? NSNull(),
                             "R": R2.map { (Double($0) * 1e6).rounded() / 1e6 }])
                p.extras.append((fn, sd.jpg))
            }
            p.manifest = ["stitch": st, "originals": orig]
            setProgress(0.97, "保存…")
            meta = try PanoStore.shared.add(p)
            let dir = directory; Self.io.async { try? FileManager.default.removeItem(at:dir) }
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
                    else if let coverage = m.coverage, coverage < 0.995 {
                        warn = "实际拍到约 \(Int((coverage * 100).rounded()))% 的球面，空缺区域已用周围颜色填补。"
                    }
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

    static func image(_ rgba: [UInt8], _ w: Int, _ h: Int) -> UIImage? {
        guard let prov = CGDataProvider(data: Data(rgba) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// 实线圈是目标的实际投影，虚线圈和箭头提示画面外的目标。
private final class PanoShootOverlay: UIView {
    var R: [Float] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
    var guide: PanoGuide?
    var progTarget = -1
    var prog: CGFloat = 0

    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let cx = bounds.midX, cy = bounds.midY
        c.setShadow(offset: .zero, blur: 3, color: UIColor.black.cgColor)
        c.setStrokeColor(UIColor.white.cgColor); c.setLineWidth(1.5)
        c.move(to: CGPoint(x: cx - 12, y: cy)); c.addLine(to: CGPoint(x: cx + 12, y: cy))
        c.move(to: CGPoint(x: cx, y: cy - 12)); c.addLine(to: CGPoint(x: cx, y: cy + 12))
        c.strokePath()
        guard let guide = guide, cx > 36, cy > 36 else { return }
        let nearest = guide.nearest(R)?.index
        let markers = guide.markers(R)
        var centers: [CGPoint] = []
        for m in markers {
            let r: CGFloat = 16
            let x = min(bounds.width-24,max(24,cx+CGFloat(m.x)*cx))
            let y = min(bounds.height-24,max(24,cy+CGFloat(m.y)*cy))
            if m.edge && m.index != nearest && centers.contains(where: { hypot($0.x - x, $0.y - y) < 44 }) { continue }
            centers.append(CGPoint(x: x, y: y))
            let circle = CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)
            if guide.captured[m.index] {
                c.setFillColor(UIColor.systemGreen.cgColor)
                c.fillEllipse(in: circle)
                c.setStrokeColor(UIColor.white.cgColor); c.setLineWidth(2.5)
                c.move(to: CGPoint(x: x - 7, y: y)); c.addLine(to: CGPoint(x: x - 2, y: y + 6))
                c.addLine(to: CGPoint(x: x + 8, y: y - 7)); c.strokePath()
                continue
            }
            let color: UIColor = m.index == nearest ? .systemYellow : .white
            c.setStrokeColor(color.cgColor)
            c.setLineWidth(3)
            if m.edge {
                c.setFillColor(UIColor(white: 0, alpha: 0.55).cgColor)
                c.fillEllipse(in: circle)
                c.saveGState()
                c.setLineDash(phase: 0, lengths: [5, 4])
                c.strokeEllipse(in: circle)
                c.restoreGState()
                c.saveGState()
                c.translateBy(x: x, y: y)
                c.rotate(by: atan2(y - cy, x - cx))
                c.move(to: CGPoint(x: -4, y: -7)); c.addLine(to: CGPoint(x: 4, y: 0))
                c.addLine(to: CGPoint(x: -4, y: 7)); c.strokePath()
                c.restoreGState()
            } else {
                c.strokeEllipse(in: circle)
                if m.index == progTarget && prog > 0 {
                    c.setLineWidth(5)
                    c.addArc(center: CGPoint(x: x, y: y), radius: r + 6, startAngle: -.pi / 2,
                             endAngle: -.pi / 2 + 2 * .pi * prog, clockwise: false)
                    c.strokePath()
                }
            }
            let band = guide.targets[m.index].band
            if m.edge || (m.index == nearest && band != .horizon) {
                let label = NSAttributedString(string: band.title, attributes: [
                    .font: UIFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: color])
                let size = label.size()
                let left = max(5, min(bounds.width - size.width - 5, x - size.width / 2))
                label.draw(at: CGPoint(x: left, y: y > bounds.height - 54 ? y - size.height - 25 : y + 25))
            }
        }
    }
}
