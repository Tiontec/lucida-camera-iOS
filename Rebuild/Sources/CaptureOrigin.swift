import AVFoundation
import Photos
import ImageIO
import CoreImage

/// 在相机生成文件时写入标识，不给相册导入、分享或普通编辑的副本盖章。
final class CaptureOrigin: NSObject, AVCapturePhotoFileDataRepresentationCustomizer {
    static let stamp = CaptureOrigin()
    static let signature = "Lucida.Camera.iOS/1"
    static let deviceName: String = {
        var hardware = utsname()
        uname(&hardware)
        let capacity = MemoryLayout.size(ofValue: hardware.machine)
        let code = withUnsafePointer(to: &hardware.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: capacity) { String(cString: $0) }
        }
        // 依据 Apple 硬件标识对应的机型名，未知机型保留真实标识。
        let names: [String:String] = [
            "iPhone10,1": "iPhone 8",
            "iPhone10,2": "iPhone 8 Plus",
            "iPhone10,3": "iPhone X",
            "iPhone10,4": "iPhone 8",
            "iPhone10,5": "iPhone 8 Plus",
            "iPhone10,6": "iPhone X",
            "iPhone11,2": "iPhone XS",
            "iPhone11,4": "iPhone XS Max",
            "iPhone11,6": "iPhone XS Max",
            "iPhone11,8": "iPhone XR",
            "iPhone12,1": "iPhone 11",
            "iPhone12,3": "iPhone 11 Pro",
            "iPhone12,5": "iPhone 11 Pro Max",
            "iPhone12,8": "iPhone SE (2020)",
            "iPhone13,1": "iPhone 12 mini",
            "iPhone13,2": "iPhone 12",
            "iPhone13,3": "iPhone 12 Pro",
            "iPhone13,4": "iPhone 12 Pro Max",
            "iPhone14,2": "iPhone 13 Pro",
            "iPhone14,3": "iPhone 13 Pro Max",
            "iPhone14,4": "iPhone 13 mini",
            "iPhone14,5": "iPhone 13",
            "iPhone14,6": "iPhone SE (3rd generation)",
            "iPhone14,7": "iPhone 14",
            "iPhone14,8": "iPhone 14 Plus",
            "iPhone15,2": "iPhone 14 Pro",
            "iPhone15,3": "iPhone 14 Pro Max",
            "iPhone15,4": "iPhone 15",
            "iPhone15,5": "iPhone 15 Plus",
            "iPhone16,1": "iPhone 15 Pro",
            "iPhone16,2": "iPhone 15 Pro Max",
            "iPhone17,1": "iPhone 16 Pro",
            "iPhone17,2": "iPhone 16 Pro Max",
            "iPhone17,3": "iPhone 16",
            "iPhone17,4": "iPhone 16 Plus",
            "iPhone17,5": "iPhone 16e",
            "iPhone18,1": "iPhone 17 Pro",
            "iPhone18,2": "iPhone 17 Pro Max",
            "iPhone18,3": "iPhone 17",
            "iPhone18,4": "iPhone Air",
            "iPhone18,5": "iPhone 17e",
            "iPhone19,2": "iPhone 18 Pro",
            "iPhone19,3": "iPhone 18 Pro Max",
            "iPhone19,4": "iPhone Duo",
            "iPhone19,7": "iPhone 18 Pro Max",
            "iPhone8,1": "iPhone 6s",
            "iPhone8,2": "iPhone 6s+",
            "iPhone8,4": "iPhone SE",
            "iPhone9,1": "iPhone 7",
            "iPhone9,2": "iPhone 7 Plus",
            "iPhone9,3": "iPhone 7",
            "iPhone9,4": "iPhone 7 Plus"
        ]
        return names[code] ?? code
    }()

    static func parameters(_ device:AVCaptureDevice?) -> [String:Any] {
        guard let d = device else { return [:] }
        let lens = d.activePrimaryConstituent ?? d
        var exif = [String:Any]()
        let time = CMTimeGetSeconds(d.exposureDuration)
        if time.isFinite && time > 0 { exif[kCGImagePropertyExifExposureTime as String] = time }
        if d.iso.isFinite && d.iso > 0 { exif[kCGImagePropertyExifISOSpeedRatings as String] = [Int(d.iso.rounded())] }
        if lens.lensAperture > 0 { exif[kCGImagePropertyExifFNumber as String] = lens.lensAperture }
        exif[kCGImagePropertyExifLensModel as String] = lens.localizedName
        exif[kCGImagePropertyExifExposureBiasValue as String] = d.exposureTargetBias
        if let mm = equivalentMM(d) { exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] = mm }
        return [kCGImagePropertyExifDictionary as String:exif]
    }

    static func movieTags(_ device:AVCaptureDevice?) -> [AVMetadataItem] {
        func item(_ key:AVMetadataIdentifier,_ text:String) -> AVMetadataItem {
            let tag = AVMutableMetadataItem()
            tag.identifier = key
            tag.value = text as NSString
            tag.dataType = "com.apple.metadata.datatype.UTF-8"
            return tag
        }
        var caption = "在澄影录入"
        if let d = device {
            let time = CMTimeGetSeconds(d.exposureDuration)
            let lens = d.activePrimaryConstituent ?? d
            caption += " · " + lens.localizedName
            if d.iso.isFinite && d.iso > 0 { caption += String(format:" · ISO %.0f",d.iso) }
            if time.isFinite && time > 0 { caption += String(format:" · %.5f s",time) }
            if lens.lensAperture > 0 { caption += String(format:" · f/%.1f",lens.lensAperture) }
        }
        // 镜头信息在影片级也留一份：套影调重新导出时轨道级元数据会丢，影片级的会跟着走
        return [item(.quickTimeMetadataMake,"Apple"),item(.quickTimeMetadataModel,deviceName),
                item(.quickTimeMetadataSoftware,signature + " " + AppInfo.version),
                item(.quickTimeMetadataDescription,caption)] + lensTags(device)
    }

    // QuickTime 影片和视频轨共用同一组键，信息面板也按此读取。
    static let lensModelID = AVMetadataItem.identifier(forKey: "com.apple.quicktime.camera.lens_model" as NSString, keySpace: .quickTimeMetadata)
    static let focalLengthID = AVMetadataItem.identifier(forKey: "com.apple.quicktime.camera.focal_length.35mm_equivalent" as NSString, keySpace: .quickTimeMetadata)

    /// 根据当前水平视角和变焦倍率估算。无效的设备读数不写入 EXIF 或 QuickTime。
    private static func equivalentMM(_ device: AVCaptureDevice) -> Int? {
        let angle = Double(device.activeFormat.videoFieldOfView)
        guard angle > 0, angle < 180 else { return nil }
        let value = 18 * Double(device.videoZoomFactor) / tan(angle * .pi / 360)
        guard let mm = Int(exactly: value.rounded()), (1...65535).contains(mm) else { return nil }
        return mm
    }

    static func lensTags(_ device: AVCaptureDevice?) -> [AVMetadataItem] {
        guard let d = device else { return [] }
        let lens = d.activePrimaryConstituent ?? d
        var tags = [AVMetadataItem]()
        func add(_ id: AVMetadataIdentifier?, _ value: NSCopying & NSObjectProtocol, _ type: String) {
            guard let id = id else { return }
            let tag = AVMutableMetadataItem()
            tag.identifier = id
            tag.value = value
            tag.dataType = type
            tags.append(tag)
        }
        add(lensModelID, lens.localizedName as NSString, "com.apple.metadata.datatype.UTF-8")
        if let mm = equivalentMM(d) {
            add(focalLengthID, NSNumber(value: mm), "com.apple.metadata.datatype.int32")
        }
        return tags
    }

    static func properties(_ base: [String:Any] = [:]) -> [String:Any] {
        var out = base
        let key = kCGImagePropertyTIFFDictionary as String
        var tiff = base[key] as? [String:Any] ?? [:]
        tiff[kCGImagePropertyTIFFMake as String] = "Apple"
        if (tiff[kCGImagePropertyTIFFModel as String] as? String)?.hasPrefix("iPhone ") != true {
            tiff[kCGImagePropertyTIFFModel as String] = deviceName
        }
        tiff[kCGImagePropertyTIFFSoftware as String] = "\(signature) \(AppInfo.version)"
        tiff[kCGImagePropertyTIFFImageDescription as String] = "在澄影录入 · \(deviceName) 拍摄"
        out[key] = tiff
        let exifKey = kCGImagePropertyExifDictionary as String
        var exif = base[exifKey] as? [String:Any] ?? [:]
        exif[kCGImagePropertyExifUserComment as String] = "在澄影录入"
        out[exifKey] = exif
        return out
    }

    func replacementMetadata(for photo: AVCapturePhoto) -> [String:Any]? { Self.properties(photo.metadata) }

    private static let hdrContext = CIContext(options: [.cacheIntermediates: false])

    static func write(_ image: CIImage, context: CIContext, url: URL, heif: Bool, live: String? = nil,metadata:[String:Any] = [:], hdr: Bool = false) throws {
        guard let cg = context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        else { throw PanoError.message("无法创建照片") }
        var props = properties(metadata)
        props[kCGImagePropertyOrientation as String] = 1
        props[kCGImageDestinationLossyCompressionQuality as String] = heif ? 0.90 : 0.93
        if let id = live { props[kCGImagePropertyMakerAppleDictionary as String] = ["17": id] }
        if hdr, #available(iOS 18.0, *), writeHDR(cg, props: props, url: url, heif: heif, live: live) { return }
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, (heif ? "public.heic" : "public.jpeg") as CFString, 1, nil)
        else { throw PanoError.message("无法创建照片") }
        CGImageDestinationAddImage(out, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw PanoError.message("照片写入失败，请检查可用空间") }
    }

    /// HDR 静态照片：普通画面原样做底图，另按亮部生成一张高亮版本，由系统算出增益图，「照片」按 HDR 显示。
    /// 高亮部分来自成片亮部的扩展（滤镜、水印都保留），不是传感器额外记录的动态范围。
    /// 写完读回核对增益图和实况标识，任何一项不对就返回 false，改按普通照片写。
    @available(iOS 18.0, *)
    private static func writeHDR(_ cg: CGImage, props: [String:Any], url: URL, heif: Bool, live: String?) -> Bool {
        let base = CIImage(cgImage: cg).settingProperties(props)
        // 亮部权重：线性亮度 0.35 以下为 0，到 1.0 渐变为 1
        let row = CIVector(x: 0.2126 / 0.65, y: 0.7152 / 0.65, z: 0.0722 / 0.65, w: 0)
        let mask = base.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": row, "inputGVector": row, "inputBVector": row,
            "inputBiasVector": CIVector(x: -0.35 / 0.65, y: -0.35 / 0.65, z: -0.35 / 0.65, w: 0)
        ]).applyingFilter("CIColorClamp")
        let high = base.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 1.3])
            .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: mask])
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        let options: [CIImageRepresentationOption: Any] = [.hdrImage: high, quality: heif ? 0.90 : 0.93]
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let data = heif ? hdrContext.heifRepresentation(of: base, format: .RGBA8, colorSpace: space, options: options)
                              : hdrContext.jpegRepresentation(of: base, colorSpace: space, options: options),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil
                || CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
        else { return false }
        if let id = live {
            let back = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let maker = back?[kCGImagePropertyMakerAppleDictionary] as? [String: Any]
            guard maker?["17"] as? String == id else { return false }
        }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    static func options(for url: URL) -> PHAssetResourceCreationOptions {
        let opt = PHAssetResourceCreationOptions()
        opt.originalFilename = "Lucida_Capture_\(UUID().uuidString).\(url.pathExtension)"
        return opt
    }

    static func namedCapture(_ name: String, registered: Bool) -> Bool {
        let stem = (name as NSString).deletingPathExtension
        let prefix = "Lucida_Capture_"
        if stem.hasPrefix(prefix), UUID(uuidString: String(stem.dropFirst(prefix.count))) != nil { return true }
        if stem.hasPrefix("澄影双摄_"),stem.range(of: #"^澄影双摄_[0-9]{8}_[0-9]{6}_[0-9]{3}$"#, options:.regularExpression) != nil { return true }
        if stem.hasPrefix("pro-"), UUID(uuidString:String(stem.dropFirst(4))) != nil { return registered }
        // 老版的导入和普通编辑也会登记 UUID 文件，不能把它们当作拍摄证据。
        return registered && UUID(uuidString:stem) == nil && !stem.hasPrefix("IMG_")
    }

    static func hasMarker(_ data: Data, properties: [CFString:Any]? = nil) -> Bool {
        var metadata = properties
        if metadata == nil, let source = CGImageSourceCreateWithData(data as CFData, nil) {
            metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any]
        }
        if let tiff = metadata?[kCGImagePropertyTIFFDictionary] as? [CFString:Any],
           let software = tiff[kCGImagePropertyTIFFSoftware] as? String,
           software.hasPrefix(signature + " ") { return true }
        // 旧 HTML 随行 JPG 的两类 APP15 数据段。只在 JPEG 段边界识别。
        guard data.starts(with: [255,216]) else { return false }
        var pos = 2, meta = false, raw = false
        while pos + 4 <= data.count && data[pos] == 255 {
            let marker = data[pos+1]
            if marker == 0xda || marker == 0xd9 { break }
            let end = pos + 2 + Int(data[pos+2])*256 + Int(data[pos+3])
            guard end >= pos+4, end <= data.count else { break }
            if marker == 0xef {
                let payload = data[(pos+4)..<end]
                if payload.starts(with: "LUCMETA\0".utf8) { meta = true }
                if payload.starts(with: "LUCRAW\0".utf8) { raw = true }
                if meta && raw { return true }
            }
            pos = end
        }
        return false
    }
}

/// 只检查可见项，最多保留文件头 512 KiB，不为识别来源下载 iCloud 原件。
final class OriginReader {
    private let queue: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 2; q.qualityOfService = .utility; return q
    }()
    private var cache = [String:Bool]()
    private static let names = NSCache<NSString,NSNumber>()
    static func matches(_ asset:PHAsset, known:Bool) -> Bool {
        let key = (asset.localIdentifier + (known ? "#1" : "#0")) as NSString
        if let hit = names.object(forKey:key) { return hit.boolValue }
        let resources = PHAssetResource.assetResources(for:asset)
        let hit = resources.contains { CaptureOrigin.namedCapture($0.originalFilename,registered:known) }
        if !resources.isEmpty { names.setObject(NSNumber(value:hit),forKey:key) }
        return hit
    }
    var confirmed:Set<String> { Set(cache.compactMap { $0.value ? $0.key : nil }) }
    func check(_ asset: PHAsset, registered: Bool, completion: @escaping (Bool) -> Void) {
        let key = asset.localIdentifier
        if let value = cache[key] { completion(value); return }
        queue.addOperation { [weak self] in
            let resources = PHAssetResource.assetResources(for: asset)
            var mine = resources.contains { CaptureOrigin.namedCapture($0.originalFilename, registered: registered) }
            if !mine, let original = resources.first(where: { $0.type == .photo }) {
                let options = PHAssetResourceRequestOptions(); options.isNetworkAccessAllowed = false
                let done = DispatchSemaphore(value: 0)
                let lock = NSLock()
                var prefix = Data()
                let manager = PHAssetResourceManager.default()
                let request = manager.requestData(for: original, options: options, dataReceivedHandler: { chunk in
                    lock.lock(); defer { lock.unlock() }
                    let room = 524288 - prefix.count
                    if room > 0 { prefix.append(chunk.prefix(room)) }
                    if room > 0 && prefix.count == 524288 { done.signal() }
                }, completionHandler: { _ in done.signal() })
                _ = done.wait(timeout: .now() + 3)
                manager.cancelDataRequest(request)
                lock.lock(); let header = prefix; lock.unlock()
                mine = CaptureOrigin.hasMarker(header)
            }
            let value = mine
            DispatchQueue.main.async { [weak self] in self?.cache[key] = value; completion(value) }
        }
    }
}
