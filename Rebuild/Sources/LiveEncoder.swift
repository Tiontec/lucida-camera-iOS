import Foundation
import AVFoundation
import VideoToolbox
import CoreMedia

/// 实况用的「连续编码器 + 压缩样本库」。
///
/// 以前每按一次快门就开一路独立的硬件编码，同时按得多了：硬件编码路数有限、每路还各自攒一堆没压缩的 720p 画面 → 内存暴涨 → 卡住 / 闪退。
/// 现在只有一路 H.264 硬件编码，一直在把取景画面压成很小的码流（每秒不到 1MB），放在样本库里。
/// 每张实况只是库里的一个时间窗口（快门前 1.5 秒 → 总时长），收到点之后把这一段压缩样本直通写成 MOV（不重新编码，几十毫秒）。
/// 所以不管连按多少下，内存只和「最早那张还没收完的实况到现在」的时长有关，编码路数永远是一路。
final class LiveEncoder {
    struct Sample { let sb: CMSampleBuffer; let pts: CMTime; let key: Bool }

    let size: CGSize
    /// 实况视频帧率（15 / 30 / 60）：码率、每帧时长都跟着它走
    let fps: Int
    private var session: VTCompressionSession?
    private var gen = 0                            // 会话代数：重建后，旧会话迟到的输出直接丢掉
    private var restarts = 0
    private var dead = false
    private var lastOutSeen = 0, stalled = 0, errStreak = 0
    private var audio: [CMSampleBuffer] = []       // 未压缩的 PCM 音频样本（最近约 2.2 秒 + 未收完实况要用的部分）
    private let lock = NSLock()
    private var samples: [Sample] = []
    private var holds: [UUID: CMTime] = [:]       // 每张还没收完的实况登记它要用到的最早时间点，库里不能清掉
    private var inCount = 0, outCount = 0, lastErr: OSStatus = 0
    /// 诊断：送进 / 吐出多少帧、最近一次错误码
    var metrics:(String,Double) {
        lock.lock(); defer { lock.unlock() }
        guard let first = samples.first,let end = samples.last else { return ("正在建立缓存",0) }
        let time = max(0.01,end.pts.seconds-first.pts.seconds+1/Double(fps))
        let size = samples.reduce(0) { $0+CMSampleBufferGetTotalSampleSize($1.sb) }
        let rate = Double(size)*8/time
        return (String(format:"实况 %.1f fps · %.1f MB · %.1f Mbps",Double(samples.count)/time,Double(size)/1e6,rate/1e6),rate)
    }
    var diag: String { lock.lock(); defer { lock.unlock() }; return "送入\(inCount) 输出\(outCount) 库存\(samples.count) 重启\(restarts) 错误\(lastErr)" }
    private var forceKey = true                    // 下一帧要求是关键帧（刚开始 / 画面中断过之后）

    init?(size: CGSize, fps: Int = 30) {
        self.size = size
        self.fps = max(1, fps)
        guard let sess = LiveEncoder.makeSession(size, fps: max(1, fps)) else { return nil }
        session = sess
    }

    deinit { if let s = session { VTCompressionSessionInvalidate(s) } }

    private static func makeSession(_ size: CGSize, fps: Int) -> VTCompressionSession? {
        var s: VTCompressionSession?
        let cfg = StudioProfile.current
        let hevc = cfg["实况编码"] == 1
        let st = VTCompressionSessionCreate(allocator: nil, width: Int32(size.width), height: Int32(size.height),
                                            codecType: hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264, encoderSpecification: nil,
                                            imageBufferAttributes: nil, compressedDataAllocator: nil,
                                            outputCallback: nil, refcon: nil, compressionSessionOut: &s)
        guard st == noErr, let sess = s else { return nil }
        VTSessionSetProperty(sess, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(sess, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(sess, key: kVTCompressionPropertyKey_ProfileLevel, value: hevc ? kVTProfileLevel_HEVC_Main_AutoLevel : kVTProfileLevel_H264_High_AutoLevel)
        // 码率跟着帧率走：以前固定「宽 × 高 × 8」比特 / 秒，和帧率无关——15 帧时每帧分到很多比特所以清楚，
        // 60 帧时每帧只剩四分之一，画面就糊了（长按实况看动态视频很模糊）。现在保证每个像素每帧约 0.45 比特，
        // 但不低于原来的数值（15 帧的画质不变）。
        let px = Double(size.width * size.height)
        let bitrate = min(150_000_000,max(px*8,px*Double(fps)*0.45)*[1.0,0.6,1.35][cfg["实况画质"]])
        VTSessionSetProperty(sess, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: Int(bitrate)))
        VTSessionSetProperty(sess, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 0.5))
        VTSessionSetProperty(sess, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
        VTCompressionSessionPrepareToEncodeFrames(sess)
        return sess
    }

    /// 编码器停了（连续很多帧送进去却没有输出 / 连续报错）：丢掉旧会话，建一个新的。旧样本和新会话的参数集不同，接不上，清库重来。
    private func restartSession() {
        AppLog.warn("实况", "编码器卡住，重建 VT 会话（已重建 \(restarts) 次）")
        if let old = session { VTCompressionSessionInvalidate(old) }
        session = LiveEncoder.makeSession(size, fps: fps)
        lock.lock()
        gen += 1; restarts += 1; samples.removeAll(); stalled = 0; errStreak = 0; lastOutSeen = outCount
        lock.unlock()
        forceKey = true
    }

    // MARK: 送画面

    /// 送一帧进去（在取景回调所在的线程调用；编码是异步的，结果在 append 里入库）
    func encode(_ pb: CVPixelBuffer, pts: CMTime) {
        if dead { return }
        // 看门狗：送进去 150 帧（约 5 秒）一帧都没吐出来，或连续 5 次报错 → 重建编码器。
        // 有实况还在等样本时不重建：重建会清掉库存，正在等的那张实况就会缺画面（连拍后面几张失败的主要原因之一）
        lock.lock()
        if outCount == lastOutSeen { stalled += 1 } else { lastOutSeen = outCount; stalled = 0 }
        let needRestart = (stalled >= 150 || errStreak >= 5) && holds.isEmpty
        lock.unlock()
        if needRestart || (session == nil && stalled % 30 == 0) { restartSession() }
        guard let sess = session else { return }
        let myGen: Int = { lock.lock(); defer { lock.unlock() }; return gen }()
        let props: CFDictionary? = forceKey ? ([kVTEncodeFrameOptionKey_ForceKeyFrame as String: NSNumber(value: true)] as CFDictionary) : nil
        forceKey = false
        var flags = VTEncodeInfoFlags()
        lock.lock(); inCount += 1; lock.unlock()
        let es = VTCompressionSessionEncodeFrame(sess, imageBuffer: pb, presentationTimeStamp: pts, duration: CMTime(value: 1, timescale: Int32(fps)),
                                            frameProperties: props, infoFlagsOut: &flags) { [weak self] status, _, sb in
            guard let self = self else { return }
            guard status == noErr, let sb = sb else { if status != noErr { self.lock.lock(); self.lastErr = status; self.errStreak += 1; self.lock.unlock() }; return }
            self.append(sb, gen: myGen)
        }
        if es != noErr { lock.lock(); lastErr = es; errStreak += 1; lock.unlock() }
    }

    private func append(_ sb: CMSampleBuffer, gen g: Int) {
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        var key = true
        if let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false), CFArrayGetCount(arr) > 0 {
            let d = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFDictionary.self)
            if let v = CFDictionaryGetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque()) {
                key = !CFBooleanGetValue(unsafeBitCast(v, to: CFBoolean.self))
            }
        }
        lock.lock()
        guard g == gen else { lock.unlock(); return }
        outCount += 1; errStreak = 0
        samples.append(Sample(sb: sb, pts: pts, key: key))
        trimLocked()
        lock.unlock()
    }

    /// 清掉用不着的旧样本：保留最近 2.2 秒（快门前 1.5 秒 + 往前找关键帧的余量），以及所有未收完的实况要用的部分；总是从关键帧处裁
    private func trimLocked() {
        guard let last = samples.last else { return }
        var cutoff = CMTimeSubtract(last.pts, CMTime(seconds: StudioProfile.current.before+0.7, preferredTimescale: 600))
        for h in holds.values where CMTimeCompare(h, cutoff) < 0 { cutoff = h }
        var k = -1
        for (i, s) in samples.enumerated() {
            if CMTimeCompare(s.pts, cutoff) > 0 { break }
            if s.key { k = i }
        }
        if k > 0 { samples.removeFirst(k) }
        // 音频：留到和视频同一个起点（再多留一点点余量）
        if let firstV = samples.first {
            let keepFrom = CMTimeSubtract(firstV.pts, CMTime(seconds: 0.1, preferredTimescale: 600))
            while let a = audio.first, CMTimeCompare(CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(a), CMSampleBufferGetDuration(a)), keepFrom) < 0 { audio.removeFirst() }
        }
    }

    /// 送一段麦克风音频（未压缩 PCM）。在写 MOV 时才压成 AAC。
    func appendAudio(_ sb: CMSampleBuffer) {
        // 必须复制成自己的内存，不能直接留着采集管线给的样本：留得久了（实况超过 3 秒，声音要留住 5 秒以上）管线里的
        // 音频缓冲池会被占满，后面的声音就再也送不进来——「实况超过 3 秒就没有声音」就是这个原因。
        let mine = LiveEncoder.copyAudio(sb) ?? sb
        lock.lock(); defer { lock.unlock() }
        audio.append(mine)
        if audio.count > 8000 { audio.removeFirst(audio.count - 8000) }    // 兜底：不让它无限涨（正常由 trimLocked 按时间清）
    }

    /// 把一段 PCM 音频样本复制成独立的内存（复制失败返回 nil，调用方退回用原样本）
    private static func copyAudio(_ sb: CMSampleBuffer) -> CMSampleBuffer? {
        guard let bb = CMSampleBufferGetDataBuffer(sb), let fmt = CMSampleBufferGetFormatDescription(sb) else { return nil }
        let len = CMBlockBufferGetDataLength(bb)
        guard len > 0 else { return nil }
        var tmp = [UInt8](repeating: 0, count: len)
        guard CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: len, destination: &tmp) == noErr else { return nil }
        var newBB: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: len,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: len, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &newBB) == noErr,
              let nb = newBB else { return nil }
        guard CMBlockBufferReplaceDataBytes(with: tmp, blockBuffer: nb, offsetIntoDestination: 0, dataLength: len) == noErr else { return nil }
        var out: CMSampleBuffer?
        let st = CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: nb, formatDescription: fmt,
                                                                      sampleCount: CMSampleBufferGetNumSamples(sb),
                                                                      presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sb),
                                                                      packetDescriptions: nil, sampleBufferOut: &out)
        return st == noErr ? out : nil
    }

    /// 画面中断过（录像 / 关过实况再打开）：旧样本和新画面接不上，清空重来，下一帧强制关键帧
    func reset() {
        lock.lock(); samples.removeAll(); audio.removeAll(); forceKey = true; lock.unlock()
    }

    // MARK: 登记 / 取用

    func hold(_ id: UUID, from t: CMTime) { lock.lock(); holds[id] = t; lock.unlock() }
    func release(_ id: UUID) { lock.lock(); holds[id] = nil; lock.unlock() }

    /// 等编码器把 t 之前（含）的帧都吐出来。不用 CompleteFrames（编码器出问题时它会一直卡住、把后面所有实况都堵死），改成最多等 timeout 秒（默认 4 秒，原来 1.5 秒太短，会把 5 秒实况截成 3 秒）
    func finish(until t: CMTime, timeout: TimeInterval = 4.0) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            lock.lock(); let last = samples.last?.pts; lock.unlock()
            if let l = last, CMTimeCompare(l, CMTimeSubtract(t, CMTime(value: 1, timescale: 20))) >= 0 { return }
            usleep(15_000)
        }
    }

    /// 停掉编码（样本库保留，已登记的实况还要从里面取）
    func shutdown() {
        dead = true
        guard let s = session else { return }
        VTCompressionSessionInvalidate(s)
        session = nil
    }

    /// 取 [start, end] 的样本；起点退到 start 之前最近的关键帧（保证能解码）
    func clip(from start: CMTime, until end: CMTime) -> [Sample] {
        lock.lock(); defer { lock.unlock() }
        var k = 0
        for (i, s) in samples.enumerated() {
            if CMTimeCompare(s.pts, start) > 0 { break }
            if s.key { k = i }
        }
        while k < samples.count && !samples[k].key { k += 1 }
        guard k < samples.count else { return [] }
        var out: [Sample] = []
        for i in k..<samples.count {
            if CMTimeCompare(samples[i].pts, end) > 0 { break }
            out.append(samples[i])
        }
        return out
    }

    /// 取和 [start, end] 重叠的音频样本
    func audioClip(from start: CMTime, until end: CMTime) -> [CMSampleBuffer] {
        lock.lock(); defer { lock.unlock() }
        return audio.filter {
            let p = CMSampleBufferGetPresentationTimeStamp($0)
            let e = CMTimeAdd(p, CMSampleBufferGetDuration($0))
            return CMTimeCompare(e, start) > 0 && CMTimeCompare(p, end) <= 0
        }
    }

    // MARK: 写文件

    /// 把一段压缩样本直通写成 MOV（不重新编码）。成功返回 nil，失败返回原因。
    /// contentID 不为空时，在写视频的同时就把「实况标识」和「静帧时间轨」（stillAt 秒处）一起写进去，
    /// 存相册时不用再把整段视频重封装一遍（以前连拍时十几段同时重封，慢、占内存、还会闪退）。
    static func writeMOV(_ clip: [Sample], audio: [CMSampleBuffer] = [], fps: Int = 30, contentID: String? = nil, stillAt: Double = 0, to url: URL) -> String? {
        let frameDur = CMTime(value: 1, timescale: Int32(max(1, fps)))
        guard let first = clip.first, let fmt = CMSampleBufferGetFormatDescription(first.sb) else { return "实况缓存里没有画面" }
        try? FileManager.default.removeItem(at: url)
        do {
            let w = try AVAssetWriter(outputURL: url, fileType: .mov)
            // 实况标识 + still-image-time 定时元数据轨（系统靠这两样认定「这是实况」）
            var metaIn: AVAssetWriterInput?
            var metaAdaptor: AVAssetWriterInputMetadataAdaptor?
            if let cid = contentID {
                let idItem = AVMutableMetadataItem()
                idItem.keySpace = AVMetadataKeySpace.quickTimeMetadata
                idItem.key = AVMetadataKey.quickTimeMetadataKeyContentIdentifier as NSString
                idItem.value = cid as NSString
                idItem.dataType = "com.apple.metadata.datatype.UTF-8"
                w.metadata = [idItem] + CaptureOrigin.movieTags(nil)
                let spec: [String: Any] = [
                    kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: "mdta/com.apple.quicktime.still-image-time",
                    kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: "com.apple.metadata.datatype.int8"
                ]
                var mfd: CMFormatDescription?
                CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
                    allocator: kCFAllocatorDefault, metadataType: kCMMetadataFormatType_Boxed,
                    metadataSpecifications: [spec] as CFArray, formatDescriptionOut: &mfd)
                let mi = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: mfd)
                if w.canAdd(mi) { w.add(mi); metaIn = mi; metaAdaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: mi) }
            }
            let vi = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: fmt)
            vi.expectsMediaDataInRealTime = false
            guard w.canAdd(vi) else { return "无法创建实况视频" }
            w.add(vi)
            // 声音：PCM → AAC（有就加；加不上也不影响视频）
            var ai: AVAssetWriterInput?
            if let a0 = audio.first, let afmt = CMSampleBufferGetFormatDescription(a0),
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(afmt)?.pointee {
                let ch = max(1, min(2, Int(asbd.mChannelsPerFrame)))
                let set: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: ch,
                                          AVSampleRateKey: asbd.mSampleRate > 0 ? asbd.mSampleRate : 44100, AVEncoderBitRateKey: 96_000]
                let inp = AVAssetWriterInput(mediaType: .audio, outputSettings: set, sourceFormatHint: afmt)
                inp.expectsMediaDataInRealTime = false
                if w.canAdd(inp) { w.add(inp); ai = inp }
            }
            guard w.startWriting() else { return w.error?.localizedDescription ?? "无法写入" }
            w.startSession(atSourceTime: .zero)
            if let ad = metaAdaptor, let mi = metaIn {
                let stillItem = AVMutableMetadataItem()
                stillItem.keySpace = AVMetadataKeySpace.quickTimeMetadata
                stillItem.key = "com.apple.quicktime.still-image-time" as NSString
                stillItem.value = NSNumber(value: 0)
                stillItem.dataType = "com.apple.metadata.datatype.int8"
                ad.append(AVTimedMetadataGroup(items: [stillItem],
                                               timeRange: CMTimeRange(start: CMTime(seconds: max(0, stillAt), preferredTimescale: 600), duration: CMTime(value: 1, timescale: 100))))
                mi.markAsFinished()
            }
            let base = first.pts
            let lastEnd = CMTimeAdd(CMTimeSubtract(clip[clip.count - 1].pts, base), frameDur)
            // 视频样本的时间戳（先算好，推送时只是 append）
            var vOut: [CMSampleBuffer] = []
            vOut.reserveCapacity(clip.count)
            for s in clip {
                let t = CMTimeSubtract(s.pts, base)
                var timing = CMSampleTimingInfo(duration: frameDur, presentationTimeStamp: t, decodeTimeStamp: t)
                var out: CMSampleBuffer?
                if CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: s.sb, sampleTimingEntryCount: 1,
                                                         sampleTimingArray: &timing, sampleBufferOut: &out) == noErr, let o = out {
                    vOut.append(o)
                }
            }
            // 声音的时间戳（比视频起点早的贴到 0；超过视频结尾的丢掉）
            var aOut: [CMSampleBuffer] = []
            if ai != nil {
                for a in audio {
                    let p = CMSampleBufferGetPresentationTimeStamp(a)
                    var t = CMTimeSubtract(p, base)
                    if CMTimeCompare(t, .zero) < 0 { t = .zero }
                    if CMTimeCompare(t, lastEnd) > 0 { break }
                    var timing = CMSampleTimingInfo()
                    guard CMSampleBufferGetSampleTimingInfo(a, at: 0, timingInfoOut: &timing) == noErr else { continue }
                    timing.presentationTimeStamp = t; timing.decodeTimeStamp = .invalid
                    var out: CMSampleBuffer?
                    if CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: a, sampleTimingEntryCount: 1,
                                                             sampleTimingArray: &timing, sampleBufferOut: &out) == noErr, let o = out {
                        aOut.append(o)
                    }
                }
            }
            // 按 writer 的节奏推送（requestMediaDataWhenReady），不再用 usleep 轮询
            let group = DispatchGroup()
            let qv = DispatchQueue(label: "lucida.livewrite.v")
            var vi_i = 0
            group.enter()
            vi.requestMediaDataWhenReady(on: qv) {
                while vi.isReadyForMoreMediaData {
                    if vi_i >= vOut.count { vi.markAsFinished(); group.leave(); return }
                    if !vi.append(vOut[vi_i]) {
                        AppLog.warn("实况", "视频样本写入中断：\(w.error?.localizedDescription ?? "未知")")
                        vi.markAsFinished(); group.leave(); return
                    }
                    vi_i += 1
                }
            }
            if let ai = ai {
                let qa = DispatchQueue(label: "lucida.livewrite.a")
                var ai_i = 0
                group.enter()
                ai.requestMediaDataWhenReady(on: qa) {
                    while ai.isReadyForMoreMediaData {
                        if ai_i >= aOut.count { ai.markAsFinished(); group.leave(); return }
                        if !ai.append(aOut[ai_i]) { ai.markAsFinished(); group.leave(); return }
                        ai_i += 1
                    }
                }
            }
            if group.wait(timeout: .now() + 30) == .timedOut { w.cancelWriting(); return "写入超时" }
            let fin = DispatchSemaphore(value: 0)
            w.finishWriting { fin.signal() }
            _ = fin.wait(timeout: .now() + 20)
            return w.status == .completed ? nil : (w.error?.localizedDescription ?? "写入失败")
        } catch {
            return error.localizedDescription
        }
    }
}
