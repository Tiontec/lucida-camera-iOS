import Foundation
import CoreImage
import Vision

/// 串行处理，内存只留基准帧与当前均值。移位太大或未配准的帧不参与平均。
final class NightFusion {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var reference: CGImage?
    private var mean: CGImage?
    private(set) var count = 0

    func append(_ image: CIImage) {
        let scale = min(1, 2560 / max(image.extent.width, image.extent.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let current = context.createCGImage(small, from: small.extent.integral) else { return }
        guard let base = reference, let previous = mean else {
            reference = current; mean = current; count = 1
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
        let aligned = CIImage(cgImage: current).transformed(by: t).composited(over: old)
        let blended = old.applyingFilter("CIDissolveTransition", parameters: [
            "inputTargetImage": aligned, "inputTime": 1.0 / Double(count + 1)])
        if let next = context.createCGImage(blended, from: old.extent) {
            mean = next; count += 1
        }
    }

    func save(to url: URL) throws {
        guard let pixels = mean else { throw PanoError.message("没有可用画面") }
        let raw = CIImage(cgImage: pixels)
        let result = raw.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.035, "inputSharpness": 0.42])
            .applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": 0.72, "inputHighlightAmount": 0.8])
            .applyingFilter("CIExposureAdjust", parameters: ["inputEV": 0.45])
        try context.writeJPEGRepresentation(of: result.cropped(to: raw.extent), to: url, colorSpace: CGColorSpaceCreateDeviceRGB(), options: [:])
    }
}
