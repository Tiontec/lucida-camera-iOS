import SwiftUI
import Combine
import Photos

/// 只在调用页能访问的资源中统计，方案作品和有限照片授权共用同一边界。
struct AlbumGroup: Identifiable {
    let name: String
    let symbol: String
    var items: [DualEntry]
    let id = UUID()
}

/// Only the classic optics need the positions of the existing album covers.
/// Weak references keep the lifetime and cancellation of each photo in SwiftUI.
private struct AlbumGlassCover: UIViewRepresentable {
    let image:UIImage
    let sources:NSHashTable<UIImageView>?
    let hdr:Bool
    func makeUIView(context:Context) -> UIImageView {
        let cover = UIImageView()
        cover.contentMode = .scaleAspectFill
        cover.clipsToBounds = true
        cover.layer.cornerRadius = 21
        cover.setContentCompressionResistancePriority(.defaultLow, for:.horizontal)
        cover.setContentCompressionResistancePriority(.defaultLow, for:.vertical)
        sources?.add(cover)
        return cover
    }
    func updateUIView(_ view:UIImageView,context:Context) {
        AlbumDisplay.configure(view,enabled:hdr)
        view.image = image
    }
}

private struct AlbumCover: View {
    let sources:NSHashTable<UIImageView>?
    let entry: DualEntry?
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?
    @State private var hdr = AlbumDisplay.hdr
    @State private var ticket = UUID()
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(white:0.14)
                if let image = image {
                    AlbumGlassCover(image:image,sources:sources,hdr:hdr)
                        .frame(width:geo.size.width,height:geo.size.height)
                }
            }.frame(width:geo.size.width,height:geo.size.height).clipped()
        }.onAppear {
            if image == nil || hdr != AlbumDisplay.hdr { load() }
        }.onReceive(NotificationCenter.default.publisher(for:.albumRangeChanged)) { _ in
            load()
        }.onDisappear { cancel() }
    }
    private func cancel() {
        ticket = UUID()
        if let request = request { PHImageManager.default().cancelImageRequest(request) }
        request = nil
    }
    @MainActor private func load() {
        cancel()
        guard let asset = entry?.ph else { return }
        hdr = AlbumDisplay.hdr
        let options = PHImageRequestOptions()
        AlbumDisplay.configure(image: options,enabled:hdr)
        options.resizeMode = .fast
        let token = ticket
        request = PHImageManager.default().requestImage(for:asset,targetSize:CGSize(width:360,height:360),contentMode:.aspectFill,options:options) { value,_ in
            DispatchQueue.main.async {
                if token == ticket,let value = value { image = value }
            }
        }
    }
}

struct AlbumCatalog: View {
    @ObservedObject var index: AlbumIndex
    let search: Bool
    let sources:NSHashTable<UIImageView>?
    let headerHeight:CGFloat
    let select: (String,Set<String>,CGRect?) -> Void
    let tools: (Int) -> Void
    init(index:AlbumIndex,search:Bool,sources:NSHashTable<UIImageView>?,headerHeight:CGFloat,
         select:@escaping (String,Set<String>,CGRect?)->Void,tools:@escaping (Int)->Void) {
        self.sources = sources; self.headerHeight = headerHeight
        self.index = index; self.search = search; self.select = select; self.tools = tools
    }
    private var entries:[DualEntry] { index.entries }
    private var groups:[AlbumGroup] { index.groups }
    private var albums:[AlbumGroup] { index.albums }
    private var ready:Bool { index.ready }
    @State private var searchToken = UUID()
    @State private var query = ""
    @State private var message = ""
    @FocusState private var focused: Bool
    private let grid = [GridItem(.flexible()),GridItem(.flexible())]

    private func find() {
        let input = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        focused = false
        message = "正在查找…"
        let run = UUID()
        searchToken = run
        let pool = entries, categories = groups + albums
        DispatchQueue.global(qos:.userInitiated).async {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier:"zh_CN")
            fmt.dateFormat = "yyyy-MM-dd yyyy年M月d日 EEEE"
            let names = categories.filter { $0.name.localizedCaseInsensitiveContains(input) }
            var ids = Set(names.flatMap { $0.items.map(\.id) })
            for entry in pool {
                if let date = entry.captured,fmt.string(from:date).contains(input) { ids.insert(entry.id); continue }
                let name = entry.ph.flatMap { PHAssetResource.assetResources(for:$0).first?.originalFilename } ?? entry.id
                if name.localizedCaseInsensitiveContains(input) { ids.insert(entry.id) }
            }
            let result = ids
            DispatchQueue.main.async {
                guard searchToken == run else { return }
                if result.isEmpty { message = "没有找到匹配项目" } else { message = ""; select(input,result,nil) }
            }
        }
    }

    private func tiles(_ list:[AlbumGroup]) -> some View {
        ScrollView(.horizontal,showsIndicators:false) {
            LazyHStack(spacing:10) {
                ForEach(list) { group in
                    GeometryReader { anchor in
                        let origin = anchor.frame(in:.named("albumPage"))
                        Button { select(group.name,Set(group.items.map(\.id)),origin) } label:{
                            ZStack(alignment:.bottomLeading) {
                                AlbumCover(sources:sources,entry:group.items.first)
                                LinearGradient(colors:[.clear,.black.opacity(0.86)],startPoint:.center,endPoint:.bottom)
                                VStack(alignment:.leading,spacing:4) {
                                    Image(systemName:group.symbol).font(.headline)
                                    Text(group.name).font(.subheadline.bold()).lineLimit(1)
                                    Text("\(group.items.count) 项").font(.caption)
                                }.padding(12)
                            }.frame(width:134,height:158).clipShape(RoundedRectangle(cornerRadius:21,style:.continuous))
                        }.disabled(group.items.isEmpty)
                    }.frame(width:134,height:158)
                }
            }.frame(height:158)
        }
    }

    private var mediaGrid:some View {
        LazyVGrid(columns:grid,spacing:8) {
            ForEach(Array(groups.dropFirst(4))) { group in
                GeometryReader { anchor in
                    let origin = anchor.frame(in:.named("albumPage"))
                    Button { select(group.name,Set(group.items.map(\.id)),origin) } label:{
                        HStack(spacing:7) {
                            Image(systemName:group.symbol).foregroundColor(.yellow).frame(width:22)
                            Text(group.name).lineLimit(1)
                            Spacer(minLength:0)
                            Text("\(group.items.count)").foregroundColor(.secondary).monospacedDigit()
                        }.font(.subheadline).minimumScaleFactor(0.72).padding(.horizontal,11).frame(height:45)
                        .background(Color(white:1).opacity(0.085)).clipShape(Capsule())
                    }.disabled(group.items.isEmpty)
                }.frame(height:45)
            }
        }
    }

    var body: some View {
        GeometryReader { geometry in
            page(padding:geometry.safeAreaInsets.top + headerHeight)
                .ignoresSafeArea(.container,edges:.top)
        }
    }

    private func page(padding:CGFloat) -> some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                if search {
                    HStack {
                        Image(systemName:"magnifyingglass")
                        TextField("日期、文件名、相簿或媒体类型",text:$query).focused($focused).submitLabel(.search).onSubmit(find)
                        Button("搜索",action:find).foregroundColor(.yellow).disabled(!ready || message == "正在查找…")
                    }.padding().background(PanelMaterial()).clipShape(Capsule())
                    if !message.isEmpty { Text(message).font(.footnote).foregroundColor(.secondary) }
                }
                if !ready { ProgressView("正在整理图库") }
                if ready {
                    Text("常用").font(.title3.bold())
                    tiles(Array(groups.prefix(4)))
                    if !albums.isEmpty {
                        Text("相簿").font(.title3.bold())
                        tiles(albums)
                    }
                    Text("媒体类型").font(.title3.bold())
                    mediaGrid
                    Text("浏览与整理").font(.title3.bold())
                    ForEach(Array(["拍摄地图","本机相簿","RAW 与 ProRAW","机型、个人方案与查重"].enumerated()),id:\.offset) { index,title in
                        Button { tools(index) } label:{
                            HStack { Text(title); Spacer(); Image(systemName:"chevron.right").foregroundColor(.secondary) }
                                .padding(14).background(Color(white:1).opacity(0.085)).clipShape(RoundedRectangle(cornerRadius:16))
                        }
                    }
                }
            }.padding(.horizontal,14).padding(.top,padding+12).padding(.bottom,116)
        }.coordinateSpace(name:"albumPage").foregroundColor(.white).preferredColorScheme(.dark)
        .onAppear { focused = search }
        .onReceive(NotificationCenter.default.publisher(for:AlbumIndex.tabChanged)) { note in
            guard search else { return }
            focused = (note.object as? Int) == 2
            if !focused { searchToken = UUID(); message = "" }
        }
        .onDisappear { searchToken = UUID() }
    }
}

/// 图库、搜索和精选集共享同一份只读条目与分类。方案作品和无读取权限时用独立索引。
final class AlbumIndex: ObservableObject {
    static let tabChanged = Notification.Name("lucida.album.tab")
    let entries: [DualEntry]
    @Published private(set) var groups = [AlbumGroup]()
    @Published private(set) var albums = [AlbumGroup]()
    @Published private(set) var ready = false
    private static let worker = DispatchQueue(label:"lucida.album.catalog",qos:.utility)

    init(_ entries:[DualEntry], completed:((AlbumIndex)->Void)? = nil) {
        self.entries = entries
        Self.worker.async { [weak self] in
            guard self != nil else { return }
            let result = Self.catalog(entries)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.groups = result.0; self.albums = result.1; self.ready = true
                completed?(self)
            }
        }
    }

    private static func catalog(_ all:[DualEntry]) -> ([AlbumGroup],[AlbumGroup]) {
        var kinds = [AlbumGroup]()
        func group(_ name:String,_ icon:String,_ test:(DualEntry)->Bool) {
            kinds.append(AlbumGroup(name:name,symbol:icon,items:all.filter(test)))
        }
        let known = Set(DualLibrary.ids)
        let week = Calendar.current.date(byAdding:.day,value:-7,to:Date()) ?? Date()
        group("个人收藏","heart.fill") { $0.ph?.isFavorite == true }
        group("最近 7 天","calendar") { ($0.captured ?? .distantPast) >= week }
        group("澄影记录","camera.fill") { known.contains($0.id) || $0.ph == nil }
        group("已编辑","slider.horizontal.3") { $0.ph?.hasAdjustments == true }
        group("视频","video") { $0.isVideo }
        group("实况照片","livephoto") { $0.isLive }
        group("照片","photo") { !$0.isVideo && !$0.isLive }
        group("人像","person.crop.rectangle") { $0.ph?.mediaSubtypes.contains(.photoDepthEffect) == true }
        group("全景照片","pano") { $0.ph?.mediaSubtypes.contains(.photoPanorama) == true }
        group("延时摄影","timelapse") { $0.ph?.mediaSubtypes.contains(.videoTimelapse) == true }
        group("慢动作","slowmo") { $0.ph?.mediaSubtypes.contains(.videoHighFrameRate) == true }
        group("截屏","rectangle.dashed") { $0.ph?.mediaSubtypes.contains(.photoScreenshot) == true }
        group("录屏","record.circle") { $0.ph?.mediaSubtypes.contains(.videoScreenRecording) == true }
        group("连拍快照","square.stack.3d.up") { $0.ph?.burstIdentifier != nil }
        group("HDR","sun.max") { $0.ph?.mediaSubtypes.contains(.photoHDR) == true }
        group("带位置","mappin") { $0.ph?.location != nil }
        guard PhotoSaver.canRead, !all.isEmpty else { return (kinds,[]) }
        var indexed = [String:DualEntry](minimumCapacity:all.count)
        for entry in all { indexed[entry.id] = entry }
        func members(_ collection:PHAssetCollection) -> [DualEntry] {
            var items = [DualEntry]()
            PHAsset.fetchAssets(in:collection,options:nil).enumerateObjects { asset,_,_ in
                if let item = indexed[asset.localIdentifier] { items.append(item) }
            }
            return items
        }
        let smart:[(PHAssetCollectionSubtype,String,String)] = [
            (.smartAlbumSelfPortraits,"自拍","person.crop.square"),
            (.smartAlbumAnimated,"动图","square.stack"),
            (.smartAlbumCinematic,"电影效果","film")
        ]
        for (type,name,icon) in smart {
            if let set = PHAssetCollection.fetchAssetCollections(with:.smartAlbum,subtype:type,options:nil).firstObject {
                kinds.append(AlbumGroup(name:name,symbol:icon,items:members(set)))
            }
        }
        var albums = [AlbumGroup]()
        PHAssetCollection.fetchAssetCollections(with:.album,subtype:.any,options:nil).enumerateObjects { set,_,_ in
            let list = members(set)
            if !list.isEmpty { albums.append(AlbumGroup(name:set.localizedTitle ?? "相簿",symbol:"rectangle.stack",items:list)) }
        }
        return (kinds,albums)
    }

}
