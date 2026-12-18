import UIKit
import AVKit

final class MotionPreview:UIViewController {
    let player = AVPlayer()
    private var observer:Any?
    private let layer = AVPlayerLayer()
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews(); layer.frame = view.bounds
    }
    func configure(_ asset:AVAsset,_ start:Float,_ end:Float,_ bounce:Bool,_ mute:Bool) {
        view.backgroundColor = .black
        layer.player = player; view.layer.addSublayer(layer)
        let close = UIButton(type:.system)
        close.setTitle("完成",for:.normal); close.tintColor = .systemYellow
        close.addAction(UIAction { [weak self] _ in self?.dismiss(animated:true) },for:.touchUpInside)
        view.addSubview(close); close.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([close.topAnchor.constraint(equalTo:view.safeAreaLayoutGuide.topAnchor,constant:12),close.rightAnchor.constraint(equalTo:view.safeAreaLayoutGuide.rightAnchor,constant:-20),close.heightAnchor.constraint(equalToConstant:44)])
        let item = AVPlayerItem(asset:asset)
        player.replaceCurrentItem(with:item); player.isMuted = mute || bounce
        let from = CMTime(seconds:Double(start),preferredTimescale:600)
        player.seek(to:from,toleranceBefore:.zero,toleranceAfter:.zero)
        var reverse = false,stepping = false,waiting = false
        observer = player.addPeriodicTimeObserver(forInterval:CMTime(value:1,timescale:30),queue:.main) { [weak self] time in
            guard let self = self,!waiting else { return }
            let seconds = Float(time.seconds)
            if reverse && seconds <= start+0.035 {
                reverse = false; self.player.rate = 1
            } else if !reverse && seconds >= end-0.04 {
                if bounce {
                    reverse = true
                    if item.canPlayReverse { self.player.rate = -1 }
                    else { self.player.pause(); stepping = true }
                } else {
                    waiting = true
                    self.player.seek(to:from,toleranceBefore:.zero,toleranceAfter:.zero) { [weak self] _ in waiting = false; self?.player.play() }
                }
            }
            if stepping && reverse && !waiting {
                waiting = true
                self.stepBack(start) { [weak self] in
                    stepping = false; waiting = false; reverse = false; self?.player.play()
                }
            }
        }
        player.play()
    }
    private func stepBack(_ start:Float,_ done:@escaping ()->Void) {
        let time = player.currentTime().seconds-1.0/24
        if time <= Double(start) || view.window == nil { done(); return }
        player.seek(to:CMTime(seconds:time,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero) { [weak self] ok in
            guard ok else { done(); return }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.04) { self?.stepBack(start,done) }
        }
    }
    deinit { if let token = observer { player.removeTimeObserver(token) }; player.pause() }
}

enum MotionTools {
    static func save(_ file:URL,_ video:Bool) async throws {
        let error:String? = await withCheckedContinuation { c in
            PhotoSaver.saveWithID(file:file,isVideo:video) { ok,msg,id in
                if ok { DualLibrary.add(id) }
                c.resume(returning:ok ? nil : (msg ?? "写入相册失败"))
            }
        }
        if let message = error { throw PlanError(message) }
    }
    static func export(_ mix:AVMutableComposition) async throws {
        let file = AlbumMedia.temp("mov")
        defer { try? FileManager.default.removeItem(at:file) }
        guard let export = AVAssetExportSession(asset:mix,presetName:AVAssetExportPresetHighestQuality) else { throw PlanError("无法生成视频") }
        export.outputURL = file; export.outputFileType = .mov
        await export.export()
        guard export.status == .completed else { throw PlanError(export.error?.localizedDescription ?? "导出失败") }
        try await save(file,true)
    }
    static func join(_ entries:[DualEntry]) async throws {
        var files:[URL] = []
        defer { for file in files { try? FileManager.default.removeItem(at:file) } }
        let mix = AVMutableComposition()
        guard let target = mix.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid) else { throw PlanError("不能创建视频轨道") }
        let sound = mix.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid)
        var time = CMTime.zero, size = CGSize.zero
        for entry in entries.reversed() {
            let file = AlbumMedia.temp("mov"); files.append(file)
            let source = try await AlbumMedia.load(entry,action:.edit)
            let asset = try await source.pairedMovie(file)
            guard let track = asset.tracks(withMediaType:.video).first else { throw PlanError("没有实况轨道") }
            if time == .zero { size = track.naturalSize; target.preferredTransform = track.preferredTransform }
            guard track.naturalSize == size,track.preferredTransform == target.preferredTransform else { throw PlanError("请选择分辨率和拍摄方向一致的实况。") }
            try target.insertTimeRange(track.timeRange,of:track,at:time)
            if let audio = asset.tracks(withMediaType:.audio).first {
                let range = CMTimeRangeGetIntersection(track.timeRange,otherRange:audio.timeRange)
                if range.duration.seconds > 0 {
                    try sound?.insertTimeRange(range,of:audio,at:time+range.start-track.timeRange.start)
                }
            }
            time = time+track.timeRange.duration
        }
        try await export(mix)
    }
}
