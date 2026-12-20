import UIKit
import CoreML
import Vision
import CryptoKit

/// 仅下载权重与模型描述。照片和笔刷蒙版均在本机处理。
enum AlbumRepair {
    static let context = CIContext(options: [.cacheIntermediates: false])
    static let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MI-GAN.mlmodelc")
    static var installed: Bool { FileManager.default.fileExists(atPath: directory.path) }
    static let queue = DispatchQueue(label: "lucida.repair", qos: .userInitiated)
    private static let remote = "https://huggingface.co/heypatkay/solume-migan-coreml/resolve/4a6c3e3495afe8145a3427c72f69d65ef3d7086f/migan/MIGAN512.mlpackage/"
    private static let parts = [
        ("Manifest.json", "a2576a37183e5a04265456092e18271e165564bd2e6578f6091e404236f3069b"),
        ("Data/com.apple.CoreML/model.mlmodel", "0e1fcf82b5c0db20fb85ea22bddf954d555bd252f0ad502a983ead7ba267ba8c"),
        ("Data/com.apple.CoreML/weights/weight.bin", "8b696ff75c01c902cf210a0d42355760587179ad43da22a8dee3470e80c06588")
    ]

    @available(iOS 18.0, *)
    static func install(progress: @escaping @MainActor (Int, Int, String) -> Void) async throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mlpackage")
        defer { try? fm.removeItem(at: tmp) }
        // The pinned revision and digest fix all three byte counts, even with chunked responses.
        let sizes = [617,194581,13954944], total = sizes.reduce(0,+)
        var received = 0, last = ProcessInfo.processInfo.systemUptime
        await progress(0,total,"连接模型服务器…")
        for (index,partInfo) in parts.enumerated() {
            try Task.checkCancellation()
            let (part,hash) = partInfo
            let (bytes,response) = try await URLSession.shared.bytes(from:URL(string:remote+part)!)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw PanoError.message("模型服务器未返回文件。") }
            var data = Data(); data.reserveCapacity(sizes[index])
            for try await byte in bytes {
                guard data.count < sizes[index] else { throw PanoError.message("模型文件大小不符。") }
                data.append(byte)
                if data.count % 16384 == 0 {
                    try Task.checkCancellation()
                    let now = ProcessInfo.processInfo.systemUptime
                    if now-last >= 0.18 {
                        await progress(received+data.count,total,"下载模型 · \(index+1)/3")
                        last = now
                    }
                }
            }
            received += data.count
            await progress(received,total,"校验文件 · \(index+1)/3")
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == hash else {
                throw PanoError.message("下载不完整或文件校验失败，请检查网络后重试。")
            }
            let file = tmp.appendingPathComponent(part)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        }
        try Task.checkCancellation()
        await progress(total,total,"下载完成，正在本机编译…")
        let compiled = try await MLModel.compileModel(at: tmp)
        defer { try? fm.removeItem(at: compiled) }
        _ = try MLModel(contentsOf: compiled)
        try Task.checkCancellation()
        try fm.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !installed { try fm.moveItem(at: compiled, to: directory) }
    }

    // Detect isolated dark spots on smooth backgrounds. Only suggest a mask, never change pixels automatically.
    static func dust(_ image:CGImage) throws -> CGImage {
        let scale = min(1,1200.0/CGFloat(max(image.width,image.height)))
        let w = Int(CGFloat(image.width)*scale), h = Int(CGFloat(image.height)*scale)
        guard w > 20,h > 20 else { throw PanoError.message("照片太小，请手动选择") }
        let gray = CGColorSpaceCreateDeviceGray()
        var bytes = [UInt8](repeating:0,count:w*h)
        try bytes.withUnsafeMutableBytes { buffer in
            guard let c = CGContext(data:buffer.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:gray,bitmapInfo:0) else { throw PanoError.message("无法读取照片") }
            c.interpolationQuality = .high
            c.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        }
        guard let mask = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:gray,bitmapInfo:0) else { throw PanoError.message("无法创建选区") }
        mask.setFillColor(gray:0,alpha:1); mask.fill(CGRect(x:0,y:0,width:w,height:h))
        mask.setFillColor(gray:1,alpha:1)
        let ring = [-5,5,-5*w,5*w,-4*w-4,-4*w+4,4*w-4,4*w+4]
        var count = 0
        for y in 6..<(h-6) {
            for x in 6..<(w-6) {
                let i = y*w+x, value = Int(bytes[i])
                guard value+26 < Int(bytes[i-5]), value+26 < Int(bytes[i+5]) else { continue }
                var low = 255, high = 0
                for offset in ring {
                    let sample = Int(bytes[i+offset])
                    low = min(low,sample); high = max(high,sample)
                }
                if low > value+26 && high-low < 18 {
                    count += 1
                    mask.fillEllipse(in:CGRect(x:x-4,y:h-y-5,width:9,height:9))
                }
            }
        }
        guard count > 0,count < w*h/500,let result = mask.makeImage() else { throw PanoError.message("未找到可靠的斑点，请手动画选。") }
        return result
    }

    static func people(_ image: CGImage,backgroundOnly:Bool = false) throws -> CGImage {

        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        guard let result = request.results?.first else { throw PanoError.message("未识别到人物，可手动画选。") }
        let ci = CIImage(cvPixelBuffer: result.pixelBuffer)
        let extended = ci.applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": 3])
        if backgroundOnly {
            let detect = VNDetectHumanRectanglesRequest()
            detect.upperBodyOnly = false
            try VNImageRequestHandler(cgImage:image,options:[:]).perform([detect])
            let boxes = (detect.results ?? []).map { $0.boundingBox }.sorted { $0.height*$0.width > $1.height*$1.width }
            guard boxes.count > 1 else { throw PanoError.message("未找到多个人物，请手动画选。") }
            let e = ci.extent
            var regions = CIImage(color:.black).cropped(to:e)
            for (i,box) in boxes.enumerated().reversed() {
                let rect = VNImageRectForNormalizedRect(box,Int(e.width),Int(e.height))
                let patch = CIImage(color:i == 0 ? .black : .white).cropped(to:rect.insetBy(dx:-3,dy:-3))
                regions = patch.composited(over:regions)
            }
            let selected = extended.applyingFilter("CIMultiplyCompositing",parameters:[kCIInputBackgroundImageKey:regions])
            guard let result = context.createCGImage(selected,from:e) else { throw PanoError.message("无法创建选区") }
            return result
        }
        guard let mask = context.createCGImage(extended, from: ci.extent) else { throw PanoError.message("无法生成人物选区") }
        return mask
    }

    /// 将选区附近的内容补进空白，再用多轮邻域平均平滑。用于未安装模型的设备。
    private static func interpolate(_ source: [UInt8], _ removed: [Bool], _ n: Int) -> [UInt8] {
        var pixels = source, holes = removed
        var border = [Int]()
        func neighbors(_ p: Int, _ visit: (Int) -> Void) {
            if p >= n { visit(p - n) }
            if p < n * (n - 1) { visit(p + n) }
            if p % n > 0 { visit(p - 1) }
            if p % n < n - 1 { visit(p + 1) }
        }
        for p in holes.indices where holes[p] {
            var adjacent = false
            neighbors(p) { if !holes[$0] { adjacent = true } }
            if adjacent { border.append(p) }
        }
        while !border.isEmpty {
            for p in border {
                for c in 0..<3 {
                    var sum = 0, count = 0
                    neighbors(p) { j in if !holes[j] { sum += Int(pixels[j*4+c]); count += 1 } }
                    if count > 0 { pixels[p*4+c] = UInt8(sum / count) }
                }
                pixels[p*4+3] = 255
            }
            for p in border { holes[p] = false }
            var next = Set<Int>()
            for p in border { neighbors(p) { if holes[$0] { next.insert($0) } } }
            border = Array(next)
        }
        for _ in 0..<8 {
            for p in removed.indices where removed[p] {
                for c in 0..<3 {
                    var sum = 0, count = 0
                    neighbors(p) { sum += Int(pixels[4*$0+c]); count += 1 }
                    pixels[4*p+c] = UInt8(sum / count)
                }
            }
        }
        return pixels
    }

    private static func predict(_ input: [UInt8], _ holes: [Bool]) throws -> [UInt8] {
        let model = try MLModel(contentsOf: directory)
        let image = try MLMultiArray(shape: [1,3,512,512], dataType: .float32)
        let mask = try MLMultiArray(shape: [1,1,512,512], dataType: .float32)
        let rgb = image.dataPointer.assumingMemoryBound(to: Float.self)
        let m = mask.dataPointer.assumingMemoryBound(to: Float.self)
        for i in holes.indices {
            m[i] = holes[i] ? 0 : 255
            for c in 0..<3 { rgb[c*holes.count+i] = Float(input[4*i+c]) }
        }
        let features = try MLDictionaryFeatureProvider(dictionary: ["image": image, "mask": mask])
        let result = try model.prediction(from: features)
        guard let values = result.featureValue(for: "result")?.multiArrayValue, values.count == holes.count * 3 else {
            throw PanoError.message("模型输出与当前版本不兼容")
        }
        var output = input
        for i in holes.indices where holes[i] {
            for c in 0..<3 { output[4*i+c] = UInt8(clamping: values[c*holes.count+i].intValue) }
            output[4*i+3] = 255
        }
        return output
    }

    static func fill(_ image: CGImage, mask: CGImage, useModel: Bool) throws -> CGImage {
        let n = 512
        func reduced(_ cg: CGImage) throws -> [UInt8] {
            var px = [UInt8](repeating: 0, count: n*n*4)
            try px.withUnsafeMutableBytes { data in
                guard let c = CGContext(data: data.baseAddress, width: n, height: n, bitsPerComponent: 8,
                                        bytesPerRow: n*4, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw PanoError.message("无法分配图像缓存") }
                c.interpolationQuality = .high
                c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            }
            return px
        }
        let input = try reduced(image), selection = try reduced(mask)
        let holes = (0..<(n*n)).map { selection[4*$0] > 28 }
        guard holes.contains(true), holes.contains(false) else { throw PanoError.message("请选择要修复的局部区域，并保留一部分背景。") }
        let result = try useModel ? predict(input, holes) : interpolate(input, holes, n)
        let patch = CIImage(bitmapData: Data(result), bytesPerRow: n*4, size: CGSize(width: n, height: n), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let raw = CIImage(cgImage: image)
        let e = raw.extent
        let transform = CGAffineTransform(scaleX: e.width / CGFloat(n), y: e.height / CGFloat(n))
        let matte = CIImage(cgImage: mask).applyingGaussianBlur(sigma: 1.2)
        let mixed = patch.transformed(by: transform).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: raw, kCIInputMaskImageKey: matte])
        guard let out = context.createCGImage(mixed, from: e) else { throw PanoError.message("修复失败") }
        return out
    }
}
