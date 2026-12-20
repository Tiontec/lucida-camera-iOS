import UIKit
import CoreImage

/// 笔迹使用图像内归一化坐标，预览和导出可以使用不同的分辨率。
struct AlbumStroke {
    var points: [CGPoint]
    let width: CGFloat
    let kind: Int   // 画笔、矩形、还原
}

struct AlbumEditPlan {
    static let defaultValues:[String:Double] = ["强度":100,"浓度":100,"模糊程度":45,"笔刷":7,"大小":100,"透明度":40,"折射":60,"日期":1,"参数":1,"扩展":20]
    var studio = StudioProfile()
    var film = Cinema.stock[0]
    var secondGrade:GradeState?
    var secondValues:[String:Double]?
    var inset:[CGFloat]?
    var values: [String: Double] = [:]
    var strokes = [AlbumStroke]()
    var selection: CGImage?
    var repaired: CGImage?
    var text = ""
    var caption = ""
    var date = ""
    var position = ""
    subscript(_ key: String) -> Double {
        get { values[key] ?? 0 }
        set { values[key] = newValue }
    }

    func mask(_ size: CGSize) -> CGImage? {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: size, format: f).image { renderer in
            let c = renderer.cgContext, bounds = CGRect(origin: .zero, size: size)
            c.setFillColor(UIColor.black.cgColor); c.fill(bounds)
            if let initial = selection { UIImage(cgImage: initial).draw(in: bounds) }
            for stroke in strokes {
                let white: CGFloat = stroke.kind == 2 ? 0 : 1
                let color = UIColor(white: white, alpha: 1).cgColor
                let path = stroke.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
                guard let p = path.first, let q = path.last else { continue }
                c.setStrokeColor(color); c.setFillColor(color)
                let width = stroke.width * min(size.width, size.height)
                c.setLineWidth(width); c.setLineCap(.round); c.setLineJoin(.round)
                if stroke.kind == 1 {
                    c.fill(CGRect(x: min(p.x,q.x), y: min(p.y,q.y), width: max(2, abs(p.x-q.x)), height: max(2, abs(p.y-q.y))))
                } else {
                    c.fillEllipse(in: CGRect(x: p.x-width/2, y: p.y-width/2, width: width, height: width))
                    c.addLines(between: path); c.strokePath()
                }
            }
        }.cgImage
    }

    func grade() -> GradeState {
        let state = GradeState(localFilter: FilterStore.items[Int(self["滤镜"])])
        state.selectPreset(Int(self["风格"]))
        state.setPad(x: self["颜色"], y: self["色调"])
        state.setStrength(self["强度"]/100)
        state.setTexStyle(Int(self["质感"]))
        state.setTexStrength(self["质感强度"]/100)
        state.setGrain(self["颗粒"]/100)
        return state
    }

    func render(_ source: CIImage, grade: GradeState, still:Bool = false) -> CIImage {
        var img = source
        let rect = source.extent
        func apply(_ name: String, _ params: [String: Any]) {
            img = img.applyingFilter(name, parameters: params).cropped(to: rect)
        }
        if self["曝光"] != 0 { apply("CIExposureAdjust", ["inputEV": self["曝光"]/35]) }
        if self["亮度"] != 0 || self["对比度"] != 0 || self["饱和度"] != 0 {
            apply("CIColorControls", ["inputBrightness": self["亮度"]/200, "inputContrast": 1+self["对比度"]/100, "inputSaturation": 1+self["饱和度"]/100])
        }
        if self["高光"] != 0 || self["阴影"] != 0 {
            apply("CIHighlightShadowAdjust", ["inputShadowAmount": self["阴影"]/100, "inputHighlightAmount": 1+self["高光"]/100])
        }
        if self["自然饱和度"] != 0 { apply("CIVibrance", ["inputAmount": self["自然饱和度"]/100]) }
        if self["色温"] != 0 || self["偏色"] != 0 {
            apply("CITemperatureAndTint", ["inputNeutral": CIVector(x: 6500 + CGFloat(self["色温"])*30, y: CGFloat(self["偏色"]))])
        }
        if self["降噪"] > 0 { apply("CINoiseReduction", ["inputNoiseLevel": self["降噪"]*0.001, "inputSharpness": 0.38]) }
        if self["锐度"] > 0 { apply("CISharpenLuminance", ["inputSharpness": self["锐度"]/60]) }
        let ungraded = img
        if !grade.isNeutral { img = grade.apply(img) }
        if let second = secondGrade, let r = inset, r.count == 5 {
            let box = CGRect(x:rect.minX+rect.width*r[0],y:rect.minY+rect.height*r[1],width:rect.width*r[2],height:rect.height*r[3])
            if let matte = CIFilter(name:"CIRoundedRectangleGenerator",parameters:[
                kCIInputExtentKey:CIVector(cgRect:box), kCIInputRadiusKey:box.width*r[4],
                kCIInputColorKey:CIColor.white])?.outputImage {
                let region = second.isNeutral ? ungraded : second.apply(ungraded)
                img = region.applyingFilter("CIBlendWithAlphaMask",parameters:[
                    kCIInputBackgroundImageKey:img,kCIInputMaskImageKey:matte.cropped(to:rect)])
            }
        }
        if self["滤镜"] != 0 && self["浓度"] < 100 {
            img = source.applyingFilter("CIDissolveTransition", parameters: ["inputTargetImage": img,"inputTime": self["浓度"]/100])
        }
        if film != Cinema.stock[0] || self["锐化"] > 0 {
            img = Cinema.process(img,name:film,amount:self["电影强度"],sharpen:self["锐化"] > 0)
        }
        img = StudioColor.process(img,studio,still:still,date:date)
        if self["翻转"] > 0 { img = img.oriented(.upMirrored) }
        for _ in 0..<Int(self["旋转"]) { img = img.oriented(.right) }
        if self["拉直"] != 0 { img = img.applyingFilter("CIStraightenFilter", parameters: ["inputAngle": self["拉直"] * Double.pi / 180]) }
        let e = img.extent
        let ratios: [CGFloat] = [e.width/e.height,1,0.75,4.0/3,0.5625,16.0/9]
        let ratio = ratios[Int(self["比例"])]
        let w = min(e.width, e.height*ratio) * CGFloat(1-self["裁剪"]/100)
        let h = w / ratio
        let x = e.minX + (e.width-w)*CGFloat(1+self["水平"]/100)/2
        let y = e.minY + (e.height-h)*CGFloat(1-self["垂直"]/100)/2
        let crop = CGRect(x: x, y: y, width: w, height: h).integral.intersection(e)
        img = img.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        return img
    }

    func finish(_ image: CIImage, action: AlbumAction) -> CIImage {
        var img = image
        let e = img.extent
        let width = min(e.width,e.height)
        if action == .spatial {
            let dx = CGFloat(self["左右"])*e.width/1600, dy = CGFloat(self["上下"])*e.height/1600
            let z = CGFloat(1.04 + self["推进"]/400)
            let zoom = CGAffineTransform(a:z,b:0,c:0,d:z,tx:e.midX*(1-z),ty:e.midY*(1-z))
            let background = img.clampedToExtent().transformed(by: zoom.translatedBy(x: -dx/3,y: -dy/3)).cropped(to:e)
            if let selection = selection {
                let depth = CIImage(cgImage: selection)
                let map = depth.transformed(by: CGAffineTransform(scaleX: e.width/depth.extent.width, y: e.height/depth.extent.height))
                let t = zoom.translatedBy(x: dx, y: dy)
                let front = img.clampedToExtent().transformed(by:t).cropped(to:e)
                img = front.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: map.transformed(by:t).applyingGaussianBlur(sigma: Double(width)*0.018)]).cropped(to: e)
            } else {
                let corners = ["inputTopLeft": CIVector(x: -abs(dx)+dx, y: e.height+abs(dy)+dy),
                               "inputTopRight": CIVector(x: e.width+abs(dx)-dx, y: e.height+abs(dy)-dy),
                               "inputBottomLeft": CIVector(x: -abs(dx)-dx, y: -abs(dy)-dy),
                               "inputBottomRight": CIVector(x: e.width+abs(dx)+dx,y: -abs(dy)+dy)]
                img = background.applyingFilter("CIPerspectiveTransform", parameters: corners).cropped(to:e)
            }
        }
        if action == .mosaic, !strokes.isEmpty, let mask = mask(e.size) {
            let radius = max(2, CGFloat(self["模糊程度"]) * width / 2000)
            let names = ["CIGaussianBlur","CIPixellate","CIHexagonalPixellate","CIDotScreen"]
            let i = Int(self["样式"])
            let key = i == 0 ? "inputRadius" : (i == 3 ? "inputWidth" : "inputScale")
            let effect = img.clampedToExtent().applyingFilter(names[i], parameters: [key:radius]).cropped(to:e)
            img = effect.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey:img,kCIInputMaskImageKey:CIImage(cgImage:mask)])
        }
        if action == .watermark && self["关闭"] == 0 { img = watermark(img) }
        return img
    }

    private func watermark(_ img: CIImage) -> CIImage {
        let e = img.extent
        let style = Int(self["版式"])
        let scale = e.width / 390 * CGFloat(self["大小"]/100)
        let h = min(68*scale, e.height*0.3)
        let inset: CGFloat = style == 0 ? e.width*0.035 : 0
        let light = style == 1 || style == 3
        let available = e.width-2*inset
        let details = [(self["参数"] > 0 ? caption : ""), (self["日期"] > 0 ? date : ""), (self["位置"] > 0 ? position : "")].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        let compact = style == 0 && details.isEmpty
        let rect = CGRect(x:inset,y:inset,width:compact ? min(available,h*5.5) : available,height:h)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let brand = min(5,max(0,Int(self["标识"])))
        let icon = ["","◉  ","●  ","◆  ","  ",""][brand]
        let standard = brand == 4 ? "Apple" : (brand == 5 ? "LEICA" : "澄影  /  LUCIDA")
        let title = icon + (text.isEmpty ? standard : text)
        let layer = UIGraphicsImageRenderer(size:rect.size,format:fmt).image { _ in
            let path = UIBezierPath(roundedRect:CGRect(origin:.zero,size:rect.size),cornerRadius:style == 0 ? h*0.5 : 0)
            let opacity = style == 0 ? CGFloat(self["透明度"]/100) : 1
            UIColor(white:light ? 1:0.04,alpha:opacity).setFill(); path.fill()
            if style == 0,let ctx = UIGraphicsGetCurrentContext() {
                ctx.saveGState()
                path.addClip()
                let colors = [UIColor(white:1,alpha:0.54).cgColor,UIColor(white:1,alpha:0.06).cgColor,
                              UIColor(white:0,alpha:0.11).cgColor,UIColor(white:1,alpha:0.32).cgColor]
                if let gradient = CGGradient(colorsSpace:nil,colors:colors as CFArray,locations:[0,0.17,0.86,1]) {
                    ctx.drawLinearGradient(gradient,start:.zero,end:CGPoint(x:0,y:h),options:[])
                }
                UIColor.white.withAlphaComponent(0.70).setStroke()
                path.lineWidth = max(1,h*0.028); path.stroke()
                ctx.restoreGState()
            }
            let font = min(h*(compact ? 0.4 : 0.28),rect.width/12)
            let ink = light ? UIColor.black : .white
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byTruncatingTail; para.alignment = style == 3 || compact ? .center : .left
            let x = style == 0 ? min(h*0.48,rect.width*0.12) : rect.width*0.05
            var left = x
            if brand == 5 {
                let diameter = min(h*0.69,rect.width*0.18)
                let badge = CGRect(x:x,y:(h-diameter)/2,width:diameter,height:diameter)
                UIColor(red:0.87,green:0.03,blue:0.09,alpha:1).setFill()
                UIBezierPath(ovalIn:badge).fill()
                let face = UIFont(name:"SnellRoundhand-Bold",size:diameter*0.34) ?? UIFont.italicSystemFont(ofSize:diameter*0.30)
                let attrs:[NSAttributedString.Key:Any] = [.font:face,.foregroundColor:UIColor.white]
                let word = "Leica" as NSString
                let size = word.size(withAttributes:attrs)
                word.draw(at:CGPoint(x:badge.midX-size.width/2,y:badge.midY-size.height/2),withAttributes:attrs)
                left += diameter+h*0.19
            }
            let area = max(1,rect.width-x-left)
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(light ? 0:0.6)
            shadow.shadowBlurRadius = h*0.05
            (title as NSString).draw(in:CGRect(x:left,y:h*(compact ? 0.24:0.16),width:area,height:h*0.55),
                withAttributes:[.font:UIFont.boldSystemFont(ofSize:font),.foregroundColor:ink,.paragraphStyle:para,.shadow:shadow])
            (details as NSString).draw(in:CGRect(x:left,y:h*0.58,width:area,height:h*0.34),
                withAttributes:[.font:UIFont.systemFont(ofSize:font*0.63),.foregroundColor:ink.withAlphaComponent(0.92),.paragraphStyle:para,.shadow:shadow])
        }
        guard let cg = layer.cgImage else { return img }
        let mark = CIImage(cgImage:cg).transformed(by:CGAffineTransform(translationX:inset,y:inset))
        if style == 0 {
            let strength = CGFloat(max(0,min(1,self["折射"]/100)))
            let mask = CIFilter(name:"CIRoundedRectangleGenerator",parameters:[
                "inputExtent":CIVector(cgRect:rect),"inputRadius":h/2,"inputColor":CIColor.white
            ])?.outputImage ?? mark
            let field = mask.applyingGaussianBlur(sigma:Double(h*0.085)).cropped(to:rect.insetBy(dx:-h,dy:-h))
            let base = img.clampedToExtent().applyingGaussianBlur(sigma:Double(h*0.045*strength))
            let refracted = CIFilter(name:"CIGlassDistortion",parameters:[
                kCIInputImageKey:base,"inputTexture":field,kCIInputCenterKey:CIVector(x:rect.midX,y:rect.midY),
                kCIInputScaleKey:strength*h*0.24
            ])?.outputImage ?? base
            let glass = refracted.cropped(to:rect).applyingFilter("CIBlendWithAlphaMask",parameters:[
                kCIInputBackgroundImageKey:img,kCIInputMaskImageKey:mask])
            return mark.composited(over:glass).cropped(to:e)
        }
        if style >= 4 {
            let size = min(e.width/16,e.height/9) * CGFloat(self["大小"]/100)
            let bar = min(e.height*0.16,size*1.5)
            let line = style == 4 ? (self.date.isEmpty ? title : self.date) : (brand == 5 ? "🔴  " + title : title)
            let label = UIGraphicsImageRenderer(size:CGSize(width:e.width,height:bar),format:fmt).image { _ in
                let r = CGRect(x:0,y:0,width:e.width,height:bar)
                let p = NSMutableParagraphStyle()
                p.alignment = [4,5,9].contains(style) ? .right : .center
                if style == 7 { UIColor.black.setFill(); UIRectFill(r) }
                if style == 8 { UIColor(white:0.1,alpha:0.64).setFill(); UIBezierPath(roundedRect:r.insetBy(dx:size*0.68,dy:0),cornerRadius:size/3).fill() }
                let fontSize = min(bar*0.7, size * (style == 6 ? 1.15 : 0.58))
                let font: UIFont
                if style == 9 { font = UIFont(name:"SnellRoundhand-Bold",size:fontSize) ?? .italicSystemFont(ofSize:fontSize) }
                else if style == 4 { font = .monospacedDigitSystemFont(ofSize:fontSize,weight:.medium) }
                else { font = .boldSystemFont(ofSize:fontSize) }
                let shadow = NSShadow(); shadow.shadowBlurRadius = 3; shadow.shadowColor = UIColor.black
                let ink:UIColor = style == 4 ? .systemOrange : .white
                let area = CGRect(x:size,y:(bar-font.lineHeight)/2,width:r.width-2*size,height:font.lineHeight)
                (line as NSString).draw(in:area,withAttributes:[.font:font,.foregroundColor:ink,.paragraphStyle:p,.shadow:shadow])
            }
            guard let bitmap = label.cgImage else { return img }
            let off = style == 6 ? e.midY-bar/2 : (style == 7 ? 0 : size*0.6)
            let ink = CIImage(cgImage:bitmap).transformed(by:CGAffineTransform(translationX:0,y:off))
            let top = CIImage(color:.black).cropped(to:CGRect(x:0,y:e.height-bar,width:e.width,height:bar))
            return ink.composited(over:style == 7 ? top.composited(over:img) : img).cropped(to:e)
        }
        if style == 3 {
            let border = e.width*0.045
            let base = CIImage(color:.white).cropped(to:CGRect(x:0,y:0,width:e.width,height:e.height+border+h))
            let k = 1 - 2*border/e.width
            let photo = img.transformed(by:CGAffineTransform(a:k,b:0,c:0,d:k,tx:border,ty:h))
            return mark.composited(over:photo.composited(over:base))
        }
        return mark.composited(over:img).cropped(to:e)
    }
}
