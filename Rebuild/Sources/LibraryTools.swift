import SwiftUI
import Photos
import MapKit
import CryptoKit
import UniformTypeIdentifiers
import CoreImage

extension DualEntry {
    var ph:PHAsset? { if case .asset(let a) = self { return a }; return nil }
    var captured:Date? { ph?.creationDate ?? (try? fileDate()) }
    var rawImage:Bool {
        if let asset = ph {
            return PHAssetResource.assetResources(for:asset).contains { UTType($0.uniformTypeIdentifier)?.conforms(to:.rawImage) == true }
        }
        return id.lowercased().hasSuffix(".dng")
    }
    func localOriginal()->Data? {
        guard let asset = ph else {
            if case .file(let file) = self { return try? Data(contentsOf:file.url,options:.mappedIfSafe) }
            return nil
        }
        var bytes:Data?
        let opt = PHImageRequestOptions()
        opt.isSynchronous = true; opt.isNetworkAccessAllowed = false; opt.version = .current
        PHImageManager.default().requestImageDataAndOrientation(for:asset,options:opt) { data,_,_,_ in bytes = data }
        return bytes
    }
    func cameraName()->String? {
        if let line = CaptureNote.read(id)?.device { return line }
        guard !isVideo,let bytes = localOriginal(),let s = CGImageSourceCreateWithData(bytes as CFData,nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s,0,nil) as? [CFString:Any],
              let t = p[kCGImagePropertyTIFFDictionary] as? [CFString:Any] else { return nil }
        return t[kCGImagePropertyTIFFModel] as? String
    }
    func smallImage()->CGImage? {
        if let asset = ph {
            var thumb:CGImage?
            let opt = PHImageRequestOptions()
            opt.isSynchronous = true; opt.deliveryMode = .fastFormat; opt.isNetworkAccessAllowed = false
            PHImageManager.default().requestImage(for:asset,targetSize:CGSize(width:160,height:160),contentMode:.aspectFit,options:opt) { image,_ in thumb = image?.cgImage }
            return thumb
        }
        return localOriginal().flatMap { PanoStore.decode($0,maxW:160) }
    }
}

enum LocalShelves {
    static var all:[String:[String]] {
        get { (UserDefaults.standard.dictionary(forKey:"studio.shelves") as? [String:[String]]) ?? [:] }
        set { UserDefaults.standard.set(newValue,forKey:"studio.shelves") }
    }
    static func update(_ name:String,_ items:[DualEntry],remove:Bool = false) {
        var book = all
        var ids = Set(book[name] ?? [])
        if remove { ids.subtract(items.map { $0.id }) }
        else { ids.formUnion(items.map { $0.id }) }
        book[name] = ids.isEmpty ? nil:Array(ids)
        all = book
    }
}

struct PhotoIndexScan:View {
    @Environment(\.dismiss) private var dismiss
    let entries:[DualEntry]
    let mode:Int
    let pick:(String,Set<String>)->Void
    @State private var step = 0
    @State private var skipped = 0
    @State private var groups = [(String,Set<String>)]()
    @State private var active = true
    @State private var worker:Task<Void,Never>?
    var body:some View {
        NavigationView {
            List {
                if active {
                    ProgressView(value:Double(step),total:Double(max(1,entries.count)))
                    Text("仅分析本机内容 · \(step) / \(entries.count)")
                } else {
                    Text("找到 \(groups.count) 组，跳过 \(skipped) 项。仅供核对，未删除照片。")
                    ForEach(groups.indices,id:\.self) { index in
                        let group = groups[index]
                        Button("\(group.0) · \(group.1.count) 项") {
                            dismiss()
                            pick(group.0,group.1)
                        }
                    }
                }
            }.cameraForm().navigationTitle(["机型","静态图相同","画面相似","RAW"][mode])
                .toolbar { Button(active ? "停止":"完成") { worker?.cancel(); dismiss() } }
        }.navigationViewStyle(.stack)
        .onDisappear { worker?.cancel() }
        .onAppear {
            let list = entries,kind = mode
            worker = Task.detached(priority:.utility) {
                var catalog = [String:Set<String>]()
                var index = [Int:[UInt64]](),missed = 0
                for (i,item) in list.enumerated() {
                    if Task.isCancelled { return }
                    autoreleasepool {
                        if kind == 3 { if item.rawImage { catalog["RAW",default:[]].insert(item.id) }; return }
                        if kind == 0 {
                            if let name = item.cameraName() { catalog[name,default:[]].insert(item.id) }
                            else { missed += 1 }
                            return
                        }
                        if item.isVideo { return }
                        if kind == 1 {
                            guard let bytes = item.localOriginal() else { missed += 1; return }
                            let sum = Data(SHA256.hash(data:bytes)).base64EncodedString()
                            catalog[sum,default:[]].insert(item.id)
                        } else {
                            guard let cg = item.smallImage(),let hash = Self.signature(cg) else { missed += 1; return }
                            var key = hash
                            // Five disjoint bands guarantee at least one match at Hamming distance <= 4.
                            let bands = (0..<5).map { ($0 << 16) | Int((hash >> ($0*13)) & 8191) }
                            for band in bands {
                                if let same = index[band]?.first(where:{ ($0 ^ hash).nonzeroBitCount <= 4 }) { key = same; break }
                            }
                            if catalog[String(key)] == nil { for band in bands { index[band,default:[]].append(key) } }
                            catalog[String(key),default:[]].insert(item.id)
                        }
                    }
                    if i%12 == 0 { await MainActor.run { step = i+1 } }
                }
                let results = catalog.filter { kind == 0 || kind == 3 || $0.value.count > 1 }.sorted { $0.key < $1.key }
                let pairs:[(String,Set<String>)] = results.enumerated().map { offset,entry in
                    (kind == 0 || kind == 3 ? entry.key:"候选组 \(offset+1)",entry.value)
                }
                let count = missed
                guard !Task.isCancelled else { return }
                await MainActor.run { groups = pairs; skipped = count; active = false }
            }
        }
    }
    private static func signature(_ image:CGImage)->UInt64? {
        var bytes = [UInt8](repeating:0,count:72)
        return bytes.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(data:ptr.baseAddress,width:9,height:8,bitsPerComponent:8,bytesPerRow:9,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(image,in:CGRect(x:0,y:0,width:9,height:8))
            var hash:UInt64 = 0,texture = 0
            for y in 0..<8 {
                for x in 0..<8 {
                    let k = y*9+x
                    let delta = Int(ptr[k])-Int(ptr[k+1])
                    hash = (hash << 1) | (delta > 0 ? 1:0); texture += abs(delta)
                }
            }
            return texture > 180 ? hash:nil
        }
    }
}

struct PhotoMap:View {
    struct Spot:Identifiable {
        let id:String,place:CLLocationCoordinate2D,count:Int
        let assets:Set<String>
    }
    let pins:[Spot]
    let show:(Set<String>)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var region:MKCoordinateRegion
    init(_ list:[DualEntry],show:@escaping (Set<String>)->Void) {
        self.show = show
        var catalog = [String:Set<String>](),places = [String:CLLocationCoordinate2D]()
        for item in list {
            guard let c = item.ph?.location?.coordinate,CLLocationCoordinate2DIsValid(c) else { continue }
            let key = String(format:"%.3f,%.3f",c.latitude,c.longitude)
            catalog[key,default:[]].insert(item.id); places[key] = c
        }
        pins = catalog.compactMap { k,v in
            guard let c = places[k] else { return nil }
            return Spot(id:k,place:c,count:v.count,assets:v)
        }
        let x = places.values.map { $0.longitude },y = places.values.map { $0.latitude }
        let low = y.min() ?? 20,high = y.max() ?? 40,left = x.min() ?? 80,right = x.max() ?? 130
        let center = CLLocationCoordinate2D(latitude:(high+low)/2,longitude:(right+left)/2)
        let span = MKCoordinateSpan(latitudeDelta:min(175,max(0.012,(high-low)*1.25)),longitudeDelta:min(350,max(0.012,(right-left)*1.25)))
        _region = State(initialValue:MKCoordinateRegion(center:center,span:span))
    }
    var body:some View {
        NavigationView {
            Map(coordinateRegion:$region,annotationItems:pins) { pin in
                MapAnnotation(coordinate:pin.place) {
                    Button { dismiss(); show(pin.assets) } label:{
                        Text("\(pin.count)").font(.headline).padding(9).background(.yellow,in:Capsule()).foregroundColor(.black)
                    }
                }
            }.navigationTitle(pins.isEmpty ? "没有可用的位置":"拍摄地图").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { dismiss() } }
        }.navigationViewStyle(.stack)
    }
}

struct PhotoComparison:View {
    let images:[UIImage]
    @State private var scale:CGFloat = 1
    @State private var origin = CGSize.zero
    @GestureState private var zoom:CGFloat = 1
    @GestureState private var drag = CGSize.zero
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack {
            HStack { Button("重置") { scale = 1; origin = .zero }; Spacer(); Text("同步对比"); Spacer(); Button("完成") { dismiss() } }.padding()
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:2),count:images.count == 2 ? 1:2),spacing:2) {
                ForEach(images.indices,id:\.self) { i in
                    GeometryReader { g in
                        Image(uiImage:images[i]).resizable().scaledToFit().frame(width:g.size.width,height:g.size.height)
                            .scaleEffect(max(1,min(8,scale*zoom))).offset(x:origin.width+drag.width,y:origin.height+drag.height)
                    }.aspectRatio(1.1,contentMode:.fit).clipped()
                }
            }.contentShape(Rectangle())
                .gesture(MagnificationGesture().updating($zoom) { n,s,_ in s = n }.onEnded { scale = max(1,min(8,scale*$0)); if scale == 1 { origin = .zero } })
                .simultaneousGesture(DragGesture().updating($drag) { v,s,_ in if scale > 1 { s = v.translation } }.onEnded { event in
                    if scale > 1 { origin.width += event.translation.width; origin.height += event.translation.height }
                })
            Spacer()
        }
    }
}

struct PhotoExport:View {
    let entries:[DualEntry]
    @Environment(\.dismiss) private var dismiss
    @State private var codec = 0
    @State private var edge = 0
    @State private var text = ""
    @State private var progress = 0
    @State private var results = [URL]()
    @State private var running = false
    @State private var sharing = false
    @State private var task:Task<Void,Never>?
    @State private var failed = 0
    var body:some View {
        NavigationView {
            Form {
                Section {
                    Picker("格式",selection:$codec) { Text("JPEG").tag(0); Text("HEIC").tag(1); Text("PNG").tag(2) }
                    Picker("长边",selection:$edge) { Text("原尺寸（最高 10000）").tag(0); Text("3840").tag(3840); Text("1920").tag(1920); Text("1280").tag(1280) }
                    TextField("文字水印，留空跳过",text:$text)
                } footer:{ Text("导出静态副本。实况只导出封面，视频跳过。分享前请确认是否保留敏感信息。") }.disabled(running || !results.isEmpty)
                if !results.isEmpty && !running {
                    Button("分享或存储 \(results.count) 个文件") { sharing = true }
                } else if running {
                    ProgressView(value:Double(progress),total:Double(entries.count))
                    Button("停止") { task?.cancel() }
                } else { Button("开始导出") { start() } }
                if failed > 0 { Text("跳过或失败 \(failed) 项") }
            }.cameraForm().navigationTitle("批量导出").toolbar { Button("关闭") { dismiss() }.disabled(running) }
        }.navigationViewStyle(.stack).interactiveDismissDisabled(running)
            .sheet(isPresented:$sharing) { FileShare(items:results) }
            .onDisappear { if !sharing { task?.cancel(); for url in results { try? FileManager.default.removeItem(at:url) } } }
    }
    private func start() {
        let format = codec,limit = edge,mark = String(text.prefix(60)),items = entries
        progress = 0; failed = 0; running = true
        task = Task.detached(priority:.userInitiated) {
            for (i,item) in items.enumerated() {
                if Task.isCancelled || CaptureQueue.lowSpace { break }
                do {
                    let file = try await Self.export(item,format,limit,mark)
                    await MainActor.run { results.append(file) }
                } catch { await MainActor.run { failed += 1 } }
                await MainActor.run { progress = i+1 }
            }
            await MainActor.run { failed += max(0,items.count-progress); running = false }
        }
    }
    private static func export(_ entry:DualEntry,_ codec:Int,_ limit:Int,_ mark:String) async throws->URL {
        guard !entry.isVideo else { throw PlanError("跳过视频") }
        let media = try await AlbumMedia.load(entry,action:.watermark)
        var image = CIImage(cgImage:media.full)
        if limit > 0 {
            let k = min(1,CGFloat(limit)/max(image.extent.width,image.extent.height))
            image = image.applyingFilter("CILanczosScaleTransform",parameters:[kCIInputScaleKey:k,kCIInputAspectRatioKey:1])
        }
        if !mark.isEmpty {
            var p = AlbumEditPlan(); p.text = mark; p["大小"] = 100; p["透明度"] = 60
            image = p.finish(image,action:.watermark)
        }
        let file = AlbumMedia.temp(["jpg","heic","png"][codec]),space = CGColorSpaceCreateDeviceRGB()
        if codec == 0 { try StudioColor.context.writeJPEGRepresentation(of:image,to:file,colorSpace:space) }
        else if codec == 1 { try StudioColor.context.writeHEIFRepresentation(of:image,to:file,format:.RGBA8,colorSpace:space) }
        else { try StudioColor.context.writePNGRepresentation(of:image,to:file,format:.RGBA8,colorSpace:space) }
        return file
    }
}
