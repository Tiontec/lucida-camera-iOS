import UIKit

/// 在软件裁切之前缩小后摄原帧。中心框标出最终成像区域，不是第二路相机。
final class DualZoomMiniView: UIView {
    private let image = UIImageView()
    private let box = UIView()
    private var crop: CGFloat = 1
    private var wanted = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = UIColor.white.withAlphaComponent(0.6).cgColor
        clipsToBounds = true
        image.contentMode = .scaleAspectFill
        addSubview(image)
        box.layer.borderWidth = 1.5
        box.layer.borderColor = UIColor(red: 1, green: 0.84, blue: 0.04, alpha: 1).cgColor
        box.layer.cornerRadius = 2
        addSubview(box)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        image.frame = bounds
        let w = max(5, bounds.width / crop), h = max(5, bounds.height / crop)
        box.frame = CGRect(x: (bounds.width - w)/2, y: (bounds.height - h)/2, width: w, height: h)
    }

    func update(zoom z: CGFloat, threshold: CGFloat) {
        wanted = z >= threshold - 0.001
        if !wanted { isHidden = true; image.image = nil }
    }

    func display(_ frame: CGImage, factor: CGFloat) {
        guard wanted else { return }
        image.image = UIImage(cgImage: frame)
        crop = max(1, factor)
        isHidden = false
        setNeedsLayout()
    }
}
