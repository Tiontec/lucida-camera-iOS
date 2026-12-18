import Photos
import UIKit
import AVFoundation

/// PhotoKit 始终持有系统原件。覆盖只提交新的编辑结果，不删资源、不替换相册标识。
extension AlbumMedia {
    func canOverwrite(_ action:AlbumAction) -> Bool {
        guard let asset = entry.ph, asset.canPerform(.content) else { return false }
        if entry.isLive {
            guard [.edit,.filter,.palette,.watermark].contains(action) else { return false }
        }
        return true
    }

    private func editableAsset() throws -> PHAsset {
        guard let existing = entry.ph,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers:[existing.localIdentifier],options:nil).firstObject,
              asset.canPerform(.content), asset.modificationDate == existing.modificationDate else {
            throw PlanError("照片已变更或无法编辑，请重新打开后再试。")
        }
        return asset
    }

    func revertInPhotos() async throws {
        let asset = try editableAsset()
        guard asset.hasAdjustments else { throw PlanError("这张照片已经是原件。") }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest(for:asset)?.revertAssetContentToOriginal()
        }
    }

    func overwrite(_ plan:AlbumEditPlan, action:AlbumAction) async throws {
        guard canOverwrite(action) else { throw PlanError("此项目请使用另存。") }
        let asset = try editableAsset()
        let options = PHContentEditingInputRequestOptions()
        options.isNetworkAccessAllowed = true
        options.canHandleAdjustmentData = { _ in false }
        let result:PHContentEditingInput? = await withCheckedContinuation { reply in
            asset.requestContentEditingInput(with:options) { input,_ in reply.resume(returning:input) }
        }
        guard let input = result else { throw PlanError("无法载入照片库编辑资源。") }
        let output = PHContentEditingOutput(contentEditingInput:input)
        output.adjustmentData = PHAdjustmentData(formatIdentifier:"com.lucida.rebuild.ios.edit",formatVersion:"1.0",
                                                   data:try JSONEncoder().encode(CaptureRecipe(edit:plan,still:stillTime)))
        if entry.isLive {
            guard let context = PHLivePhotoEditingContext(livePhotoEditingInput:input) else {
                throw PlanError("系统未提供完整实况照片。")
            }
            let grade = plan.grade()
            let master = masterMovie.map { AVAssetImageGenerator(asset:AVURLAsset(url:$0)) }
            master?.appliesPreferredTrackTransform = true
            master?.requestedTimeToleranceBefore = .zero
            master?.requestedTimeToleranceAfter = .zero
            let still = data.flatMap { CIImage(data:$0,options:[.applyOrientationProperty:true]) }
            let readerLock = NSLock()
            context.frameProcessor = { frame,error in
                var original = frame.image
                if let master = master {
                    // 调色盘原色母片与实况逐帧对齐，避免在已调色的系统版本上重复套用。
                    if frame.type == .photo, let still = still { original = still }
                    else {
                        readerLock.lock()
                        let cg = try? master.copyCGImage(at:frame.time,actualTime:nil)
                        readerLock.unlock()
                        guard let cg = cg else {
                            error?.pointee = PlanError("原色实况时间轴不匹配，请改用另存。") as NSError
                            return nil
                        }
                        original = CIImage(cgImage:cg)
                    }
                }
                let edited = plan.finish(plan.render(original,grade:grade,still:frame.type == .photo),action:action)
                let bounds = frame.image.extent
                let rect = AVMakeRect(aspectRatio:bounds.size,insideRect:edited.extent)
                guard !rect.isEmpty else { return nil }
                return edited.cropped(to:rect)
                    .transformed(by:CGAffineTransform(translationX:-rect.minX,y:-rect.minY))
                    .transformed(by:CGAffineTransform(scaleX:bounds.width/rect.width,y:bounds.height/rect.height))
                    .transformed(by:CGAffineTransform(translationX:bounds.minX,y:bounds.minY))
            }
            try await withCheckedThrowingContinuation { (reply:CheckedContinuation<Void,Error>) in
                context.saveLivePhoto(to:output,options:nil) { [context] ok,error in
                    _ = context
                    if ok { reply.resume(returning:()) }
                    else { reply.resume(throwing:error ?? PlanError("实况处理未完成。")) }
                }
            }
        } else if entry.isVideo {
            guard let clip = video else { throw PlanError("找不到原视频。") }
            try await Self.exportMovie(clip,to:output.renderedContentURL,plan:plan,action:action)
        } else {
            let source:CIImage
            if let fixed = plan.repaired { source = CIImage(cgImage:fixed) }
            else if let bytes = data, let original = CIImage(data:bytes,options:[.applyOrientationProperty:true]) { source = original }
            else { throw PlanError("无法读取完整分辨率原片。") }
            let image = plan.finish(plan.render(source,grade:plan.grade(),still:true),action:action)
            try AlbumRepair.context.writeJPEGRepresentation(of:image,to:output.renderedContentURL,
                colorSpace:image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),options:[:])
        }
        _ = try editableAsset()
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest(for:asset)?.contentEditingOutput = output
        }
    }
}
