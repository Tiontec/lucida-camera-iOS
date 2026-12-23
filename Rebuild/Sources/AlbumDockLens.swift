import UIKit

/// A permanent glass track below the buttons, or a temporary optical
/// surface above them. A resting selection has no visual effect view.
private final class AlbumGlassSurface: UIView {
    // Use a plain backing layer; UIImageView may reset contentsRect on layout.
    let photo = UIView()
    private let effect = UIVisualEffectView(effect:nil)
    private let tint = UIView()
    private let rim = GlassRim()

    override init(frame:CGRect) {
        super.init(frame:frame)
        clipsToBounds = true
        layer.cornerCurve = .continuous
        effect.clipsToBounds = true
        effect.layer.cornerCurve = .continuous
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        for item in [photo,effect,tint] {
            item.frame = bounds
            item.autoresizingMask = [.flexibleWidth,.flexibleHeight]
            addSubview(item)
        }
        layer.addSublayer(rim)
    }
    required init?(coder:NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let r = min(bounds.height,bounds.width)/2
        layer.cornerRadius = r
        effect.layer.cornerRadius = r
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rim.frame = bounds
        rim.update(radius:r)
        CATransaction.commit()
    }

    func configure(thumb:Bool,glass:Bool,native:Bool,liquid:Bool) {
        photo.layer.contents = nil
        effect.effect = nil
        backgroundColor = .clear
        tint.backgroundColor = .clear
        rim.isHidden = !liquid
        if liquid {
            #if compiler(>=6.2)
            if #available(iOS 26.0,*), native {
                let optics = UIGlassEffect(style:.clear)
                optics.isInteractive = false
                effect.effect = optics
            }
            #endif
            if !thumb {
                let dark = StudioProfile.current["玻璃色调"] == 2
                tint.backgroundColor = UIColor.black.withAlphaComponent(dark ? 0.43 : 0.26)
            }
        } else if !thumb {
            if glass { effect.effect = StudioProfile.current.material(liquid:false) }
            else { backgroundColor = UIColor(white:0.12,alpha:1) }
        }
        rim.opacity = thumb ? 1 : 0.78
    }
}

final class AlbumDockLens: UIView {
    private let track = AlbumGlassSurface()
    private let optics = AlbumGlassSurface()
    private var dragging = false
    private var liquid = false
    private var sampledHover:Int?
    private(set) var localOptics = false

    func install(on strip:UIStackView) {
        accessibilityElementsHidden = true
        isUserInteractionEnabled = false
        layer.cornerCurve = .continuous
        backgroundColor = UIColor.white.withAlphaComponent(0.15)
        layer.borderWidth = 0.7
        layer.borderColor = UIColor.white.withAlphaComponent(0.35).cgColor
        track.frame = strip.bounds
        track.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        strip.insertSubview(track,at:0)
        if let first = strip.arrangedSubviews.first { strip.insertSubview(self,belowSubview:first) }
        for button in strip.arrangedSubviews {
            button.layer.shadowColor = UIColor.black.cgColor
            button.layer.shadowRadius = 2
            button.layer.shadowOffset = CGSize(width:0,height:0.6)
            button.layer.shadowOpacity = 0.9
        }
        optics.isHidden = true
        strip.addSubview(optics)
        refreshMaterial()
    }

    func refreshMaterial() {
        releaseOptics()
        let glass = cameraGlassEnabled
        let native = dualUsesNativeGlass(glass)
        liquid = glass && dualGlassStyle == .liquid
        localOptics = liquid && !native
        let resting = AlbumDockOptics(liquid:liquid,touch:.idle)
        track.configure(thumb:false,glass:glass,native:native,liquid:resting.track)
        optics.configure(thumb:true,glass:glass,native:native,liquid:liquid)
    }

    func field(in view:UIView) -> AlbumDockField? {
        guard localOptics,let strip = superview,!strip.isHidden,!bounds.isEmpty,window != nil else { return nil }
        return AlbumDockField(rect:strip.convert(strip.bounds,to:view))
    }

    func display(_ image:UIImage?) {
        track.photo.layer.contents = localOptics ? image?.cgImage : nil
        // A late base refresh can update a live hold, but can never re-open it.
        if localOptics,!optics.isHidden,let strip = superview as? UIStackView {
            sample(in:strip)
        }
    }

    func start(in strip:UIStackView,touch:AlbumDockTouch) {
        guard touch.active,let first = strip.arrangedSubviews.first,first.bounds.width>0 else { return }
        let current = layer.presentation()?.position ?? center
        layer.removeAllAnimations()
        center = current
        dragging = true
        guard AlbumDockOptics(liquid:liquid,touch:touch).slider else { return }
        optics.frame = frame
        optics.isHidden = false
        strip.bringSubviewToFront(optics)
    }

    /// Classic optics use live track pixels and the real buttons, never a
    /// screenshot of the window or of a previous lens. The opaque crop replaces
    /// the underlying glyphs inside the capsule to avoid showing a second copy.
    private func sample(in strip:UIStackView) {
        guard dragging,!optics.isHidden,localOptics,!strip.bounds.isEmpty else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(2,strip.window?.screen.scale ?? 2)
        format.opaque = true
        track.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(size:strip.bounds.size,format:format).image { renderer in
            UIColor.black.setFill()
            renderer.fill(strip.bounds)
            let context = renderer.cgContext
            track.layer.render(in:context)
            UIColor.white.withAlphaComponent(0.16).setFill()
            renderer.fill(strip.bounds)
            for button in strip.arrangedSubviews {
                button.layoutIfNeeded()
                context.saveGState()
                context.translateBy(x:button.frame.minX,y:button.frame.minY)
                button.layer.render(in:context)
                context.restoreGState()
            }
        }
        optics.photo.layer.contents = image.cgImage
        positionSample(in:strip)
    }

    private func positionSample(in strip:UIStackView) {
        guard !strip.bounds.isEmpty else { return }
        // Reuse the strip while the finger moves. Only the crop changes.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        optics.photo.layer.contentsRect = AlbumDockOptics.sampleRect(frame,in:strip.bounds,magnification:1.10)
        CATransaction.commit()
    }

    func follow(_ x:CGFloat,in strip:UIStackView,hover:Int) {
        guard dragging,let first=strip.arrangedSubviews.first,let last=strip.arrangedSubviews.last else { return }
        center.x = AlbumDockMotion.clamped(x,first:first.center.x,last:last.center.x)
        guard !optics.isHidden else { return }
        optics.frame = frame
        if localOptics {
            if sampledHover != hover { sampledHover = hover; sample(in:strip) }
            else { positionSample(in:strip) }
        }
    }

    private func releaseOptics() {
        dragging = false
        optics.isHidden = true
        optics.layer.removeAllAnimations()
        optics.photo.layer.removeAllAnimations()
        optics.photo.layer.contents = nil
        optics.photo.layer.contentsRect = CGRect(x:0,y:0,width:1,height:1)
        sampledHover = nil
    }

    func land(in strip:UIStackView,at index:Int,animated:Bool,release:Bool = false) {
        // Clear the temporary surface before any return, even during a resize.
        // Neither the track nor its latest refracted photos are touched here.
        if release { releaseOptics() }
        guard !dragging,strip.arrangedSubviews.indices.contains(index) else { return }
        let target = strip.arrangedSubviews[index].frame
        guard target.width>0,target.height>0 else { return }
        if !release && frame == target { return }
        let duration = AlbumDockMotion.duration(from:layer.presentation()?.position.x ?? center.x,
            to:target.midX,slot:target.width,reduced:!animated || frame.isEmpty || strip.isHidden || StudioProfile.current.reduced)
        let move = {
            self.frame = target
            self.layer.cornerRadius = min(target.width,target.height)/2
        }
        if duration>0 {
            UIView.animate(withDuration:duration,delay:0,options:[.curveEaseOut,.beginFromCurrentState,.allowUserInteraction],animations:move)
        } else { layer.removeAllAnimations(); move() }
    }
}
