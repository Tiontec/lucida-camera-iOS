import UIKit
import AVFoundation
import ImageIO
import MapKit
import CoreLocation

/// 在 AlbumMedia.load 的后台任务里汇总。面板只持有显示值，避免重复解析或持有原件。
struct AlbumInfoFacts {
    var name = "", date: Date?, location: CLLocation?, isLive = false
    var caption = "", make = "", model = "", lens = "", format = ""
    var width = 0, height = 0, bytes = 0
    var strip: [String] = []
    var details: [String] = []

    mutating func readPhoto(_ src: CGImageSource, props: [CFString: Any]) {
        if let uti = CGImageSourceGetType(src) {
            let type = uti as String
            if type.contains("jpeg") { format = "JPEG" }
            else if type.contains("hei") { format = "HEIF" }
            else if type.contains("png") { format = "PNG" }
            else if type.contains("raw") { format = "RAW" }
        }
        width = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        height = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        if (5...8).contains(props[kCGImagePropertyOrientation] as? Int ?? 1) { (width, height) = (height, width) }
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        make = tiff?[kCGImagePropertyTIFFMake] as? String ?? ""
        model = tiff?[kCGImagePropertyTIFFModel] as? String ?? ""
        caption = tiff?[kCGImagePropertyTIFFImageDescription] as? String ?? ""
        lens = exif?[kCGImagePropertyExifLensModel] as? String ?? ""
        if let iso = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first { strip.append("ISO \(iso.intValue)") }
        if let mm = exif?[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber { strip.append("\(mm.intValue) mm") }
        if let ev = exif?[kCGImagePropertyExifExposureBiasValue] as? NSNumber {
            strip.append(abs(ev.doubleValue) < 0.05 ? "0 ev" : String(format: "%+.1f ev", ev.doubleValue))
        }
        if let f = exif?[kCGImagePropertyExifFNumber] as? NSNumber { strip.append(String(format: "ƒ%.1f", f.doubleValue)) }
        if let t = exif?[kCGImagePropertyExifExposureTime] as? NSNumber, t.doubleValue > 0 {
            strip.append(t.doubleValue < 1 ? String(format: "1/%.0f s", 1 / t.doubleValue) : String(format: "%.1f s", t.doubleValue))
        }
    }

    mutating func readVideo(_ asset: AVAsset, track: AVAssetTrack) {
        format = "视频"
        let rect = CGRect(origin: .zero, size: track.naturalSize).applying(track.preferredTransform)
        width = Int(exactly: rect.width.rounded()) ?? 0
        height = Int(exactly: rect.height.rounded()) ?? 0
        if let first = track.formatDescriptions.first, CFGetTypeID(first as CFTypeRef) == CMFormatDescriptionGetTypeID() {
            let kind = CMFormatDescriptionGetMediaSubType(first as! CMFormatDescription)
            if kind == kCMVideoCodecType_H264 { format = "H.264" }
            if kind == kCMVideoCodecType_HEVC { format = "HEVC" }
        }
        let tags = asset.metadata(forFormat: .quickTimeMetadata) + track.metadata(forFormat: .quickTimeMetadata)
        func tag(_ id: AVMetadataIdentifier?) -> AVMetadataItem? {
            guard let id = id else { return nil }
            return tags.first { $0.identifier == id }
        }
        make = tag(.quickTimeMetadataMake)?.stringValue ?? ""
        model = tag(.quickTimeMetadataModel)?.stringValue ?? ""
        caption = tag(.quickTimeMetadataDescription)?.stringValue ?? ""
        lens = tag(CaptureOrigin.lensModelID)?.stringValue ?? ""
        if let mm = tag(CaptureOrigin.focalLengthID)?.numberValue?.intValue, mm > 0 {
            strip.append("≈ \(mm) mm")
        }
        if track.nominalFrameRate.isFinite, track.nominalFrameRate > 0 {
            strip.append(String(format: "%.2f FPS", track.nominalFrameRate))
        }
        if let seconds = Int(exactly: asset.duration.seconds.rounded()), seconds >= 0 {
            strip.append(String(format: "%02lld:%02lld", Int64(seconds / 60), Int64(seconds % 60)))
        }
    }
}

/// 相册「关于」：按系统「照片」信息面板的版式分卡片显示。
/// 上面几张卡片直接读原件的元数据，读不到的就如实写「无」；澄影拍摄记录和文件信息放在最后。
final class AlbumInfoSheet: UIViewController {
    private let facts: AlbumInfoFacts
    private let stack = UIStackView()
    private let geocoder = CLGeocoder()

    init(_ facts: AlbumInfoFacts) {
        self.facts = facts
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black
        if let sheet = sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        let done = UIButton(type: .system)
        done.setTitle("完成", for: .normal)
        done.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        done.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        stack.axis = .vertical; stack.spacing = 12
        for v in [done, scroll, stack] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(scroll); view.addSubview(done); scroll.addSubview(stack)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            done.topAnchor.constraint(equalTo: g.topAnchor, constant: 10),
            done.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -20),
            done.heightAnchor.constraint(equalToConstant: 44),
            done.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            scroll.topAnchor.constraint(equalTo: done.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: g.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: g.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -32),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
        ])
        build()
    }

    // MARK: - 内容

    private func build() {
        if !facts.caption.isEmpty { stack.addArrangedSubview(card([label(facts.caption, 17)])) }

        var rows: [UIView] = []
        if let date = facts.date {
            let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "yyyy年M月d日 EEEE ah:mm"
            rows.append(label(f.string(from: date), 17, .medium))
        }
        rows.append(label((facts.name as NSString).deletingPathExtension, 15, .regular, .secondaryLabel))
        rows.append(line())
        let camera = [facts.make, facts.model].filter { !$0.isEmpty }.joined(separator: " ")
        var head: [UIView] = [label(camera.isEmpty ? "无相机信息" : camera, 17), UIView(), badge(facts.format)]
        if facts.isLive { head.append(badge("实况")) }
        rows.append(row(head))
        rows.append(line())
        rows.append(label(facts.lens.isEmpty ? "无镜头信息" : facts.lens, 16, .regular, .secondaryLabel))
        var size: [String] = []
        if facts.width > 0, facts.height > 0 {
            let megapixels = Double(facts.width) * Double(facts.height) / 1_000_000
            size.append(String(format: megapixels < 1 ? "%.2f MP" : "%.0f MP", megapixels))
            size.append("\(facts.width) × \(facts.height)")
        }
        if facts.bytes > 0 { size.append(ByteCountFormatter.string(fromByteCount: Int64(facts.bytes), countStyle: .file)) }
        if !size.isEmpty { rows.append(label(size.joined(separator: " • "), 16, .regular, .secondaryLabel)) }
        if !facts.strip.isEmpty {
            rows.append(line())
            let cells = facts.strip.map { text -> UIView in
                let l = self.label(text, 14, .regular, .secondaryLabel, lines: 1)
                l.textAlignment = .center; l.adjustsFontSizeToFitWidth = true; l.minimumScaleFactor = 0.7
                return l
            }
            let strip = row(cells); strip.distribution = .fillEqually
            rows.append(strip)
        }
        stack.addArrangedSubview(card(rows))

        if let place = facts.location, CLLocationCoordinate2DIsValid(place.coordinate) { stack.addArrangedSubview(mapCard(place)) }

        // 澄影拍摄记录、调色参数、文件信息：沿用原来整理好的内容，一项不少
        if !facts.details.isEmpty {
            var more: [UIView] = []
            for text in facts.details {
                if text.hasPrefix("## ") {
                    more.append(label(String(text.dropFirst(3)), 16, .semibold))
                } else if let cut = text.range(of: "  ") {
                    let key = label(String(text[..<cut.lowerBound]), 14, .regular, .secondaryLabel)
                    key.widthAnchor.constraint(equalToConstant: 76).isActive = true
                    let value = label(String(text[cut.upperBound...]).trimmingCharacters(in: .whitespaces), 14)
                    let pair = row([key, value]); pair.alignment = .top
                    more.append(pair)
                } else if !text.isEmpty {
                    more.append(label(text, 14))
                }
            }
            stack.addArrangedSubview(card(more))
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        geocoder.cancelGeocode()
    }

    // MARK: - 地图

    private func mapCard(_ place: CLLocation) -> UIView {
        let box = UIView()
        box.backgroundColor = UIColor(white: 0.11, alpha: 1)
        box.layer.cornerRadius = 26; box.layer.cornerCurve = .continuous; box.clipsToBounds = true
        let map = MKMapView()
        map.isUserInteractionEnabled = false
        map.setRegion(MKCoordinateRegion(center: place.coordinate, latitudinalMeters: 900, longitudinalMeters: 900), animated: false)
        let pin = MKPointAnnotation(); pin.coordinate = place.coordinate
        map.addAnnotation(pin)
        let address = label(String(format: "%.4f°, %.4f°", place.coordinate.latitude, place.coordinate.longitude), 16, .regular, .systemBlue)
        for v in [map, address] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(v) }
        NSLayoutConstraint.activate([
            map.topAnchor.constraint(equalTo: box.topAnchor), map.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            map.trailingAnchor.constraint(equalTo: box.trailingAnchor), map.heightAnchor.constraint(equalToConstant: 190),
            address.topAnchor.constraint(equalTo: map.bottomAnchor, constant: 14),
            address.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 16),
            address.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -16),
            address.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -14)
        ])
        geocoder.reverseGeocodeLocation(place) { [weak address] marks, _ in
            guard let m = marks?.first else { return }
            let parts = [m.administrativeArea, m.locality, m.subLocality, m.name].compactMap { $0 }
            if !parts.isEmpty { address?.text = parts.joined() + "  ›" }
        }
        box.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openMap(_:))))
        box.isAccessibilityElement = true
        box.accessibilityTraits = .button
        box.accessibilityLabel = "在地图中查看拍摄位置"
        return box
    }

    @objc private func openMap(_ tap: UITapGestureRecognizer) {
        guard let place = facts.location, CLLocationCoordinate2DIsValid(place.coordinate) else { return }
        MKMapItem(placemark: MKPlacemark(coordinate: place.coordinate)).openInMaps(launchOptions: nil)
    }

    // MARK: - 小部件

    private func label(_ text: String, _ size: CGFloat, _ weight: UIFont.Weight = .regular,
                       _ color: UIColor = .label, lines: Int = 0) -> UILabel {
        let l = UILabel()
        l.text = text; l.textColor = color; l.numberOfLines = lines
        l.font = .systemFont(ofSize: size, weight: weight)
        return l
    }

    private func badge(_ text: String) -> UIView {
        let l = label("  " + text + "  ", 13, .medium, .secondaryLabel, lines: 1)
        l.backgroundColor = UIColor(white: 1, alpha: 0.09)
        l.layer.cornerRadius = 12; l.clipsToBounds = true
        l.heightAnchor.constraint(equalToConstant: 24).isActive = true
        l.setContentCompressionResistancePriority(UILayoutPriority(751), for: .horizontal)
        return l
    }

    private func line() -> UIView {
        let v = UIView()
        v.backgroundColor = UIColor(white: 1, alpha: 0.14)
        v.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        return v
    }

    private func row(_ views: [UIView]) -> UIStackView {
        let s = UIStackView(arrangedSubviews: views)
        s.axis = .horizontal; s.spacing = 8; s.alignment = .center
        return s
    }

    private func card(_ views: [UIView]) -> UIView {
        let s = UIStackView(arrangedSubviews: views)
        s.axis = .vertical; s.spacing = 9
        s.isLayoutMarginsRelativeArrangement = true
        s.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
        let box = UIView()
        box.backgroundColor = UIColor(white: 0.11, alpha: 1)
        box.layer.cornerRadius = 26; box.layer.cornerCurve = .continuous
        s.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(s)
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: box.topAnchor), s.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            s.leadingAnchor.constraint(equalTo: box.leadingAnchor), s.trailingAnchor.constraint(equalTo: box.trailingAnchor)
        ])
        return box
    }
}
