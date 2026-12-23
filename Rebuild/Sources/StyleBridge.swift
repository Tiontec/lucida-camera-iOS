import WebKit
import UIKit
import ImageIO

/// Only the bundled HEIF modules execute. No network, photo URLs or user script.
final class StyleBridge: NSObject, WKNavigationDelegate {
    static let byteLimit = 35_000_000
    private let web: WKWebView
    private var ready: CheckedContinuation<Void,Error>?
    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        web = WKWebView(frame:.zero,configuration:cfg)
        super.init(); web.navigationDelegate = self
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ready?.resume(); ready = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        ready?.resume(throwing:error); ready = nil
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        ready?.resume(throwing:error); ready = nil
    }
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {
        ready?.resume(throwing:PanoError.message("系统内存不足，请稍后重试。")); ready = nil
    }
    @MainActor func convert(_ media: AlbumMedia) async throws -> URL {
        guard let bytes = media.data else { throw PanoError.message("请选择原始 HEIC 照片。") }
        return try await convert(bytes: bytes, preview: media.preview)
    }
    @MainActor func convert(bytes: Data, preview: CGImage) async throws -> URL {
        try Task.checkCancellation()
        guard !bytes.isEmpty, bytes.count <= Self.byteLimit,
              let src = CGImageSourceCreateWithData(bytes as CFData,nil),
              let type = CGImageSourceGetType(src), (type as String).hasPrefix("public.hei"),
              let url = Bundle.main.url(forResource:"StyleBridge",withExtension:"html"),
              let jpg = UIImage(cgImage:preview).jpegData(compressionQuality:0.92) else {
            throw PanoError.message("请使用相机原始 HEIC（35 MB 以内）。JPEG、RAW 和视频不支持此功能。")
        }
        let html = try String(contentsOf:url,encoding:.utf8)
        try await withCheckedThrowingContinuation { token in
            ready = token; web.loadHTMLString(html,baseURL:nil)
        }
        func js(_ body:String,_ args:[String:Any]) async throws -> Any? {
            try Task.checkCancellation()
            return try await web.callAsyncJavaScript(body,arguments:args,in:nil,contentWorld:.page)
        }
        for start in stride(from:0,to:bytes.count,by:196608) {
            let chunk = bytes[start..<min(start+196608,bytes.count)]
            _ = try await js("chunks.push(block);return 1",["block":chunk.base64EncodedString()])
        }
        let info = try await js("try{return await run(thumb)}catch(e){return String(e.message||e)}",["thumb":jpg.base64EncodedString()])
        guard let count = info as? Int, count > 0, count < 64000000 else {
            throw PanoError.message(info as? String ?? "该 HEIC 结构暂不支持。")
        }
        var out = Data()
        for start in stride(from:0,to:count,by:262144) {
            guard let s = try await js("return output.slice(i,i+262144)",["i":start]) as? String,
                  let part = Data(base64Encoded:s) else { throw PanoError.message("HEIC 数据不完整") }
            out.append(part)
        }
        return try await Self.verifyAndWrite(bytes, out)
    }
    private static func verifyAndWrite(_ bytes: Data, _ out: Data) async throws -> URL {
        try Task.checkCancellation()
        guard let a = PanoStore.bounds(bytes), let b = PanoStore.bounds(out), a == b,
              PanoStore.decode(out,maxW:512) != nil else { throw PanoError.message("转换后无法通过尺寸和解码校验，未保存。") }
        let file = AlbumMedia.temp("heic"); try out.write(to:file,options:.atomic); return file
    }
}
