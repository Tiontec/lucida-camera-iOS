import UIKit
import AVFoundation
import Vision
import CryptoKit
import MetricKit

struct CaptureNote:Codable {
    var version = AppInfo.version
    var build = AppInfo.build
    var device = CaptureOrigin.deviceName
    var plan:PersonalPlan?
    var facts:String?
    var requestedEdge:Int?
    var requestedFPS:Int?
    private static func path(_ id:String)->URL {
        let key = SHA256.hash(data:Data(id.utf8)).map { String(format:"%02x",$0) }.joined()
        return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("CaptureNotes").appendingPathComponent(key)
    }
    static func read(_ id:String)->Self? {
        guard let data = try? Data(contentsOf:path(id)) else { return nil }
        return try? JSONDecoder().decode(Self.self,from:data)
    }
    func persist(_ id:String) {
        let file = Self.path(id)
        do {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            try JSONEncoder().encode(self).write(to:file,options:.atomic)
        } catch { AppLog.error("拍摄参数",error.localizedDescription) }
    }
    mutating func inspect(_ url:URL,live:Bool) {
        guard let actual = ClipFacts(AVURLAsset(url:url),countFrames:live),actual.fps.isFinite else { facts = "未读到有效视频轨"; return }
        var summary = actual.summary
        if let edge = requestedEdge,edge > 0,max(actual.width,actual.height) < edge-16 { summary += "\n长边低于设定的 \(edge) 像素" }
        if let fps = requestedFPS,fps > 0,actual.fps < Double(fps)*0.93 { summary += "\n平均帧率低于设定的 \(fps) fps" }
        facts = summary; UserDefaults.standard.set(summary,forKey:"studio.lastReport")
    }
}

final class SessionHealth:NSObject,MXMetricManagerSubscriber {
    static let shared = SessionHealth()
    func didReceive(_ payloads:[MXMetricPayload]) {
        if let p = payloads.last {
            let runtime = p.applicationTimeMetrics?.cumulativeForegroundTime.converted(to:.seconds).value ?? 0
            let memory = p.memoryMetrics?.peakMemoryUsage.converted(to:.megabytes).value ?? 0
            UserDefaults.standard.set(String(format:"最近系统报告 · 前台 %.0f 秒 · 峰值 %.0f MB",runtime,memory),forKey:"studio.metric")
        }
    }
    func start() {
        MXMetricManager.shared.add(self)
        MXMetricManager.shared.add(DiagnosticHealth.shared)
    }
    static func estimate(seconds:Double)->Int {
        let p = StudioProfile.current
        let multiplier = (Double(p.edge)/1920.0)*(Double(p.edge)/1920.0)
        return 12+Int(ceil(seconds*multiplier*Double(max(p.fps,30))/30*5))
    }
    static func available()->Int? {
        guard let bytes = try? FileManager.default.temporaryDirectory.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage else { return nil }
        return Int(bytes/1_000_000)
    }
    static func spec()->String {
        var report = [String]()
        let cameras = AVCaptureDevice.DiscoverySession(deviceTypes:[.builtInWideAngleCamera,.builtInUltraWideCamera,.builtInTelephotoCamera,.builtInTrueDepthCamera],mediaType:.video,position:.unspecified).devices
        for d in cameras {
            var mp = 0,log = false,hd = 0,uhd = 0
            for f in d.formats {
                if #available(iOS 17.0,*) { if f.supportedColorSpaces.contains(.appleLog) { log = true } }
                if #available(iOS 16.0,*) {
                    for size in f.supportedMaxPhotoDimensions { mp = max(mp,Int((Double(size.width)*Double(size.height)/1e6).rounded())) }
                }
                let size = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
                let fps = Int(f.videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 0)
                if size.width >= 1920 { hd = max(hd,fps) }
                if size.width >= 3840 { uhd = max(uhd,fps) }
            }
            report.append("\(d.localizedName) · "+(mp > 0 ? "最高 \(mp) MP · ":"")+"1080p+ \(hd) fps · 4K+ \(uhd) fps"+(log ? " · Apple Log":""))
        }
        return report.joined(separator:"\n")
    }
    static func report(_ meter:String,seconds:Double)->String {
        let d = UserDefaults.standard
        let free = available().map { "\($0) MB" } ?? "未知"
        return ["澄影 "+AppInfo.version+" ("+AppInfo.build+") · iOS "+UIDevice.current.systemVersion,
                meter,"可用 \(free) · 每张实况预估 \(estimate(seconds:seconds)) MB · 并行上限 \(CaptureQueue.capacity)",
                d.string(forKey:"studio.lastReport").map { "最近成片 · "+$0 },
                d.string(forKey:"studio.metric"),d.string(forKey:"studio.diagnostic")].compactMap { $0 }.joined(separator:"\n")
    }
}

final class DiagnosticHealth:NSObject,MXMetricManagerSubscriber {
    static let shared = DiagnosticHealth()
    func didReceive(_ payloads:[MXDiagnosticPayload]) {
        if let p = payloads.last {
            let line = "系统诊断 · 崩溃 \(p.crashDiagnostics?.count ?? 0) · 卡顿 \(p.hangDiagnostics?.count ?? 0) · CPU 异常 \(p.cpuExceptionDiagnostics?.count ?? 0)"
            UserDefaults.standard.set(line,forKey:"studio.diagnostic")
        }
    }
}

enum SceneCheck {
    static func inspect(_ a:CGImage,_ b:CGImage)->String {
        guard let left = ImageGuide.scaled(a,width:180,height:240),let right = ImageGuide.scaled(b,width:180,height:240),
              let v = PanoStore.rgbaBytes(left),let w = PanoStore.rgbaBytes(right) else { return "取景暂不可用" }
        var mean = 0.0,delta = 0.0,dark = 0,light = 0,variance = 0.0
        for k in stride(from:1,to:v.count,by:4) {
            let y = Double(v[k])/255
            mean += y; delta += abs(y-Double(w[k])/255); variance += y*y
            if y < 0.18 { dark += 1 }
            if y > 0.9 { light += 1 }
        }
        let n = Double(v.count/4)
        mean /= n
        let face = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage:right,options:[:]).perform([face])
        var tips = [String]()
        if face.results?.isEmpty == false { tips.append("人像 · 对焦眼部，避免长时间叠帧") }
        if mean < 0.23 { tips.append("暗光 · 握稳手机，尝试夜景") }
        if Double(dark)/n > 0.16 && Double(light)/n > 0.07 { tips.append("大光比或逆光 · 试试专业模式包围曝光合成") }
        if delta/n > 0.08 { tips.append("运动或机身晃动 · 试试快速单帧或高速快门") }
        if variance/n-mean*mean < 0.012 && max(ImageGuide.sharpness(a),ImageGuide.sharpness(b)) < 5 {
            tips.append("连续画面反差较低 · 检查对焦、雾气和镜头清洁情况")
        }
        if tips.isEmpty { tips.append("画面较稳定 · 风景可试精细多帧") }
        return tips.joined(separator:"\n")
    }
}
