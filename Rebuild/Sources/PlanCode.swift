import UIKit
import Compression
import PhotosUI

enum PlanWorks {
    // Last explicitly applied plan in this session. Photos identifiers never leave this device.
    static var active:String?
    static func select(_ item:PlanLibrary.Entry) {
        let id = item.file.lastPathComponent
        active = id
        let d = UserDefaults.standard
        d.set(d.integer(forKey:"uses."+id)+1,forKey:"uses."+id)
    }
    static func record(_ id:String,_ asset:String) {
        let d = UserDefaults.standard
        var list = d.stringArray(forKey:"works."+id) ?? []
        list.append(asset)
        d.set(Array(list.suffix(1000)),forKey:"works."+id)
    }
    static func forget(_ id:String) {
        if active == id { active = nil }
        for prefix in ["uses.","works."] { UserDefaults.standard.removeObject(forKey:prefix+id) }
    }
}

enum PlanCode {
    static let prefix = "lucida-plan:1:"
    static func render(_ plan:PersonalPlan)throws -> UIImage {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = [UInt8](try encoder.encode(plan))
        var dest = [UInt8](repeating:0,count:1550)
        let size = compression_encode_buffer(&dest,1550,bytes,bytes.count,nil,COMPRESSION_ZLIB)
        guard size > 0 else { throw PlanError("设置较多，请改用 JSON 导出。") }
        let payload = prefix+Data(dest.prefix(size)).base64EncodedString()
        guard let qr = CIFilter(name:"CIQRCodeGenerator",parameters:["inputMessage":Data(payload.utf8),"inputCorrectionLevel":"M"])?.outputImage else { throw PlanError("无法生成二维码，请导出 JSON。") }
        let rect = qr.extent.insetBy(dx:-5,dy:-5)
        let image = qr.composited(over:CIImage(color:.white).cropped(to:rect)).transformed(by:CGAffineTransform(scaleX:8,y:8))
        guard let cg = CIContext().createCGImage(image,from:image.extent) else { throw PlanError("生成失败") }
        return UIImage(cgImage:cg)
    }
    static func read(_ photo:UIImage)throws -> PersonalPlan {
        let failed = PlanError("未找到有效的澄影方案二维码。请使用原图或导入 JSON。")
        guard let input = CIImage(image:photo),
              let detector = CIDetector(ofType:CIDetectorTypeQRCode,context:nil,options:[CIDetectorAccuracy:CIDetectorAccuracyHigh]),
              let code = detector.features(in:input).compactMap({ ($0 as? CIQRCodeFeature)?.messageString }).first(where:{ $0.hasPrefix(prefix) }),
              let data = Data(base64Encoded:String(code.dropFirst(prefix.count))),!data.isEmpty,data.count <= 1550 else { throw failed }
        var raw = [UInt8](repeating:0,count:PersonalPlan.byteLimit+1)
        let size = compression_decode_buffer(&raw,PersonalPlan.byteLimit+1,[UInt8](data),data.count,nil,COMPRESSION_ZLIB)
        guard size > 0,size <= PersonalPlan.byteLimit else { throw failed }
        var plan = try JSONDecoder().decode(PersonalPlan.self,from:Data(raw.prefix(size)))
        try plan.migrate(PlanRuntime.library.catalog)
        return plan
    }
}
