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
    private let strip = MomentStrip()
    private var sound = MotionSound()
    private let frameOps = OperationQueue()
    private var generation = 0
    private let save = UIButton(type:.system)
    init(asset:AVAsset,file:URL) {
        self.asset = asset; self.file = file
        super.init(nibName:nil,bundle:nil)
        frameOps.maxConcurrentOperationCount = 1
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
        tools.menu = UIMenu(children:["上一帧","下一帧","循环预览","往返预览","保存封面照片","另存 0.5× 慢动作视频","推荐封面 · 最佳瞬间","另存长曝光照片","声音设置","实况文件规格","另存原生高帧慢动作"].enumerated().map { index,name in
            UIAction(title:name) { [weak self] _ in self?.tool(index) }
        })
        for button in [cancel,tools,save] { button.cameraSurface(16) }
        let bar = UIStackView(arrangedSubviews:[cancel,UIView(),tools,UIView(),save])
        stack.addArrangedSubview(bar)
        photo.contentMode = .scaleAspectFit
        photo.setContentCompressionResistancePriority(.defaultLow,for:.vertical)
        photo.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        stack.addArrangedSubview(photo)
        info.font = .monospacedDigitSystemFont(ofSize:13,weight:.regular); info.textAlignment = .center
        stack.addArrangedSubview(info)
        stack.addArrangedSubview(strip)
        strip.heightAnchor.constraint(equalToConstant:46).isActive = true
        strip.selected = { [weak self] f in
            guard let self = self else { return }
            self.cover.value = f*self.cover.maximumValue; self.changed(self.cover)
        }
        strip.start(asset)
        let duration = Float(asset.duration.seconds)
        for (s,title) in [(start,"起点"),(end,"终点"),(cover,"封面")] {
            s.maximumValue = duration
            s.addTarget(self,action:#selector(changed(_:)),for:.valueChanged)
            let l = UILabel(); l.text = title
            let initial = s === start ? Float(0) : (s === end ? duration : duration/2)
            let row = UIStackView(arrangedSubviews:[l,s,sliderReset(s,name:title,initial:initial)]); row.spacing = 10
            stack.addArrangedSubview(row)
        }
        end.value = duration; cover.value = duration/2
        let label = UILabel(); label.text = "静音"
        stack.addArrangedSubview(UIStackView(arrangedSubviews:[label,mute]))
        let note = UILabel(); note.font = .systemFont(ofSize:12); note.textColor = .secondaryLabel
        note.numberOfLines = 0; note.text = "橙框为清晰度与睁眼估计推荐，可在时间轴拖选。封面取自视频帧，可能低于原照片分辨率。另存保留原件。"
        stack.addArrangedSubview(note); changed(cover)
    }
    @objc private func changed(_ sender:UISlider) {
        let gap = min(0.6,Float(asset.duration.seconds))
        if sender == end { end.value = max(end.value,start.value+gap) }
        start.value = min(start.value,end.value-gap)
        cover.value = min(max(start.value,cover.value),max(start.value,end.value-frameDuration))
        strip.fraction = CGFloat(cover.value/max(0.001,cover.maximumValue))
        info.text = String(format:"%.2f – %.2f s    封面 %.2f s",start.value,end.value,cover.value)
        let time = CMTime(seconds:Double(cover.value),preferredTimescale:600)
        let source = asset
        generation += 1; let ticket = generation
        frameOps.cancelAllOperations()
        frameOps.addOperation { [weak self] in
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
        let source = asset,from = Double(start.value),to = Double(end.value)
        switch index {
        case 6:
            let duration = cover.maximumValue
            let frames = strip.candidates(start.value/duration,end.value/duration)
            guard !frames.isEmpty else { panoAlert("未找到候选帧","请等待橙框出现或扩大裁剪范围。"); return }
            toolsMenu("最佳瞬间","按清晰度与人眼开合估算，点选后可继续微调。",options:frames.enumerated().map { i,f in
                (String(format:"推荐 %d · %.2f 秒",i+1,f*duration),{ self.cover.value = f*duration; self.changed(self.cover) })
            })
        case 7:
            work("合成长曝光") {
                let file = try MotionExposure.create(source,from:from,to:to)
                defer { try? FileManager.default.removeItem(at:file) }
                try await MotionTools.save(file,false)
                return "照片已另存"
            } done: { self.panoAlert($0,"原实况已保留。") }
        case 8:
            guard !source.tracks(withMediaType:.audio).isEmpty else { panoAlert("没有音轨","此实况未录音。"); return }
            var options:[(String,()->Void)] = [("低音量降噪"+(sound.gate ? " ✓":""),{ self.sound.gate.toggle(); self.tool(8) }),
                ("淡入淡出"+(sound.fade ? " ✓":""),{ self.sound.fade.toggle(); self.tool(8) })]
            for value in [25,50,75,100] {
                options.append(("音量 \(value)%"+(sound.volume == Float(value)/100 ? " ✓":""),{ self.sound.volume = Float(value)/100; self.mute.isOn = false; self.tool(8) }))
            }
            toolsMenu("实况声音","降噪压低安静片段底噪。另存时生效，静音开关优先。",options:options)
        case 9: work("读取视频轨") { ClipFacts(source,countFrames:true)?.summary ?? "无视频轨道" } done:{ self.panoAlert("实况文件规格",$0) }
        case 10:
            guard let fps = source.tracks(withMediaType:.video).first?.nominalFrameRate,fps >= 47 else { panoAlert("帧率不足","请使用 48 fps 及以上素材。"); return }
            saveMedia(mode:10)
        default: saveMedia(mode:index)
        }
    }
    @objc private func output() { saveMedia(mode:0) }
    private func saveMedia(mode:Int) {
        let source = asset,from = Double(start.value),to = Double(end.value),poster = Double(cover.value),silent = mute.isOn,audio = sound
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
                    let editedSound = AlbumMedia.temp("m4a")
                    defer { try? FileManager.default.removeItem(at:editedSound) }
                    try await audio.adjust(mix,to:editedSound)
                    if mode == 5 || mode == 10 {
                        let full = CMTimeRange(start:.zero,duration:mix.duration)
                        let factor = mode == 5 ? 2.0:Double(source.tracks(withMediaType:.video).first?.nominalFrameRate ?? 48)/24
                        mix.scaleTimeRange(full,toDuration:CMTimeMultiplyByFloat64(full.duration,multiplier:factor))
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
