import UIKit

/// Keep the selection highlight behind the buttons. Only the temporary
/// optical layer can cover glyphs. It never receives touches or accessibility focus.
final class AlbumDockLens: UIView {
    private let sample = UIImageView()
    private var localOptics = false
    private var dragging = false
    private let opticalLayer = UIView()

    func install(on strip:UIStackView, isPeriod:Bool) {
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.7
        layer.borderColor = UIColor.white.withAlphaComponent(0.32).cgColor
        let glass = cameraGlassEnabled
        let native = dualUsesNativeGlass(glass)
        let base = UIVisualEffectView(effect:glass ? StudioProfile.current.material(liquid:false) : nil)
        base.isUserInteractionEnabled = false
        base.clipsToBounds = true
        base.frame = strip.bounds
        base.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        base.layer.cornerRadius = isPeriod ? 20:32
        if !glass { base.backgroundColor = UIColor(white:0.12,alpha:0.98) }
        strip.insertSubview(base,at:0)
        backgroundColor = UIColor.white.withAlphaComponent(isPeriod ? 0.20:0.14)
        if let first = strip.arrangedSubviews.first { strip.insertSubview(self,belowSubview:first) }
        opticalLayer.isHidden = true
        opticalLayer.isUserInteractionEnabled = false
        opticalLayer.accessibilityElementsHidden = true
        opticalLayer.clipsToBounds = true
        opticalLayer.layer.cornerCurve = .continuous
        localOptics = glass && dualGlassStyle == .liquid && !native
        #if compiler(>=6.2)
        if #available(iOS 26.0,*), native {
            // A clear layer above the symbols lets the system bend their
            // outlines and the moving library together without a second blur.
            let effect = UIGlassEffect(style:.clear)
            effect.isInteractive = false
            let optics = UIVisualEffectView(effect:effect)
            optics.frame = opticalLayer.bounds
            optics.autoresizingMask = [.flexibleWidth,.flexibleHeight]
            opticalLayer.addSubview(optics)
        }
        #endif
        if localOptics { opticalLayer.addSubview(sample) }
        strip.addSubview(opticalLayer)
    }

    func start(in strip:UIStackView, page:UIView?) {
        guard let first = strip.arrangedSubviews.first,first.bounds.width>0 else { return }
        let current = layer.presentation()?.position ?? center
        layer.removeAllAnimations()
        center = current
        dragging = true
        guard cameraGlassEnabled,dualGlassStyle == .liquid else { return }
        opticalLayer.frame = frame
        opticalLayer.layer.cornerRadius = min(bounds.width,bounds.height)/2
        opticalLayer.isHidden = false
        guard localOptics,let page = page,page.window != nil else { return }
        // Older systems only: one narrow, in-memory sample per gesture. Never
        // capture the entire window, a previous lens, or a camera preview.
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(2,strip.window?.screen.scale ?? 2)
        format.opaque = true
        let rect = strip.convert(strip.bounds,to:page)
        let target = CGRect(origin:CGPoint(x:page.bounds.minX-rect.minX,y:page.bounds.minY-rect.minY),
                            size:page.bounds.size)
        let image = UIGraphicsImageRenderer(size:strip.bounds.size,format:format).image { renderer in
            UIColor.black.setFill()
            renderer.fill(strip.bounds)
            _ = page.drawHierarchy(in:target,afterScreenUpdates:false)
            UIColor.black.withAlphaComponent(0.44).setFill()
            renderer.fill(strip.bounds)
            for button in strip.arrangedSubviews {
                let c = renderer.cgContext
                c.saveGState()
                c.translateBy(x:button.frame.minX,y:button.frame.minY)
                button.layer.render(in:c)
                c.restoreGState()
            }
        }
        sample.layer.removeAllAnimations()
        sample.image = image
        sample.alpha = 0.96
        sample.bounds = strip.bounds
        sample.transform = CGAffineTransform(scaleX:1.09,y:1.09)
        updateSample(in:strip)
    }

    private func updateSample(in strip:UIStackView) {
        guard sample.image != nil else { return }
        sample.center = CGPoint(x:bounds.midX+(strip.bounds.midX-center.x)*1.09,
                                y:bounds.midY+(strip.bounds.midY-center.y)*1.09)
    }

    func follow(_ x:CGFloat,in strip:UIStackView) {
        guard dragging,let first=strip.arrangedSubviews.first,let last=strip.arrangedSubviews.last else { return }
        center.x = AlbumDockMotion.clamped(x,first:first.center.x,last:last.center.x)
        opticalLayer.center = center
        updateSample(in:strip)
    }

    func land(in strip:UIStackView,at index:Int,animated:Bool,release:Bool = false) {
        if release {
            // Hide before any early return or settling animation. Clear the
            // legacy sample immediately, even if the next gesture starts now.
            dragging = false
            opticalLayer.isHidden = true
            sample.layer.removeAllAnimations()
            sample.image = nil
        }
        guard !dragging,strip.arrangedSubviews.indices.contains(index) else { return }
        let target = strip.arrangedSubviews[index].frame
        guard target.width>0,target.height>0 else { return }
        if !release && frame == target { return }
        let duration = AlbumDockMotion.duration(from:layer.presentation()?.position.x ?? center.x,
            to:target.midX,slot:target.width,reduced:!animated || frame.isEmpty || strip.isHidden || StudioProfile.current.reduced)
        let move = {
            self.frame = target
            self.layer.cornerRadius = min(target.width,target.height)*0.5
        }
        if duration>0 {
            UIView.animate(withDuration:duration,delay:0,options:[.curveEaseOut,.beginFromCurrentState,.allowUserInteraction],animations:move)
        } else { layer.removeAllAnimations(); move() }
    }
}
