import Foundation
import CoreImage
import Vision

/// 串行处理，内存只留基准帧与当前均值。移位太大或未配准的帧不参与平均。
final class NightFusion {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var best = -1.0
    private var winner:CGImage?
    private let daytime:Bool
    private let fine:Bool
    private var factor:CGFloat = 1
    init(daytime:Bool = false,fine:Bool = false) { self.daytime = daytime; self.fine = fine }
    private var reference: CGImage?
    private var mean: CGImage?
    private(set) var count = 0

    func append(_ image: CIImage) {
        let scale = min(1, (daytime ? CGFloat(3840):CGFloat(2560)) / max(image.extent.width, image.extent.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let current = context.createCGImage(small, from: small.extent.integral) else { return }
        let sharpness = ImageGuide.sharpness(current)
        guard let base = reference, let previous = mean else {
            if fine && CaptureQueue.capacity > 2 {
                factor = min(1.5,4608/CGFloat(max(current.width,current.height)))
                let large = CIImage(cgImage:current).transformed(by:CGAffineTransform(scaleX:factor,y:factor))
                mean = context.createCGImage(large,from:large.extent.integral,format:.RGBAh,colorSpace:CGColorSpace(name:CGColorSpace.extendedLinearSRGB))
                if mean == nil { factor = 1 }
            }
            reference = current; mean = mean ?? current; count = 1; winner = mean; best = sharpness
            return
        }
        guard base.width == current.width, base.height == current.height else { return }
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: current, options: [:])
        do { try VNImageRequestHandler(cgImage: base, options: [:]).perform([request]) }
        catch { return }
        guard let shift = request.results?.first as? VNImageTranslationAlignmentObservation else { return }
        let t = shift.alignmentTransform
        guard abs(t.tx) < CGFloat(base.width) * 0.04, abs(t.ty) < CGFloat(base.height) * 0.04 else { return }
        let old = CIImage(cgImage: previous)
        let aligned = CIImage(cgImage: current).transformed(by:t).transformed(by:CGAffineTransform(scaleX:factor,y:factor)).composited(over:old).cropped(to:old.extent)
        if sharpness > best {
            winner = context.createCGImage(aligned,from:old.extent) ?? winner
            best = sharpness
        }
        guard sharpness >= best*0.5 else { return }
        let blended = old.applyingFilter("CIDissolveTransition", parameters: [
            "inputTargetImage": aligned, "inputTime": 1.0 / Double(count + 1)])
        let nextFrame = factor > 1 ? context.createCGImage(blended,from:old.extent,format:.RGBAh,colorSpace:CGColorSpace(name:CGColorSpace.extendedLinearSRGB)):context.createCGImage(blended,from:old.extent)
        if let next = nextFrame {
            mean = next; count += 1
        }
    }

    func result() throws -> CIImage {
        guard let pixels = mean else { throw PanoError.message("没有可用画面") }
        var raw = CIImage(cgImage:pixels)
        if let winner = winner {
            let anchor = CIImage(cgImage:winner)
            let motion = anchor.applyingFilter("CIDifferenceBlendMode",parameters:[kCIInputBackgroundImageKey:raw])
                .applyingFilter("CIColorControls",parameters:["inputSaturation":0,"inputContrast":6,"inputBrightness":2.35])
                .applyingFilter("CIMorphologyMaximum",parameters:["inputRadius":3])
                .applyingGaussianBlur(sigma:2).cropped(to:raw.extent)
            raw = anchor.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:raw,kCIInputMaskImageKey:motion])
        }
        if fine,count == 1,let ref = reference { return CIImage(cgImage:ref) }
        if daytime {
            if factor > 1 {
                return raw.applyingFilter("CINoiseReduction",parameters:["inputNoiseLevel":0.015])
                    .applyingFilter("CISharpenLuminance",parameters:[kCIInputSharpnessKey:0.22]).cropped(to:raw.extent)
            }
            return raw
        }
        // Measure the merged image once. Bright lamps and already exposed interiors
        // need less lift than a dark street, even when both were shot at high ISO.
        let rect = raw.extent
        let tile = raw.transformed(by:CGAffineTransform(scaleX:32/rect.width,y:32/rect.height))
        var samples = [UInt8](repeating:0,count:32*32*4)
        context.render(tile,toBitmap:&samples,rowBytes:128,bounds:tile.extent,format:.RGBA8,colorSpace:CGColorSpace(name:CGColorSpace.sRGB))
        let balance = NightBalance(rgba:samples)
        let result = raw.applyingFilter("CINoiseReduction",parameters:["inputNoiseLevel":0.015+balance.dark*0.022,"inputSharpness":0.38])
            .applyingFilter("CIHighlightShadowAdjust",parameters:["inputShadowAmount":balance.shadow,"inputHighlightAmount":balance.highlight])
            .applyingFilter("CIExposureAdjust",parameters:["inputEV":balance.ev])
        return result.cropped(to: raw.extent)
    }
}
