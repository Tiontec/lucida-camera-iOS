import SwiftUI
import UIKit

var cameraGlassEnabled: Bool {
    DualSettings.shared.glass && dualPanelTheme == .glass && !UIAccessibility.isReduceTransparencyEnabled
}

extension UIView {
    /// 自有控件共用同一份面板外观设置，保留原来的内容、手势和命中区。
    func cameraSurface(_ radius: CGFloat, flat: UIColor = UIColor(white: 0.12, alpha: 0.96)) {
        let base = (subviews.first { $0.tag == 297403 } as? DualBackdrop) ?? DualBackdrop(radius:radius)
        base.tag = 297403
        base.frame = bounds
        base.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        base.apply(glass: cameraGlassEnabled, flat: flat, interactive: self is UIControl)
        backgroundColor = .clear
        // UIButton 的图标视图是布局时才补进来的，可能落在玻璃底下面（专业模式返回键、相册键变成空圆）
        if self is UIButton { base.layer.zPosition = -1 }
        insertSubview(base, at: 0)
    }
}

struct PanelMaterial: UIViewRepresentable {
    func makeUIView(context: Context) -> DualBackdrop { DualBackdrop(radius: 22) }
    func updateUIView(_ base: DualBackdrop, context: Context) {
        base.apply(glass:cameraGlassEnabled,flat:UIColor(white:0.1,alpha:1))
    }
}

extension View {
    @ViewBuilder func cameraForm() -> some View {
        if #available(iOS 16.0, *), cameraGlassEnabled {
            self.scrollContentBackground(.hidden).background(PanelMaterial())
        } else { self }
    }
}

func sliderReset(_ slider: UISlider, name: String, initial: Float) -> UIButton {
    let button = UIButton(type: .system)
    button.setImage(UIImage(systemName:"arrow.counterclockwise"), for:.normal)
    button.accessibilityLabel = "重置" + name
    button.widthAnchor.constraint(equalToConstant:34).isActive = true
    button.addAction(UIAction { [weak slider] _ in
        guard let slider = slider, slider.isEnabled else { return }
        slider.sendActions(for:.touchDown)
        slider.value = initial
        slider.sendActions(for:.valueChanged)
        slider.sendActions(for:.touchUpInside)
    }, for:.touchUpInside)
    return button
}
