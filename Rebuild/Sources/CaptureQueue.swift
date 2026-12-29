import UIKit
import AVFoundation
import Photos
import os

/// Serialize Photos transactions. Hard links preserve completed captures across termination.
final class CaptureQueue {
    static let shared = CaptureQueue()
    static let changed = Notification.Name("LucidaCaptureQueue")
    private let root = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("PendingCaptures")
    private let io = DispatchQueue(label:"lucida.pending",qos:.utility)
    private var tasks = [()->Void]()
    private var active = false
    var waiting:Int { tasks.count }
    typealias ResultBlock = (Bool,String?,String?)->Void
    struct Record:Codable {
        var original:URL
        var movie:Bool
        var duration:Double?
        var still:Double?
        var tag:String?
        var photoID:String?
        var planFile:String?
        var note:CaptureNote?
        var fix:CaptureFix?
        func media(_ dir:URL)->URL { dir.appendingPathComponent("capture").appendingPathExtension(original.pathExtension) }
        func paired(_ dir:URL)->URL { dir.appendingPathComponent("paired.mov") }
    }
    static var lowSpace:Bool {
        let size = try? FileManager.default.temporaryDirectory.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        return (size ?? Int64.max) < 180_000_000
    }
    static var capacity:Int {
        let state = ProcessInfo.processInfo.thermalState
        if state == .critical || os_proc_available_memory() < 340_000_000 { return 1 }
        if state == .serious || os_proc_available_memory() < 650_000_000 { return 2 }
        return 6
    }
    // 转码可能耗时较长。开始导出前锁定拍摄地点和方案，避免写入之后的位置或切换后的方案。
    struct Context {
        let fix: CaptureFix?
        let planFile = PlanWorks.active
        let snapshot = try? PlanRuntime.snapshot("复拍参数").plan
        init(fix: CaptureFix? = CapturePreferences.shared.fix) { self.fix = fix }
    }
    func save(_ file:URL,movie:Bool = false,pair:URL? = nil,duration:Double? = nil,still:Double? = nil,tag:String? = nil,photoID:String? = nil,context:Context = Context(),completion:@escaping ResultBlock) {
        let record = Record(original:file,movie:movie,duration:duration,still:still,tag:tag,photoID:photoID,planFile:context.planFile,fix:context.fix)
        let profile = StudioProfile.current
        let snapshot = context.snapshot
        let dir = root.appendingPathComponent(UUID().uuidString)
        var token = UIBackgroundTaskIdentifier.invalid
        func end() {
            if token != .invalid { UIApplication.shared.endBackgroundTask(token); token = .invalid }
        }
        token = UIApplication.shared.beginBackgroundTask(withName:"保存澄影拍摄",expirationHandler:end)
        io.async {
            var pending = record
            var note = CaptureNote(plan:snapshot)
            if let companion = pair {
                note.requestedFPS = profile.fps
                note.requestedEdge = profile["实况规格"] == 0 ? nil:profile.edge
                note.inspect(companion,live:true)
            } else if movie { note.inspect(file,live:false) }
            pending.note = note
            let ready = pending
            let fm = FileManager.default
            do {
                try fm.createDirectory(at:dir,withIntermediateDirectories:true)
                func keep(_ src:URL,_ dest:URL)throws {
                    do { try fm.linkItem(at:src,to:dest) }
                    catch { try fm.copyItem(at:src,to:dest) }
                }
                try keep(file,record.media(dir))
                if let pair = pair { try keep(pair,record.paired(dir)) }
                try JSONEncoder().encode(ready).write(to:dir.appendingPathComponent("info.json"),options:.atomic)
            } catch {
                try? fm.removeItem(at:dir)
                AppLog.error("暂存",error.localizedDescription)
            }
            DispatchQueue.main.async {
                self.enqueue(dir,ready,file,pair) { ok,msg,id in
                    completion(ok,msg,id); end()
                }
            }
        }
    }
    private func enqueue(_ dir:URL,_ info:Record,_ file:URL,_ pair:URL?,retry:Bool = true,_ done:@escaping ResultBlock) {
        tasks.append {
            let finish:ResultBlock = { ok,msg,id in
                let permission = PHPhotoLibrary.authorizationStatus(for:.addOnly)
                if !ok && retry && id == nil && !Self.lowSpace && (permission == .authorized || permission == .limited)
                    && FileManager.default.fileExists(atPath:file.path) {
                    DispatchQueue.main.asyncAfter(deadline:.now()+1) {
                        self.active = false
                        self.enqueue(dir,info,file,pair,retry:false,done)
                    }
                    return
                }
                if ok {
                    if let id = id,let note = info.note { self.io.async { note.persist(id) } }
                    if let key = info.planFile,let asset = id { PlanWorks.record(key,asset) }
                    try? FileManager.default.removeItem(at:dir)
                }
                done(ok,msg,id)
                self.active = false; self.run()
            }
            if let pair = pair,let duration = info.duration {
                LivePhotoSaver.saveWithID(photo:file,video:pair,duration:duration,still:info.still,pretaggedID:info.tag,photoID:info.photoID,fix:info.fix,completion:finish)
            } else { PhotoSaver.saveWithID(file:file,isVideo:info.movie,capture:true,fix:info.fix,completion:finish) }
        }
        run()
    }
    private func run() {
        defer { NotificationCenter.default.post(name:Self.changed,object:nil) }
        if !active && !tasks.isEmpty { active = true; tasks.removeFirst()() }
    }
    private var checked = false
    func recover(_ vc:UIViewController) {
        guard !checked,vc.presentedViewController == nil else { return }
        checked = true
        let dirs = (try? FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)) ?? []
        let records = dirs.compactMap { dir -> (URL,Record)? in
            guard let data = try? Data(contentsOf:dir.appendingPathComponent("info.json")),
                  let info = try? JSONDecoder().decode(Record.self,from:data) else { return nil }
            return (dir,info)
        }
        guard !records.isEmpty else { return }
        let box = UIAlertController(title:"有 \(records.count) 项保存未确认",message:"可以重试写入相册。若之前已保存成功，重试可能生成副本。",preferredStyle:.alert)
        box.addAction(UIAlertAction(title:"稍后",style:.cancel))
        box.addAction(UIAlertAction(title:"重试保存",style:.default) { _ in
            var left = records.count, failures = 0
            for (dir,info) in records {
                self.enqueue(dir,info,info.media(dir),info.duration == nil ? nil : info.paired(dir)) { ok,_,id in
                    OriginalVault.bind(info.original,id); DualLibrary.record(id)
                    left -= 1; if !ok { failures += 1 }
                    if left == 0 { vc.panoAlert("恢复结束","已保存 \(records.count-failures) 项，失败 \(failures) 项。") }
                }
            }
        })
        box.addAction(UIAlertAction(title:"清除暂存",style:.destructive) { _ in
            let confirm = UIAlertController(title:"删除全部未确认的暂存文件？",message:"未存入相册的拍摄将无法恢复。",preferredStyle:.alert)
            confirm.addAction(UIAlertAction(title:"取消",style:.cancel))
            confirm.addAction(UIAlertAction(title:"删除",style:.destructive) { _ in
                for (dir,_) in records { try? FileManager.default.removeItem(at:dir) }
            })
            vc.present(confirm,animated:true)
        })
        vc.present(box,animated:true)
    }
}

enum MediaAudit {
    static func report(_ movie:AVAsset)->String {
        guard let track = movie.tracks(withMediaType:.video).first else { return "未读取到视频轨道" }
        let s = track.naturalSize.applying(track.preferredTransform)
        return String(format:"%d × %d · %.2f fps · %.2f Mbps",Int(abs(s.width)),Int(abs(s.height)),track.nominalFrameRate,track.estimatedDataRate/1_000_000)
    }
}
