import UIKit
import CryptoKit
import AVFoundation

struct CaptureRecipe: Codable {
    let values: [String:Double]
    var secondary: [String:Double]?
    let film: String
    var studio:StudioProfile?
    var still: Double?
    var inset: [CGFloat]?
    var plan: AlbumEditPlan {
        var p = AlbumEditPlan(); p.values = values; p.film = film
        if let s = studio,s.valid { p.studio = s.look }
        if let box = inset,box.count == 5,box.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
           let values = secondary,let filter = values["滤镜"], (0..<Double(FilterStore.items.count)).contains(filter) {
            var second = AlbumEditPlan(); second.values = values
            p.secondGrade = second.grade(); p.inset = box
            p.secondValues = values
        }
        return p
    }

    init(_ main:GradeState, secondary other:GradeState? = nil) {
        func record(_ g:GradeState) -> [String:Double] {
            let s = g.snapshot()
            return ["风格":Double(s.presetIndex),"颜色":s.x,"色调":s.y,"强度":s.str*100,
                    "质感":Double(s.tex),"质感强度":s.tv*100,"颗粒":s.gr*100,
                    "滤镜":Double(FilterStore.selected),"浓度":100,"电影强度":Cinema.amount,"锐化":Cinema.sharp ? 1 : 0]
        }
        studio = StudioProfile.current.look; values = record(main); secondary = other.map(record); film = Cinema.choice
    }
    init(edit:AlbumEditPlan,still:Double? = nil) {
        studio = edit.studio; values = edit.values; film = edit.film; self.still = still
        secondary = edit.secondValues; inset = edit.inset
    }
}

/// JPEG APP15: compatible with the LUCMETA/LUCRAW segment layout of the web viewer.
enum TravelingOriginal {
    static func pack(_ jpeg:Data, master:Data, recipe:CaptureRecipe) throws -> Data {
        guard jpeg.starts(with:[255,216]),master.starts(with:[255,216]),master.count<64_000_000 else { return jpeg }
        let count = (master.count+59999)/60000
        var i = 2
        while i+4 < jpeg.count && jpeg[i] == 255 && (jpeg[i+1] == 224 || jpeg[i+1] == 225) {
            let length = Int(jpeg[i+2])*256+Int(jpeg[i+3])
            guard length >= 2, i+2+length <= jpeg.count else { return jpeg }
            i += 2+length
        }
        var result = Data(jpeg.prefix(i))
        func append(_ tag:String, _ bytes:Data) {
            let head = Data((tag+"\0").utf8), n = head.count + bytes.count + 2
            result.append(contentsOf:[255,239,UInt8(n>>8),UInt8(n&255)])
            result.append(head);result.append(bytes)
        }
        let meta = try JSONEncoder().encode(recipe)
        guard meta.count < 60000 else { return jpeg }
        append("LUCMETA",meta)
        for j in 0..<count {
            var chunk = Data([UInt8(j>>8),UInt8(j&255),UInt8(count>>8),UInt8(count&255)])
            chunk.append(master[(j*60000)..<min(master.count,(j+1)*60000)])
            append("LUCRAW",chunk)
        }
        result.append(jpeg.dropFirst(i));return result
    }

    static func read(_ bytes:Data) -> (Data,CaptureRecipe?)? {
        guard bytes.starts(with:[255,216]) else { return nil }
        var i = 2, k = 0, total = 0, raw = Data(), recipe:CaptureRecipe?
        while i+4 <= bytes.count && bytes[i] == 255 {
            let tag = bytes[i+1]
            if tag == 218 || tag == 217 { break }
            let end = i + 2 + Int(bytes[i+2])*256 + Int(bytes[i+3])
            guard end >= i+4,end <= bytes.count else { return nil }
            if tag == 239 {
                let payload = bytes[(i+4)..<end]
                if payload.starts(with:"LUCMETA\0".utf8) {
                    let data = Data(payload.dropFirst(8))
                    if let p = try? JSONDecoder().decode(CaptureRecipe.self,from:data),
                       (0..<stylePresets.count).contains(Int(max(-1,min(200,p.values["风格"] ?? 0)))),
                       (0..<FilterStore.items.count).contains(Int(max(-1,min(200,p.values["滤镜"] ?? 0)))) {
                        recipe = p
                    }
                } else if payload.starts(with:"LUCRAW\0".utf8) {
                    let p = i+11
                    guard p+4 <= end,Int(bytes[p])*256+Int(bytes[p+1]) == k else { return nil }
                    let n = Int(bytes[p+2])*256+Int(bytes[p+3])
                    guard n>0,n<=2000,(k == 0 || total == n),raw.count < 64000000 else { return nil }
                    total = n; k += 1; raw.append(bytes[(p+4)..<end])
                }
            }
            i = end
        }
        guard k == total,k>0,raw.starts(with:[255,216]),PanoStore.bounds(raw) != nil else { return nil }
        return (raw,recipe)
    }
}

enum OriginalVault {
    static let root = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Originals")
    static let movieQueue = DispatchQueue(label:"studio.master.render",qos:.userInitiated)
    static func folder(_ id:String) -> URL {
        let key = SHA256.hash(data:Data(id.utf8)).map { String(format:"%02x",$0) }.joined()
        return root.appendingPathComponent(key)
    }
    static func pending(_ file:URL) -> URL { folder(file.path) }
    static func prepare(_ file:URL, recipe:CaptureRecipe) throws -> URL {
        let dir = pending(file)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        try JSONEncoder().encode(recipe).write(to:dir.appendingPathComponent("recipe.json"),options:.atomic)
        return dir
    }
    static func bind(_ file:URL,_ id:String?) {
        guard let id = id else { return }
        let dir = pending(file)
        if FileManager.default.fileExists(atPath:dir.path) {
            do { try FileManager.default.moveItem(at:dir,to:folder(id)) }
            catch { AppLog.error("原色",error.localizedDescription) }
        }
    }
    static func read(_ dir:URL) -> CaptureRecipe? {
        guard let data = try? Data(contentsOf:dir.appendingPathComponent("recipe.json")) else { return nil }
        return try? JSONDecoder().decode(CaptureRecipe.self,from:data)
    }

    static func savePhoto(_ url:URL, master:CIImage, processed:CIImage, recipe:CaptureRecipe?, heif:Bool, id:String?, ci:CIContext, metadata:[String:Any], hdr:Bool = false) throws {
        try CaptureOrigin.write(CapturePreferences.mark(processed),context:ci,url:url,heif:heif,live:id,metadata:metadata,hdr:hdr)
        guard let recipe = recipe else { return }
        let dir = try prepare(url,recipe:recipe)
        let raw = dir.appendingPathComponent(heif ? "master.heic" : "master.jpg")
        try CaptureOrigin.write(master,context:ci,url:raw,heif:heif,live:id,metadata:metadata)
        if !heif {
            let output = try TravelingOriginal.pack(Data(contentsOf:url),master:Data(contentsOf:raw),recipe:recipe)
            try output.write(to:url,options:.atomic)
        }
    }

    // Only one export at a time. Camera queues never wait for the encoder or Photos.
    static func bake(_ movie:URL, owner:URL, recipe:CaptureRecipe, completion:@escaping (URL?,String?)->Void) {
        movieQueue.async {
            let lock = DispatchSemaphore(value:0)
            Task {
                defer { lock.signal() }
                do {
                    let dir = try prepare(owner,recipe:recipe)
                    let raw = dir.appendingPathComponent("master.mov")
                    try FileManager.default.copyItem(at:movie,to:raw)
                    let output = movie.deletingLastPathComponent().appendingPathComponent("Lucida-\(UUID().uuidString).mov")
                    try await AlbumMedia.exportMovie(AVURLAsset(url:movie),to:output,plan:recipe.plan)
                    if owner == movie { try FileManager.default.moveItem(at:dir,to:pending(output)) }
                    try? FileManager.default.removeItem(at:movie)
                    completion(output,nil)
                } catch {
                    // The original is still recoverable even when a graded render fails.
                    completion(movie,error.localizedDescription)
                }
            }
            lock.wait()
        }
    }
}
