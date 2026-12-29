import UIKit
import Photos
import AVFoundation
import ImageIO
import CoreLocation
import Vision

/// 预览只解码小图，最终输出在后台从原件重新渲染。
struct AlbumMedia {
    let entry: DualEntry
    let preview: CGImage
    let data: Data?
    let video: AVAsset?
    var info: AlbumInfoFacts?
    var initial = AlbumEditPlan()
    var hasOriginal = false
    var masterMovie:URL?
    var stillTime:Double?

    var full: CGImage {
        if let data = data, let image = PanoStore.decode(data, maxW: 10000) { return image }
        return preview
    }

    static func load(_ entry: DualEntry, action: AlbumAction) async throws -> AlbumMedia {
        var data: Data?, video: AVAsset?, filename = "", date: Date?, position = ""
        switch entry {
        case .file(let item):
            filename = item.url.lastPathComponent
            date = try? item.url.resourceValues(forKeys: [.creationDateKey]).creationDate
            if entry.isVideo { video = AVURLAsset(url: item.url) }
            else { data = try Data(contentsOf: item.url) }
        case .asset(let asset):
            date = asset.creationDate
            filename = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? ""
            if let c = asset.location?.coordinate, CLLocationCoordinate2DIsValid(c) { position = String(format:"%.4f°, %.4f°", c.latitude, c.longitude) }
            if entry.isVideo {
                let opt = PHVideoRequestOptions()
                opt.isNetworkAccessAllowed = true; opt.deliveryMode = .highQualityFormat
                video = await withCheckedContinuation { continuation in
                    PHImageManager.default().requestAVAsset(forVideo: asset, options: opt) { av, _, _ in
                        continuation.resume(returning: av)
                    }
                }
            } else {
                let opt = PHImageRequestOptions()
                opt.isNetworkAccessAllowed = true; opt.deliveryMode = .highQualityFormat
                if action == .apple || (action == .palette && !asset.hasAdjustments) { opt.version = .original }
                data = await withCheckedContinuation { continuation in
                    PHImageManager.default().requestImageDataAndOrientation(for: asset, options: opt) { bytes, _, _, _ in
                        continuation.resume(returning: bytes)
                    }
                }
            }
        }
        var masterMovie:URL?, recipe:CaptureRecipe?
        var hasOriginal = false
        if action == .palette && entry.ph?.hasAdjustments != true {
            let dir = OriginalVault.folder(entry.id), clip = dir.appendingPathComponent("master.mov")
            let stored = OriginalVault.read(dir)
            if stored != nil && (entry.isVideo || entry.isLive) && FileManager.default.fileExists(atPath:clip.path) {
                masterMovie = clip
                if entry.isVideo { video = AVURLAsset(url:clip); hasOriginal = true; recipe = stored }
            }
            if !entry.isVideo && (!entry.isLive || masterMovie != nil) {
                if stored != nil {
                    for file in ["master.heic","master.jpg"] {
                        if let bytes = try? Data(contentsOf:dir.appendingPathComponent(file)) {
                            data = bytes; hasOriginal = true; recipe = stored; break
                        }
                    }
                }
                if !hasOriginal, let bytes = data, let embedded = TravelingOriginal.read(bytes) {
                    data = embedded.0; recipe = embedded.1; hasOriginal = true
                }
            }
        }
        var image: CGImage?
        if let av = video {
            let gen = AVAssetImageGenerator(asset: av)
            gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width: 1200, height: 1200)
            image = try gen.copyCGImage(at: .zero, actualTime: nil)
        } else if let bytes = data { image = PanoStore.decode(bytes, maxW: 1200) }
        guard let cg = image else { throw PanoError.message("无法读取原件，请检查相册权限或 iCloud 网络连接。") }
        var media = AlbumMedia(entry: entry, preview: cg, data: data, video: video)
        var plan = AlbumEditPlan()
        plan.values = AlbumEditPlan.defaultValues
        media.hasOriginal = hasOriginal; media.masterMovie = masterMovie
        let storedRecipe = OriginalVault.read(OriginalVault.folder(entry.id))
        media.stillTime = storedRecipe?.still
        if hasOriginal, let saved = storedRecipe {
            let original = saved.plan
            plan.inset = original.inset; plan.secondGrade = original.secondGrade; plan.secondValues = original.secondValues
        }
        if let p = recipe {
            if let s = p.studio,s.valid { plan.studio = s.look }
            let bounds:[String:ClosedRange<Double>] = ["风格":0...Double(stylePresets.count-1),
                "滤镜":0...Double(FilterStore.items.count-1),"颜色":(-1)...1,"色调":(-1)...1,
                "质感":0...3,"质感强度":0...100,"颗粒":0...100,"强度":0...100,"浓度":0...100,
                "电影强度":0...1,"锐化":0...1]
            for (key,range) in bounds {
                if let v = p.values[key],range.contains(v) { plan[key] = v }
            }
            if Cinema.stock.contains(p.film) || Cinema.files.contains(p.film) { plan.film = p.film }
        }
        plan.position = position
        if let date = date { plan.date = DateFormatter.localizedString(from:date, dateStyle:.medium, timeStyle:.short) }
        var photoSource: CGImageSource?
        var properties: [CFString:Any]?
        if let bytes = data {
            photoSource = CGImageSourceCreateWithData(bytes as CFData, nil)
            if let src = photoSource, let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString:Any] {
                properties = props
                let exif = props[kCGImagePropertyExifDictionary] as? [CFString:Any]
                var details = [String]()
                if let f = exif?[kCGImagePropertyExifFocalLength] as? NSNumber { details.append(String(format:"%.1f mm",f.doubleValue)) }
                if let a = exif?[kCGImagePropertyExifFNumber] as? NSNumber { details.append("ƒ/\(a)") }
                if let t = exif?[kCGImagePropertyExifExposureTime] as? NSNumber, t.doubleValue > 0 {
                    details.append(t.doubleValue < 1 ? String(format:"1/%.0f s",1/t.doubleValue) : "\(t) s")
                }
                if let iso = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first { details.append("ISO \(iso)") }
                plan.caption = details.joined(separator:"  ")
            }
        }
        if action == .about {
            var info = AlbumInfoFacts()
            info.name = filename
            info.date = date
            info.location = entry.ph?.location
            info.isLive = entry.isLive
            info.format = (filename as NSString).pathExtension.uppercased()
            if info.format.isEmpty { info.format = entry.isVideo ? "视频" : "照片" }
            var lines = [String]()
            if let note = CaptureNote.read(entry.id) {
                lines += ["## 澄影拍摄记录","版本  \(note.version) (\(note.build)) · \(note.device)"]
                if let facts = note.facts { lines.append(facts) }
                if let p = note.plan { lines.append("拍摄时方案快照  \(p.rear.preset) · \(p.filter) · \(p.film)") }
            }
            if let recipe = storedRecipe {
                if lines.isEmpty { lines.append("## 澄影调色") }
                let fields = recipe.values.sorted { $0.key < $1.key }.map { $0.key+" "+String(format:"%.2f",$0.value) }
                lines.append("调色参数  "+fields.joined(separator:" · "))
            }
            lines += ["## 文件信息", "文件类型  " + info.format]
            if let lens = LensInfo.read(entry.id) {
                lines.append("镜头记录  \(lens.name) · 约 \(lens.mm) mm（按水平视角估算）")
            }
            if let bytes = data, let src = photoSource {
                info.bytes = bytes.count
                if CaptureOrigin.hasMarker(bytes, properties: properties) { lines.append("拍摄来源  在澄影录入") }
                if let type = CGImageSourceGetType(src) { lines.append("格式  " + (type as String)) }
                if let props = properties {
                    info.readPhoto(src, props: props)
                    if let profile = props[kCGImagePropertyProfileName] as? String { lines.append("色彩配置  " + profile) }
                    if info.width > 0, info.height > 0 {
                        let w = info.width, h = info.height
                        var a = w,b = h
                        while b != 0 { (a,b) = (b,a % b) }
                        if a > 0 { lines.append(String(format:"像素  %.2f MP    比例  %d ∶ %d",Double(w)*Double(h)/1e6,w/a,h/a)) }
                    }
                    if let model = props[kCGImagePropertyColorModel] as? String { lines.append("颜色模型  " + model) }
                    if let depth = props[kCGImagePropertyDepth] as? NSNumber { lines.append("位深  \(depth) bit / 通道") }
                    if let alpha = props[kCGImagePropertyHasAlpha] as? Bool { lines.append("透明通道  " + (alpha ? "有" : "无")) }
                    if let dpi = props[kCGImagePropertyDPIWidth] as? NSNumber { lines.append("水平分辨率  \(dpi) DPI") }
                    if let t = props[kCGImagePropertyTIFFDictionary] as? [CFString:Any] {
                        if let name = t[kCGImagePropertyTIFFMake] as? String { lines.append("制造商  " + name) }
                        if let app = t[kCGImagePropertyTIFFSoftware] as? String { lines.append("软件  " + app) }
                    }
                    if let e = props[kCGImagePropertyExifDictionary] as? [CFString:Any] {
                        if let time = e[kCGImagePropertyExifDateTimeOriginal] as? String { lines.append("原始拍摄时间  " + time) }
                        if let mm = e[kCGImagePropertyExifFocalLength] as? NSNumber { lines.append(String(format:"实际焦距  %.1f mm",mm.doubleValue)) }
                        if let mm = e[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber { lines.append("等效焦距  \(mm) mm") }
                        if let wb = e[kCGImagePropertyExifWhiteBalance] as? NSNumber { lines.append("白平衡  " + (wb.intValue == 0 ? "自动" : "手动")) }
                        if let flash = e[kCGImagePropertyExifFlash] as? NSNumber { lines.append("闪光灯  " + (flash.intValue & 1 == 1 ? "已闪光" : "未闪光")) }
                    }
                }
            }
            if let clip = video, let track = clip.tracks(withMediaType:.video).first {
                info.readVideo(clip, track: track)
                if clip.duration.seconds.isFinite { lines.append(String(format:"时长  %.2f 秒",clip.duration.seconds)) }
                lines.append(String(format:"帧率  %.2f fps",track.nominalFrameRate))
                lines.append(String(format:"视频码率  %.2f Mbps",track.estimatedDataRate/1e6))
                lines.append("音轨  \(clip.tracks(withMediaType:.audio).count)")
                if let file = (clip as? AVURLAsset)?.url, let size = try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize {
                    info.bytes = size
                    lines.append(String(format:"视频大小  %.2f MB",Double(size)/1e6))
                }
            }
            if case .asset(let asset) = entry {
                if info.width <= 0 || info.height <= 0 {
                    info.width = asset.pixelWidth
                    info.height = asset.pixelHeight
                }
                lines.append("## 系统相册")
                if asset.mediaSubtypes.contains(.photoScreenshot) { lines.append("屏幕截图") }
                if asset.mediaSubtypes.contains(.photoHDR) { lines.append("HDR 照片") }
                if asset.mediaSubtypes.contains(.photoPanorama) { lines.append("全景照片") }
                if asset.mediaSubtypes.contains(.videoHighFrameRate) { lines.append("高帧率视频") }
                lines.append(asset.isFavorite ? "已收藏" : "未收藏")
                if let modified = asset.modificationDate { lines.append("修改时间  " + DateFormatter.localizedString(from:modified,dateStyle:.medium,timeStyle:.medium)) }
                for resource in PHAssetResource.assetResources(for:asset) where resource.type == .pairedVideo {
                    lines.append("配对视频  " + resource.originalFilename)
                }
            }
            if storedRecipe != nil { lines.append("已记录本机调色参数") }
            info.details = lines.filter { !$0.isEmpty }
            media.info = info
        }
        if action == .spatial {
            let request = VNGenerateAttentionBasedSaliencyImageRequest()
            try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
            if let result = request.results?.first {
                let map = CIImage(cvPixelBuffer: result.pixelBuffer)
                plan.selection = AlbumRepair.context.createCGImage(map, from: map.extent)
            }
        }
        media.initial = plan
        return media
    }

    static func temp(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    }

    func pairedMovie(_ url: URL) async throws -> AVAsset {
        if let url = masterMovie { return AVURLAsset(url:url) }
        guard case .asset(let asset) = entry,
              let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .pairedVideo }) else {
            throw PanoError.message("找不到实况视频，原件已保留。")
        }
        let opt = PHAssetResourceRequestOptions(); opt.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: opt)
        return AVURLAsset(url: url)
    }

    static func exportMovie(_ asset: AVAsset, to output: URL, plan: AlbumEditPlan, action: AlbumAction = .edit) async throws {
        let grade = plan.grade()
        let prefer = StudioProfile.current["视频导出"] == 1
        let canHEVC = prefer && AVAssetExportSession.exportPresets(compatibleWith:asset).contains(AVAssetExportPresetHEVCHighestQuality)
        guard let export = AVAssetExportSession(asset:asset, presetName:canHEVC ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality),
              let track = asset.tracks(withMediaType:.video).first else { throw PanoError.message("无法导出这段视频") }
        let size = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform).standardized.size
        let test = CIImage(color:.black).cropped(to:CGRect(origin:.zero,size:size))
        let extent = plan.render(test, grade: grade).extent
        let target = CGSize(width:max(2,floor(extent.width/2)*2), height:max(2,floor(extent.height/2)*2))
        // Rasterize static text once for the entire clip. Glass blur and Polaroid geometry need each source frame.
        let flat = action == .watermark && ![0,3].contains(Int(plan["版式"]))
        let overlay = flat ? plan.finish(CIImage(color:.clear).cropped(to:extent),action:action) : nil
        let composition = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            let frame = plan.render(request.sourceImage,grade:grade)
            let result = overlay?.composited(over:frame) ?? plan.finish(frame,action:action)
            let scale = CGAffineTransform(scaleX:target.width/result.extent.width, y:target.height/result.extent.height)
            request.finish(with:result.transformed(by:scale), context:AlbumRepair.context)
        })
        composition.renderSize = target
        if track.minFrameDuration.isValid && track.minFrameDuration.seconds > 0 { composition.frameDuration = track.minFrameDuration }
        else if track.nominalFrameRate > 0 { composition.frameDuration = CMTime(seconds:1/Double(track.nominalFrameRate),preferredTimescale:60000) }
        export.videoComposition = composition
        let tags = asset.metadata(forFormat:.quickTimeMetadata)
        if tags.contains(where:{ $0.identifier == .quickTimeMetadataSoftware && $0.stringValue?.hasPrefix(CaptureOrigin.signature) == true }) {
            export.metadata = tags
        }
        export.outputURL = output; export.outputFileType = .mov
        await export.export()
        if export.status != .completed { throw export.error ?? PanoError.message("视频导出未完成") }
    }

    func save(_ plan: AlbumEditPlan, action: AlbumAction) async throws -> String? {
        let palette = action == .palette
        let restore = palette && plan.studio.look.values.isEmpty && hasOriginal && plan.secondGrade == nil && plan.grade().isNeutral && plan.film == Cinema.stock[0] && plan["锐化"] == 0
        let jpeg = data?.starts(with:[255,216]) ?? false
        let jpg = Self.temp(restore && !jpeg ? "heic" : "jpg"), mov = Self.temp("mov"), live = Self.temp("mov")
        let owner = entry.isVideo ? mov : jpg
        let recipe = CaptureRecipe(edit:plan,still:stillTime)
        let dir = palette && !restore ? try OriginalVault.prepare(owner,recipe:recipe) : nil
        defer { for url in [jpg,mov,live] { try? FileManager.default.removeItem(at:url) } }
        if restore, let bytes = data { try bytes.write(to:jpg) }
        else if !entry.isVideo {
            try autoreleasepool {
                let source:CIImage
                if let fixed = plan.repaired { source = CIImage(cgImage:fixed) }
                else if let bytes = data,let original = CIImage(data:bytes,options:[.applyOrientationProperty:true]) { source = original }
                else { throw PlanError("无法解码原片，未使用预览图替代。") }
                let out = plan.finish(plan.render(source, grade:plan.grade(),still:true), action:action)
                try AlbumRepair.context.writeJPEGRepresentation(of:out, to:jpg, colorSpace:CGColorSpaceCreateDeviceRGB(), options:[:])
            }
        }
        if let folder = dir, let master = data {
            try master.write(to:folder.appendingPathComponent(jpeg ? "master.jpg" : "master.heic"),options:.atomic)
            if jpeg {
                let bytes = try TravelingOriginal.pack(Data(contentsOf:jpg),master:master,recipe:recipe)
                try bytes.write(to:jpg,options:.atomic)
            }
        }
        var av = video
        if entry.isLive && [.edit,.palette,.filter,.watermark].contains(action) { av = try await pairedMovie(live) }
        if let clip = av {
            if restore, let source = masterMovie { try FileManager.default.copyItem(at:source,to:mov) }
            else {
                if let dir = dir, let source = clip as? AVURLAsset {
                    try FileManager.default.copyItem(at:source.url,to:dir.appendingPathComponent("master.mov"))
                }
                try await Self.exportMovie(clip,to:mov,plan:plan,action:action)
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            let done: (Bool,String?,String?) -> Void = { ok, message, id in
                if ok { OriginalVault.bind(owner,id); continuation.resume(returning:id) }
                else { continuation.resume(throwing:PanoError.message(message ?? "无法保存，请检查相册权限。")) }
            }
            if let clip = av, entry.isLive {
                LivePhotoSaver.saveWithID(photo:jpg, video:mov, duration:clip.duration.seconds, still:stillTime, completion:done)
            } else {
                PhotoSaver.saveWithID(file:entry.isVideo ? mov : jpg, isVideo:entry.isVideo, completion:done)
            }
        }
    }
}

extension DualPhotoViewer {
    func openAlbumTool(_ action: AlbumAction, entry: DualEntry) {
        if action == .models { albumModelManager(); return }
        let wait = UIActivityIndicatorView(style:.large)
        wait.center = view.center; view.addSubview(wait); wait.startAnimating()
        view.isUserInteractionEnabled = false
        Task {
            defer { wait.removeFromSuperview(); view.isUserInteractionEnabled = true }
            do {
                let media = try await AlbumMedia.load(entry, action:action)
                if action == .apple {
                    let file = try await StyleBridge().convert(media)
                    PhotoSaver.save(file:file,isVideo:false) { ok,msg in
                        try? FileManager.default.removeItem(at:file)
                        self.panoAlert(ok ? "已另存 HEIC" : "保存失败",ok ? "请到系统「照片」打开新副本，点编辑查看风格。可用性取决于机型、系统和原图。实况只转换静帧。" : (msg ?? "请检查相册权限"))
                    }
                    return
                }
                if action == .about {
                    guard let facts = media.info else { throw PanoError.message("未能获取文件信息") }
                    present(AlbumInfoSheet(facts),animated:true); return
                }
                if action == .share {
                    let item: Any
                    var temp: URL?
                    if let asset = media.video {
                        if let url = (asset as? AVURLAsset)?.url { item = url }
                        else {
                            guard let session = AVAssetExportSession(asset:asset, presetName:AVAssetExportPresetHighestQuality) else { throw PanoError.message("无法分享这段视频") }
                            let url = AlbumMedia.temp("mov")
                            session.outputURL = url; session.outputFileType = .mov; await session.export()
                            guard session.status == .completed else { throw PanoError.message("导出失败") }
                            item = url; temp = url
                        }
                    } else if let bytes = media.data, let photo = UIImage(data:bytes) { item = photo }
                    else { throw PanoError.message("无法读取照片") }
                    let sheet = UIActivityViewController(activityItems:[item], applicationActivities:nil)
                    sheet.popoverPresentationController?.sourceView = view
                    sheet.completionWithItemsHandler = { _,_,_,_ in if let url = temp { try? FileManager.default.removeItem(at:url) } }
                    present(sheet, animated:true); return
                }
                let editor = AlbumEditor(media:media, action:action)
                editor.saved = { [weak self] in self?.refreshEdited(entry.id); self?.onDeleted?() }
                present(editor, animated:true)
            } catch { panoAlert("打开失败",error.localizedDescription) }
        }
    }
}

extension UIViewController {
    func albumModelManager() {
        let installed = AlbumRepair.installed
        let status = installed ? "已安装" : "未安装 · 约 14.2 MB"
        let box = UIAlertController(title:"MI-GAN · 局部修复", message:"\(status)\n用于橡皮擦和扩图。模型来自 Hugging Face，需要 iOS 18 或更新系统。照片在本机处理。未安装时使用邻域填充，人物选区与降噪仍可用。", preferredStyle:.alert)
        if installed {
            box.addAction(UIAlertAction(title:"删除模型",style:.destructive) { _ in
                do { try FileManager.default.removeItem(at:AlbumRepair.directory) }
                catch { self.panoAlert("删除失败",error.localizedDescription) }
            })
        } else if #available(iOS 18, *) {
            box.addAction(UIAlertAction(title:"下载并校验",style:.default) { _ in
                let progress = ModelProgressSheet()
                self.present(progress,animated:true) {
                    progress.job = Task { [weak progress] in
                        do {
                            try await AlbumRepair.install { [weak progress] bytes,total,step in
                                progress?.report(bytes,total,step)
                            }
                            guard !Task.isCancelled else { return }
                            progress?.dismiss(animated:true) { self.panoAlert("安装完成","修复时将自动使用 MI-GAN。") }
                        } catch {
                            if !Task.isCancelled { progress?.dismiss(animated:true) { self.panoAlert("安装失败",error.localizedDescription) } }
                        }
                    }
                }
            })
        }
        box.addAction(UIAlertAction(title:"关闭",style:.cancel))
        present(box,animated:true)
    }
}

final class ModelProgressSheet: UIViewController {
    var job: Task<Void,Never>?
    private let stage = UILabel(), detail = UILabel(), remaining = UILabel()
    private let bar = UIProgressView(progressViewStyle:.default)
    private let start = ProcessInfo.processInfo.systemUptime
    private var previous = 0, previousTime:Double = 0, rate = 0.0

    override func viewDidLoad() {
        super.viewDidLoad()
        isModalInPresentation = true
        sheetPresentationController?.detents = [.medium(),.large()]
        view.backgroundColor = .systemBackground
        stage.font = .preferredFont(forTextStyle:.headline)
        stage.text = "准备下载 MI-GAN"
        detail.font = .monospacedDigitSystemFont(ofSize:16,weight:.medium)
        remaining.textColor = .secondaryLabel
        let cancel = UIButton(configuration:.tinted(),primaryAction:UIAction(title:"取消") { [weak self] _ in
            self?.job?.cancel(); self?.dismiss(animated:true)
        })
        for label in [stage,detail,remaining] { label.numberOfLines = 0; label.textAlignment = .center }
        let stack = UIStackView(arrangedSubviews:[stage,bar,detail,remaining,cancel])
        stack.axis = .vertical; stack.spacing = 18; stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:view.safeAreaLayoutGuide.leadingAnchor,constant:24),
            stack.trailingAnchor.constraint(equalTo:view.safeAreaLayoutGuide.trailingAnchor,constant:-24),
            stack.centerYAnchor.constraint(equalTo:view.safeAreaLayoutGuide.centerYAnchor),
            cancel.heightAnchor.constraint(greaterThanOrEqualToConstant:44)])
    }
    func report(_ bytes:Int,_ total:Int,_ step:String) {
        let time = ProcessInfo.processInfo.systemUptime-start
        let delta = time-previousTime
        if delta > 0.15 && bytes > previous {
            let now = Double(bytes-previous)/delta
            rate = rate == 0 ? now : rate*0.75+now*0.25
            previousTime = time; previous = bytes
        }
        let fraction = Double(bytes)/Double(total)
        stage.text = step; bar.setProgress(Float(fraction),animated:true)
        detail.text = String(format:"%.2f / %.2f MB   %.1f%%",Double(bytes)/1e6,Double(total)/1e6,fraction*100)
        if bytes == total { remaining.text = "下载已完成，校验和编译用时取决于设备" }
        else if rate > 0 {
            let sec = Int(ceil(Double(total-bytes)/rate))
            remaining.text = String(format:"%.2f MB/s   预计还需 %d 分 %d 秒",rate/1e6,sec/60,sec%60)
        } else { remaining.text = "正在估算剩余时间…" }
    }
}
