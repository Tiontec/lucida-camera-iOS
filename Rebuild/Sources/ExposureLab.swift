import UIKit
import AVFoundation
import Vision

enum FrameMovie {
    static func fit(_ input:CIImage,in rect:CGRect)->CIImage {
        let k = min(rect.width/input.extent.width,rect.height/input.extent.height)
        let image = input.transformed(by:CGAffineTransform(scaleX:k,y:k))
        return image.transformed(by:CGAffineTransform(translationX:rect.midX-image.extent.midX,y:rect.midY-image.extent.midY))
            .composited(over:CIImage(color:.black).cropped(to:rect))
    }

    // Off the main queue. Only one source frame and the writer's pool stay resident.
    static func write(count:Int,fps:Int32,render:(Int)throws->CIImage)throws->URL {
        guard count >= 2 else { throw PlanError("至少需要两张照片。") }
        let url = AlbumMedia.temp("mp4")
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at:url) } }
        let writer = try AVAssetWriter(outputURL:url,fileType:.mp4)
        let first = try render(0).extent
        let w = first.width > first.height ? 1920:1080,h = w == 1920 ? 1080:1920
        let box = CGRect(x:0,y:0,width:w,height:h)
        let input = AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:w,AVVideoHeightKey:h])
        let pool = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String:w,kCVPixelBufferHeightKey as String:h,
            kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]])
        guard writer.canAdd(input) else { throw PlanError("设备不支持这组编码参数。") }
        writer.add(input)
        guard writer.startWriting() else { throw PlanError("视频编码启动失败。") }
        writer.startSession(atSourceTime:.zero)
        defer { if writer.status == .writing { writer.cancelWriting() } }
        let context = CIContext(options:[.cacheIntermediates:false])
        for i in 0..<count {
            try autoreleasepool {
                let until = Date().addingTimeInterval(10)
                while !input.isReadyForMoreMediaData && writer.status == .writing && Date() < until {
                    Thread.sleep(forTimeInterval:0.005)
                }
                var buffer:CVPixelBuffer?
                guard input.isReadyForMoreMediaData,let p = pool.pixelBufferPool,
                      CVPixelBufferPoolCreatePixelBuffer(nil,p,&buffer) == kCVReturnSuccess,let pb = buffer else { throw PlanError("编码等待超时或内存不足。") }
                context.render(fit(try render(i),in:box),to:pb,bounds:box,colorSpace:CGColorSpaceCreateDeviceRGB())
                guard pool.append(pb,withPresentationTime:CMTime(value:Int64(i),timescale:fps)) else { throw PlanError("写入帧失败。") }
            }
        }
        writer.endSession(atSourceTime:CMTime(value:Int64(count),timescale:fps))
        input.markAsFinished()
        let end = DispatchSemaphore(value:0)
        writer.finishWriting { end.signal() }
        guard end.wait(timeout:.now()+30) == .success,writer.status == .completed else { throw PlanError(writer.error?.localizedDescription ?? "编码未完成。") }
        complete = true
        return url
    }
}

final class ExposureLab {
    private let queue = DispatchQueue(label:"com.lucida.exposures",qos:.utility)
    private var frames = [URL]()
    var report:((String)->Void)?
    private func notify(_ text:String) { DispatchQueue.main.async { self.report?(text) } }
    func addInterval(_ data:Data) {
        queue.async {
            guard self.frames.count < 3600,!CaptureQueue.lowSpace else { if self.frames.count == 3600 { self.finishInterval() }; return }
            let file = AlbumMedia.temp("jpg")
            do {
                let image = try Self.decode(data,max:1920)
                try StudioColor.context.writeJPEGRepresentation(of:CIImage(cgImage:image),to:file,colorSpace:CGColorSpaceCreateDeviceRGB())
                self.frames.append(file)
            } catch { self.notify("跳过一帧 · "+error.localizedDescription) }
        }
    }
    func finishInterval() {
        queue.async {
            let files = self.frames
            self.frames.removeAll()
            defer { for f in files { try? FileManager.default.removeItem(at:f) } }
            guard files.count > 1 else { return }
            do {
                let video = try FrameMovie.write(count:files.count,fps:24) { index in
                    guard let image = CIImage(contentsOf:files[index]) else { throw PlanError("无法读取间隔照片") }
                    return image
                }
                self.save(video,true)
            } catch { self.notify(error.localizedDescription) }
        }
    }
    private static func decode(_ data:Data,max:Int)throws->CGImage {
        let opts:[CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:max]
        guard let s = CGImageSourceCreateWithData(data as CFData,nil),let cg = CGImageSourceCreateThumbnailAtIndex(s,0,opts as CFDictionary) else { throw PlanError("读取照片失败") }
        return cg
    }
    private func save(_ file:URL,_ video:Bool) {
        Task {
            defer { try? FileManager.default.removeItem(at:file) }
            do { try await MotionTools.save(file,video); notify(video ? "延时视频已存入相册":"合成照片已存入相册") }
            catch { notify(error.localizedDescription) }
        }
    }
    func fuse(_ images:[Data],focus:Bool) {
        queue.async {
            do {
                let limit = CaptureQueue.capacity > 2 ? 3840:2048
                let base = try Self.decode(images[1],max:limit)
                var result = CIImage(cgImage:base)
                let box = result.extent
                var detail = Self.detail(result)
                for index in [0,2] {
                    let image = try Self.decode(images[index],max:limit)
                    let request = VNTranslationalImageRegistrationRequest(targetedCGImage:image,options:[:])
                    try VNImageRequestHandler(cgImage:base,options:[:]).perform([request])
                    guard let t = (request.results?.first as? VNImageTranslationAlignmentObservation)?.alignmentTransform,
                          abs(t.tx) < box.width*0.065,abs(t.ty) < box.height*0.065 else { throw PlanError("画面偏移过大，已保留单帧。") }
                    let aligned = CIImage(cgImage:image).transformed(by:t).composited(over:result).cropped(to:box)
                    let mask:CIImage
                    if focus {
                        let edges = Self.detail(aligned)
                        let high = CIVector(x:10,y:0,z:0,w:0)
                        mask = detail.applyingFilter("CISubtractBlendMode",parameters:[kCIInputBackgroundImageKey:edges])
                            .applyingFilter("CIColorMatrix",parameters:["inputRVector":high,"inputGVector":high,"inputBVector":high])
                            .applyingFilter("CIColorClamp").applyingGaussianBlur(sigma:2)
                        detail = edges.applyingFilter("CIMaximumCompositing",parameters:[kCIInputBackgroundImageKey:detail])
                    } else {
                        let luminance = result.applyingFilter("CIPhotoEffectMono")
                        let highlights = index == 0
                        mask = luminance.applyingFilter("CIColorMatrix",parameters:[
                            "inputRVector":CIVector(x:highlights ? 3 : -5,y:0,z:0,w:0),
                            "inputGVector":CIVector(x:0,y:highlights ? 3 : -5,z:0,w:0),
                            "inputBVector":CIVector(x:0,y:0,z:highlights ? 3 : -5,w:0),
                            "inputBiasVector":highlights ? CIVector(x:-1.95,y:-1.95,z:-1.95,w:0):CIVector(x:0.65,y:0.65,z:0.65,w:0)])
                            .applyingFilter("CIColorClamp").applyingGaussianBlur(sigma:5)
                    }
                    let layer = focus ? aligned:aligned.applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:index == 0 ? 1.3 : -1.3])
                    result = layer.applyingFilter("CIBlendWithMask",parameters:[kCIInputMaskImageKey:mask,kCIInputBackgroundImageKey:result]).cropped(to:box)
                }
                let file = AlbumMedia.temp("jpg")
                try StudioColor.context.writeJPEGRepresentation(of:result,to:file,colorSpace:CGColorSpaceCreateDeviceRGB())
                self.save(file,false)
            } catch { self.notify("合成未完成 · "+error.localizedDescription) }
        }
    }
    private static func detail(_ image:CIImage)->CIImage {
        image.applyingFilter("CIColorControls",parameters:[kCIInputSaturationKey:0])
            .applyingFilter("CIEdges",parameters:[kCIInputIntensityKey:3]).applyingGaussianBlur(sigma:4)
    }
}
