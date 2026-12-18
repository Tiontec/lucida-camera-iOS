import UIKit
import AVFoundation
import Photos

struct ColorCopy {
    static var current:ColorCopy?
    static let keys = ["风格","滤镜","浓度","颜色","色调","强度","质感","质感强度","颗粒","电影强度","锐化"]
    let values:[String:Double]
    let film:String
    let studio:StudioProfile
    init(_ p:AlbumEditPlan) {
        values = Dictionary(uniqueKeysWithValues:Self.keys.map { ($0,p[$0]) })
        film = p.film; studio = p.studio
    }
    func paste(_ p:inout AlbumEditPlan) {
        p.values.merge(values) { _,v in v }; p.film = film; p.studio = studio
        p.secondGrade = nil; p.secondValues = nil; p.inset = nil
    }
}

struct LensInfo:Codable {
    var name:String
    var mm:Int
    static func record(_ device:AVCaptureDevice?,to url:URL) {
        guard let camera = device else { return }
        let angle = Double(camera.activeFormat.videoFieldOfView)
        guard angle > 0 && angle < 180 else { return }
        let mm = Int((18*Double(camera.videoZoomFactor)/tan(angle * .pi/360)).rounded())
        let name = camera.position == .front ? "前置" : (mm < 20 ? "超广角" : (mm >= 45 ? "长焦视角" : "主摄视角"))
        let dir = OriginalVault.pending(url)
        do {
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try JSONEncoder().encode(LensInfo(name:name,mm:mm)).write(to:dir.appendingPathComponent("lens.json"),options:.atomic)
        } catch { AppLog.error("镜头",error.localizedDescription) }
    }
    static func read(_ id:String)->LensInfo? {
        let file = OriginalVault.folder(id).appendingPathComponent("lens.json")
        guard let data = try? Data(contentsOf:file) else { return nil }
        return try? JSONDecoder().decode(LensInfo.self,from:data)
    }
}

final class MotionTrim:UIViewController {
    private let asset:AVAsset
    private let file:URL
    private let start = UISlider(),end = UISlider(),cover = UISlider(),mute = UISwitch()
    private let photo = UIImageView(),info = UILabel()
    private let work = OperationQueue()
    private var generation = 0
    private let save = UIButton(type:.system)
    init(asset:AVAsset,file:URL) {
        self.asset = asset; self.file = file
        super.init(nibName:nil,bundle:nil)
        work.maxConcurrentOperationCount = 1
    }
    required init?(coder:NSCoder) { fatalError() }
    deinit { try? FileManager.default.removeItem(at:file) }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black; view.tintColor = .systemYellow
        let stack = UIStackView()
        stack.axis = .vertical; stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(stack)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:g.leadingAnchor,constant:22),
            stack.trailingAnchor.constraint(equalTo:g.trailingAnchor,constant:-22),
            stack.topAnchor.constraint(equalTo:g.topAnchor,constant:12),
            stack.bottomAnchor.constraint(equalTo:g.bottomAnchor,constant:-14)])
        let cancel = UIButton(type:.system)
        cancel.setTitle("取消",for:.normal)
        cancel.addAction(UIAction { [weak self] _ in self?.dismiss(animated:true) },for:.touchUpInside)
        save.setTitle("另存实况",for:.normal); save.addTarget(self,action:#selector(output),for:.touchUpInside)
        let tools = UIButton(type:.system)
        tools.setTitle("实况工具 ▾",for:.normal)
        tools.showsMenuAsPrimaryAction = true
        tools.menu = UIMenu(children:["上一帧","下一帧","循环预览","往返预览","保存封面照片","另存 0.5× 慢动作视频"].enumerated().map { index,name in
            UIAction(title:name) { [weak self] _ in self?.tool(index) }
        })
        let bar = UIStackView(arrangedSubviews:[cancel,UIView(),tools,UIView(),save])
        stack.addArrangedSubview(bar)
        photo.contentMode = .scaleAspectFit
        photo.setContentCompressionResistancePriority(.defaultLow,for:.vertical)
        photo.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        stack.addArrangedSubview(photo)
        info.font = .monospacedDigitSystemFont(ofSize:13,weight:.regular); info.textAlignment = .center
        stack.addArrangedSubview(info)
        let duration = Float(asset.duration.seconds)
        for (s,title) in [(start,"起点"),(end,"终点"),(cover,"封面")] {
            s.maximumValue = duration
            s.addTarget(self,action:#selector(changed(_:)),for:.valueChanged)
            let l = UILabel(); l.text = title
            let row = UIStackView(arrangedSubviews:[l,s]); row.spacing = 10
            stack.addArrangedSubview(row)
        }
        end.value = duration; cover.value = duration/2
        let label = UILabel(); label.text = "静音"
        stack.addArrangedSubview(UIStackView(arrangedSubviews:[label,mute]))
        let note = UILabel(); note.font = .systemFont(ofSize:12); note.textColor = .secondaryLabel
        note.numberOfLines = 0; note.text = "封面取自视频帧，分辨率可能低于原照片。原实况保留。"
        stack.addArrangedSubview(note); changed(cover)
    }
    @objc private func changed(_ sender:UISlider) {
        let gap = min(0.6,Float(asset.duration.seconds))
        if sender == end { end.value = max(end.value,start.value+gap) }
        start.value = min(start.value,end.value-gap)
        cover.value = min(max(start.value,cover.value),max(start.value,end.value-frameDuration))
        info.text = String(format:"%.2f – %.2f s    封面 %.2f s",start.value,end.value,cover.value)
        let time = CMTime(seconds:Double(cover.value),preferredTimescale:600)
        let source = asset
        generation += 1; let ticket = generation
        work.cancelAllOperations()
        work.addOperation { [weak self] in
            let gen = AVAssetImageGenerator(asset:source)
            gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width:1080,height:1080)
            gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
            guard let cg = try? gen.copyCGImage(at:time,actualTime:nil) else { return }
            DispatchQueue.main.async { if self?.generation == ticket { self?.photo.image = UIImage(cgImage:cg) } }
        }
    }
    private var frameDuration:Float {
        let fps = asset.tracks(withMediaType:.video).first?.nominalFrameRate ?? 0
        return 1/(fps > 0 ? fps : 30)
    }
    private func tool(_ index:Int) {
        if index < 2 {
            cover.value += index == 0 ? -frameDuration:frameDuration
            changed(cover); return
        }
        if index < 4 {
            let vc = MotionPreview()
            vc.configure(asset,start.value,end.value,index == 3,mute.isOn)
            present(vc,animated:true); return
        }
        saveMedia(mode:index)
    }
    @objc private func output() { saveMedia(mode:0) }
    private func saveMedia(mode:Int) {
        let source = asset,from = Double(start.value),to = Double(end.value),poster = Double(cover.value),silent = mute.isOn
        view.isUserInteractionEnabled = false; isModalInPresentation = true
        save.setTitle("正在另存…",for:.normal)
        Task {
            let still = AlbumMedia.temp("jpg"),clip = AlbumMedia.temp("mov")
            defer {
                try? FileManager.default.removeItem(at:still); try? FileManager.default.removeItem(at:clip)
                view.isUserInteractionEnabled = true; isModalInPresentation = false; save.setTitle("另存实况",for:.normal)
            }
            do {
                try await Task.detached {
                    func time(_ t:Double)->CMTime { CMTime(seconds:t,preferredTimescale:60000) }
                    let gen = AVAssetImageGenerator(asset:source)
                    gen.appliesPreferredTrackTransform = true
                    gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
                    let frame = try gen.copyCGImage(at:time(poster),actualTime:nil)
                    guard let data = UIImage(cgImage:frame).jpegData(compressionQuality:0.98) else { throw PlanError("无法生成封面") }
                    try data.write(to:still)
                    if mode == 4 { try await MotionTools.save(still,false); return }
                    let mix = AVMutableComposition()
                    let range = CMTimeRange(start:time(from),end:CMTimeMinimum(source.duration,time(to)))
                    for track in source.tracks where track.mediaType == .video || (!silent && track.mediaType == .audio) {
                        let overlap = CMTimeRangeGetIntersection(range,otherRange:track.timeRange)
                        guard overlap.duration.seconds > 0,let dest = mix.addMutableTrack(withMediaType:track.mediaType,preferredTrackID:kCMPersistentTrackID_Invalid) else { continue }
                        try dest.insertTimeRange(overlap,of:track,at:CMTimeSubtract(overlap.start,range.start))
                        dest.preferredTransform = track.preferredTransform
                    }
                    if mode == 5 {
                        let full = CMTimeRange(start:.zero,duration:mix.duration)
                        mix.scaleTimeRange(full,toDuration:CMTimeMultiply(full.duration,multiplier:2))
                        try await MotionTools.export(mix); return
                    }
                    guard let export = AVAssetExportSession(asset:mix,presetName:AVAssetExportPresetPassthrough) else { throw PlanError("无法裁剪视频") }
                    export.outputURL = clip; export.outputFileType = .mov
                    await export.export()
                    guard export.status == .completed else { throw PlanError(export.error?.localizedDescription ?? "无法裁剪") }
                }.value
                if mode != 0 { dismiss(animated:true); return }
                let error:String? = await withCheckedContinuation { cont in
                    LivePhotoSaver.saveWithID(photo:still,video:clip,duration:to-from,still:poster-from) { ok,msg,id in
                        if ok { DualLibrary.add(id) }
                        cont.resume(returning:ok ? nil : (msg ?? "实况配对失败"))
                    }
                }
                if let error = error { throw PlanError(error) }
                dismiss(animated:true)
            } catch { panoAlert("另存失败",error.localizedDescription) }
        }
    }
}
