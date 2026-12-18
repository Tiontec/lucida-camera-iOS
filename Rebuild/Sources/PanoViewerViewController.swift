import UIKit
import MetalKit
import PhotosUI
import simd

/// 360° 球形全景查看器（3.5.0）。做法和网页版、安卓版一致：画一个铺满屏幕的方块，片元着色器按每个像素的视线方向反算经纬度，
/// 再到 2:1 等距柱状图里取色——没有球体网格，所以不会有接缝和拉伸。
///   投影约定（与网页版、.sphere 文件一致）：相机朝 -z，x 向右，y 向上；lon = atan2(x, -z)，lat = asin(y)；
///   u = lon/2π + 0.5，v = 0.5 − lat/π（v = 0 在图片最上面）。
///   视角矩阵 R = ryF(yaw) · rx(pitch)；细节层级 L 由「一个屏幕像素对应多少角度」算出，避免 lon 回绕处出现一条接缝线。
/// 手势：单指拖动环视（带惯性），双指捏合改视野（25°~110°，默认 75°），轻点一下隐藏 / 显示按钮。
struct PanoUniforms {
    var M: simd_float3x3
    var S: SIMD2<Float>
    var P: SIMD2<Float>          // 一个屏幕像素在 −1..1 的画面坐标里有多大
    var W: Float                 // 贴图宽度（像素）
}

final class PanoViewerViewController: UIViewController, MTKViewDelegate, UIGestureRecognizerDelegate, PHPickerViewControllerDelegate {
    /// 重命名 / 删除 / 导出之后，通知列表刷新
    var onChanged: (() -> Void)?

    private var meta: PanoMeta
    private let mtk = MTKView()
    private var device: MTLDevice?
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var sampler: MTLSamplerState?
    private var texture: MTLTexture?
    private var texW: Float = 1

    // 视角
    private var yaw: Float = 0, pitch: Float = 0, fov: Float = 75
    private var vy: Float = 0, vp: Float = 0
    private var link: CADisplayLink?
    private var lastTs: CFTimeInterval = 0
    /// 视野范围（度）：放大到 5°、缩小到 170°，默认 75°（3.8.1：原来是 25°~110°）。再小只会更糊；接近 180° 时投影会失效，所以不放更大
    private static let fovMin: Float = 5, fovMax: Float = 170

    // 界面
    private let bar = UIView()
    private let barGrad = CAGradientLayer()
    private let titleLabel = UILabel(), subLabel = UILabel()
    private let hint = UILabel(), loadingLabel = UILabel()
    private var immersive = false
    private var loadSeq = 0
    private var pendingAlert: (String, String)?          // 视图还没出现时发生的错误，等出现后再弹

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct VOut { float4 pos [[position]]; float2 p; };
    vertex VOut pano_vs(uint vid [[vertex_id]]) {
        float2 v[4] = { float2(-1.0, -1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0, 1.0) };
        VOut o; o.pos = float4(v[vid], 0.0, 1.0); o.p = v[vid]; return o;
    }
    struct U { float3x3 M; float2 S; float2 P; float W; };
    fragment float4 pano_fs(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]], sampler smp [[sampler(0)]], constant U& u [[buffer(0)]]) {
        float a = in.p.x * u.S.x, b = in.p.y * u.S.y;
        float3 d = normalize(float3(a, b, -1.0));
        float3 w = u.M * d;
        float lon = atan2(w.x, -w.z);
        float lat = asin(clamp(w.y, -1.0, 1.0));
        float2 uv = float2(lon * 0.15915494 + 0.5, 0.5 - lat * 0.31830989);
        // 细节层级按「这个像素在球面上对应多大的角度」逐像素算（宽视野下边缘的像素比中心的小得多，用中心值会把边缘糊掉）
        float n2 = 1.0 + a * a + b * b;
        float gx = sqrt(1.0 + b * b) / n2 * u.S.x * u.P.x;
        float gy = sqrt(1.0 + a * a) / n2 * u.S.y * u.P.y;
        float lod = max(0.0, log2(max(1e-6, u.W * max(gx, gy) * 0.15915494)));
        return float4(tex.sample(smp, uv, level(lod)).rgb, 1.0);
    }
    """

    init(meta: PanoMeta) {
        self.meta = meta
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }
    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { [] }

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        overrideUserInterfaceStyle = .dark
        setupMetal()
        mtk.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(mtk)
        NSLayoutConstraint.activate([
            mtk.leadingAnchor.constraint(equalTo: view.leadingAnchor), mtk.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mtk.topAnchor.constraint(equalTo: view.topAnchor), mtk.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        mtk.alpha = 0
        setupBar()
        setupGestures()

        loadingLabel.text = "正在载入全景…"
        loadingLabel.font = .systemFont(ofSize: 14); loadingLabel.textColor = UIColor(white: 1, alpha: 0.8)
        loadingLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingLabel)
        hint.text = "拖动画面环视 · 双指缩放 · 轻点隐藏按钮"
        hint.font = .systemFont(ofSize: 13); hint.textColor = UIColor(white: 1, alpha: 0.8); hint.alpha = 0
        hint.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hint)
        NSLayoutConstraint.activate([
            loadingLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor), loadingLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            hint.centerXAnchor.constraint(equalTo: view.centerXAnchor), hint.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 120),
        ])
        loadPanorama()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        barGrad.frame = bar.bounds
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let a = pendingAlert { pendingAlert = nil; panoAlert(a.0, a.1) }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopFling()
    }

    deinit { link?.invalidate() }

    // MARK: - Metal

    private func setupMetal() {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        device = dev
        queue = dev.makeCommandQueue()
        mtk.device = dev
        mtk.colorPixelFormat = .bgra8Unorm
        mtk.framebufferOnly = true
        mtk.isPaused = true
        mtk.enableSetNeedsDisplay = true
        mtk.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        mtk.delegate = self
        do {
            let lib = try dev.makeLibrary(source: PanoViewerViewController.shader, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: "pano_vs")
            d.fragmentFunction = lib.makeFunction(name: "pano_fs")
            d.colorAttachments[0].pixelFormat = mtk.colorPixelFormat
            pipeline = try dev.makeRenderPipelineState(descriptor: d)
        } catch {
            pipeline = nil
            pendingAlert = ("无法显示", "显示全景用的着色器编译失败：\(error.localizedDescription)")
        }
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear; sd.magFilter = .linear; sd.mipFilter = .linear
        sd.sAddressMode = .repeat; sd.tAddressMode = .clampToEdge                // 经度方向回绕
        sampler = dev.makeSamplerState(descriptor: sd)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { mtk.setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard let tex = texture, let pso = pipeline, let smp = sampler, let q = queue,
              let rp = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cb = q.makeCommandBuffer(), let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
        enc.setRenderPipelineState(pso)
        enc.setFragmentTexture(tex, index: 0)
        enc.setFragmentSamplerState(smp, index: 0)
        let count = divided ? 2:1
        let size = CGSize(width:view.drawableSize.width/CGFloat(count),height:view.drawableSize.height)
        var u = Self.projection(size:size,yaw:yaw,pitch:pitch,fov:fov,texW:texW)
        enc.setFragmentBytes(&u,length:MemoryLayout<PanoUniforms>.stride,index:0)
        for eye in 0..<count {
            let viewport = MTLViewport(originX:Double(eye)*Double(size.width),originY:0,width:Double(size.width),height:Double(size.height),znear:0,zfar:1)
            enc.setViewport(viewport)
            enc.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
        }
        enc.endEncoding()
        cb.present(drawable)
        cb.commit()
    }

    nonisolated static func projection(size:CGSize,yaw:Float,pitch:Float,fov:Float,texW:Float) -> PanoUniforms {
        let w = max(1, Float(size.width)), h = max(1, Float(size.height))
        let cy = cosf(yaw), sy = sinf(yaw), cp = cosf(pitch), sp = sinf(pitch)
        let a: [Float] = [cy, 0, -sy, 0, 1, 0, sy, 0, cy]              // ryF(yaw) = ry(-yaw)
        let b: [Float] = [1, 0, 0, 0, cp, -sp, 0, sp, cp]              // rx(pitch)
        var r = [Float](repeating: 0, count: 9)                        // R = a · b（按行存放）
        for i in 0..<3 {
            for j in 0..<3 {
                let t0: Float = a[i * 3] * b[j]
                let t1: Float = a[i * 3 + 1] * b[3 + j]
                let t2: Float = a[i * 3 + 2] * b[6 + j]
                r[i * 3 + j] = t0 + t1 + t2
            }
        }
        // 第 j 列 = R 的第 j 列，这样着色器里 M * d 就是 R * d
        let m = simd_float3x3(columns: (SIMD3<Float>(r[0], r[3], r[6]), SIMD3<Float>(r[1], r[4], r[7]), SIMD3<Float>(r[2], r[5], r[8])))
        let ty = tanf(fov * Float.pi / 360)
        let tx = ty * w / h
        return PanoUniforms(M: m, S: SIMD2<Float>(tx, ty), P: SIMD2<Float>(2 / w, 2 / h), W: texW)
    }

    // MARK: - 载入

    private func maxTexWidth() -> Int { ProcessInfo.processInfo.physicalMemory >= 3_500_000_000 ? 8192 : 4096 }

    private func loadPanorama() {
        guard let dev = device, pipeline != nil else { loadingLabel.text = "这台设备不支持 Metal，无法 3D 查看全景（仍可导出文件）"; return }
        loadSeq += 1
        let seq = loadSeq, id = meta.id, cap = maxTexWidth()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var tex: MTLTexture? = nil, err: String? = nil, w: Float = 1
            do {
                let (data, _) = try PanoStore.shared.readPanorama(id)
                guard let cg = PanoStore.decode(data, maxW: cap) else { throw PanoError.message("全景图损坏或内存不足，无法解码") }
                w = Float(cg.width)
                tex = try PanoViewerViewController.makeTexture(cg, dev)
            } catch { err = error.localizedDescription }
            let texOut = tex, errOut = err, wOut = w
            DispatchQueue.main.async {
                guard let self = self, seq == self.loadSeq else { return }
                self.loadingLabel.isHidden = true
                if let t = texOut {
                    self.texture = t; self.texW = wOut
                    self.mtk.setNeedsDisplay()
                    UIView.animate(withDuration: 0.22, delay: 0.1) { self.mtk.alpha = 1 }
                    self.hint.alpha = 1
                    UIView.animate(withDuration: 0.5, delay: 3.2) { self.hint.alpha = 0 }
                } else {
                    self.panoAlert("打开失败", errOut ?? "读取失败")
                }
            }
        }
    }

    /// 把 CGImage 变成 Metal 贴图。不用 MTKTextureLoader：它对 ImageIO 解出来的图片（可能是 BGRA、YCbCr、不同色彩空间）的格式判断不可靠，
    /// 实测会让红蓝通道对调（棕色沙发变蓝、橙色天空变紫）。这里自己画进固定的 R、G、B、X 内存（sRGB），按 256 行一条分段上传，
    /// 再用 GPU 生成 mipmap，颜色和通道顺序完全由我们控制，也不需要一块整张图大小的临时内存。
    private static func makeTexture(_ cg: CGImage, _ dev: MTLDevice) throws -> MTLTexture {
        let w = cg.width, h = cg.height
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        desc.usage = .shaderRead
        guard let tex = dev.makeTexture(descriptor: desc) else { throw PanoError.message("GPU 贴图创建失败（图片可能太大）") }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let band = 256
        var buf = [UInt8](repeating: 0, count: w * band * 4)
        var y0 = 0
        while y0 < h {
            let rows = min(band, h - y0)
            let ok: Bool = buf.withUnsafeMutableBytes { raw in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: rows, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                ctx.interpolationQuality = .none
                // 让图片的第 y0 ~ y0+rows 行正好落在这条缓冲的第 0 ~ rows 行（缓冲第 0 行 = 最上面一行）
                ctx.draw(cg, in: CGRect(x: 0, y: -(h - y0 - rows), width: w, height: h))
                return true
            }
            if !ok { throw PanoError.message("图片转换失败（内存不足？）") }
            if !PanoStore.bitmapTopFirst { PanoStore.flipRows(&buf, width: w, rows: rows) }     // 万一内存里是「下在前」，翻回来（见 PanoStore.bitmapTopFirst）
            buf.withUnsafeBytes { raw in
                if let p = raw.baseAddress { tex.replace(region: MTLRegionMake2D(0, y0, w, rows), mipmapLevel: 0, withBytes: p, bytesPerRow: w * 4) }
            }
            y0 += rows
        }
        if let q = dev.makeCommandQueue(), let cb = q.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
        }
        return tex
    }

    // MARK: - 顶栏

    private func setupBar() {
        bar.translatesAutoresizingMaskIntoConstraints = false
        barGrad.colors = [UIColor(white: 0, alpha: 0.55).cgColor, UIColor(white: 0, alpha: 0).cgColor]
        bar.layer.addSublayer(barGrad)
        view.addSubview(bar)

        let back = roundButton("chevron.left", #selector(backTapped))
        let more = roundButton("ellipsis", #selector(moreTapped))
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold); titleLabel.textColor = .white; titleLabel.textAlignment = .center
        subLabel.font = .systemFont(ofSize: 11); subLabel.textColor = UIColor(white: 1, alpha: 0.6); subLabel.textAlignment = .center
        refreshTitles()
        let col = UIStackView(arrangedSubviews: [titleLabel, subLabel])
        col.axis = .vertical; col.alignment = .fill
        for v in [back, col, more] { v.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview(v) }
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor), bar.trailingAnchor.constraint(equalTo: view.trailingAnchor), bar.topAnchor.constraint(equalTo: view.topAnchor),
            bar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 70),
            back.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            back.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10), back.widthAnchor.constraint(equalToConstant: 42), back.heightAnchor.constraint(equalToConstant: 42),
            more.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            more.topAnchor.constraint(equalTo: back.topAnchor), more.widthAnchor.constraint(equalToConstant: 42), more.heightAnchor.constraint(equalToConstant: 42),
            col.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 8), col.trailingAnchor.constraint(equalTo: more.leadingAnchor, constant: -8),
            col.centerYAnchor.constraint(equalTo: back.centerYAnchor),
        ])
    }

    private func roundButton(_ symbol: String, _ action: Selector) -> UIButton {
        let b = UIButton(type: .system)
        b.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)), for: .normal)
        b.tintColor = .white
        b.backgroundColor = UIColor(white: 0.1, alpha: 0.55)
        b.layer.cornerRadius = 21
        b.addTarget(self, action: action, for: .touchUpInside)
        return b
    }

    private func refreshTitles() {
        titleLabel.text = meta.name
        subLabel.text = PanoStore.fmtDate(meta.created) + " · " + PanoStore.fmtSize(meta.size)
    }

    @objc private func backTapped() { dismiss(animated: true) }

    private var divided = false
    private var pendingPoint:TourPoint?
    private func tourMenu() {
        stopFling()
        let points = TourPoint.load(meta.id)
        let menu = UIAlertController(title:"全景导览",message:"已添加 \(points.count) / 32 个视角。网页包含标记和附图，视频按顺序漫游，每段 2 秒。",preferredStyle:.actionSheet)
        menu.addAction(UIAlertAction(title:"从当前视角链接另一张全景",style:.default) { _ in
            let others = PanoStore.shared.list().filter { $0.id != self.meta.id }
            var choices:[(String,()->Void)] = []
            for item in others {
                choices.append((item.name,{
                    self.addPoint(TourPoint(yaw:self.yaw,pitch:self.pitch,fov:self.fov,title:"前往 "+item.name,picture:nil,destination:item.id))
                }))
            }
            self.toolsMenu("选择目的地",others.isEmpty ? "请先拍摄或导入另一张全景。":"只在本机有效，导出网页时仅保留导览点。",options:choices)
        })
        menu.addAction(UIAlertAction(title:"标记当前视角",style:.default) { _ in
            let box = UIAlertController(title:"导览点名称",message:"用当前方向和缩放比例创建。附图将缩小并去掉定位信息。",preferredStyle:.alert)
            box.addTextField { $0.placeholder = "视角 \(points.count+1)" }
            for title in ["保存","添加图片"] {
                box.addAction(UIAlertAction(title:title,style:.default) { [weak box] _ in
                    let text = String((box?.textFields?.first?.text ?? "").prefix(50))
                    let point = TourPoint(yaw:self.yaw,pitch:self.pitch,fov:self.fov,title:text.isEmpty ? "视角 \(points.count+1)" : text)
                    if title == "保存" { self.addPoint(point); return }
                    self.pendingPoint = point
                    var config = PHPickerConfiguration(); config.filter = .images; config.selectionLimit = 1
                    let picker = PHPickerViewController(configuration:config); picker.delegate = self
                    self.present(picker,animated:true)
                })
            }
            box.addAction(UIAlertAction(title:"取消",style:.cancel)); self.present(box,animated:true)
        })
        menu.addAction(UIAlertAction(title:"导出离线网页",style:.default) { _ in self.exportTour(points,false) })
        if points.count >= 2 {
            menu.addAction(UIAlertAction(title:"导出 1080p 漫游视频",style:.default) { _ in self.exportTour(points,true) })
        }
        for (i,mark) in points.enumerated() {
            menu.addAction(UIAlertAction(title:"\(i+1) · "+mark.title,style:.default) { _ in
                self.yaw = mark.yaw; self.pitch = mark.pitch; self.fov = mark.fov; self.mtk.setNeedsDisplay()
                let box = UIAlertController(title:mark.title,message:nil,preferredStyle:.actionSheet)
                if let target = mark.destination {
                    box.addAction(UIAlertAction(title:"打开关联全景",style:.default) { _ in
                        guard let next = PanoStore.shared.get(target) else { self.panoAlert("关联全景不可用","对应文件已移除。"); return }
                        let viewer = PanoViewerViewController(meta:next); viewer.modalPresentationStyle = .fullScreen
                        self.present(viewer,animated:true)
                    })
                }
                box.addAction(UIAlertAction(title:"查看此视角",style:.cancel))
                box.addAction(UIAlertAction(title:"删除此标记",style:.destructive) { _ in
                    var next = points; next.remove(at:i)
                    do { try TourPoint.save(next,self.meta.id) } catch { self.panoAlert("删除失败",error.localizedDescription) }
                })
                box.popoverPresentationController?.sourceView = self.bar
                self.present(box,animated:true)
            })
        }
        menu.addAction(UIAlertAction(title:"取消",style:.cancel)); menu.popoverPresentationController?.sourceView = bar
        present(menu,animated:true)
    }
    private func addPoint(_ point:TourPoint) {
        do { try TourPoint.save(TourPoint.load(meta.id)+[point],meta.id); panoAlert("已添加导览点",point.title) }
        catch { panoAlert("未保存",error.localizedDescription) }
    }
    func picker(_ picker:PHPickerViewController,didFinishPicking results:[PHPickerResult]) {
        picker.dismiss(animated:true) {
            guard var point = self.pendingPoint,let provider = results.first?.itemProvider else { return }
            self.pendingPoint = nil
            provider.loadObject(ofClass:UIImage.self) { obj,_ in
                let data = (obj as? UIImage)?.preparingThumbnail(of:CGSize(width:480,height:480))?.jpegData(compressionQuality:0.85)
                DispatchQueue.main.async {
                    guard let data = data else { self.panoAlert("添加失败","无法读取图片"); return }
                    point.picture = data.base64EncodedString()
                    self.addPoint(point)
                }
            }
        }
    }
    private func exportTour(_ points:[TourPoint],_ movie:Bool) {
        guard let tex = texture,let q = queue,let pso = pipeline,let smp = sampler else { panoAlert("请稍等","全景尚未加载。"); return }
        let id = meta.id,width = texW
        let box = UIAlertController(title:"导出全景导览",message:"准备中…",preferredStyle:.alert)
        let job = Progress(totalUnitCount:100)
        box.addAction(UIAlertAction(title:"取消",style:.cancel) { _ in job.cancel() })
        present(box,animated:true) {
            DispatchQueue.global(qos:.userInitiated).async {
                let result = Result { ()throws->URL in
                    if !movie { return try TourPoint.web(points,id) }
                    return try TourPoint.render(TourPoint.frames(points,width:width),q,pso,tex,smp) { percent in
                        if Int64(percent) != job.completedUnitCount {
                            job.completedUnitCount = Int64(percent)
                            DispatchQueue.main.async { box.message = "渲染中 \(percent)%" }
                        }
                        return !job.isCancelled
                    }
                }
                DispatchQueue.main.async {
                    if job.isCancelled {
                        if let file = try? result.get() { try? FileManager.default.removeItem(at:file) }
                        return
                    }
                    box.dismiss(animated:true) {
                        do {
                            let file = try result.get()
                            let share = UIActivityViewController(activityItems:[file],applicationActivities:nil)
                            share.completionWithItemsHandler = { _,_,_,_ in try? FileManager.default.removeItem(at:file) }
                            share.popoverPresentationController?.sourceView = self.bar; self.present(share,animated:true)
                        } catch { self.panoAlert("导出失败",error.localizedDescription) }
                    }
                }
            }
        }
    }
    @objc private func moreTapped() {
        let s = UIAlertController(title: meta.name, message: nil, preferredStyle: .actionSheet)
        let m = meta
        s.addAction(UIAlertAction(title:divided ? "退出双屏":"VR 双屏 · 同视角",style:.default) { _ in
            self.divided.toggle(); self.mtk.setNeedsDisplay()
        })
        s.addAction(UIAlertAction(title:"导览点与漫游导出",style:.default) { _ in self.tourMenu() })
        s.addAction(UIAlertAction(title: "全景信息", style: .default) { [weak self] _ in self?.panoInfo(m) })
        s.addAction(UIAlertAction(title: "重置视角", style: .default) { [weak self] _ in self?.resetView() })
        s.addAction(UIAlertAction(title: "重命名", style: .default) { [weak self] _ in
            self?.panoRename(m) { nm in self?.meta.name = nm; self?.refreshTitles(); self?.onChanged?() }
        })
        s.addAction(UIAlertAction(title: "导出 / 分享", style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.panoExportMenu(m, source: self.bar)
        })
        s.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
            self?.panoConfirmDelete(m) { self?.onChanged?(); self?.dismiss(animated: true) }
        })
        s.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = s.popoverPresentationController { pop.sourceView = bar; pop.sourceRect = CGRect(x: bar.bounds.maxX - 40, y: 50, width: 1, height: 1) }
        present(s, animated: true)
    }

    // MARK: - 手势

    private func setupGestures() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        pan.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap))
        tap.delegate = self
        mtk.addGestureRecognizer(pan); mtk.addGestureRecognizer(pinch); mtk.addGestureRecognizer(tap)
    }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        let h = max(1, Float(mtk.bounds.height))
        // 手指粘住画面：画面中心附近 1 点 = 2·tan(视野/2)/屏高 弧度；视野超过 120° 后不再加快（宽视野下转得太猛）。
        // 原来是「一屏高度 = 视野」，视野小时一样，视野大了会明显偏慢
        let k = 2 * tanf(min(fov, 120) * Float.pi / 360) / h
        switch g.state {
        case .began:
            stopFling(); vy = 0; vp = 0
        case .changed:
            let t = g.translation(in: mtk); g.setTranslation(.zero, in: mtk)
            yaw -= Float(t.x) * k; pitch += Float(t.y) * k; clampPitch()     // 手指往右拖 → 画面跟着往右走
            mtk.setNeedsDisplay()
        case .ended, .cancelled:
            let v = g.velocity(in: mtk)
            vy = -Float(v.x) * k; vp = Float(v.y) * k
            startFling()
        default: break
        }
    }

    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        if g.state == .began { stopFling(); vy = 0; vp = 0 }
        if g.state == .changed {
            let s = Float(g.scale); g.scale = 1
            if s > 0 { fov = max(PanoViewerViewController.fovMin, min(PanoViewerViewController.fovMax, fov / s)) }   // 手指张开 → 视野变小（放大）
            mtk.setNeedsDisplay()
        }
    }

    @objc private func onTap() { setImmersive(!immersive) }

    private func setImmersive(_ on: Bool) {
        immersive = on
        UIView.animate(withDuration: 0.26) { self.bar.alpha = on ? 0 : 1 }
        bar.isUserInteractionEnabled = !on
    }

    private func clampPitch() {
        let lim = Float.pi / 2 - 1e-3
        pitch = max(-lim, min(lim, pitch))
    }

    private func resetView() { yaw = 0; pitch = 0; fov = 75; vy = 0; vp = 0; mtk.setNeedsDisplay() }

    // MARK: - 惯性

    private func startFling() {
        guard abs(vy) > 1e-3 || abs(vp) > 1e-3, link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(flingStep(_:)))
        lastTs = 0
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func stopFling() { link?.invalidate(); link = nil }

    @objc private func flingStep(_ l: CADisplayLink) {
        let now = l.timestamp
        let dt = lastTs == 0 ? Float(1.0 / 60.0) : Float(min(0.05, now - lastTs))
        lastTs = now
        if abs(vy) > 1e-3 || abs(vp) > 1e-3 {
            yaw += vy * dt; pitch += vp * dt; clampPitch()
            let f = powf(0.04, dt)                                      // 每秒衰减到 4%
            vy *= f; vp *= f
            mtk.setNeedsDisplay()
        } else { stopFling() }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { false }
}
