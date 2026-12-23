import UIKit
import PhotosUI
import Photos
import UniformTypeIdentifiers

/// Keep the HEIC primary image intact. Never pass the selected photo through UIImage encoding.
private enum AppleStyleSource {
    case photo(PHPickerResult)
    case file(URL)

    func read() async throws -> (Data, CGImage) {
        let bytes: Data
        switch self {
        case .file(let url):
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            bytes = try Self.readFile(url)
        case .photo(let result):
            if PhotoSaver.canRead, let id = result.assetIdentifier,
               let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject {
                // AlbumMedia requests .original for this action, even when the user edited the asset.
                let original = PHAssetResource.assetResources(for: asset).first { $0.type == .photo }
                if let type = original?.uniformTypeIdentifier, !["public.heic", "public.heif"].contains(type) {
                    throw PanoError.message("请选择相机原始 HEIC。JPEG、RAW 和视频不支持此功能。")
                }
                let media = try await AlbumMedia.load(.asset(asset), action: .apple)
                guard let data = media.data else { throw PanoError.message("无法读取原片，请检查 iCloud 下载状态。") }
                return (data, media.preview)
            }
            // A picker selection grants access to that item even without library-wide read permission.
            let provider = result.itemProvider
            let type = provider.registeredTypeIdentifiers.first { $0 == "public.heic" || $0 == "public.heif" }
            guard let identifier = type else {
                throw PanoError.message("选择器未提供原始 HEIC。请从「文件」选择原件，或在系统设置中允许澄影读取这张照片。")
            }
            bytes = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                _ = provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, _ in
                    guard let url = url else {
                        continuation.resume(throwing: PanoError.message("无法读取 HEIC，请确认原件已从 iCloud 下载。"))
                        return
                    }
                    // The provider removes its temporary file as soon as this callback returns.
                    continuation.resume(with: Result { try Self.readFile(url) })
                }
            }
        }
        try Task.checkCancellation()
        guard let preview = PanoStore.decode(bytes, maxW: 1200) else {
            throw PanoError.message("无法读取原图，请选择完整的相机 HEIC。")
        }
        return (bytes, preview)
    }

    private static func readFile(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: StyleBridge.byteLimit + 1), !data.isEmpty,
              data.count <= StyleBridge.byteLimit else {
            throw PanoError.message("请选择完整的相机 HEIC，大小不能超过 35 MB。")
        }
        return data
    }
}

final class AppleStylePanel: UIViewController, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
    private let preview = UIImageView()
    private let progress = UIActivityIndicatorView(style: .medium)
    private let status = UILabel()
    private let photos = UIButton(type: .system)
    private let files = UIButton(type: .system)
    private let save = UIButton(type: .system)
    private let exportFile = UIButton(type: .system)
    private weak var exporter: UIDocumentPickerViewController?
    private var work: Task<Void, Never>?
    private var output: URL?
    private var saved = false

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "苹果摄影风格"
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(close))
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .systemBackground
        view.tintColor = dualYellow
        let intro = UILabel()
        intro.text = "选择一张相机原始 HEIC（不超过 35 MB）。澄影在本机补充风格信息，另存副本，保留原片。实况只处理静帧。"
        intro.font = .preferredFont(forTextStyle: .body)
        status.font = .preferredFont(forTextStyle: .subheadline)
        status.textColor = .secondaryLabel
        for label in [intro, status] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        preview.contentMode = .scaleAspectFit
        preview.backgroundColor = .secondarySystemBackground
        preview.layer.cornerRadius = 14
        preview.clipsToBounds = true
        progress.hidesWhenStopped = true
        let buttons: [(UIButton, String, String, Selector)] = [
            (photos, "从照片选择", "photo", #selector(choosePhoto)),
            (files, "从文件选择", "folder", #selector(chooseFile)),
            (save, "另存到系统照片", "square.and.arrow.down", #selector(saveCopy)),
            (exportFile, "导出 HEIC 到文件", "doc", #selector(exportCopy))
        ]
        for (button, name, symbol, action) in buttons {
            var config: UIButton.Configuration = button === save ? .filled() : .tinted()
            config.title = name
            config.image = UIImage(systemName: symbol)
            config.imagePadding = 8
            config.cornerStyle = .capsule
            if button === save { config.baseForegroundColor = .black }
            button.configuration = config
            let touchHeight = button.heightAnchor.constraint(greaterThanOrEqualToConstant: 46)
            touchHeight.priority = .defaultHigh
            touchHeight.isActive = true
            button.addTarget(self, action: action, for: .touchUpInside)
        }
        let scroll = UIScrollView()
        let stack = UIStackView(arrangedSubviews: [intro, photos, files, preview, progress, status, save, exportFile])
        stack.axis = .vertical
        stack.spacing = 14
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        let height = preview.heightAnchor.constraint(equalToConstant: 180)
        height.priority = .defaultHigh
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: safe.topAnchor), scroll.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -18),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40), height
        ])
        update("不支持 JPEG、RAW 和视频。系统「照片」能否显示摄影风格取决于原件、系统和机型。")
    }

    private func update(_ text: String, busy: Bool = false) {
        status.text = text
        if busy { progress.startAnimating() } else { progress.stopAnimating() }
        photos.isEnabled = !busy
        files.isEnabled = !busy
        preview.isHidden = preview.image == nil
        save.isHidden = output == nil
        save.isEnabled = !busy && !saved
        exportFile.isHidden = output == nil
        exportFile.isEnabled = !busy
    }

    @objc private func choosePhoto() {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { [weak self] in
            if let result = results.first { self?.process(.photo(result)) }
        }
    }

    @objc private func chooseFile() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.heic, .heif], asCopy: false)
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        if controller === exporter {
            update("已将 HEIC 副本导出到「文件」。")
        } else {
            process(.file(url))
        }
    }

    private func process(_ source: AppleStyleSource) {
        if let old = output { try? FileManager.default.removeItem(at: old) }
        output = nil
        saved = false
        preview.image = nil
        update("正在读取原片…", busy: true)
        work = Task { [weak self] in
            do {
                let (bytes, image) = try await source.read()
                try Task.checkCancellation()
                self?.preview.image = UIImage(cgImage: image)
                self?.update("正在补充摄影风格…", busy: true)
                let file = try await StyleBridge().convert(bytes: bytes, preview: image)
                guard !Task.isCancelled, let self = self else {
                    try? FileManager.default.removeItem(at: file)
                    return
                }
                self.output = file
                self.update("HEIC 副本已生成，尚未保存。上方显示原片缩略图。")
            } catch {
                guard !Task.isCancelled else { return }
                self?.update("未保存。"+error.localizedDescription)
            }
        }
    }

    @objc private func saveCopy() {
        guard let file = output, !saved else { return }
        update("正在保存 HEIC 副本…", busy: true)
        navigationItem.rightBarButtonItem?.isEnabled = false
        work = Task {
            defer { navigationItem.rightBarButtonItem?.isEnabled = true }
            let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard access == .authorized || access == .limited else {
                update("没有添加照片的权限。请在「设置」里允许澄影添加照片，或将副本导出到「文件」。")
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, fileURL: file, options: nil)
                }
                saved = true
                AlbumCache.shared.invalidate()
                update("已另存 HEIC。请到系统「照片」打开新副本，点「编辑」查看风格。可用性取决于机型、系统和原件。")
            } catch {
                update("保存失败。"+error.localizedDescription+" 可重试或导出到「文件」。")
            }
        }
    }

    @objc private func exportCopy() {
        guard let file = output else { return }
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        exporter = picker
        picker.delegate = self
        present(picker, animated: true)
    }

    @objc private func close() {
        work?.cancel()
        dismiss(animated: true)
    }

    deinit {
        work?.cancel()
        if let file = output { try? FileManager.default.removeItem(at: file) }
    }
}
