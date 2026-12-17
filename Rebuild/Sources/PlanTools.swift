import UIKit
import CryptoKit

struct PlanTools:Codable {
    static let categories = ["人像","夜景","风景","街拍","运动","美食","其他"]
    static var preview:(()->UIImage?)?
    static var slot:Int?
    static func cover(_ item:PlanLibrary.Entry)->URL { item.file.deletingPathExtension().appendingPathExtension("jpg") }
    var plan:PersonalPlan
    var lut:Data?
    var skin:Data?
    static func pack(_ plan:PersonalPlan)throws->Data {
        let ref = try PlanRuntime.resolve(plan)
        guard (plan.skinHash == nil || ref.skin != nil),(plan.lutHash == nil || ref.lut != nil) else { throw PlanError("缺少配套素材，请先重新导入素材。") }
        let lut = try ref.lut.map { try Data(contentsOf:Cinema.root.appendingPathComponent($0)) }
        let skin = try ref.skin.map { try Data(contentsOf:SkinLibrary.folder.appendingPathComponent($0)) }
        return try JSONEncoder().encode(PlanTools(plan:plan,lut:lut,skin:skin))
    }
    static func read(_ file:URL)throws->PlanTools {
        let info = try file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        guard info.isRegularFile == true,let n = info.fileSize,n <= 15_000_000 else { throw PlanError("完整包上限为 15 MB。") }
        let raw = try Data(contentsOf:file,options:.mappedIfSafe)
        if var package = try? JSONDecoder().decode(PlanTools.self,from:raw) {
            try package.plan.migrate(PlanRuntime.library.catalog)
            guard try package.plan.json().count <= PersonalPlan.byteLimit else { throw PlanError("参数过大。") }
            try package.validate()
            return package
        }
        return PlanTools(plan:try PersonalPlan.read(file,catalog:PlanRuntime.library.catalog))
    }
    func validate()throws {
        let bad = PlanError("配套素材不完整或校验失败。")
        func hash(_ bytes:Data?) -> String? {
            bytes.map { SHA256.hash(data:$0).map { String(format:"%02x",$0) }.joined() }
        }
        guard hash(lut) == plan.lutHash,hash(skin) == plan.skinHash else { throw bad }
        if let skin = skin { _ = try CameraSkin(skin) }
        if let lut = lut {
            guard (2...64).contains(where:{ $0*$0*$0*16 == lut.count }) else { throw bad }
            let ok = lut.withUnsafeBytes { (ptr:UnsafeRawBufferPointer) in
                ptr.bindMemory(to:Float.self).allSatisfy { $0.isFinite && (0...1).contains($0) }
            }
            if !ok { throw bad }
        }
    }
    func install()throws {
        let resolved = try PlanRuntime.resolve(plan)
        func installFile(_ bytes:Data,_ folder:URL,_ ext:String)throws {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            try bytes.write(to:folder.appendingPathComponent(UUID().uuidString+ext),options:.atomic)
        }
        if let lut = lut,resolved.lut == nil { try installFile(lut,Cinema.root,".lut") }
        if let skin = skin,resolved.skin == nil { try installFile(skin,SkinLibrary.folder,".lskin") }
    }

    static func share(_ item:PlanLibrary.Entry,_ vc:UIViewController) {
        do {
            let p = item.plan
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".json")
            try p.json().write(to:file)
            let format = UIGraphicsImageRendererFormat(); format.scale = 2
            let card = UIGraphicsImageRenderer(size:CGSize(width:360,height:220),format:format).image { ctx in
                UIColor(white:0.07,alpha:1).setFill(); ctx.fill(CGRect(x:0,y:0,width:360,height:220))
                func line(_ text:String,_ y:CGFloat,_ size:CGFloat,_ tint:UIColor) {
                    (text as NSString).draw(in:CGRect(x:22,y:y,width:316,height:58),withAttributes:[.font:UIFont.systemFont(ofSize:size,weight:.semibold),.foregroundColor:tint])
                }
                line("澄影  /  "+(p.category ?? "个人方案"),22,15,.systemYellow)
                line(p.name,61,23,.white)
                line(p.summary,131,14,.lightGray)
                line("在「个人方案」中导入随附 JSON",180,14,.systemYellow)
            }
            let sheet = UIActivityViewController(activityItems:[card,file],applicationActivities:nil)
            sheet.completionWithItemsHandler = { _,_,_,_ in try? FileManager.default.removeItem(at:file) }
            sheet.popoverPresentationController?.sourceView = vc.view
            vc.present(sheet,animated:true)
        } catch { vc.panoAlert("分享失败",error.localizedDescription) }
    }
}
