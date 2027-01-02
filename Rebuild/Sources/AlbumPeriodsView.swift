import UIKit
import Photos

/// 卡片、胶片条和快滑预览都按显示尺寸请求，复用时取消上一次的工作。
final class AlbumTile: UIImageView {
    private static let files:OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 2; q.qualityOfService = .userInitiated
        return q
    }()
    private var work:Operation?
    private var request:PHImageRequestID?
    private var generation = 0
    private var token = ""
    private let shade = CAGradientLayer()
    private let caption = UILabel()
    var index = -1

    override init(frame:CGRect) {
        super.init(frame:frame)
        clipsToBounds = true
        contentMode = .scaleAspectFill
        backgroundColor = UIColor(white:0.16,alpha:1)
        layer.cornerCurve = .continuous
        shade.colors = [UIColor.black.withAlphaComponent(0.58).cgColor,UIColor.clear.cgColor]
        caption.textColor = .white
    }
    required init?(coder:NSCoder) { fatalError() }
    deinit {
        if let id = request { PHImageManager.default().cancelImageRequest(id) }
        work?.cancel()
    }

    func stop() {
        generation &+= 1
        if let request = request { PHImageManager.default().cancelImageRequest(request) }
        request = nil; work?.cancel(); work = nil
        token = ""; image = nil; index = -1
    }

    func label(_ day:AlbumDay,annual:Bool) {
        if caption.superview == nil { layer.addSublayer(shade); addSubview(caption) }
        caption.text = annual ? "\(day.year)年" : "\(day.day)日"
        caption.font = .systemFont(ofSize:annual ? 25 : 15,weight:.bold)
        let x:CGFloat = annual ? 17 : 8
        caption.frame = CGRect(x:x,y:annual ? 14 : 3,width:max(1,bounds.width-x),height:annual ? 34 : 24)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shade.frame = CGRect(x:0,y:0,width:bounds.width,height:min(bounds.height,annual ? 98:54))
        CATransaction.commit()
        accessibilityLabel = annual ? caption.text : day.title
        isAccessibilityElement = true; accessibilityTraits = .button
    }

    func load(_ item:DualEntry, index:Int, pixels:CGFloat, network:Bool = false,
              fit:Bool = false, placeholder:UIImage? = nil) {
        let size = max(32,min(1400,pixels.rounded()))
        let hdr = AlbumDisplay.hdr
        AlbumDisplay.configure(self,enabled:hdr)
        let key = "\(hdr)|\(item.id)|\(item.ph?.modificationDate?.timeIntervalSince1970 ?? 0)|\(size)"
        if key == token { self.index = index; return }
        stop()
        token = key; self.index = index
        image = placeholder
        let stamp = generation
        if let asset = item.ph {
            let o = PHImageRequestOptions()
            AlbumDisplay.configure(image: o,enabled:hdr)
            o.isNetworkAccessAllowed = network
            o.resizeMode = .fast
            o.deliveryMode = network ? .opportunistic : .fastFormat
            request = PHImageManager.default().requestImage(for:asset,targetSize:CGSize(width:size,height:size),
                    contentMode:fit ? .aspectFit : .aspectFill,options:o) { [weak self] image,_ in
                guard let image = image else { return }
                DispatchQueue.main.async {
                    if self?.generation == stamp { self?.image = image }
                }
            }
        } else if case .file(let file) = item {
            let local = BlockOperation { [weak self] in
                let thumb = DualAlbumViewController.thumb(file,max:size)
                DispatchQueue.main.async { if self?.generation == stamp { self?.image = thumb } }
            }
            work = local; Self.files.addOperation(local)
        }
    }
}

private final class PeriodCell:UITableViewCell {
    let heading = UIButton(type:.system)
    var tiles = [AlbumTile]()
    var row:AlbumPeriodRow?
    var choose:((AlbumDay,Int,Bool)->Void)?
    private var entries = [DualEntry]()

    override init(style:UITableViewCell.CellStyle,reuseIdentifier:String?) {
        super.init(style:style,reuseIdentifier:reuseIdentifier)
        selectionStyle = .none; backgroundColor = .clear
        heading.setTitleColor(PanelPalette.text,for:.normal)
        heading.titleLabel?.font = .boldSystemFont(ofSize:21)
        heading.contentHorizontalAlignment = .left
        heading.addTarget(self,action:#selector(selectMonth),for:.touchUpInside)
        contentView.addSubview(heading)
    }
    required init?(coder:NSCoder) { fatalError() }

    func display(_ data:AlbumPeriodRow,_ pool:[DualEntry]) {
        row = data; entries = pool
        heading.isHidden = !data.heading
        heading.setTitle(data.days.first?.monthTitle,for:.normal)
        heading.accessibilityHint = "仅显示本月"
        while tiles.count < data.days.count {
            let tile = AlbumTile(frame:.zero)
            tile.isUserInteractionEnabled = true
            let tap = UITapGestureRecognizer(target:self,action:#selector(tapTile(_:)))
            let hold = UILongPressGestureRecognizer(target:self,action:#selector(holdTile(_:)))
            tap.require(toFail:hold)
            tile.addGestureRecognizer(tap); tile.addGestureRecognizer(hold)
            tiles.append(tile); contentView.addSubview(tile)
        }
        for (i,tile) in tiles.enumerated() {
            tile.isHidden = i >= data.days.count
            if tile.isHidden { tile.stop() }
        }
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let row = row, contentView.bounds.width > 60 else { return }
        let w = contentView.bounds.width
        heading.frame = CGRect(x:18,y:0,width:w-36,height:44)
        for (i,frame) in row.frames(width:w).enumerated() {
            let tile = tiles[i], day = row.days[i]
            tile.frame = frame; tile.layer.cornerRadius = row.annual ? 13:8
            tile.load(entries[day.index],index:day.index,pixels:frame.width*UIScreen.main.scale,network:true)
            tile.label(day,annual:row.annual)
            tile.accessibilityHint = row.annual ? "轻点查看月份，长按筛选全年" : "轻点定位照片，长按筛选当天"
        }
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        row = nil; entries = []; choose = nil; tiles.forEach { $0.stop() }
    }

    @objc private func selectMonth() {
        if let day = row?.days.first { choose?(day,1,true) }
    }
    @objc private func tapTile(_ g:UITapGestureRecognizer) { act(g,false) }
    @objc private func holdTile(_ g:UILongPressGestureRecognizer) { if g.state == .began { act(g,true) } }
    private func act(_ g:UIGestureRecognizer,_ filter:Bool) {
        guard let tile = g.view as? AlbumTile, let row = row,
              let day = row.days.first(where:{ $0.index == tile.index }) else { return }
        choose?(day,row.annual ? 0 : 2,filter)
    }
}

final class AlbumPeriodsView:UITableView, UITableViewDelegate, UITableViewDataSource {
    private var rows = [AlbumPeriodRow]()
    private var pool = [DualEntry]()
    var choose:((AlbumDay,Int,Bool)->Void)?
    init() {
        super.init(frame:.zero,style:.plain)
        separatorStyle = .none
        backgroundColor = PanelPalette.pageBg
        delegate = self; dataSource = self
        contentInset = UIEdgeInsets(top:12,left:0,bottom:124,right:0)
        estimatedRowHeight = 0
        register(PeriodCell.self,forCellReuseIdentifier:"period")
        isHidden = true
    }
    required init?(coder:NSCoder) { fatalError() }

    var focusedDay:AlbumDay? {
        let center = CGPoint(x:bounds.midX,y:bounds.minY + max(1,bounds.height-116)/2)
        let path = self.indexPathForRow(at:center) ?? indexPathsForVisibleRows?.last
        guard let i = path?.row, rows.indices.contains(i) else { return nil }
        let row = rows[i]
        let local = center.y - self.rectForRow(at:IndexPath(row:i,section:0)).minY
        let frames = row.frames(width:bounds.width)
        let nearest = frames.indices.min { abs(frames[$0].midY-local) < abs(frames[$1].midY-local) }
        return row.days[nearest ?? 0]
    }

    var visiblePhotos:[Int:UIImageView] {
        var result = [Int:UIImageView]()
        for case let cell as PeriodCell in visibleCells {
            for tile in cell.tiles where !tile.isHidden && tile.index >= 0 {
                result[tile.index] = tile
            }
        }
        return result
    }

    func display(_ data:[AlbumPeriodRow],entries:[DualEntry],focus:AlbumDay?) {
        rows = data; pool = entries
        guard !rows.isEmpty else { self.reloadData(); return }
        var position = rows.count-1
        if let focus = focus,let row = rows.firstIndex(where:{ row in
            row.days.contains(where:{ $0.contains(focus,period:row.annual ? 0:2) })
        }) {
            position = row
            // Use the actual photo under the user's gaze, even on days with multiple shots.
            let original = rows[row]
            if entries.indices.contains(focus.index) {
                let days = original.days.map { $0.contains(focus,period:original.annual ? 0:2) ? focus : $0 }
                rows[row] = AlbumPeriodRow(days:days,annual:original.annual,heading:original.heading)
            }
        }
        self.reloadData(); layoutIfNeeded()
        self.scrollToRow(at:IndexPath(row:position,section:0),at:.middle,animated:false)
    }
    func tableView(_ tableView:UITableView,numberOfRowsInSection section:Int) -> Int { rows.count }
    func tableView(_ tableView:UITableView,heightForRowAt indexPath:IndexPath) -> CGFloat {
        let row = rows[indexPath.row]
        let end = row.frames(width:bounds.width).map(\.maxY).max() ?? 0
        let continued = indexPath.row+1 < rows.count && !rows[indexPath.row+1].heading && !row.annual
        return end + (continued ? 3 : (row.annual ? 26:13))
    }
    func tableView(_ tableView:UITableView,cellForRowAt indexPath:IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier:"period",for:indexPath) as! PeriodCell
        cell.choose = choose; cell.display(rows[indexPath.row],pool)
        return cell
    }
}
