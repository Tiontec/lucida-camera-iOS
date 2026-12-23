import SwiftUI
import CryptoKit
import CoreImage

extension PersonalPlan {
    var introduction:String {
        [author,scene,details].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator:" · ")
    }
    func partial(_ base:PersonalPlan,color:Bool)->PersonalPlan {
        var target = base
        target.name = name; target.author = author; target.scene = scene; target.details = details; target.category = category
        var profile = base.studio ?? StudioProfile()
        let source = studio ?? StudioProfile()
        if color {
            target.rear = rear; target.front = front; target.film = film; target.filter = filter
            target.filmAmount = filmAmount; target.sharpen = sharpen; target.lutHash = lutHash
            profile.replaceLook(source)
        } else {
            target.tools = tools; target.styles = styles; target.skinHash = skinHash
            for key in ["fontScale","uiScale","glassStyle","panelTheme","skin","island","grid","level","splash","otherWave","otherWaveBlur","waveBlur","mascotOn","mascotJump","mascotBuzz"] {
                if let value = settings[key] { target.settings[key] = value }
            }
            profile.hiddenTools = source.hiddenTools
            for key in StudioProfile.sections[0].1+StudioProfile.sections[1].1+["x","y","visible"].flatMap({ k in (0..<4).map { k+String($0) } }) {
                profile[key] = source[key]
            }
        }
        target.studio = profile
        return target
    }
    func flattened()->[String:String] {
        var result = settings
        result["滤镜"] = filter; result["电影"] = film; result["浓度"] = String(filmAmount)
        result["锐化"] = String(sharpen); result["防抖"] = VideoStabilization(rawValue: stabilization)?.title ?? "未知"
        result["工具顺序"] = tools.joined(separator:" / "); result["预设顺序"] = styles.joined(separator:" / ")
        result["隐藏工具"] = studio?.hiddenTools?.joined(separator:" / ")
        for (k,v) in studio?.values ?? [:] { result[k] = String(v) }
        for (side,value) in [("前置",front),("后置",rear)] {
            result[side+"预设"] = value.preset
            result[side+"颜色 / 色调"] = String(format:"%.2f / %.2f",value.x,value.y)
            result[side+"强度 / 颗粒"] = String(format:"%.2f / %.2f",value.strength,value.grain)
            result[side+"质感"] = "\(value.texture) · \(value.levels)"
        }
        result["专业预设"] = pro.map { String(describing:$0) }
        result["外部 LUT"] = lutHash; result["自定义皮肤"] = skinHash
        return result
    }
    func sample(_ photo:UIImage)->UIImage? {
        guard let cg = photo.cgImage else { return nil }
        let grade = GradeState(localFilter:FilterStore.items.first(where:{ $0.sid == filter }))
        grade.restorePlan(settings["singleFront"] == "1" ? front:rear)
        let src = CIImage(cgImage:cg)
        let scale = min(1,640/max(src.extent.width,src.extent.height))
        let image = grade.apply(src.transformed(by:CGAffineTransform(scaleX:scale,y:scale)))
        let name = (try? PlanRuntime.resolve(self))?.lut ?? film
        let frame = Cinema.process(image,name:name,amount:filmAmount,sharpen:sharpen)
        let output = StudioColor.process(frame,studio ?? StudioProfile(),still:true)
        return StudioColor.context.createCGImage(output,from:output.extent.integral).map { UIImage(cgImage:$0) }
    }
}

struct PlanReview:View {
    let baseline:PersonalPlan,plan:PersonalPlan
    let compare:[PersonalPlan]
    let photo:UIImage?
    let importing:Bool
    let choose:(Int)->Void
    @State private var selection = 0
    @State private var picture:UIImage?
    @State private var choosing = false
    @State private var original:UIImage?
    @State private var rendered:UIImage?
    private var reference:PersonalPlan { selection == 0 ? baseline:compare[selection-1] }
    private var diff:[String] {
        let a = reference.flattened(),b = plan.flattened()
        return Set(a.keys).union(b.keys).sorted().compactMap { k in
            if a[k] == b[k] { return nil }
            return (SettingsRegistry.item(k)?.title ?? k)+"   "+(a[k] ?? "默认")+" → "+(b[k] ?? "默认")
        }
    }
    var body:some View {
        NavigationView {
            List {
                Section("样张预览 · 左侧对照，右侧目标") {
                    HStack {
                        if let a = original { Image(uiImage:a).resizable().scaledToFit() }
                        if let b = rendered { Image(uiImage:b).resizable().scaledToFit() }
                    }.frame(maxHeight:220)
                    Button("选择本机样张") { choosing = true }
                    Text(plan.summary+"\n"+plan.introduction).font(.footnote)
                }
                Section {
                    if importing {
                        Button("只导入调色 · 保留当前其他设置") { choose(1) }
                        Button("只导入界面布局 · 保留当前其他设置") { choose(2) }
                    }
                    Button(importing ? "继续完整导入":"继续应用此方案") { choose(0) }
                }
                Section("参数差异") {
                    Picker("对照",selection:$selection) {
                        Text("当前设置").tag(0)
                        ForEach(compare.indices,id:\.self) { i in Text(compare[i].name).tag(i+1) }
                    }
                    if diff.isEmpty { Text("拍摄参数一致") }
                    ForEach(diff,id:\.self) { label in Text(label).font(.footnote) }
                }
            }.cameraForm().navigationTitle(plan.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("取消") { choose(-1) } } }
            .sheet(isPresented:$choosing) { PhotoChooser { p in picture = p; choosing = false } }
            .task(id:selection) { await update() }.onChange(of:picture) { _ in Task { await update() } }
        }.navigationViewStyle(.stack)
    }
    private func update() async {
        guard let p = picture ?? photo else { return }
        let a = reference,b = plan
        let pair = await Task.detached { (a.sample(p),b.sample(p)) }.value
        if !Task.isCancelled { original = pair.0; rendered = pair.1 }
    }
}

enum PlanDrive {
    static func sync(_ folder:URL,_ lib:PlanLibrary)throws->String {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let dir = folder.appendingPathComponent("LucidaPlans",isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        func hash(_ d:Data)->String { SHA256.hash(data:d).map { String(format:"%02x",$0) }.joined() }
        var sent = 0,received = 0,waiting = 0,skipped = 0
        var seen = Set(UserDefaults.standard.stringArray(forKey:"lucida.drive.known") ?? [])
        for entry in try lib.all() {
            let data = try entry.plan.json()
            let id = hash(data),file = dir.appendingPathComponent(id+".json")
            if !fm.fileExists(atPath:file.path) {
                try data.write(to:file,options:.atomic); sent += 1
            }
            seen.insert(id)
        }
        for file in try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.isSymbolicLinkKey,.ubiquitousItemDownloadingStatusKey]) where file.pathExtension == "json" {
            let id = file.deletingPathExtension().lastPathComponent
            guard id.count == 64,!seen.contains(id) else { continue }
            do {
                let info = try file.resourceValues(forKeys:[.isSymbolicLinkKey,.ubiquitousItemDownloadingStatusKey])
                if info.isSymbolicLink == true { skipped += 1; continue }
                if info.ubiquitousItemDownloadingStatus == .notDownloaded { try fm.startDownloadingUbiquitousItem(at:file); waiting += 1; continue }
                var p = try PersonalPlan.read(file,catalog:lib.catalog)
                guard hash(try Data(contentsOf:file)) == id else { skipped += 1; continue }
                p.name = try lib.importedName(p.name)
                try lib.save(p); seen.insert(id); received += 1
            } catch { skipped += 1 }
        }
        UserDefaults.standard.set(Array(seen),forKey:"lucida.drive.known")
        return "上传 \(sent) · 新增 \(received) · 跳过 \(skipped) · 等待下载 \(waiting)\n冲突另存，未自动应用。正在下载的文件可稍后再次同步。"
    }
    static func poster(_ item:PlanLibrary.Entry)throws->UIImage {
        let p = item.plan,qr = try PlanCode.render(p)
        guard let cover = UIImage(contentsOfFile:PlanTools.cover(item).path) else { throw PlanError("请先为方案设置封面。海报会包含这张照片。") }
        let format = UIGraphicsImageRendererFormat(); format.scale = 2
        return UIGraphicsImageRenderer(size:CGSize(width:800,height:1120),format:format).image { ctx in
            UIColor(white:0.065,alpha:1).setFill(); ctx.fill(CGRect(x:0,y:0,width:800,height:1120))
            let k = max(800/cover.size.width,625/cover.size.height)
            ctx.cgContext.saveGState(); ctx.cgContext.clip(to:CGRect(x:0,y:0,width:800,height:625))
            cover.draw(in:CGRect(x:(800-cover.size.width*k)/2,y:(625-cover.size.height*k)/2,width:cover.size.width*k,height:cover.size.height*k))
            ctx.cgContext.restoreGState()
            func line(_ text:String,_ y:Int,_ h:Int,_ size:CGFloat,_ color:UIColor) {
                (text as NSString).draw(in:CGRect(x:32,y:y,width:360,height:h),withAttributes:[.font:UIFont.systemFont(ofSize:size,weight:.semibold),.foregroundColor:color])
            }
            line("澄影   /   "+(p.author ?? "个人方案"),672,48,22,.systemYellow)
            line(p.name,735,105,36,.white)
            line(p.summary,855,90,21,.lightGray)
            line((p.scene ?? "")+" "+(p.details ?? ""),957,125,18,.white)
            ctx.cgContext.interpolationQuality = .none
            qr.draw(in:CGRect(x:410,y:698,width:360,height:360))
        }
    }
}
