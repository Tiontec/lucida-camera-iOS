import UIKit
import Vision

enum SphereOutput {
    enum Mode { case normal,planet,patch,level }
    // Insert the GPano namespace without transcoding the stitched JPEG.
    static func tag(_ jpeg:Data,w:Int,h:Int)->Data {
        guard jpeg.starts(with:[255,216]),w == 2*h else { return jpeg }
        let xml = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
        <rdf:Description rdf:about="" xmlns:GPano="http://ns.google.com/photos/1.0/panorama/"
        GPano:UsePanoramaViewer="True" GPano:ProjectionType="equirectangular" GPano:StitchingSoftware="Lucida"
        GPano:FullPanoWidthPixels="\(w)" GPano:FullPanoHeightPixels="\(h)"
        GPano:CroppedAreaImageWidthPixels="\(w)" GPano:CroppedAreaImageHeightPixels="\(h)"
        GPano:CroppedAreaLeftPixels="0" GPano:CroppedAreaTopPixels="0"/></rdf:RDF></x:xmpmeta>
        """
        let segment = Data(("http://ns.adobe.com/xap/1.0/\0"+xml).utf8)
        let n = segment.count+2
        var result = Data([255,216,255,225,UInt8(n>>8),UInt8(n&255)])
        result.append(segment); result.append(jpeg.dropFirst(2)); return result
    }
    static func render(_ data:Data,mode:Mode)throws->Data {
        let bad = PlanError("无法处理该全景图。")
        if mode == .normal,data.starts(with:[255,216]),let size = PanoStore.bounds(data) {
            return tag(data,w:size.0,h:size.1)
        }
        guard let cg = PanoStore.decode(data,maxW:4096),let src = PanoStore.rgbaBytes(cg) else { throw bad }
        let w = cg.width,h = cg.height
        let width = mode == .planet ? min(2048,w) : w, height = mode == .planet ? width : h
        var out = [UInt8](repeating:255,count:width*height*4)
        var angle = 0.0
        if mode == .level {
            let request = VNDetectHorizonRequest()
            guard let crop = cg.cropping(to:CGRect(x:w/3,y:h/4,width:w/3,height:h/2)) else { throw bad }
            try VNImageRequestHandler(cgImage:crop,options:[:]).perform([request])
            guard let result = request.results?.first,abs(result.angle) < .pi/4 else { throw PlanError("未找到可靠的地平线，请使用原图。") }
            angle = Double(result.angle)
        }
        let c = cos(angle),s = sin(angle)
        for y in 0..<height {
            let v = (Double(y)+0.5)/Double(height)
            let lat = (0.5-v)*Double.pi
            for x in 0..<width {
                let u = (Double(x)+0.5)/Double(width)
                var a = u,b = v
                if mode == .planet {
                    let dx = u-0.5,dy = v-0.5
                    a = atan2(dx,-dy)/(2 * .pi)+0.5
                    b = 1-2*atan(hypot(dx,dy)*3.4)/Double.pi
                } else if mode == .level {
                    let lon = (u-0.5)*2*Double.pi
                    let xx = sin(lon)*cos(lat),yy = sin(lat),zz = cos(lon)*cos(lat)
                    a = 0.5+atan2(xx*c-yy*s,zz)/(2 * .pi)
                    b = 0.5-asin(max(-1,min(1,xx*s+yy*c)))/Double.pi
                }
                let i = (y*width+x)*4
                let j = (min(h-1,max(0,Int(b*Double(h))))*w+min(w-1,max(0,Int(a*Double(w)))))*4
                if mode == .patch && v > 0.93 {
                    // Feather a blurred ring of floor texture into the nadir cap.
                    let t = min(1,(v-0.93)/0.018)
                    let row = max(0,Int((1.86-v)*Double(h)))
                    let blur = max(1,Int((v-0.93)*Double(w)*0.12))
                    for ch in 0..<3 {
                        var sum = 0
                        for offset in -6...6 { sum += Int(src[(row*w+(x+w+offset*blur)%w)*4+ch]) }
                        out[i+ch] = UInt8(clamping:Int(Double(src[j+ch])*(1-t)+Double(sum)/13*t))
                    }
                } else { for ch in 0..<3 { out[i+ch] = src[j+ch] } }
            }
        }
        guard let jpg = PanoCaptureViewController.image(out,width,height)?.jpegData(compressionQuality:0.95) else { throw bad }
        return mode == .planet ? jpg : tag(jpg,w:width,h:height)
    }
}
