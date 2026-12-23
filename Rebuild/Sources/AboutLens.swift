import UIKit

/// The scale belongs to the artwork, not to the camera. Animate once on entry
/// and on demand, leaving the icon and all text at their natural size.
final class AboutLens: UIControl {
    private let ticks = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let halo = CAGradientLayer()
    private let logo = UIImageView(image:UIImage(named:"AboutLogo"))

    init() {
        super.init(frame:.zero)
        isAccessibilityElement = true
        accessibilityLabel = "澄影镜头"
        accessibilityTraits = .button
        accessibilityHint = "重播对焦动画"
        let accent = PanelPalette.isLight ? UIColor.systemOrange : dualYellow
        halo.type = .radial
        halo.startPoint = CGPoint(x:0.5,y:0.5)
        halo.endPoint = CGPoint(x:1,y:1)
        halo.colors = [accent.withAlphaComponent(0.35).cgColor,accent.withAlphaComponent(0).cgColor]
        layer.addSublayer(halo)
        for shape in [ticks,arc] {
            shape.fillColor = nil
            shape.lineWidth = 1.5
            shape.lineCap = .round
            layer.addSublayer(shape)
        }
        ticks.strokeColor = PanelPalette.text.withAlphaComponent(0.36).cgColor
        arc.strokeColor = accent.cgColor
        arc.lineWidth = 3
        logo.layer.cornerRadius = 18
        logo.layer.cornerCurve = .continuous
        logo.clipsToBounds = true
        logo.contentMode = .scaleAspectFill
        addSubview(logo)
        widthAnchor.constraint(equalToConstant:156).isActive = true
        heightAnchor.constraint(equalToConstant:156).isActive = true
        addTarget(self,action:#selector(replay),for:.touchUpInside)
    }

    required init?(coder:NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.frame = bounds
        let mid = CGPoint(x:bounds.midX,y:bounds.midY)
        logo.bounds = CGRect(x:0,y:0,width:78,height:78)
        logo.center = mid
        ticks.bounds = bounds
        ticks.position = mid
        arc.bounds = bounds
        arc.position = mid
        let path = UIBezierPath()
        for i in 0..<60 {
            let a = CGFloat(i) * .pi/30
            let length: CGFloat = i % 5 == 0 ? 8 : 3
            path.move(to:CGPoint(x:mid.x+61*cos(a),y:mid.y+61*sin(a)))
            path.addLine(to:CGPoint(x:mid.x+(61+length)*cos(a),y:mid.y+(61+length)*sin(a)))
        }
        ticks.path = path.cgPath
        let arcs = UIBezierPath()
        for i in 0..<3 {
            let a = CGFloat(i)*2 * .pi/3 - .pi/2
            arcs.append(UIBezierPath(arcCenter:mid,radius:56,startAngle:a,endAngle:a+0.94,clockwise:true))
        }
        arc.path = arcs.cgPath
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { replay() }
        else { [ticks,arc,halo].forEach { $0.removeAllAnimations() } }
    }

    @objc private func replay() {
        guard !StudioProfile.current.reduced else { return }
        let spin = CABasicAnimation(keyPath:"transform.rotation.z")
        spin.fromValue = -Double.pi * 2 / 3
        spin.toValue = 0
        spin.duration = 1.45
        spin.timingFunction = CAMediaTimingFunction(controlPoints:0.17,0.76,0.19,1)
        arc.add(spin,forKey:"iris")
        spin.fromValue = Double.pi / 3
        ticks.add(spin,forKey:"dial")
        let focus = CAKeyframeAnimation(keyPath:"transform.scale")
        focus.values = [0.75,1.12,1.0]
        focus.duration = 1.05
        focus.calculationMode = .cubic
        halo.add(focus,forKey:"focus")
    }
}
