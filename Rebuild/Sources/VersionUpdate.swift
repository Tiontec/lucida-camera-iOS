import UIKit
import CryptoKit
import UniformTypeIdentifiers

struct CameraRelease: Decodable {
    struct File: Decodable {
        let name: String
        let size: Int
        let digest: String?
        let browser_download_url: URL
    }
    let tag_name: String
    let body: String?
    let assets: [File]
    let draft: Bool
    let prerelease: Bool
    var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
    static func parts(_ version: String) throws -> [Int] {
        let fields = version.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3, fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isNumber } }),
              fields.compactMap({ Int($0) }).count == 3 else { throw PanoError.message("无法识别发布版本。") }
        return fields.compactMap { Int($0) }
    }
    func newer(than installed: String) throws -> Bool {
        guard !draft && !prerelease else { throw PanoError.message("该版本尚未正式发布。") }
        return try Self.parts(installed).lexicographicallyPrecedes(Self.parts(version))
    }
    static let official = URL(string:"https://api.github.com/repos/Tiontec/lucida-camera-iOS/releases/latest")!
    static let key = "lucida.update.domestic"
    static var mirror: String { UserDefaults.standard.string(forKey:key) ?? "" }
    static func validURL(_ s: String) -> URL? {
        guard let u = URL(string:s), u.scheme == "https", let host = u.host, !host.isEmpty,
              u.user == nil, u.password == nil else { return nil }
        return u
    }

    static func latest(_ endpoint: URL) async throws -> CameraRelease {
        var request = URLRequest(url:endpoint,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:25)
        request.setValue("application/json", forHTTPHeaderField:"Accept")
        request.setValue("Lucida-iOS/\(AppInfo.version)", forHTTPHeaderField:"User-Agent")
        let (data,response) = try await URLSession.shared.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.host == endpoint.host, data.count < 2048000 else {
            throw PanoError.message("更新源没有返回有效版本信息。请检查网络或稍后重试。")
        }
        return try JSONDecoder().decode(CameraRelease.self, from:data)
    }

    func package(from endpoint: URL) async throws -> URL {
        let filename = "LucidaRebuild-ios-\(version)-unsigned.ipa"
        guard let file = assets.first(where:{ $0.name == filename }),
              let digest = file.digest, digest.hasPrefix("sha256:"), digest.count == 71,
              file.size > 0, file.size < 1_000_000_000,
              let url = Self.validURL(file.browser_download_url.absoluteString) else {
            throw PanoError.message("此版本缺少对应的未签名 IPA 或校验值。")
        }
        if endpoint == Self.official {
            guard url.host == "github.com", url.path == "/Tiontec/lucida-camera-iOS/releases/download/\(tag_name)/\(filename)" else {
                throw PanoError.message("安装包来源与项目不符。")
            }
        } else if url.host != endpoint.host {
            throw PanoError.message("请让国内镜像的安装包和更新信息使用同一个域名。")
        }
        let (temp,response) = try await URLSession.shared.download(from:url)
        defer { try? FileManager.default.removeItem(at:temp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https",
              endpoint == Self.official || response.url?.host == endpoint.host else { throw PanoError.message("安装包下载失败。") }
        let data = try Data(contentsOf:temp, options:.mappedIfSafe)
        guard data.count == file.size, data.starts(with:[0x50,0x4b,3,4]),
              "sha256:" + SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined() == digest else {
            throw PanoError.message("安装包大小、格式或 SHA-256 校验失败，文件已丢弃。")
        }
        try Task.checkCancellation()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory, withIntermediateDirectories:true)
        let result = directory.appendingPathComponent(filename)
        try FileManager.default.moveItem(at:temp,to:result)
        return result
    }
}

extension SettingsPageViewController {
    func editUpdateSource() {
        let dialog = UIAlertController(title:"国内更新源",message:"填写可信的国内 HTTPS 镜像清单地址。镜像需同时提供版本说明、校验值和同域 IPA。清空后可使用官方 GitHub。",preferredStyle:.alert)
        dialog.addTextField { field in
            field.text = CameraRelease.mirror; field.placeholder = "https://域名/latest.json"
            field.autocapitalizationType = .none; field.keyboardType = .URL; field.autocorrectionType = .no
        }
        dialog.addAction(UIAlertAction(title:"取消",style:.cancel))
        dialog.addAction(UIAlertAction(title:"保存",style:.default) { [weak self, weak dialog] _ in
            let value = dialog?.textFields?.first?.text?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            guard value.isEmpty || CameraRelease.validURL(value) != nil else {
                self?.panoAlert("地址无效","请输入 HTTPS 地址。"); return
            }
            UserDefaults.standard.set(value,forKey:CameraRelease.key)
            self?.rebuild()
        })
        present(dialog,animated:true)
    }

    func checkCameraVersion() {
        if let mirror = CameraRelease.validURL(CameraRelease.mirror) { requestRelease(mirror); return }
        if Locale.current.regionCode == "CN" || TimeZone.current.identifier == "Asia/Shanghai" {
            let box = UIAlertController(title:"国内更新源尚未配置",message:"请选择国内镜像，或仅本次直接连接 GitHub。未选择前不会发送请求。",preferredStyle:.alert)
            box.addAction(UIAlertAction(title:"设置国内镜像",style:.default) { [weak self] _ in self?.editUpdateSource() })
            box.addAction(UIAlertAction(title:"本次使用 GitHub",style:.default) { [weak self] _ in self?.requestRelease(CameraRelease.official) })
            box.addAction(UIAlertAction(title:"取消",style:.cancel))
            present(box,animated:true)
        } else { requestRelease(CameraRelease.official) }
    }

    private func requestRelease(_ url: URL) {
        let wait = UIAlertController(title:"正在检查更新…",message:url.host,preferredStyle:.alert)
        present(wait,animated:true) {
            let task = Task {
                do {
                    let release = try await CameraRelease.latest(url)
                    let new = try release.newer(than:AppInfo.version)
                    try Task.checkCancellation()
                    wait.dismiss(animated:true) {
                        let title = (new ? "发现新版本 " : "已经是最新版本 · ") + release.version
                        let body = (release.body ?? "").split(separator:"\n").map(String.init)
                        let box = ReadingSheet()
                        box.heading = title
                        box.lines = body.isEmpty ? ["此版本未填写更新说明。"] : body
                        if new { box.update = { [weak self] in self?.downloadRelease(release,url) } }
                        self.present(box,animated:true)
                    }
                } catch {
                    if !Task.isCancelled { wait.dismiss(animated:true) { self.panoAlert("检查失败",error.localizedDescription) } }
                }
            }
            wait.addAction(UIAlertAction(title:"取消",style:.cancel) { _ in task.cancel() })
        }
    }

    private func downloadRelease(_ release: CameraRelease, _ endpoint: URL) {
        let wait = UIAlertController(title:"正在下载并校验 IPA…",message:"下载后会打开「文件」。保存完成后需自行签名安装。",preferredStyle:.alert)
        present(wait,animated:true) {
            let task = Task {
                do {
                    let url = try await release.package(from:endpoint)
                    wait.dismiss(animated:true) {
                        let picker = UIDocumentPickerViewController(forExporting:[url],asCopy:true)
                        self.present(picker,animated:true)
                    }
                } catch {
                    if !Task.isCancelled { wait.dismiss(animated:true) { self.panoAlert("下载失败",error.localizedDescription) } }
                }
            }
            wait.addAction(UIAlertAction(title:"取消",style:.cancel) { _ in task.cancel() })
        }
    }
}

/// Keep the actions stationary. Only visible paragraphs need cells during scrolling.
final class ReadingSheet: UIViewController, UITableViewDataSource {
    var heading = ""
    var lines: [String] = []
    var update: (() -> Void)?
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let titleLabel = UILabel()
        titleLabel.text = heading; titleLabel.font = .preferredFont(forTextStyle:.title2)
        titleLabel.numberOfLines = 0
        let list = UITableView(frame:.zero,style:.plain)
        list.separatorStyle = .none; list.estimatedRowHeight = 64
        list.rowHeight = UITableView.automaticDimension; list.dataSource = self
        let buttons = UIStackView()
        buttons.distribution = .fillEqually; buttons.spacing = 12
        let close = UIButton(configuration:.tinted(),primaryAction:UIAction(title:update == nil ? "知道了" : "稍后更新") { [weak self] _ in self?.dismiss(animated:true) })
        buttons.addArrangedSubview(close)
        if let go = update {
            buttons.addArrangedSubview(UIButton(configuration:.filled(),primaryAction:UIAction(title:"立即更新") { [weak self] _ in
                self?.dismiss(animated:true,completion:go)
            }))
        }
        let stack = UIStackView(arrangedSubviews:[titleLabel,list,buttons])
        stack.axis = .vertical; stack.spacing = 12
        view.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo:g.topAnchor,constant:24),
            stack.bottomAnchor.constraint(equalTo:g.bottomAnchor,constant:-14),
            stack.leadingAnchor.constraint(equalTo:g.leadingAnchor,constant:18),
            stack.trailingAnchor.constraint(equalTo:g.trailingAnchor,constant:-18),
            buttons.heightAnchor.constraint(greaterThanOrEqualToConstant:46)])
    }
    func tableView(_ tableView:UITableView,numberOfRowsInSection section:Int)->Int { lines.count }
    func tableView(_ tableView:UITableView,cellForRowAt indexPath:IndexPath)->UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier:"text") ?? UITableViewCell(style:.default,reuseIdentifier:"text")
        let line = lines[indexPath.row]
        var cfg = cell.defaultContentConfiguration()
        cfg.text = line.trimmingCharacters(in:CharacterSet(charactersIn:"# ")).replacingOccurrences(of:"**",with:"")
        cfg.textProperties.font = .preferredFont(forTextStyle:line.hasPrefix("#") ? .headline : .body)
        cfg.textProperties.numberOfLines = 0
        cfg.directionalLayoutMargins = NSDirectionalEdgeInsets(top:8,leading:0,bottom:8,trailing:0)
        cell.contentConfiguration = cfg; cell.selectionStyle = .none
        return cell
    }
}
