import Foundation
import AVFoundation
import Photos
import ImageIO
import CoreMedia

/// 实况照片（Live Photo）写入。
/// 系统认定「实况」靠三样东西：
///   1. 照片（JPEG / HEIC）的 MakerApple 字典里 key "17" = 内容标识符（UUID）
///   2. 视频（MOV）的元数据 com.apple.quicktime.content.identifier = 同一个 UUID
///   3. 视频里有一条 still-image-time 定时元数据轨，标出「静帧」所在的时间点
/// 做好后用 PHAssetCreationRequest 同时加 .photo + .pairedVideo 两个资源。
enum LivePhotoSaver {

    /// 网页 saveLivePhoto 消息：{id, photo(b64), photoName, video(b64), videoName, videoMime, duration, still}
    static func saveFromWeb(_ body: [String: Any], completion: @escaping (Bool, String?) -> Void) {
        guard let ps = body["photo"] as? String, let vs = body["video"] as? String,
              let pd = Data(base64Encoded: ps), let vd = Data(base64Encoded: vs) else {
            completion(false, "实况数据不完整"); return
        }
        let pn = (body["photoName"] as? String) ?? "photo.jpg"
        let vn = (body["videoName"] as? String) ?? "video.mov"
        let dir = AppDirs.outDir
        let tag = UUID().uuidString
        let pu = dir.appendingPathComponent(tag + "-" + pn.replacingOccurrences(of: "/", with: "_"))
        let vu = dir.appendingPathComponent(tag + "-" + vn.replacingOccurrences(of: "/", with: "_"))
        do { try pd.write(to: pu); try vd.write(to: vu) } catch { completion(false, "写入临时文件失败"); return }
        let dur = (body["duration"] as? Double) ?? 0
        // 11.1.3：实况时长可选 3 / 5 / 6 / 8 秒，快门前固定 1.5 秒左右——静帧时间由网页给出（没给就取中间）
        let still = body["still"] as? Double
        save(photo: pu, video: vu, duration: dur, still: still, completion: completion)
    }

    static func save(photo: URL, video: URL, duration: Double, still stillSec: Double? = nil, completion: @escaping (Bool, String?) -> Void) {
        saveWithID(photo: photo, video: video, duration: duration, still: stillSec) { ok, msg, _ in completion(ok, msg) }
    }

    /// 同上，并且把新资源在系统相册里的 localIdentifier 交回来
    /// 连拍时可能同时有十几张要存：全部排进同一条队列，一次只处理一张（以前同时处理，十几张 4K 照片同时重新编码，内存撑爆就闪退）
    /// 并行保存：每张实况各自处理，前一张还没存完，后一张不用排队等
    private static let saveQ = DispatchQueue(label: "lucida.livesave", qos: .utility, attributes: .concurrent)
    private static let gateQ = DispatchQueue(label: "lucida.livesave.gate", qos: .utility)   // 只有一个线程在这里等名额
    private static let gate = DispatchSemaphore(value: 2)

    /// pretaggedID 不为空：照片和视频在生成的时候就已经写好了同一个实况标识（见 takePhoto / writeMOV），
    /// 这里什么都不用再加工，直接把两个文件交给系统相册——不排队、不解码、不重新压缩、不重封装，所以又快又稳，画质也没有二次损失。
    /// 为空（标识没写成的少数情况）：走原来的加工路线，但最多同时处理 2 张，免得连拍时内存被撑爆。
    static func saveWithID(photo: URL, video: URL, duration: Double, still stillSec: Double? = nil, pretaggedID: String? = nil, photoID: String? = nil, fix:CaptureFix? = nil, completion: @escaping (Bool, String?, String?) -> Void) {
        if pretaggedID != nil {
            savePretagged(photo: photo, video: video,fix:fix) { ok, msg, id in DispatchQueue.main.async { completion(ok, msg, id) } }
            return
        }
        gateQ.async {
            let got = gate.wait(timeout: .now() + 90) == .success      // 超时也继续做（不能因为某一张卡住让后面全卡住）
            saveQ.async {
                autoreleasepool {
                    saveNow(photo: photo, video: video, duration: duration, still: stillSec, photoID:photoID,fix:fix) { ok, msg, id in
                        if got { gate.signal() }
                        DispatchQueue.main.async { completion(ok, msg, id) }
                    }
                }
            }
        }
    }

    /// 快速路径：文件已经带着实况标识，直接创建相册资源
    private static func savePretagged(photo: URL, video: URL, fix:CaptureFix?, completion: @escaping (Bool, String?, String?) -> Void) {
        PhotoSaver.auth { granted in
            guard granted else { completion(false, "没有系统相册权限", nil); return }
            var newID: String?
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                req.location = fix?.location
                req.addResource(with: .photo, fileURL: photo, options: CaptureOrigin.options(for: photo))
                let o = PHAssetResourceCreationOptions(); o.shouldMoveFile = false
                req.addResource(with: .pairedVideo, fileURL: video, options: o)
                newID = req.placeholderForCreatedAsset?.localIdentifier
            }, completionHandler: { success, err in
                completion(success, err?.localizedDescription, success ? newID : nil)
            })
        }
    }

    private static func saveNow(photo: URL, video: URL, duration: Double, still stillSec: Double? = nil, photoID: String? = nil, fix:CaptureFix? = nil, completion: @escaping (Bool, String?, String?) -> Void) {
        let id = photoID ?? UUID().uuidString
        let dir = AppDirs.outDir
        guard let photoOut = photoID == nil ? tagPhoto(photo, identifier: id, into: dir) : photo else { completion(false, "照片写入标识失败", nil); return }
        let movOut = dir.appendingPathComponent(UUID().uuidString + ".mov")
        // 静帧 = 按下快门的那一刻（网页算好的）；没有就取视频中间
        let stillAt = (stillSec != nil && stillSec! >= 0 && (duration <= 0 || stillSec! < duration)) ? stillSec! : max(0, duration / 2)
        let still = CMTime(seconds: stillAt, preferredTimescale: 600)
        tagVideo(input: video, output: movOut, identifier: id, still: still) { ok, msg in
            guard ok else { completion(false, msg ?? "视频处理失败", nil); return }
            PhotoSaver.auth { granted in
                guard granted else { completion(false, "没有系统相册权限", nil); return }
                var newID: String?
                PHPhotoLibrary.shared().performChanges({
                    let req = PHAssetCreationRequest.forAsset()
                req.location = fix?.location
                    req.addResource(with: .photo, fileURL: photoOut, options: photo.lastPathComponent.hasPrefix("澄影双摄_") ? CaptureOrigin.options(for: photoOut) : nil)
                    let o = PHAssetResourceCreationOptions(); o.shouldMoveFile = false
                    req.addResource(with: .pairedVideo, fileURL: movOut, options: o)
                    newID = req.placeholderForCreatedAsset?.localIdentifier
                }, completionHandler: { success, err in
                    DispatchQueue.main.async { completion(success, err?.localizedDescription, success ? newID : nil) }
                })
            }
        }
    }

    // MARK: 照片：写入内容标识符
    private static func tagPhoto(_ src: URL, identifier: String, into dir: URL) -> URL? {
        guard let s = CGImageSourceCreateWithURL(src as CFURL, nil) else { return nil }
        let out = dir.appendingPathComponent(UUID().uuidString + ".jpg")
        guard let d = CGImageDestinationCreateWithURL(out as CFURL, "public.jpeg" as CFString, 1, nil) else { return nil }
        var props = (CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [String: Any]) ?? [:]
        var maker = (props[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any]) ?? [:]
        maker["17"] = identifier
        props[kCGImagePropertyMakerAppleDictionary as String] = maker
        props[kCGImageDestinationLossyCompressionQuality as String] = 0.95
        CGImageDestinationAddImageFromSource(d, s, 0, props as CFDictionary)
        return CGImageDestinationFinalize(d) ? out : nil
    }

    // MARK: 视频：直通重封装 + 标识符 + still-image-time
    private static func tagVideo(input: URL, output: URL, identifier: String, still: CMTime,
                                 completion: @escaping (Bool, String?) -> Void) {
        let asset = AVURLAsset(url: input)
        guard let vTrack = asset.tracks(withMediaType: .video).first else { completion(false, "视频里没有画面轨（webm 不支持，请用 mp4 / mov）"); return }
        do {
            try? FileManager.default.removeItem(at: output)
            let reader = try AVAssetReader(asset: asset)
            let writer = try AVAssetWriter(outputURL: output, fileType: .mov)

            let idItem = AVMutableMetadataItem()
            idItem.keySpace = AVMetadataKeySpace.quickTimeMetadata
            idItem.key = AVMetadataKey.quickTimeMetadataKeyContentIdentifier as NSString
            idItem.value = identifier as NSString
            idItem.dataType = "com.apple.metadata.datatype.UTF-8"
            writer.metadata = [idItem]

            // 视频轨（压缩样本直通，不重新编码）
            let vOut = AVAssetReaderTrackOutput(track: vTrack, outputSettings: nil)
            guard reader.canAdd(vOut) else { completion(false, "无法读取视频"); return }
            reader.add(vOut)
            let hint: CMFormatDescription? = (vTrack.formatDescriptions.first).map { $0 as! CMFormatDescription }
            let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: hint)
            vIn.transform = vTrack.preferredTransform
            vIn.expectsMediaDataInRealTime = false
            guard writer.canAdd(vIn) else { completion(false, "无法写入视频"); return }
            writer.add(vIn)

            // 声音轨（有就带上）
            var aOut: AVAssetReaderTrackOutput?
            var aIn: AVAssetWriterInput?
            if let aTrack = asset.tracks(withMediaType: .audio).first {
                let o = AVAssetReaderTrackOutput(track: aTrack, outputSettings: nil)
                let ahint: CMFormatDescription? = (aTrack.formatDescriptions.first).map { $0 as! CMFormatDescription }
                let i = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: ahint)
                i.expectsMediaDataInRealTime = false
                if reader.canAdd(o), writer.canAdd(i) { reader.add(o); writer.add(i); aOut = o; aIn = i }
            }

            // still-image-time 定时元数据轨
            let spec: [String: Any] = [
                kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: "mdta/com.apple.quicktime.still-image-time",
                kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: "com.apple.metadata.datatype.int8"
            ]
            var mfd: CMFormatDescription?
            CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
                allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed,
                metadataSpecifications: [spec] as CFArray, formatDescriptionOut: &mfd)
            let mIn = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: mfd)
            let adaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: mIn)
            writer.add(mIn)

            guard reader.startReading() else { completion(false, reader.error?.localizedDescription ?? "读取失败"); return }
            guard writer.startWriting() else { completion(false, writer.error?.localizedDescription ?? "写入失败"); return }
            writer.startSession(atSourceTime: .zero)

            let stillItem = AVMutableMetadataItem()
            stillItem.keySpace = AVMetadataKeySpace.quickTimeMetadata
            stillItem.key = "com.apple.quicktime.still-image-time" as NSString
            stillItem.value = NSNumber(value: 0)
            stillItem.dataType = "com.apple.metadata.datatype.int8"
            adaptor.append(AVTimedMetadataGroup(items: [stillItem],
                                                timeRange: CMTimeRange(start: still, duration: CMTime(value: 1, timescale: 100))))
            mIn.markAsFinished()

            let group = DispatchGroup()
            func pump(_ out: AVAssetReaderTrackOutput, _ inp: AVAssetWriterInput, _ qn: String) {
                group.enter()
                let q = DispatchQueue(label: qn)
                inp.requestMediaDataWhenReady(on: q) {
                    while inp.isReadyForMoreMediaData {
                        if let sb = out.copyNextSampleBuffer() { inp.append(sb) }
                        else { inp.markAsFinished(); group.leave(); return }
                    }
                }
            }
            pump(vOut, vIn, "lucida.live.v")
            if let o = aOut, let i = aIn { pump(o, i, "lucida.live.a") }
            group.notify(queue: .global()) {
                writer.finishWriting {
                    if writer.status == .completed { completion(true, nil) }
                    else { completion(false, writer.error?.localizedDescription ?? "封装失败") }
                }
            }
        } catch {
            completion(false, error.localizedDescription)
        }
    }
}
