import UIKit
import AVFoundation
import Vision

struct ClipFacts {
    let width:Int,height:Int
    let fps:Double,seconds:Double,rate:Double
    let encoding:String
    init?(_ asset:AVAsset,countFrames:Bool = false) {
        guard let v = asset.tracks(withMediaType:.video).first,let format = v.formatDescriptions.first else { return nil }
        let type = CMFormatDescriptionGetMediaSubType(format as! CMFormatDescription)
        encoding = type == kCMVideoCodecType_HEVC ? "HEVC":(type == kCMVideoCodecType_H264 ? "H.264":String(type,radix:16))
        width = Int(abs(v.naturalSize.width)); height = Int(abs(v.naturalSize.height))
        seconds = v.timeRange.duration.seconds
        rate = Double(v.estimatedDataRate)/1e6
        var measured = Double(v.nominalFrameRate)
        if countFrames,seconds > 0,seconds <= 30,let reader = try? AVAssetReader(asset:asset) {
            let stream = AVAssetReaderTrackOutput(track:v,outputSettings:nil)
            stream.alwaysCopiesSampleData = false
            if reader.canAdd(stream) {
                reader.add(stream)
                var total = 0
                if reader.startReading() {
                    while let sb = stream.copyNextSampleBuffer() { total += CMSampleBufferGetNumSamples(sb) }
                    if reader.status == .completed,total > 0 { measured = Double(total)/seconds }
                }
            }
        }
        fps = measured
    }
    var summary:String { String(format:"%d × %d · %.2f fps · %.2f 秒\n",width,height,fps,seconds)+encoding+String(format:" · 约 %.1f Mbps",rate) }
}

struct MotionSound {
    var volume:Float = 1
    var gate = false
    var fade = false
    var active:Bool { volume != 1 || gate || fade }
    func adjust(_ mix:AVMutableComposition,to url:URL) async throws {
        guard active,let track = mix.tracks(withMediaType:.audio).first else { return }
        let duration = mix.duration.seconds
        guard duration.isFinite,duration>0,duration<120 else { throw PlanError("音频时长无效") }
        let param = AVMutableAudioMixInputParameters(track:track)
        let n = max(2,Int(ceil(duration*25)))
        var peaks = [Float](repeating:0,count:n)
        if gate {
            let reader = try AVAssetReader(asset:mix)
            let output = AVAssetReaderTrackOutput(track:track,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsNonInterleaved:false])
            guard reader.canAdd(output) else { throw PlanError("音频无法解码") }
            reader.add(output)
            guard reader.startReading() else { throw PlanError("无法分析声音") }
            while let sample = output.copyNextSampleBuffer(),let block = CMSampleBufferGetDataBuffer(sample) {
                let size = CMBlockBufferGetDataLength(block)
                guard size >= 2 else { continue }
                var data = [Int16](repeating:0,count:(size+1)/2)
                let status = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:size,destination:$0.baseAddress!) }
                if status != kCMBlockBufferNoErr { continue }
                let pos = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                guard pos.isFinite else { continue }
                let i = min(n-1,max(0,Int(pos/duration*Double(n))))
                peaks[i] = max(peaks[i],data.reduce(Float(0)) { max($0,abs(Float($1))/32768) })
            }
            guard reader.status == .completed else { throw PlanError("降噪分析失败") }
        }
        var previous:Float = fade ? 0:volume
        for i in 0..<n {
            let a = duration*Double(i)/Double(n),b = duration*Double(i+1)/Double(n)
            let near = peaks[max(0,i-2)...min(i+2,n-1)].max() ?? 0
            let level:Float = gate ? min(1,max(0.14,near*32)):1
            let envelope = fade ? min(1,min(b,duration-b)/min(0.38,duration/3)):1
            let next = level*volume*Float(envelope)
            let range = CMTimeRange(start:CMTime(seconds:a,preferredTimescale:60000),end:CMTime(seconds:b,preferredTimescale:60000))
            param.setVolumeRamp(fromStartVolume:previous,toEndVolume:next,timeRange:range)
            previous = next
        }
        let config = AVMutableAudioMix(); config.inputParameters = [param]
        guard let out = AVAssetExportSession(asset:mix,presetName:AVAssetExportPresetAppleM4A) else { throw PlanError("无法混音") }
        out.audioMix = config; out.outputURL = url; out.outputFileType = .m4a
        await out.export()
        guard out.status == .completed,let audio = AVURLAsset(url:url).tracks(withMediaType:.audio).first else { throw PlanError("音频导出失败") }
        let length = CMTimeMinimum(mix.duration,audio.timeRange.duration)
        mix.removeTrack(track)
        guard let newTrack = mix.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else { throw PlanError("无法添加处理后的声音") }
        try newTrack.insertTimeRange(CMTimeRange(start:audio.timeRange.start,duration:length),of:audio,at:.zero)
    }
}

final class MomentStrip:UIView {
    private let row = UIStackView()
    private let marker = UIView()
    private var best = [Float]()
    var selected:((Float)->Void)?
    var fraction:CGFloat = 0 { didSet { setNeedsLayout() } }
    override init(frame:CGRect) {
        super.init(frame:frame)
        row.distribution = .fillEqually; row.spacing = 1
        addSubview(row); marker.backgroundColor = .systemYellow; addSubview(marker)
        addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(pick(_:))))
        addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(pick(_:))))
    }
    required init?(coder:NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews(); row.frame = bounds
        marker.frame = CGRect(x:(bounds.width-3)*fraction,y:0,width:3,height:bounds.height)
    }
    @objc private func pick(_ g:UIGestureRecognizer) { selected?(Float(min(1,max(0,g.location(in:self).x/max(1,bounds.width))))) }
    private static func score(_ cg:CGImage)->Double {
        var value = min(2,ImageGuide.sharpness(cg)/18)
        let req = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage:cg,options:[:]).perform([req])
        for face in (req.results ?? []).prefix(5) {
            let eyes = [face.landmarks?.leftEye,face.landmarks?.rightEye].compactMap { $0 }
            for eye in eyes {
                let pts = eye.normalizedPoints
                let x = pts.map { $0.x },y = pts.map { $0.y }
                let w = max(0.001,(x.max() ?? 0)-(x.min() ?? 0))
                let h = (y.max() ?? 0)-(y.min() ?? 0)
                value += h/w < 0.13 ? -1.5:0.45
            }
        }
        return value
    }
    func start(_ source:AVAsset) {
        let generation = AVAssetImageGenerator(asset:source)
        generation.appliesPreferredTrackTransform = true
        generation.maximumSize = CGSize(width:384,height:384)
        generation.requestedTimeToleranceBefore = .zero; generation.requestedTimeToleranceAfter = .zero
        DispatchQueue.global(qos:.utility).async { [weak self] in
            var list = [(Int,Double)]()
            for i in 0..<16 {
                if self == nil { return }
                autoreleasepool {
                    let time = CMTime(seconds:source.duration.seconds*(Double(i)+0.5)/16,preferredTimescale:60000)
                    guard let cg = try? generation.copyCGImage(at:time,actualTime:nil) else { return }
                    list.append((i,Self.score(cg)))
                    DispatchQueue.main.async {
                        let tile = UIImageView(image:UIImage(cgImage:cg))
                        tile.contentMode = .scaleAspectFill; tile.clipsToBounds = true; tile.tag = i
                        tile.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
                        self?.row.addArrangedSubview(tile)
                    }
                }
            }
            var winners = [Int]()
            for (i,_) in list.sorted(by:{ $0.1 > $1.1 }) where winners.count < 3 {
                if !winners.contains(where:{ abs($0-i)<3 }) { winners.append(i) }
            }
            DispatchQueue.main.async {
                self?.best = winners.map { (Float($0)+0.5)/16 }
                for tile in self?.row.arrangedSubviews ?? [] where winners.contains(tile.tag) {
                    tile.layer.borderWidth = 2; tile.layer.borderColor = UIColor.systemOrange.cgColor
                }
            }
        }
    }
    func candidates(_ minValue:Float,_ maxValue:Float)->[Float] { best.filter { $0 >= minValue && $0 <= maxValue } }
}

enum MotionExposure {
    static func create(_ asset:AVAsset,from:Double,to:Double)throws->URL {
        let gen = AVAssetImageGenerator(asset:asset)
        gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width:2560,height:2560)
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        let n = min(72,max(4,Int((to-from)*24)))
        let ci = CIContext(options:[.cacheIntermediates:false])
        var first:CGImage?,result:CGImage?,count = 0
        for step in 0..<n {
            autoreleasepool {
                let t = from+(to-from)*Double(step)/Double(n)
                guard let cg = try? gen.copyCGImage(at:CMTime(seconds:t,preferredTimescale:60000),actualTime:nil) else { return }
                guard let ref = first,let old = result else { first = cg; result = cg; count = 1; return }
                let request = VNTranslationalImageRegistrationRequest(targetedCGImage:cg,options:[:])
                try? VNImageRequestHandler(cgImage:ref,options:[:]).perform([request])
                let transform = (request.results?.first as? VNImageTranslationAlignmentObservation)?.alignmentTransform ?? .identity
                let a = CIImage(cgImage:old)
                let b = CIImage(cgImage:cg).transformed(by:transform).composited(over:a)
                let mixed = a.applyingFilter("CIDissolveTransition",parameters:[kCIInputTargetImageKey:b,kCIInputTimeKey:1/Double(count+1)])
                if let frame = ci.createCGImage(mixed,from:a.extent,format:.RGBAh,colorSpace:CGColorSpace(name:CGColorSpace.extendedLinearSRGB)) {
                    result = frame; count += 1
                }
            }
        }
        guard let image = result,count > 1 else { throw PlanError("可合成的画面不足") }
        let file = AlbumMedia.temp("jpg")
        try ci.writeJPEGRepresentation(of:CIImage(cgImage:image),to:file,colorSpace:CGColorSpaceCreateDeviceRGB())
        return file
    }
}
