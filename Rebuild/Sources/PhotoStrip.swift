import UIKit

/// 整个图库是一条连续的系统滚动视图。只复用视口附近的图块，减速结束再加载全图。
final class PhotoStrip: UIScrollView, UIScrollViewDelegate {
    var choose: ((Int,Bool) -> Void)?
    private var entries = [DualEntry]()
    private var tiles = [Int:AlbumTile]()
    private var spare = [AlbumTile]()
    private var selected = 0
    private var scrubbing = false
    private var previousSize = CGSize.zero
    private var step:CGFloat { max(23,min(33,bounds.height*0.73)) }
    private var position:StripPosition { StripPosition(count:entries.count,stride:step) }
    private var centerX:CGFloat { bounds.width/2 }
    private var runningLayout = false
    private var lastRange:ClosedRange<Int>?
    private var marked = -1

    override init(frame:CGRect) {
        super.init(frame:frame)
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        isDirectionalLockEnabled = true
        decelerationRate = .normal
        scrollsToTop = false
        delegate = self
        isAccessibilityElement = true; accessibilityLabel = "照片胶片条"; accessibilityTraits = .adjustable
        addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(pick(_:))))
    }
    required init?(coder:NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != previousSize { resize() }
    }

    private func resize() {
        guard !runningLayout, bounds.width > 0 else { return }
        runningLayout = true
        previousSize = bounds.size
        contentSize = CGSize(width:bounds.width+CGFloat(max(0,entries.count-1))*step,height:bounds.height)
        contentOffset = CGPoint(x:CGFloat(selected)*step,y:0)
        runningLayout = false
        drawTiles(force:true)
    }

    func show(_ items:[DualEntry],_ value:Int) {
        guard !scrubbing, items.indices.contains(value) else { return }
        entries = items; selected = value
        resize()
    }

    /// 手势中，外面的详情页不再回写滚动位置。
    func stopScrub() {
        guard scrubbing else { return }
        scrubbing = false
        self.setContentOffset(contentOffset,animated:false)
        choose?(selected,true)
    }

    func thumbnail(at index:Int) -> UIImage? { tiles[index]?.image }

    private func drawTiles(force:Bool = false) {
        guard !entries.isEmpty,bounds.width > 0 else { return }
        let half = Int(ceil(centerX/step))+2
        let range = max(0,selected-half)...min(entries.count-1,selected+half)
        guard force || lastRange != range || marked != selected else { return }
        for i in Array(tiles.keys) where !range.contains(i) {
            if let tile = tiles.removeValue(forKey:i) {
                tile.stop(); tile.isHidden = true; spare.append(tile)
            }
        }
        for i in range {
            let existing = tiles[i]
            if existing != nil && !force && i != marked && i != selected { continue }
            let tile = existing ?? spare.popLast() ?? AlbumTile(frame:.zero)
            if tile.superview == nil { addSubview(tile) }
            tile.isHidden = false
            tile.layer.cornerRadius = 3
            tile.layer.borderWidth = i == selected ? 1.5 : 0
            tile.layer.borderColor = UIColor.white.cgColor
            let gap:CGFloat = i == selected ? 0 : 4
            tile.frame = CGRect(x:centerX+(CGFloat(i)-0.5)*step+1,y:gap,width:step-2,height:max(1,bounds.height-2*gap))
            tile.load(entries[i],index:i,pixels:120)
            tiles[i] = tile
        }
        accessibilityValue = "第 \(selected+1) 项，共 \(entries.count) 项"
        lastRange = range; marked = selected
    }

    @objc private func pick(_ gesture:UITapGestureRecognizer) {
        guard !entries.isEmpty else { return }
        jump(position.index(at:gesture.location(in:self).x-centerX))
    }
    override func accessibilityIncrement() { jump(selected+1) }
    override func accessibilityDecrement() { jump(selected-1) }
    private func jump(_ index:Int) {
        guard entries.indices.contains(index) else { return }
        scrubbing = false; selected = index
        self.setContentOffset(CGPoint(x:CGFloat(index)*step,y:0),animated:false)
        drawTiles()
        choose?(index,true)
    }
    func scrollViewWillBeginDragging(_ s:UIScrollView) { scrubbing = true }
    func scrollViewDidScroll(_ s:UIScrollView) {
        guard scrubbing,!runningLayout,!entries.isEmpty else { return }
        let i = position.index(at:contentOffset.x)
        guard i != selected else { return }
        selected = i; drawTiles()
        choose?(i,false)
    }
    func scrollViewWillEndDragging(_ s:UIScrollView,withVelocity velocity:CGPoint,targetContentOffset:UnsafeMutablePointer<CGPoint>) {
        targetContentOffset.pointee.x = position.target(targetContentOffset.pointee.x)
    }
    func scrollViewDidEndDragging(_ s:UIScrollView,willDecelerate decelerate:Bool) {
        if !decelerate { finish() }
    }
    func scrollViewDidEndDecelerating(_ s:UIScrollView) { finish() }
    private func finish() {
        guard scrubbing else { return }
        jump(position.index(at:contentOffset.x))
    }
}
