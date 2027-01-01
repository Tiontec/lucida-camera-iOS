import UIKit
import ImageIO
import Compression

/// 360° 球形全景的数据层（3.5.0），和安卓的 PanoStore.java、网页版是同一个格式：
///  - .sphere 文件 = ZIP 容器：manifest.json、panorama.jpg / png（2:1 等距柱状图）、thumb.jpg，可选 originals/…；
///    写入用「存储」不压缩（JPEG 本来就压过了），读取兼容「存储」和「deflate」；
///  - 本地存储：Application Support/Panos/ 里每份全景一个 <id>.sphere（真实字节）+ <id>.thumb.jpg + 一个 index.json 索引；
///  - 图片解码：按需缩小，避免超大全景把内存撑爆。
/// 数据只在本机，不联网。
enum PanoFormat {
    static let format = "lucida-sphere"
    static let version = 1
    static let sourceImage = "image", sourceSphere = "sphere"
}

/// 一份全景的索引信息（列表里显示用）
struct PanoMeta: Codable {
    var id: String
    var name: String
    var source: String = PanoFormat.sourceImage
    var created: Int64 = 0          // 毫秒时间戳
    var updated: Int64 = 0
    var exported: Int64 = 0
    var size: Int64 = 0
    var w: Int = 0
    var h: Int = 0
    var hasOrig: Bool = false
    var nShots: Int = 0
    var coverage: Double? = nil
}

/// 解析好、还没存进本地的一份全景
struct PanoParsed {
    var name = ""
    var source = PanoFormat.sourceImage
    var ext = "jpg"
    var w = 0, h = 0
    var pano = Data()
    var thumb = Data()
    var created: Int64 = 0
    var coverage: Double? = nil
    var manifest: [String: Any]? = nil
    var extras: [(String, Data)] = []         // 其余文件（originals/ 等），原样保留
    var warns: [String] = []
}

enum PanoError: Error, LocalizedError {
    case message(String)
    /// 宽高比不是 2:1：让界面去问用户要不要拉伸
    case notTwoToOne(file: String, w: Int, h: Int)

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        case .notTwoToOne(let f, let w, let h):
            return "「\(f)」尺寸 \(w)×\(h)（宽高比 \(String(format: "%.2f", Double(w) / Double(max(1, h)))):1）。球形全景（等距柱状投影）的宽高比必须是 2:1。"
        }
    }
}

final class PanoStore {
    static let shared = PanoStore()

    private let dir: URL
    private let indexURL: URL
    private let lock = NSLock()

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        dir = base.appendingPathComponent("Panos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        indexURL = dir.appendingPathComponent("index.json")
    }

    func sphereURL(_ id: String) -> URL { dir.appendingPathComponent(id + ".sphere") }
    func thumbURL(_ id: String) -> URL { dir.appendingPathComponent(id + ".thumb.jpg") }

    // MARK: - 索引

    /// 读索引：缺文件 / 损坏都当空列表；对应的 .sphere 不在了的条目会被丢掉。按「最近修改」倒序
    func list() -> [PanoMeta] {
        lock.lock(); defer { lock.unlock() }
        return listLocked()
    }

    private func listLocked() -> [PanoMeta] {
        guard let d = try? Data(contentsOf: indexURL),
              let ms = try? JSONDecoder().decode([PanoMeta].self, from: d) else { return [] }
        return ms.filter { !$0.id.isEmpty && FileManager.default.fileExists(atPath: sphereURL($0.id).path) }
            .sorted { $0.updated > $1.updated }
    }

    private func saveIndexLocked(_ ms: [PanoMeta]) throws {
        let d = try JSONEncoder().encode(ms)
        try d.write(to: indexURL, options: .atomic)
    }

    func get(_ id: String) -> PanoMeta? { list().first { $0.id == id } }

    /// 把解析好的全景存进本地，返回索引信息
    func add(_ p: PanoParsed) throws -> PanoMeta {
        lock.lock(); defer { lock.unlock() }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let created = p.created > 0 ? p.created : now
        let id = "p" + String(now, radix: 36) + String(Int.random(in: 0..<46656), radix: 36)
        let zip = try PanoStore.pack(name: p.name, pano: p.pano, ext: p.ext, thumb: p.thumb, w: p.w, h: p.h, source: p.source, coverage: p.coverage,
                                     created: created, now: now, old: p.manifest, extras: p.extras)
        try zip.write(to: sphereURL(id), options: .atomic)
        try p.thumb.write(to: thumbURL(id), options: .atomic)
        var m = PanoMeta(id: id, name: p.name)
        m.source = p.source; m.created = created; m.updated = now; m.size = Int64(zip.count)
        m.w = p.w; m.h = p.h; m.coverage = p.coverage
        m.nShots = (p.manifest?["originals"] as? [Any])?.count ?? 0
        m.hasOrig = m.nShots > 0
        var all = listLocked(); all.append(m)
        try saveIndexLocked(all)
        return m
    }

    func rename(_ id: String, _ name: String) throws {
        lock.lock(); defer { lock.unlock() }
        var all = listLocked()
        for i in all.indices where all[i].id == id { all[i].name = name; all[i].updated = Int64(Date().timeIntervalSince1970 * 1000) }
        try saveIndexLocked(all)
    }

    func markExported(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        var all = listLocked()
        for i in all.indices where all[i].id == id { all[i].exported = Int64(Date().timeIntervalSince1970 * 1000) }
        try? saveIndexLocked(all)
    }

    func delete(_ id: String) throws {
        lock.lock(); defer { lock.unlock() }
        let keep = listLocked().filter { $0.id != id }
        try? FileManager.default.removeItem(at: sphereURL(id))
        try? FileManager.default.removeItem(at: thumbURL(id))
        try? FileManager.default.removeItem(at:TourPoint.url(id))
        try saveIndexLocked(keep)
    }

    func readThumb(_ id: String) -> Data? { try? Data(contentsOf: thumbURL(id)) }

    /// 导出用：重新生成 manifest（名称可能改过），其余文件原样
    func buildExport(_ id: String) throws -> Data {
        guard let m = get(id), let raw = try? Data(contentsOf: sphereURL(id)) else { throw PanoError.message("没有找到这份全景的数据") }
        let entries = try PanoStore.readZip(raw)
        var mf = PanoStore.parseManifest(entries) ?? [:]
        mf["format"] = PanoFormat.format; mf["name"] = m.name
        mf["modified"] = PanoStore.iso(Int64(Date().timeIntervalSince1970 * 1000))
        mf["app"] = "澄影 Lucida " + AppInfo.version
        if mf["version"] == nil { mf["version"] = PanoFormat.version }
        if mf["projection"] == nil { mf["projection"] = "equirectangular" }
        var out: [(String, Data)] = [("manifest.json", PanoStore.jsonData(mf))]
        for (k, v) in entries where k != "manifest.json" { out.append((k, v)) }
        return PanoStore.writeZip(out)
    }

    /// 只取全景图本体（导出 JPG 用），返回 (数据, 扩展名)
    func readPanorama(_ id: String) throws -> (Data, String) {
        guard let raw = try? Data(contentsOf: sphereURL(id)) else { throw PanoError.message("没有找到这份全景的数据") }
        let entries = try PanoStore.readZip(raw)
        guard let pk = PanoStore.findPano(entries, PanoStore.parseManifest(entries)), let d = entries.first(where: { $0.0 == pk })?.1 else {
            throw PanoError.message("文件里没有找到全景图")
        }
        return (d, pk.lowercased().hasSuffix("png") ? "png" : "jpg")
    }

    // MARK: - 解析导入

    /// 识别文件类型：jpg / png / webp / heic / zip / ""
    static func sniff(_ d: Data) -> String {
        guard d.count >= 4 else { return "" }
        let b = [UInt8](d.prefix(12))
        if b[0] == 0xFF && b[1] == 0xD8 { return "jpg" }
        if b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 { return "png" }
        if b[0] == 0x50 && b[1] == 0x4B { return "zip" }
        if b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 { return "webp" }
        if b.count >= 8 && b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70 { return "heic" }
        return ""
    }

    /// 解析导入的文件：.sphere（ZIP）或普通图片。普通图片不是 2:1 时 stretch 为 true 才会拉伸，否则抛出 .notTwoToOne
    func parse(fileName: String, data: Data, stretch: Bool) throws -> PanoParsed {
        let kind = PanoStore.sniff(data)
        if kind == "zip" { return try parseSphere(fileName: fileName, data: data) }
        if ["jpg", "png", "webp", "heic"].contains(kind) { return try parseImage(fileName: fileName, data: data, kind: kind, stretch: stretch) }
        throw PanoError.message("「\(fileName)」不是 .sphere、JPG 或 PNG 文件")
    }

    private func parseSphere(fileName: String, data: Data) throws -> PanoParsed {
        let entries: [(String, Data)]
        do { entries = try PanoStore.readZip(data) }
        catch { throw PanoError.message("无法读取 .sphere：" + ((error as? PanoError)?.errorDescription ?? "文件损坏")) }
        let mf = PanoStore.parseManifest(entries)
        var p = PanoParsed()
        if let mf = mf {
            let f = (mf["format"] as? String) ?? PanoFormat.format
            if f != PanoFormat.format { throw PanoError.message("这不是澄影的 .sphere 文件（format=\"\(f)\"）") }
            if let v = mf["version"] as? Int, v > PanoFormat.version { p.warns.append("这个文件来自更新版本（v\(v)），将尽力读取，部分信息可能无法识别。") }
        } else {
            p.warns.append("文件里没有 manifest.json，按压缩包里的全景图读取。")
        }
        guard let pk = PanoStore.findPano(entries, mf), let pano = entries.first(where: { $0.0 == pk })?.1 else {
            throw PanoError.message("文件里没有找到全景图（panorama.jpg）")
        }
        guard let wh = PanoStore.bounds(pano) else { throw PanoError.message("全景图损坏：图片无法解码（文件损坏或格式不支持）") }
        p.pano = pano; p.ext = pk.lowercased().hasSuffix("png") ? "png" : "jpg"; p.w = wh.0; p.h = wh.1
        if let th = entries.first(where: { $0.0 == "thumb.jpg" })?.1, PanoStore.sniff(th) == "jpg" { p.thumb = th }
        else { p.thumb = try PanoStore.makeThumb(pano) }
        p.source = PanoFormat.sourceSphere
        let nm = ((mf?["name"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        p.name = nm.isEmpty ? PanoStore.stripExt(fileName) : nm
        if p.name.isEmpty { p.name = PanoStore.defName() }
        if let mf = mf {
            p.manifest = mf
            if let c = mf["coverage"] as? Double { p.coverage = c }
            let t = PanoStore.parseIso((mf["created"] as? String) ?? "")
            p.created = t > 0 ? t : Int64(Date().timeIntervalSince1970 * 1000)
        } else { p.created = Int64(Date().timeIntervalSince1970 * 1000) }
        for (k, v) in entries where k != "manifest.json" && k != pk && k != "thumb.jpg" { p.extras.append((k, v)) }
        return p
    }

    private func parseImage(fileName: String, data: Data, kind: String, stretch: Bool) throws -> PanoParsed {
        guard let wh = PanoStore.bounds(data) else { throw PanoError.message("「\(fileName)」图片无法解码（文件损坏或格式不支持）") }
        var p = PanoParsed()
        var w = wh.0, h = wh.1
        var pano = data, ext = (kind == "png") ? "png" : "jpg"
        let ratio = Double(w) / Double(max(1, h))
        let off = abs(ratio - 2.0) > 0.04
        if off || !(kind == "jpg" || kind == "png") {
            if off && !stretch { throw PanoError.notTwoToOne(file: fileName, w: w, h: h) }
            // 拉伸成 2:1，或把 WebP / HEIC 转成 JPG（统一存成 JPG / PNG，保证网页版也能打开）
            guard let src = PanoStore.decode(data, maxW: 8192) else { throw PanoError.message("「\(fileName)」图片无法解码（文件损坏或格式不支持）") }
            let ow = min(src.width, 8192)
            let oh = off ? max(1, ow / 2) : max(1, Int((Double(ow) / ratio).rounded()))
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
            let img = UIGraphicsImageRenderer(size: CGSize(width: ow, height: oh), format: fmt).image { _ in
                UIImage(cgImage: src).draw(in: CGRect(x: 0, y: 0, width: ow, height: oh))
            }
            guard let jd = img.jpegData(compressionQuality: 0.92) else { throw PanoError.message("转换失败（内存不足？）") }
            pano = jd; ext = "jpg"; w = ow; h = oh
            p.warns.append(off ? "已把原图拉伸成 2:1。" : "已转成 JPG 保存。")
        }
        p.pano = pano; p.ext = ext; p.w = w; p.h = h
        p.thumb = try PanoStore.makeThumb(pano)
        p.name = PanoStore.stripExt(fileName)
        if p.name.isEmpty { p.name = PanoStore.defName() }
        p.created = Int64(Date().timeIntervalSince1970 * 1000)
        return p
    }

    // MARK: - 图片工具

    /// 只读尺寸，不解码像素（会按 EXIF 方向交换宽高）；失败返回 nil
    static func bounds(_ d: Data) -> (Int, Int)? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil),
              let pr = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = pr[kCGImagePropertyPixelWidth] as? Int, let h = pr[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        let o = (pr[kCGImagePropertyOrientation] as? Int) ?? 1
        return o >= 5 ? (h, w) : (w, h)
    }

    /// 解码并缩小到最长边不超过 maxW；失败返回 nil
    static func decode(_ d: Data, maxW: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil), let wh = bounds(d) else { return nil }
        let longest = max(wh.0, wh.1)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxW, longest),
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// 320×160 的 JPEG 缩略图
    static func makeThumb(_ pano: Data) throws -> Data {
        guard let cg = decode(pano, maxW: 640) else { throw PanoError.message("生成缩略图失败（图片无法解码）") }
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let img = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 160), format: fmt).image { ctx in
            UIColor(white: 0.07, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 160))
            UIImage(cgImage: cg).draw(in: CGRect(x: 0, y: 0, width: 320, height: 160))
        }
        guard let d = img.jpegData(compressionQuality: 0.8) else { throw PanoError.message("生成缩略图失败") }
        return d
    }

    // MARK: - 像素缓冲

    /// CGContext 的内存里，第 0 行是不是图片最上面一行。几乎所有系统上都是 true；这里在第一次使用时用一张 1×2 的小图实测一遍，
    /// 万一不是就在 rgbaBytes / 贴图上传时自动翻回来，避免整张图上下颠倒。
    static let bitmapTopFirst: Bool = {
        var src: [UInt8] = [255, 255, 255, 255,   0, 0, 0, 255]               // 第 0 行（上）白，第 1 行（下）黑
        guard let prov = CGDataProvider(data: Data(src) as CFData),
              let img = CGImage(width: 1, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return true }
        src = [0, 0, 0, 0, 0, 0, 0, 0]
        let first: UInt8 = src.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: 1, height: 2, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 255 }
            ctx.interpolationQuality = .none
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 2))
            return raw[0]
        }
        return first > 127                                                       // 内存第 0 行是白的 = 白色（上）在第 0 行 = 上在前
    }()

    /// 把缓冲里的行上下翻转（bitmapTopFirst 为 false 时用）
    static func flipRows(_ buf: inout [UInt8], width: Int, rows: Int) {
        let stride = width * 4
        var a = 0, b = rows - 1
        while a < b {
            for i in 0..<stride { buf.swapAt(a * stride + i, b * stride + i) }
            a += 1; b -= 1
        }
    }

    /// CGImage → R、G、B、X 的 8 位像素（sRGB，第 0 行 = 最上面一行）；失败返回 nil
    static func rgbaBytes(_ cg: CGImage) -> [UInt8]? {
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        if !ok { return nil }
        if !bitmapTopFirst { flipRows(&px, width: w, rows: h) }
        return px
    }

    // MARK: - ZIP / manifest

    private static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    static func crc32Of(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for b in raw { c = crcTable[Int((c ^ UInt32(b)) & 255)] ^ (c >> 8) }
        }
        return c ^ 0xFFFFFFFF
    }

    private static func u16(_ d: Data, _ o: Int) -> Int { Int(d[d.startIndex + o]) | (Int(d[d.startIndex + o + 1]) << 8) }
    private static func u32(_ d: Data, _ o: Int) -> Int {
        Int(d[d.startIndex + o]) | (Int(d[d.startIndex + o + 1]) << 8) | (Int(d[d.startIndex + o + 2]) << 16) | (Int(d[d.startIndex + o + 3]) << 24)
    }

    /// 读 ZIP → [(文件名, 字节)]（兼容「存储」和「deflate」；忽略目录条目）
    static func readZip(_ zip: Data, limit: Int = 512000000) throws -> [(String, Data)] {
        var budget = limit
        let n = zip.count
        guard n >= 22 else { throw PanoError.message("不是有效的 ZIP / .sphere 文件") }
        var e = -1
        var i = n - 22
        let lowest = max(0, n - 65558)
        while i >= lowest {
            if u32(zip, i) == 0x06054b50 { e = i; break }
            i -= 1
        }
        if e < 0 { throw PanoError.message("不是有效的 ZIP / .sphere 文件") }
        let count = u16(zip, e + 10)
        var p = u32(zip, e + 16)
        var out: [(String, Data)] = []
        for _ in 0..<count {
            guard p + 46 <= n, u32(zip, p) == 0x02014b50 else { throw PanoError.message("文件目录损坏") }
            let expectedCRC = UInt32(u32(zip, p + 16))
            let method = u16(zip, p + 10), csz = u32(zip, p + 20), usz = u32(zip, p + 24)
            budget -= max(usz,csz)
            guard budget >= 0 else { throw PanoError.message("压缩包展开后超出大小限制") }
            let nl = u16(zip, p + 28), xl = u16(zip, p + 30), cl = u16(zip, p + 32), lo = u32(zip, p + 42)
            guard p + 46 + nl <= n else { throw PanoError.message("文件目录损坏") }
            let name = String(data: zip.subdata(in: (zip.startIndex + p + 46)..<(zip.startIndex + p + 46 + nl)), encoding: .utf8) ?? ""
            p += 46 + nl + xl + cl
            if name.hasSuffix("/") { continue }
            guard lo + 30 <= n else { throw PanoError.message("文件目录损坏") }
            let lnl = u16(zip, lo + 26), lxl = u16(zip, lo + 28)
            let ds = lo + 30 + lnl + lxl
            guard ds + csz <= n else { throw PanoError.message("文件被截断") }
            let raw = zip.subdata(in: (zip.startIndex + ds)..<(zip.startIndex + ds + csz))
            if method == 0 {
                guard usz == raw.count, crc32Of(raw) == expectedCRC else { throw PanoError.message("文件校验失败：" + name) }
                out.append((name, raw))
            }
            else if method == 8 {
                var dst = Data(count: max(1, usz))
                let got: Int = dst.withUnsafeMutableBytes { (dp: UnsafeMutableRawBufferPointer) -> Int in
                    raw.withUnsafeBytes { (sp: UnsafeRawBufferPointer) -> Int in
                        guard let d0 = dp.bindMemory(to: UInt8.self).baseAddress, let s0 = sp.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                        return compression_decode_buffer(d0, dp.count, s0, sp.count, nil, COMPRESSION_ZLIB)
                    }
                }
                if got != usz || crc32Of(dst.prefix(usz)) != expectedCRC { throw PanoError.message("压缩数据损坏：" + name) }
                out.append((name, dst.prefix(usz)))
            } else { throw PanoError.message("不支持的压缩方式 \(method)") }
        }
        if out.isEmpty { throw PanoError.message("不是有效的 ZIP / .sphere 文件") }
        return out
    }

    /// 写 ZIP：全部用「存储」不压缩，文件名用 UTF-8（flag 0x0800）
    static func writeZip(_ files: [(String, Data)]) -> Data {
        var out = Data(), cd = Data()
        let cal = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let hh: Int = cal.hour ?? 0, mi: Int = cal.minute ?? 0, ss: Int = cal.second ?? 0
        let yy: Int = max(0, (cal.year ?? 1980) - 1980), mo: Int = cal.month ?? 1, dd: Int = cal.day ?? 1
        let tmv: Int = (hh << 11) | (mi << 5) | (ss >> 1)
        let dtv: Int = (yy << 9) | (mo << 5) | dd
        let tm = UInt16(truncatingIfNeeded: tmv), dt = UInt16(truncatingIfNeeded: dtv)
        func le16(_ v: UInt16, _ d: inout Data) { d.append(UInt8(v & 255)); d.append(UInt8(v >> 8)) }
        func le32(_ v: UInt32, _ d: inout Data) { for s in [0, 8, 16, 24] { d.append(UInt8((v >> UInt32(s)) & 255)) } }
        var off: UInt32 = 0
        for (name, data) in files {
            let nm = Data(name.utf8), crc = crc32Of(data), sz = UInt32(data.count)
            var lh = Data()
            le32(0x04034b50, &lh); le16(20, &lh); le16(0x0800, &lh); le16(0, &lh); le16(tm, &lh); le16(dt, &lh)
            le32(crc, &lh); le32(sz, &lh); le32(sz, &lh); le16(UInt16(nm.count), &lh); le16(0, &lh)
            out.append(lh); out.append(nm); out.append(data)
            var ch = Data()
            le32(0x02014b50, &ch); le16(20, &ch); le16(20, &ch); le16(0x0800, &ch); le16(0, &ch); le16(tm, &ch); le16(dt, &ch)
            le32(crc, &ch); le32(sz, &ch); le32(sz, &ch); le16(UInt16(nm.count), &ch); le16(0, &ch); le16(0, &ch); le16(0, &ch); le16(0, &ch)
            le32(0, &ch); le32(off, &ch)
            cd.append(ch); cd.append(nm)
            off += UInt32(30 + nm.count) + sz
        }
        var eocd = Data()
        le32(0x06054b50, &eocd); le16(0, &eocd); le16(0, &eocd); le16(UInt16(files.count), &eocd); le16(UInt16(files.count), &eocd)
        le32(UInt32(cd.count), &eocd); le32(off, &eocd); le16(0, &eocd)
        out.append(cd); out.append(eocd)
        return out
    }

    static func parseManifest(_ entries: [(String, Data)]) -> [String: Any]? {
        guard let raw = entries.first(where: { $0.0 == "manifest.json" })?.1,
              let o = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return nil }
        return o
    }

    static func jsonData(_ o: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    }

    static func findPano(_ entries: [(String, Data)], _ mf: [String: Any]?) -> String? {
        let names = entries.map { $0.0 }
        if let files = mf?["files"] as? [String: Any], let nm = files["panorama"] as? String, names.contains(nm) { return nm }
        for k in ["panorama.jpg", "panorama.jpeg", "panorama.png"] where names.contains(k) { return k }
        for k in names {
            let l = k.lowercased()
            if (l.hasSuffix(".jpg") || l.hasSuffix(".jpeg") || l.hasSuffix(".png")) && !l.hasPrefix("thumb.") && !l.hasPrefix("originals/") { return k }
        }
        return nil
    }

    static func pack(name: String, pano: Data, ext: String, thumb: Data, w: Int, h: Int, source: String, coverage: Double?, created: Int64, now: Int64, old: [String: Any]?, extras: [(String, Data)]) throws -> Data {
        // 缩略图由调用方给（同一份也单独存一份供列表用）；extras 里不会再有 thumb.jpg
        var mf: [String: Any] = [
            "format": PanoFormat.format, "version": PanoFormat.version, "app": "澄影 Lucida " + AppInfo.version,
            "name": name, "created": iso(created), "modified": iso(now),
            "projection": "equirectangular", "width": w, "height": h, "hfov": 360, "vfov": 180,
            "files": ["panorama": "panorama." + ext, "thumb": "thumb.jpg"],
            "panoramaBytes": pano.count, "source": source,
        ]
        if let c = coverage { mf["coverage"] = (c * 10000).rounded() / 10000 }
        if let old = old {                                     // 导入的 .sphere：保留拼接信息和原始照片清单
            if let s = old["stitch"] { mf["stitch"] = s }
            if let o = old["originals"] { mf["originals"] = o }
        }
        var files: [(String, Data)] = [("manifest.json", jsonData(mf)), ("panorama." + ext, pano), ("thumb.jpg", thumb)]
        files.append(contentsOf: extras)
        return writeZip(files)
    }

    // MARK: - 小工具

    static func stripExt(_ name: String) -> String {
        let b = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? name
        if let dot = b.lastIndex(of: "."), dot != b.startIndex { return String(b[b.startIndex..<dot]).trimmingCharacters(in: .whitespaces) }
        return b.trimmingCharacters(in: .whitespaces)
    }

    static func defName() -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: Date())
        return String(format: "全景 %04d-%02d-%02d %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }

    static func safeFile(_ n: String) -> String {
        let bad = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)
        var s = n.unicodeScalars.map { bad.contains($0) ? "_" : String($0) }.joined().trimmingCharacters(in: .whitespaces)
        if s.count > 60 { s = String(s.prefix(60)) }
        return s.isEmpty ? "panorama" : s
    }

    static func iso(_ ms: Int64) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    static func parseIso(_ s: String) -> Int64 {
        if s.count < 10 { return 0 }
        for p in ["yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", "yyyy-MM-dd'T'HH:mm:ss'Z'"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = p
            if let d = f.date(from: s) { return Int64(d.timeIntervalSince1970 * 1000) }
        }
        return 0
    }

    static func fmtSize(_ n: Int64) -> String {
        if n >= 1_048_576 { return String(format: n >= 10_485_760 ? "%.0f MB" : "%.1f MB", Double(n) / 1_048_576) }
        return "\(max(1, Int((Double(n) / 1024).rounded()))) KB"
    }

    static func fmtDate(_ ms: Int64) -> String {
        let d = Date(timeIntervalSince1970: Double(ms) / 1000)
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        return String(format: "%d年%d月%d日 %02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }
}
