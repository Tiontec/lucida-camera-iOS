import UIKit
import CoreImage

/// A thumbnail and its visible tile's position. No window, camera or navigation
/// snapshots are taken. Only the originals already decoded for the screen are used.
struct AlbumDockPhoto: Equatable {
    let image:UIImage
    private(set) var tile:CGRect
    let radius:CGFloat

    func shifted(_ x:CGFloat) -> AlbumDockPhoto {
        var result = self
        result.tile = tile.offsetBy(dx:x,dy:0)
        return result
    }

    @MainActor init?(_ source:UIImageView, in container:UIView, under region:CGRect) {
        guard let image = source.image, !source.isHidden, source.window != nil else { return nil }
        let box:CGRect
        if let actual = source.layer.presentation(),let root = container.layer.presentation() {
            box = actual.convert(actual.bounds,to:root)
        } else { box = source.convert(source.bounds,to:container) }
        guard box.intersects(region) else { return nil }
        self.image = image
        tile = box
        radius = source.layer.cornerRadius
    }

    static func == (a:Self,b:Self) -> Bool {
        a.image === b.image && a.tile == b.tile && a.radius == b.radius
    }
}

struct AlbumDockField: Equatable {
    let rect:CGRect

    /// Only the persistent track bends the photos here. Never bake the
    /// slider into this asynchronous result: it can finish after finger-up.
    func render(_ photos:[AlbumDockPhoto]) -> UIImage? {
        guard !rect.isEmpty, photos.contains(where:{ $0.tile.intersects(rect) }) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.5
        let input = UIGraphicsImageRenderer(size:rect.size,format:format).image { ctx in
            ctx.cgContext.translateBy(x:-rect.minX,y:-rect.minY)
            for photo in photos where photo.tile.intersects(rect) {
                guard let destination = AlbumDockProjection.fill(photo.image.size,tile:photo.tile) else { continue }
                ctx.cgContext.saveGState()
                if photo.radius > 0 {
                    UIBezierPath(roundedRect:photo.tile,cornerRadius:photo.radius).addClip()
                } else { ctx.cgContext.clip(to:photo.tile) }
                photo.image.draw(in:destination)
                ctx.cgContext.restoreGState()
            }
        }
        guard let cg = input.cgImage else { return nil }
        let source = CIImage(cgImage:cg)
        let scale = format.scale
        func lens(_ image:CIImage, _ box:CGRect, _ amount:Double) -> CIImage {
            let radius = min(box.height,box.width)*scale/2
            let y = (rect.height-box.midY)*scale
            let start = CIVector(x:box.minX*scale+radius,y:y)
            let end = CIVector(x:box.maxX*scale-radius,y:y)
            guard let filter = CIFilter(name:"CIGlassLozenge",parameters:[
                kCIInputImageKey:image,"inputPoint0":start,"inputPoint1":end,
                kCIInputRadiusKey:radius,"inputRefraction":amount
            ]) else { return image }
            return filter.outputImage ?? image
        }
        let result = lens(source.clampedToExtent(),CGRect(origin:.zero,size:rect.size),1.19)
        guard let image = AlbumRepair.context.createCGImage(result,from:source.extent) else { return nil }
        return UIImage(cgImage:image,scale:scale,orientation:.up)
    }
}

/// A single in-flight render shared by both bars. Refreshes are coalesced while
/// scrolling, quiescent photos reuse the previous image, hidden pages release it.
@MainActor final class AlbumDockRefraction {
    private struct Scene:Equatable {
        let fields:[AlbumDockField?]
        let photos:[AlbumDockPhoto]
    }
    private let queue = DispatchQueue(label:"lucida.album.glass",qos:.userInitiated)
    private var last:Scene?
    private var slide:(start:CFTimeInterval,side:AlbumPageMotion.Entrance,old:[AlbumDockPhoto])?
    private var epoch = 0
    private var busy = false
    private var timer:Timer?
    private var lenses = [AlbumDockLens]()
    var sample:((CGRect)->[AlbumDockPhoto])?
    private var idleFrames = 0

    deinit { timer?.invalidate() }

    func start(_ rows:[AlbumDockLens], in container:UIView) {
        stop()
        guard rows.contains(where:{ $0.localOptics }) else { return }
        lenses = rows
        let timer = Timer(timeInterval:1.0/24,repeats:true) { [weak self,weak container] _ in
            DispatchQueue.main.async { [weak self,weak container] in
                guard let self = self,let container = container,self.timer != nil else { return }
                self.refresh(in:container)
            }
        }
        self.timer = timer
        RunLoop.main.add(timer,forMode:.common)
        refresh(in:container)
    }

    func wake() { idleFrames = 0 }

    /// Keep the current track visible until the replacement is ready.
    /// Discard in-flight work without blanking the base on a normal tap.
    func invalidate() {
        epoch &+= 1
        last = nil
        slide = nil
        wake()
    }

    func beginSlide(_ direction:AlbumPageMotion.Entrance,in container:UIView) {
        guard !lenses.isEmpty else { return }
        let area = lenses.compactMap { $0.field(in:container)?.rect }.reduce(CGRect.null) { $0.union($1) }
        guard !area.isNull else { return }
        let band = CGRect(x:0,y:area.minY,width:container.bounds.width,height:area.height)
        let old = sample?(band) ?? []
        slide = (CACurrentMediaTime(),direction,old)
    }

    func clear() {
        invalidate()
        for lens in lenses { lens.display(nil) }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        clear()
        lenses.removeAll()
    }

    private func refresh(in container:UIView) {
        guard !busy, container.window != nil, UIApplication.shared.applicationState == .active else { return }
        // Idle polling only catches asynchronous thumbnail replacement. Scroll
        // and gesture handlers wake the full-rate sampler immediately.
        if idleFrames >= 8 {
            idleFrames += 1
            if idleFrames % 5 != 0 { return }
        }
        let fields = lenses.map { $0.field(in:container) }
        let area = fields.compactMap { $0?.rect }.reduce(CGRect.null) { $0.union($1) }
        let photos:[AlbumDockPhoto]
        if let transition = slide,!area.isNull,CACurrentMediaTime()-transition.start < AlbumPageMotion.duration {
            let offsets = AlbumPageMotion.offsets(transition.side,elapsed:CACurrentMediaTime()-transition.start,
                                                  width:container.bounds.width)
            let incoming = sample?(area.offsetBy(dx:-offsets.new,dy:0)) ?? []
            photos = transition.old.map { $0.shifted(offsets.old) } + incoming.map { $0.shifted(offsets.new) }
        } else {
            slide = nil
            photos = area.isNull ? [] : (sample?(area) ?? [])
        }
        let scene = Scene(fields:fields,photos:photos)
        guard last != scene else { idleFrames += 1; return }
        last = scene
        wake()
        guard !photos.isEmpty else {
            for lens in lenses { lens.display(nil) }
            return
        }
        busy = true
        let token = epoch
        queue.async { [weak self] in
            let images = autoreleasepool { fields.map { $0?.render(photos) } }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                guard token == self.epoch else { return }
                for (row,image) in zip(self.lenses,images) { row.display(image) }
            }
        }
    }
}
