import AVFoundation
import CoreImage
import UIKit

/// Called exclusively on the professional camera analysis queue. Keep a single
/// materialized half-float composite rather than retaining capture buffers.
final class LightStack {
    private let ci = CIContext(options:[.cacheIntermediates:false])
    private var composite:CGImage?
    private var count = 0
    private var last = -Double.infinity
    private let trails:Bool
    private let sky:Bool
    init(trails:Bool,sky:Bool = false) { self.trails = trails; self.sky = sky }
    func add(_ pb:CVPixelBuffer,at time:Double) {
        guard time-last >= 0.08 else { return }
        last = time
        var image = CIImage(cvPixelBuffer:pb).oriented(.right)
        let k = min(1,(StudioProfile.current["长曝光"] == 1 && CaptureQueue.capacity > 2 ? CGFloat(4096):CGFloat(1920))/max(image.extent.width,image.extent.height))
        if k < 1 { image = image.transformed(by:CGAffineTransform(scaleX:k,y:k)) }
        let box = image.extent.integral
        if let previous = composite {
            let base = CIImage(cgImage:previous)
            if trails {
                image = image.applyingFilter("CIMaximumCompositing",parameters:[kCIInputBackgroundImageKey:base])
            } else {
                image = base.applyingFilter("CIDissolveTransition",parameters:[kCIInputTargetImageKey:image,kCIInputTimeKey:1/Double(count+1)])
            }
        }
        if let result = ci.createCGImage(image,from:box,format:.RGBAh,colorSpace:CGColorSpace(name:CGColorSpace.extendedLinearSRGB)) {
            composite = result; count += 1
        }
    }
    func finish()throws->URL {
        guard count > 1,let cg = composite else { throw PlanError("取景帧不足，请重试。") }
        let url = AlbumMedia.temp("jpg")
        var image = CIImage(cgImage:cg)
        if sky {
            image = image.applyingFilter("CINoiseReduction",parameters:["inputNoiseLevel":0.025])
                .applyingFilter("CIExposureAdjust",parameters:["inputEV":1.3])
                .applyingFilter("CIHighlightShadowAdjust",parameters:["inputHighlightAmount":0.7])
        }
        try ci.writeJPEGRepresentation(of:image,to:url,colorSpace:CGColorSpaceCreateDeviceRGB())
        return url
    }
}
