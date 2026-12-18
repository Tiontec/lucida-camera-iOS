import UIKit
import CoreImage
import Vision

enum StudioColor {
    static let context = CIContext(options:[.cacheIntermediates:false])
    private static let cache = NSCache<NSString,NSData>()
    private static let stamps = NSCache<NSString,CIImage>()
    private static let srgb = CGColorSpace(name:CGColorSpace.sRGB)!
    private static func cube(_ p:StudioProfile)->Data {
        let key = p.values.keys.sorted().map { $0+String(p[$0]) }.joined(separator:"/") as NSString
        if let ready = cache.object(forKey:key) { return ready as Data }
        let data = StudioCube(p).table(25)
        cache.countLimit = 5; cache.setObject(data as NSData,forKey:key)
        return data
    }
    private static func statistics(_ image:UIImage)->[Double]? {
        guard let ci = CIImage(image:image) else { return nil }
        let k = min(1,96/max(ci.extent.width,ci.extent.height))
        let small = ci.transformed(by:CGAffineTransform(scaleX:k,y:k))
        guard let cg = context.createCGImage(small,from:small.extent.integral),let pixels = PanoStore.rgbaBytes(cg) else { return nil }
        var result = [Double](repeating:0,count:4)
        let count = Double(pixels.count/4)
        for i in stride(from:0,to:pixels.count,by:4) {
            for j in 0..<3 { result[j] += Double(pixels[i+j])/255/count }
            let l = (Double(pixels[i])+Double(pixels[i+1])+Double(pixels[i+2]))/765
            result[3] += l*l/count
        }
        let avg = (result[0]+result[1]+result[2])/3
        result[3] = sqrt(max(0,result[3]-avg*avg)); return result
    }
    static func match(_ image:UIImage,_ reference:UIImage,into p:inout StudioProfile) {
        guard let a = statistics(image),let b = statistics(reference) else { return }
        for (i,k) in ["红偏移","绿偏移","蓝偏移","明暗对比"].enumerated() {
            p[k] = min(100,max(-100,Int((b[i]-a[i]) * (i == 3 ? 350:150))))
        }
        p["参考浓度"] = 65
    }
    static func preview(_ image:CGImage,_ profile:StudioProfile)->UIImage? {
        let raw = CIImage(cgImage:image)
        let k = min(1,600/max(raw.extent.width,raw.extent.height))
        let frame = process(raw.transformed(by:CGAffineTransform(scaleX:k,y:k)),profile,still:true)
        return context.createCGImage(frame,from:frame.extent).map { UIImage(cgImage:$0) }
    }
    private static func matte(_ image:CIImage,_ mode:Int,still:Bool)->CIImage? {
        let e = image.extent
        if mode == 2 || mode == 4 {
            guard still else { return nil }
            let k = min(1,768/max(e.width,e.height))
            let small = image.transformed(by:CGAffineTransform(scaleX:k,y:k))
            let request = VNGeneratePersonSegmentationRequest()
            request.qualityLevel = .balanced; request.outputPixelFormat = kCVPixelFormatType_OneComponent8
            try? VNImageRequestHandler(ciImage:small,options:[:]).perform([request])
            guard let pb = request.results?.first?.pixelBuffer else { return nil }
            let mask = CIImage(cvPixelBuffer:pb)
            let scaled = mask.transformed(by:CGAffineTransform(scaleX:e.width/mask.extent.width,y:e.height/mask.extent.height))
            return mode == 4 ? scaled.applyingFilter("CIColorInvert"):scaled
        }
        let weights = mode == 1 ? CIVector(x:-3,y:-1,z:4,w:0) : CIVector(x:4,y:-1,z:-3,w:0)
        let m = image.applyingFilter("CIColorMatrix",parameters:["inputRVector":weights,"inputGVector":weights,"inputBVector":weights])
        return m.applyingFilter("CIColorClamp").applyingGaussianBlur(sigma:1.4).cropped(to:e)
    }
    static func process(_ input:CIImage,_ profile:StudioProfile,still:Bool = false,date:String = "")->CIImage {
        let p = profile.look
        guard !p.values.isEmpty else { return input }
        let e = input.extent,scale = Double(max(e.width,e.height))/1600
        var img = input
        func v(_ name:String)->Double { Double(p[name])/100 }
        func apply(_ name:String,_ values:[String:Any]) {
            img = img.clampedToExtent().applyingFilter(name,parameters:values).cropped(to:e)
        }
        if v("降噪量") > 0 { apply("CINoiseReduction",["inputNoiseLevel":v("降噪量")*0.065,"inputSharpness":0.4]) }
        if v("高光保护")+v("暗部提亮") > 0 { apply("CIHighlightShadowAdjust",["inputShadowAmount":v("暗部提亮"),"inputHighlightAmount":1-v("高光保护")]) }
        apply("CIColorCubeWithColorSpace",["inputCubeDimension":25,"inputCubeData":cube(p),"inputColorSpace":srgb])
        if p["区域"] > 0,let mask = matte(input,p["区域"],still:still) {
            let original = img
            apply("CIExposureAdjust",["inputEV":v("区域曝光")*1.5])
            apply("CIColorControls",["inputSaturation":1+v("区域饱和")])
            apply("CITemperatureAndTint",["inputNeutral":CIVector(x:6500+CGFloat(v("区域冷暖"))*2000,y:0)])
            apply("CIBlendWithMask",[kCIInputMaskImageKey:mask,kCIInputBackgroundImageKey:original])
        }
        if v("纹理")+v("锐化量") > 0 { apply("CISharpenLuminance",["inputSharpness":v("锐化量")+v("纹理")*0.6]) }
        if p["局部对比"] > 0 { apply("CIUnsharpMask",["inputRadius":scale*20,"inputIntensity":v("局部对比")*0.7]) }
        if p["柔焦"] > 0 { apply("CIGaussianBlur",["inputRadius":scale*v("柔焦")*3]) }
        if p["光晕"] > 0 { apply("CIBloom",["inputRadius":scale*12,"inputIntensity":v("光晕")*0.65]) }
        if p["暗角"] > 0 { apply("CIVignette",["inputIntensity":v("暗角")*2,"inputRadius":1.5]) }
        if p["漏光"] > 0,let light = CIFilter(name:"CIRadialGradient",parameters:["inputCenter":CIVector(x:0,y:e.height*0.74),"inputRadius0":0,"inputRadius1":e.width*0.65,"inputColor0":CIColor(red:1,green:0.18,blue:0.01,alpha:CGFloat(v("漏光"))*0.6),"inputColor1":CIColor.clear])?.outputImage {
            img = light.cropped(to:e).composited(over:img)
        }
        if p["银盐颗粒"] > 0,let noise = CIFilter(name:"CIRandomGenerator")?.outputImage {
            let n = CGFloat(v("银盐颗粒"))*0.14
            let w = CIVector(x:n,y:0,z:0,w:0)
            let grain = noise.cropped(to:e).applyingFilter("CIColorMatrix",parameters:["inputRVector":w,"inputGVector":w,"inputBVector":w,"inputBiasVector":CIVector(x:-n/2,y:-n/2,z:-n/2,w:0)])
            img = grain.applyingFilter("CIAdditionCompositing",parameters:[kCIInputBackgroundImageKey:img]).cropped(to:e)
        }
        if p["胶片边框"] != 0 {
            let colors:[CIColor] = [.clear,.white,.black,CIColor(red:0.98,green:0.94,blue:0.85)]
            let b = max(1,min(e.width,e.height)*0.025)
            img = img.cropped(to:e.insetBy(dx:b,dy:b)).composited(over:CIImage(color:colors[p["胶片边框"]]).cropped(to:e))
        }
        if p["日期印章"] != 0 {
            let stamp = date.isEmpty ? Date().formatted(.iso8601.year().month().day()) : date
            let key = (stamp+String(p["日期印章"])) as NSString
            var text = stamps.object(forKey:key)
            if text == nil {
                let attr:NSAttributedString = NSAttributedString(string:stamp,attributes:[.foregroundColor:p["日期印章"] == 1 ? UIColor.white:.orange,.font:UIFont.monospacedDigitSystemFont(ofSize:42,weight:.medium)])
                text = CIFilter(name:"CIAttributedTextImageGenerator",parameters:["inputText":attr])?.outputImage
                if let text = text { stamps.countLimit = 6; stamps.setObject(text,forKey:key) }
            }
            if let text = text {
                let k = min(e.width*0.54/text.extent.width,e.height*0.04/text.extent.height)
                let scaled = text.transformed(by:CGAffineTransform(scaleX:k,y:k))
                img = scaled.transformed(by:CGAffineTransform(translationX:e.width*0.94-scaled.extent.width,y:e.height*0.06)).composited(over:img)
            }
        }
        return img.cropped(to:e)
    }
}
