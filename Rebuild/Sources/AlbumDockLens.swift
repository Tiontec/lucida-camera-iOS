import UIKit

/// The clear track and the moving thumb have separate surfaces. Neither ever
/// contains an icon or a label, even during a hold, scrub or settling animation.
private final class AlbumGlassSurface: UIView {
    let photo = UIImageView()
    private let effect = UIVisualEffectView(effect:nil)
    private let tint = UIView()
    private let rim = GlassRim()
    private var isThumb = false
    private var liquid = false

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

    func configure(thumb:Bool,glass:Bool,native:Bool) {
        isThumb = thumb
        liquid = glass && dualGlassStyle == .liquid
        photo.image = nil
        effect.effect = nil
        backgroundColor = .clear
        rim.isHidden = !liquid
        if liquid {
            #if compiler(>=6.2)
            if #available(iOS 26.0,*), native {
                let optics = UIGlassEffect(style:.clear)
                optics.isInteractive = false
                effect.effect = optics
            }
            #endif
        } else if !thumb {
            if glass { effect.effect = StudioProfile.current.material(liquid:false) }
            else { backgroundColor = UIColor(white:0.12,alpha:1) }
        }
        emphasize(false)
    }

    func emphasize(_ active:Bool) {
        let pressed = liquid && active
        if isThumb {
            tint.backgroundColor = UIColor.white.withAlphaComponent(pressed ? 0.24 : 0.15)
            layer.borderWidth = pressed ? 1.35 : 0.7
            layer.borderColor = UIColor.white.withAlphaComponent(pressed ? 0.78 : 0.35).cgColor
        } else {
            let dark = StudioProfile.current["玻璃色调"] == 2
            tint.backgroundColor = liquid ? UIColor.black.withAlphaComponent(dark ? 0.43 : 0.26) : .clear
        }
        rim.opacity = pressed ? 1 : 0.78
        transform = pressed && !StudioProfile.current.reduced ? CGAffineTransform(scaleX:1.055,y:1.075) : .identity
    }
}

final class AlbumDockLens: UIView {
    private let track = AlbumGlassSurface()
    private let thumb = AlbumGlassSurface()
    private var dragging = false
    private(set) var localOptics = false

    func install(on strip:UIStackView) {
        accessibilityElementsHidden = true
        isUserInteractionEnabled = false
        track.frame = strip.bounds
        track.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        strip.insertSubview(track,at:0)
        thumb.frame = bounds
        thumb.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        addSubview(thumb)
        if let first = strip.arrangedSubviews.first { strip.insertSubview(self,belowSubview:first) }
        for button in strip.arrangedSubviews {
            button.layer.shadowColor = UIColor.black.cgColor
            button.layer.shadowRadius = 2
            button.layer.shadowOffset = CGSize(width:0,height:0.6)
            button.layer.shadowOpacity = 0.9
        }
        refreshMaterial()
    }

    func refreshMaterial() {
        let glass = cameraGlassEnabled
        let native = dualUsesNativeGlass(glass)
        localOptics = glass && dualGlassStyle == .liquid && !native
        track.configure(thumb:false,glass:glass,native:native)
        thumb.configure(thumb:true,glass:glass,native:native)
    }

    /// The classic path refracts the backdrop at both capsule boundaries,
    /// before drawing the tint and the sharp original labels over it.
    func field(in view:UIView) -> AlbumDockField? {
        guard localOptics,let strip = superview,!strip.isHidden,!bounds.isEmpty,window != nil else { return nil }
        let x = layer.presentation()?.position.x ?? center.x
        return AlbumDockField(rect:strip.convert(strip.bounds,to:view),
                              slider:CGRect(x:x-bounds.width/2,y:center.y-bounds.height/2,width:bounds.width,height:bounds.height),
                              active:dragging)
    }

    func display(_ image:UIImage?) { track.photo.image = localOptics ? image : nil }

    func start(in strip:UIStackView) {
        guard let first = strip.arrangedSubviews.first,first.bounds.width>0 else { return }
        let current = layer.presentation()?.position ?? center
        layer.removeAllAnimations()
        center = current
        dragging = true
        thumb.emphasize(true)
    }

    func follow(_ x:CGFloat,in strip:UIStackView) {
        guard dragging,let first=strip.arrangedSubviews.first,let last=strip.arrangedSubviews.last else { return }
        center.x = AlbumDockMotion.clamped(x,first:first.center.x,last:last.center.x)
    }

    func land(in strip:UIStackView,at index:Int,animated:Bool,release:Bool = false) {
        if release {
            dragging = false
            thumb.emphasize(false)
        }
        guard !dragging,strip.arrangedSubviews.indices.contains(index) else { return }
        let target = strip.arrangedSubviews[index].frame
        guard target.width>0,target.height>0 else { return }
        if !release && frame == target { return }
        let duration = AlbumDockMotion.duration(from:layer.presentation()?.position.x ?? center.x,
            to:target.midX,slot:target.width,reduced:!animated || frame.isEmpty || strip.isHidden || StudioProfile.current.reduced)
        let move = { self.frame = target }
        if duration>0 {
            UIView.animate(withDuration:duration,delay:0,options:[.curveEaseOut,.beginFromCurrentState,.allowUserInteraction],animations:move)
        } else { layer.removeAllAnimations(); move() }
    }
}
