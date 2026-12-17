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
    var info: [String] = []
    var initial = AlbumEditPlan()

    var full: CGImage {
        if let data = data, let image = PanoStore.decode(data, maxW: 4608) { return image }
        return preview
    }

    static func load(_ entry: DualEntry, action: AlbumAction) async throws -> AlbumMedia {
        var data: Data?, video: AVAsset?, filename = "", date: Date?, position = ""
        var dimensions = ""
        switch entry {
        case .file(let item):
            filename = item.url.lastPathComponent
            date = try? item.url.resourceValues(forKeys: [.creationDateKey]).creationDate
            if entry.isVideo { video = AVURLAsset(url: item.url) }
            else { data = try Data(contentsOf: item.url) }
        case .asset(let asset):
            date = asset.creationDate
            dimensions = "\(asset.pixelWidth) × \(asset.pixelHeight)"
            filename = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? ""
            if let c = asset.location?.coordinate { position = String(format:"%.4f°, %.4f°", c.latitude, c.longitude) }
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
                data = await withCheckedContinuation { continuation in
                    PHImageManager.default().requestImageDataAndOrientation(for: asset, options: opt) { bytes, _, _, _ in
                        continuation.resume(returning: bytes)
                    }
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
        plan.values = ["强度":100, "浓度":100, "模糊程度":45, "笔刷":7, "大小":100, "透明度":40, "折射":60, "日期":1, "参数":1, "扩展":20]
        plan.position = position
        if let date = date { plan.date = DateFormatter.localizedString(from:date, dateStyle:.medium, timeStyle:.short) }
        var lines = [filename, entry.isVideo ? "视频" : (entry.isLive ? "实况照片" : "照片"), plan.date]
        if let av = video { lines.append(String(format:"%.2f 秒", av.duration.seconds)) }
        if let bytes = data {
            lines.append(ByteCountFormatter.string(fromByteCount: Int64(bytes.count), countStyle: .file))
            if let src = CGImageSourceCreateWithData(bytes as CFData, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString:Any] {
                if dimensions.isEmpty, let wh = PanoStore.bounds(bytes) { dimensions = "\(wh.0) × \(wh.1)" }
                let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString:Any]
                let exif = props[kCGImagePropertyExifDictionary] as? [CFString:Any]
                if CaptureOrigin.hasMarker(bytes) { lines.append("在澄影录入") }
                var details = [String]()
                if let f = exif?[kCGImagePropertyExifFocalLength] as? NSNumber { details.append(String(format:"%.1f mm",f.doubleValue)) }
                if let a = exif?[kCGImagePropertyExifFNumber] as? NSNumber { details.append("ƒ/\(a)") }
                if let t = exif?[kCGImagePropertyExifExposureTime] as? NSNumber, t.doubleValue > 0 {
                    details.append(t.doubleValue < 1 ? String(format:"1/%.0f s",1/t.doubleValue) : "\(t) s")
                }
                if let iso = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first { details.append("ISO \(iso)") }
                plan.caption = details.joined(separator:"  ")
                lines += [tiff?[kCGImagePropertyTIFFModel] as? String ?? "", exif?[kCGImagePropertyExifLensModel] as? String ?? "", plan.caption]
                if let bias = exif?[kCGImagePropertyExifExposureBiasValue] as? NSNumber { lines.append("\(bias) EV") }
                if let profile = props[kCGImagePropertyProfileName] as? String { lines.append(profile) }
            }
        }
        lines += [dimensions, position]
        media.info = lines.filter { !$0.isEmpty }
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

    private func pairedMovie(_ url: URL) async throws -> AVAsset {
        guard case .asset(let asset) = entry,
              let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .pairedVideo }) else {
            throw PanoError.message("找不到实况视频，原件已保留。")
        }
        let opt = PHAssetResourceRequestOptions(); opt.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: opt)
        return AVURLAsset(url: url)
    }

    private func exportMovie(_ asset: AVAsset, to output: URL, plan: AlbumEditPlan) async throws {
        let grade = plan.grade()
        guard let export = AVAssetExportSession(asset:asset, presetName:AVAssetExportPresetHighestQuality),
              let track = asset.tracks(withMediaType:.video).first else { throw PanoError.message("无法导出这段视频") }
        let size = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform).standardized.size
        let test = CIImage(color:.black).cropped(to:CGRect(origin:.zero,size:size))
        let extent = plan.render(test, grade: grade).extent
        let target = CGSize(width:max(2,floor(extent.width/2)*2), height:max(2,floor(extent.height/2)*2))
        let composition = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            let result = plan.render(request.sourceImage, grade:grade)
            let scale = CGAffineTransform(scaleX:target.width/result.extent.width, y:target.height/result.extent.height)
            request.finish(with:result.transformed(by:scale), context:AlbumRepair.context)
        })
        composition.renderSize = target
        export.videoComposition = composition
        export.outputURL = output; export.outputFileType = .mov
        await export.export()
        if export.status != .completed { throw export.error ?? PanoError.message("视频导出未完成") }
    }

    func save(_ plan: AlbumEditPlan, action: AlbumAction) async throws -> String? {
        let jpg = Self.temp("jpg"), mov = Self.temp("mov"), live = Self.temp("mov")
        defer { for url in [jpg,mov,live] { try? FileManager.default.removeItem(at:url) } }
        if !entry.isVideo {
            try autoreleasepool {
                let source = CIImage(cgImage:plan.repaired ?? full)
                let out = plan.finish(plan.render(source, grade:plan.grade()), action:action)
                try AlbumRepair.context.writeJPEGRepresentation(of:out, to:jpg, colorSpace:CGColorSpaceCreateDeviceRGB(), options:[:])
            }
        }
        var av = video
        if entry.isLive && [.edit,.palette,.filter].contains(action) { av = try await pairedMovie(live) }
        if let clip = av { try await exportMovie(clip, to:mov, plan:plan) }
        return try await withCheckedThrowingContinuation { continuation in
            let done: (Bool,String?,String?) -> Void = { ok, message, id in
                if ok { continuation.resume(returning:id) }
                else { continuation.resume(throwing:PanoError.message(message ?? "无法保存，请检查相册权限。")) }
            }
            if let clip = av, entry.isLive {
                LivePhotoSaver.saveWithID(photo:jpg, video:mov, duration:clip.duration.seconds, completion:done)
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
                if action == .about { panoAlert("关于",media.info.joined(separator:"\n")); return }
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
                editor.saved = { [weak self] in self?.onDeleted?() }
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
                let progress = UIAlertController(title:"正在下载并编译模型…", message:nil, preferredStyle:.alert)
                self.present(progress,animated:true) {
                    let job = Task {
                        do {
                            try await AlbumRepair.install()
                            progress.dismiss(animated:true) { self.panoAlert("安装完成","修复时将自动使用 MI-GAN。") }
                        } catch {
                            if !Task.isCancelled { progress.dismiss(animated:true) { self.panoAlert("安装失败",error.localizedDescription) } }
                        }
                    }
                    progress.addAction(UIAlertAction(title:"取消",style:.cancel) { _ in job.cancel() })
                }
            })
        }
        box.addAction(UIAlertAction(title:"关闭",style:.cancel))
        present(box,animated:true)
    }
}
