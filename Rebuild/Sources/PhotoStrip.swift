import UIKit
import Photos

/// 固定数量的缩略图。拖动中保留当前映射，避免手指未动时选中项继续向前跑。
final class PhotoStrip: UIView {
    var choose: ((Int,Bool) -> Void)?
    private var first = 0, count = 0
    private let tiles = (0..<11).map { _ in UIImageView() }
    private var ids = [String](repeating:"",count:11)
    private var requests = [PHImageRequestID?](repeating:nil,count:11)
    private var dragging = false
    override init(frame:CGRect) {
        super.init(frame:frame)
        for tile in tiles {
            tile.contentMode = .scaleAspectFill
            tile.clipsToBounds = true
            tile.layer.cornerRadius = 4
            tile.layer.borderColor = UIColor.white.cgColor
            tile.backgroundColor = UIColor(white:0.16,alpha:1)
            addSubview(tile)
        }
        addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(pick(_:))))
        addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(pick(_:))))
    }
    required init?(coder:NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width/CGFloat(tiles.count)
        for (i,tile) in tiles.enumerated() {
            let gap:CGFloat = tile.layer.borderWidth > 0 ? 0:4
            tile.frame = CGRect(x:CGFloat(i)*w+1,y:gap,width:max(1,w-2),height:max(1,bounds.height-2*gap))
        }
    }

    func show(_ entries:[DualEntry],_ selected:Int) {
        count = entries.count
        if !dragging { first = selected-tiles.count/2 }
        for (i,tile) in tiles.enumerated() {
            let index = first+i
            tile.layer.borderWidth = index == selected ? 2:0
            tile.isHidden = !entries.indices.contains(index)
            guard !tile.isHidden else { continue }
            let entry = entries[index]
            let key = entry.id + String(entry.ph?.modificationDate?.timeIntervalSince1970 ?? 0)
            guard key != ids[i] else { continue }
            ids[i] = key
            if let prior = requests[i] { PHImageManager.default().cancelImageRequest(prior) }
            tile.image = nil
            if let asset = entry.ph {
                requests[i] = PHImageManager.default().requestImage(for:asset,targetSize:CGSize(width:108,height:108),contentMode:.aspectFill,options:nil) { [weak self] image,_ in
                    if self?.ids[i] == key { self?.tiles[i].image = image }
                }
            } else if case .file(let item) = entry {
                DispatchQueue.global(qos:.utility).async { [weak self] in
                    let image = DualAlbumViewController.thumb(item,max:140)
                    DispatchQueue.main.async { if self?.ids[i] == key { self?.tiles[i].image = image } }
                }
            }
        }
        setNeedsLayout()
    }

    @objc private func pick(_ g:UIGestureRecognizer) {
        guard count > 0 else { return }
        let idx = Int(g.location(in:self).x/max(1,bounds.width)*CGFloat(tiles.count))
        dragging = g.state == .began || g.state == .changed
        choose?(min(count-1,max(0,first+idx)),!dragging)
    }
}
