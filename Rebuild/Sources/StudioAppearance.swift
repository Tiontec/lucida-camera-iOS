import UIKit
import UniformTypeIdentifiers

extension Notification.Name {
    static let glassTuning = Notification.Name("lucida.glass.tuning")
}

enum GlassValues {
    static var clear: CGFloat { CGFloat(SettingsStore.int("glassClear")) / 100 }
    static var power: CGFloat { CGFloat(SettingsStore.int("glassPower")) / 100 }
    static var width: CGFloat { CGFloat(SettingsStore.int("glassWidth")) / 100 }
    static var custom: Bool { clear != 0.55 || power != 0.5 || width != 0.6 }
}

/// Transform controls, never the camera, its touch plane, or system pickers.
final class CameraWindow: UIWindow {
    private let fonts = NSMapTable<UILabel,UIFont>.weakToStrongObjects()
    private let scaled = NSHashTable<UIView>.weakObjects()
    private var queued = false
    override func layoutSubviews() { super.layoutSubviews(); scheduleScale() }
    override func sendEvent(_ event:UIEvent) {
        super.sendEvent(event)
        if event.allTouches?.first?.phase == .ended {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { [weak self] in self?.scheduleScale() }
        }
    }
    func scheduleScale() {
        guard !queued else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.queued = false
            let size = CGFloat(max(80,min(120,SettingsStore.int("uiScale"))))/100
            let text = CGFloat(max(80,min(135,SettingsStore.int("fontScale"))))/100
            guard text != 1 || size != 1 || self.fonts.count != 0 || self.scaled.count != 0 else { return }
            var root = self.rootViewController
            while let next = root?.presentedViewController { root = next }
            guard let root = root, Bundle(for:type(of:root)) == Bundle.main else { return }
            func resize(_ v:UIView) {
                if let l = v as? UILabel, let font = l.font {
                    let original = self.fonts.object(forKey:l) ?? font
                    if text == 1 { self.fonts.removeObject(forKey:l) } else { self.fonts.setObject(original,forKey:l) }
                    let point = original.pointSize * text
                    if abs(point-font.pointSize)>0.05 { l.font = original.withSize(point) }
                }
                if v is DualCircleButton || v is DualPillButton || v is GlassSwitch || v is GlassModeSlider || v is GlassSlider || v is GlassSegmented || v is AlbumNavBar || v is SettingsRowView || v is SettingsControlRow || v is UISegmentedControl {
                    let factor = (v is AlbumNavBar || v is SettingsControlRow || v is SettingsRowView) ? min(size,1.045) : size
                    if size != 1 || self.scaled.contains(v) {
                        let transform = CGAffineTransform(scaleX:factor,y:factor)
                        if v.transform != transform { v.transform = transform }
                        if size == 1 { self.scaled.remove(v) } else { self.scaled.add(v) }
                    }
                }
                if v is UIVisualEffectView { return }
                v.subviews.forEach(resize)
            }
            resize(root.view)
        }
    }
}

struct CameraSkin {
    let name: String
    var accent: UIColor?
    var background: UIColor?
    var card: UIColor?
    var ink: UIColor?
    var mascot: UIImage?
    var wallpaper: UIImage?
    var radius: CGFloat
    var opacity: CGFloat
    var right: Bool
    var size: CGFloat

    init(_ data:Data) throws {
        guard data.count < 6_000_000,
              let map = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              map["format"] as? String == "lucida-skin", [1,2].contains(map["version"] as? Int ?? 0) else {
            throw PanoError.message("请使用澄影 .lskin 1 或 2 格式（6 MB 以内）。")
        }
        name = String((map["name"] as? String ?? "我的皮肤").prefix(28))
        let colors = map["colors"] as? [String:String] ?? [:]
        func color(_ key:String) -> UIColor? {
            guard var hex = colors[key],hex.hasPrefix("#") else { return nil }
            hex.removeFirst()
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard [6,8].contains(hex.count),let number = UInt32(hex.prefix(6),radix:16) else { return nil }
            return UIColor(red:CGFloat(number>>16)/255,green:CGFloat((number>>8)&255)/255,blue:CGFloat(number&255)/255,alpha:1)
        }
        func raster(_ block:String) -> UIImage? {
            guard let row = map[block] as? [String:Any], let uri = row["image"] as? String,
                  uri.hasPrefix("data:image/"), let comma = uri.firstIndex(of:","),
                  let bytes = Data(base64Encoded:String(uri[uri.index(after:comma)...])),bytes.count <= 1_500_000,
                  let cg = PanoStore.decode(bytes,maxW:block == "mascot" ? 400 : 1600) else { return nil }
            return UIImage(cgImage:cg)
        }
        accent = color("accent"); background = color("background")
        card = color("card"); ink = color("cardText")
        mascot = raster("mascot"); wallpaper = raster("backdrop")
        let conf = map["card"] as? [String:Any]
        radius = CGFloat(min(44,max(8,conf?["radius"] as? Double ?? 18)))
        opacity = CGFloat(min(1,max(0.3,conf?["opacity"] as? Double ?? 0.92)))
        let role = map["mascot"] as? [String:Any]
        right = (role?["position"] as? String ?? "").hasSuffix("right")
        size = CGFloat(min(120,max(42,role?["size"] as? Double ?? 94)))
    }
}

enum SkinLibrary {
    static let folder = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Looks")
    static var current: String? {
        get { UserDefaults.standard.string(forKey:"selectedLook") }
        set { UserDefaults.standard.set(newValue,forKey:"selectedLook"); active = load() }
    }
    private static func load() -> CameraSkin? {
        guard let file = current,let data = try? Data(contentsOf:folder.appendingPathComponent(file)) else { return nil }
        return try? CameraSkin(data)
    }
    static var active = load()
    static func install(_ data:Data) throws {
        _ = try CameraSkin(data)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let file = UUID().uuidString+".lskin"
        try data.write(to:folder.appendingPathComponent(file),options:.atomic)
        current = file
    }
}
