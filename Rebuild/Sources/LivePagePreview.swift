import UIKit
import Photos
import AVFoundation

/// A local, short-lived copy of the *displayed* Live Photo's motion resource.
/// PhotoKit serializes the data and completion blocks. Never decode a movie into memory.
private final class LivePreviewMovie {
    let url = AlbumMedia.temp("mov")
    private var handle:FileHandle?
    private var remaining = 64 * 1024 * 1024
    private var failed = false

    func append(_ data:Data) {
        guard !failed else { return }
        guard data.count <= remaining else { failed = true; return }
        remaining -= data.count
        do {
            if handle == nil {
                guard FileManager.default.createFile(atPath:url.path,contents:nil) else { failed = true; return }
                handle = try FileHandle(forWritingTo:url)
            }
            try handle?.write(contentsOf:data)
        } catch { failed = true }
    }

    func finish() -> Bool {
        guard let output = handle else { return false }
        handle = nil
        do { try output.close() } catch { return false }
        return !failed
    }

    deinit {
        try? handle?.close()
        try? FileManager.default.removeItem(at:url)
    }

    /// The timed group's presentation timestamp is the key-photo time.
    /// The payload is a flag, not a time in seconds.
    private static func stillTime(_ asset:AVAsset) -> Double? {
        for track in asset.tracks(withMediaType:.metadata) {
            guard let reader = try? AVAssetReader(asset:asset) else { continue }
            let output = AVAssetReaderTrackOutput(track:track,outputSettings:nil)
            guard reader.canAdd(output) else { continue }
            reader.add(output)
            let adaptor = AVAssetReaderOutputMetadataAdaptor(assetReaderTrackOutput:output)
            guard reader.startReading() else { continue }
            defer { reader.cancelReading() }
            for _ in 0..<512 {
                guard let group = adaptor.nextTimedMetadataGroup() else { break }
                if group.items.contains(where:{
                    $0.identifier?.rawValue == "mdta/com.apple.quicktime.still-image-time" ||
                    ($0.key as? String) == "com.apple.quicktime.still-image-time"
                }) { return group.timeRange.start.seconds }
            }
        }
        return nil
    }

    func prepare(_ mode:LivePreviewMode) -> (AVURLAsset,Range<Double>)? {
        let asset = AVURLAsset(url:url,options:[AVURLAssetPreferPreciseDurationAndTimingKey:true])
        guard let video = asset.tracks(withMediaType:.video).first else { return nil }
        let track = video.timeRange
        guard let range = mode.window(start:track.start.seconds,duration:track.duration.seconds,photoTime:Self.stillTime(asset)) else { return nil }
        return (asset,range)
    }
}

/// One silent pass, over the real PHLivePhotoView. Gestures stay with PhotosUI.
/// No cropping, re-encoding or writes to the photo library.
final class LivePagePreview:UIView {
    override class var layerClass:AnyClass { AVPlayerLayer.self }
    private var video:AVPlayerLayer { layer as! AVPlayerLayer }
    private var movie:LivePreviewMovie?
    private var request:PHAssetResourceDataRequestID?
    private var timeout:DispatchWorkItem?
    private var displayObservation:NSKeyValueObservation?
    private var endObserver:NSObjectProtocol?
    private var errorObserver:NSObjectProtocol?
    private var didSeek = false
    private var playing = false
    private var length = 0.0
    private var completion:((Bool)->Void)?

    private var mayPlay = true
    func activate() {
        mayPlay = true
        playIfReady()
    }
    func start(_ photo:PHLivePhoto,mode:LivePreviewMode,paused:Bool = false,finished:@escaping (Bool)->Void) {
        mayPlay = !paused
        completion = finished
        alpha = 0; isUserInteractionEnabled = false; isAccessibilityElement = false
        video.videoGravity = .resizeAspectFill
        #if compiler(>=6.2)
        if #available(iOS 26, *) { video.preferredDynamicRange = AlbumDisplay.hdr ? .high : .standard }
        #endif
        clipsToBounds = true
        let resources = PHAssetResource.assetResources(for:photo)
        guard let resource = resources.first(where:{ $0.type == .fullSizePairedVideo }) ??
                             resources.first(where:{ $0.type == .pairedVideo }) else { finish(); return }

        let options = PHAssetResourceRequestOptions()
        // The full interactive Live Photo has already loaded. Don't ask iCloud for a second download.
        options.isNetworkAccessAllowed = false
        let copy = LivePreviewMovie()
        movie = copy
        armTimeout(paused ? 2.5:1.0)
        request = PHAssetResourceManager.default().requestData(for:resource,options:options,dataReceivedHandler:{ bytes in
            copy.append(bytes)
        }) { [weak self] error in
            let valid = copy.finish() && error == nil
            DispatchQueue.main.async {
                guard let self = self,self.completion != nil else { return }
                self.request = nil
                guard valid else { self.finish(); return }
                DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                    let prepared = copy.prepare(mode)
                    DispatchQueue.main.async {
                        guard let self = self,self.completion != nil else { return }
                        guard let (asset,range) = prepared else { self.finish(); return }
                        self.install(asset,range)
                    }
                }
            }
        }
    }

    private func armTimeout(_ seconds:Double) {
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.finish() }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline:.now()+seconds,execute:work)
    }

    private func install(_ asset:AVAsset,_ range:Range<Double>) {
        let item = AVPlayerItem(asset:asset)
        item.forwardPlaybackEndTime = CMTime(seconds:range.upperBound,preferredTimescale:60000)
        let player = AVPlayer(playerItem:item)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .pause
        length = range.upperBound-range.lowerBound
        let nc = NotificationCenter.default
        endObserver = nc.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:item,queue:.main) { [weak self] _ in
            self?.finish()
        }
        errorObserver = nc.addObserver(forName:.AVPlayerItemFailedToPlayToEndTime,object:item,queue:.main) { [weak self] _ in
            self?.finish()
        }
        video.player = player
        displayObservation = video.observe(\.isReadyForDisplay,options:[.initial,.new]) { [weak self] _,_ in
            DispatchQueue.main.async { self?.playIfReady() }
        }
        player.seek(to:CMTime(seconds:range.lowerBound,preferredTimescale:60000),toleranceBefore:.zero,toleranceAfter:.zero) { [weak self] ok in
            DispatchQueue.main.async {
                guard let self = self,self.completion != nil else { return }
                guard ok else { self.finish(); return }
                self.didSeek = true
                self.playIfReady()
            }
        }
    }

    private func playIfReady() {
        guard mayPlay,completion != nil,!playing,didSeek,video.isReadyForDisplay,let player = video.player else { return }
        guard window != nil, UIApplication.shared.applicationState == .active else { cancel(); return }
        playing = true
        player.play()
        armTimeout(length+0.4)
        UIView.animate(withDuration:0.09,delay:0,options:[.allowUserInteraction,.beginFromCurrentState]) { self.alpha = 1 }
    }

    private func finish() {
        guard let callback = completion else { return }
        completion = nil
        let shown = playing
        dispose()
        if shown {
            UIView.animate(withDuration:0.13,delay:0,options:[.allowUserInteraction,.beginFromCurrentState]) {
                self.alpha = 0
            } completion: { _ in self.cancel(); callback(true) }
        } else {
            cancel(); callback(false)
        }
    }

    private func dispose() {
        timeout?.cancel(); timeout = nil
        if let id = request { PHAssetResourceManager.default().cancelDataRequest(id); request = nil }
        displayObservation?.invalidate(); displayObservation = nil
        if let o = endObserver { NotificationCenter.default.removeObserver(o); endObserver = nil }
        if let o = errorObserver { NotificationCenter.default.removeObserver(o); errorObserver = nil }
        video.player?.pause()
    }

    func cancel() {
        completion = nil
        dispose()
        video.player = nil
        movie = nil
        removeFromSuperview()
    }
    deinit {
        if let id = request { PHAssetResourceManager.default().cancelDataRequest(id) }
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        if let o = errorObserver { NotificationCenter.default.removeObserver(o) }
    }
}
