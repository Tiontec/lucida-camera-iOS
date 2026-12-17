import UIKit

/// Draft selections never touch the camera until the user finishes.
final class CameraSetup: UIViewController {
    var completed:(() -> Void)?
    private let accent = UIColor(red:1,green:0.84,blue:0.04,alpha:1)
    private let page = UIStackView(), scroll = UIScrollView()
    private let back = UIButton(type:.system), nextButton = UIButton(type:.system)
    private let stepLabel = UILabel(), progress = UIProgressView(progressViewStyle:.default)
    private var step = 0, quality = 0, ratio = 0, format = 0, style = 0
    private var grid = true, level = false, live = false
    private var leaving = false
    private let ratios = ["16:9","4:3","1:1"]
    private let qualities = ["日常拍摄","流畅运动","高清细节"]

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white:0.045,alpha:1)
        view.tintColor = accent
        overrideUserInterfaceStyle = .dark
        let skip = UIButton(type:.system)
        skip.setTitle("跳过",for:.normal)
        skip.setTitleColor(.white,for:.normal)
        skip.addAction(UIAction { [weak self] _ in self?.finish(save:false) },for:.touchUpInside)
        back.setImage(UIImage(systemName:"chevron.left"),for:.normal)
        back.accessibilityLabel = "上一步"
        back.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            self.step = max(0,self.step-1); self.render()
        },for:.touchUpInside)
        stepLabel.font = .monospacedDigitSystemFont(ofSize:14,weight:.semibold)
        stepLabel.textColor = .secondaryLabel; stepLabel.textAlignment = .center
        progress.progressTintColor = accent
        nextButton.backgroundColor = accent; nextButton.layer.cornerRadius = 18; nextButton.layer.cornerCurve = .continuous
        nextButton.setTitleColor(.black,for:.normal); nextButton.titleLabel?.font = .preferredFont(forTextStyle:.headline)
        nextButton.addAction(UIAction { [weak self] _ in
            guard let self = self else { return }
            if self.step == 2 { self.finish(save:true) } else { self.step += 1; self.render() }
        },for:.touchUpInside)
        let top = UIStackView(arrangedSubviews:[back,stepLabel,skip])
        page.axis = .vertical; page.spacing = 14; page.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(page)
        let stack = UIStackView(arrangedSubviews:[top,progress,scroll,nextButton])
        stack.axis = .vertical; stack.spacing = 12; stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let g = view.safeAreaLayoutGuide, c = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo:g.topAnchor,constant:4),
            stack.leadingAnchor.constraint(equalTo:g.leadingAnchor,constant:22),
            stack.trailingAnchor.constraint(equalTo:g.trailingAnchor,constant:-22),
            stack.bottomAnchor.constraint(equalTo:g.bottomAnchor,constant:-18),
            top.heightAnchor.constraint(equalToConstant:44),
            skip.widthAnchor.constraint(equalToConstant:58),back.widthAnchor.constraint(equalTo:skip.widthAnchor),
            nextButton.heightAnchor.constraint(greaterThanOrEqualToConstant:54),
            page.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor),
            page.leadingAnchor.constraint(equalTo:c.leadingAnchor),page.trailingAnchor.constraint(equalTo:c.trailingAnchor),
            page.topAnchor.constraint(equalTo:c.topAnchor,constant:18),page.bottomAnchor.constraint(equalTo:c.bottomAnchor,constant:-16)])
        render()
    }

    private func label(_ text:String,_ style:UIFont.TextStyle,_ color:UIColor = .white)->UILabel {
        let l = UILabel(); l.font = .preferredFont(forTextStyle:style); l.textColor = color
        l.numberOfLines = 0; l.text = text; l.adjustsFontForContentSizeCategory = true
        return l
    }
    private func option(_ title:String,_ note:String,_ icon:String,_ selected:Bool,_ tap:@escaping ()->Void) {
        let card = UIButton(type:.custom)
        card.accessibilityLabel = title; card.accessibilityHint = note
        if selected { card.accessibilityTraits.insert(.selected) }
        card.backgroundColor = selected ? accent.withAlphaComponent(0.1) : UIColor(white:0.12,alpha:1)
        card.layer.cornerRadius = 19; card.layer.cornerCurve = .continuous
        card.layer.borderWidth = selected ? 1.4 : 0; card.layer.borderColor = accent.cgColor
        let symbol = UIImageView(image:UIImage(systemName:icon))
        symbol.tintColor = selected ? accent : .white; symbol.contentMode = .scaleAspectFit
        let text = UIStackView(arrangedSubviews:[label(title,.headline),label(note,.subheadline,.secondaryLabel)])
        text.axis = .vertical; text.spacing = 5
        let tick = UIImageView(image:UIImage(systemName:selected ? "checkmark.circle.fill":"circle"))
        tick.tintColor = selected ? accent : .tertiaryLabel; tick.contentMode = .scaleAspectFit
        let row = UIStackView(arrangedSubviews:[symbol,text,tick])
        row.alignment = .center; row.spacing = 14; row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false; card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo:card.topAnchor,constant:17),row.bottomAnchor.constraint(equalTo:card.bottomAnchor,constant:-17),
            row.leadingAnchor.constraint(equalTo:card.leadingAnchor,constant:16),row.trailingAnchor.constraint(equalTo:card.trailingAnchor,constant:-16),
            symbol.widthAnchor.constraint(equalToConstant:28),tick.widthAnchor.constraint(equalToConstant:23)])
        card.addAction(UIAction { _ in tap() },for:.touchUpInside)
        page.addArrangedSubview(card)
    }
    private func segmented(_ title:String,_ items:[String],_ current:Int,_ change:@escaping (Int)->Void) {
        let selector = UISegmentedControl(items:items)
        selector.selectedSegmentIndex = current; selector.selectedSegmentTintColor = accent
        selector.setTitleTextAttributes([.foregroundColor:UIColor.black],for:.selected)
        selector.accessibilityLabel = title
        selector.addAction(UIAction { [weak selector] _ in change(selector?.selectedSegmentIndex ?? 0) },for:.valueChanged)
        page.addArrangedSubview(label(title,.headline)); page.addArrangedSubview(selector)
        selector.heightAnchor.constraint(greaterThanOrEqualToConstant:40).isActive = true
    }
    private func toggle(_ title:String,_ value:Bool,_ change:@escaping (Bool)->Void) {
        let sw = UISwitch(); sw.isOn = value; sw.onTintColor = accent; sw.accessibilityLabel = title
        sw.addAction(UIAction { [weak sw] _ in change(sw?.isOn ?? false) },for:.valueChanged)
        let row = UIStackView(arrangedSubviews:[label(title,.body),sw]); row.alignment = .center
        page.addArrangedSubview(row)
    }
    private let sample = UIImageView()
    private func updateSample() {
        let size = CGSize(width:304,height:148)
        sample.image = UIGraphicsImageRenderer(size:size).image { ctx in
            let w:CGFloat = [73.125,97.5,130][ratio]
            let f = CGRect(x:(304-w)/2,y:9,width:w,height:130)
            let c = ctx.cgContext
            c.saveGState(); c.clip(to:f)
            let colors = [UIColor.systemIndigo.cgColor,UIColor.systemOrange.cgColor] as CFArray
            if let grad = CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:colors,locations:nil) {
                c.drawLinearGradient(grad,start:.zero,end:CGPoint(x:0,y:135),options:[])
            }
            UIColor.systemYellow.setFill(); c.fillEllipse(in:CGRect(x:155,y:51,width:26,height:26))
            UIColor(white:0.08,alpha:0.84).setFill()
            c.move(to:CGPoint(x:70,y:60)); c.addLine(to:CGPoint(x:160,y:123))
            c.addLine(to:CGPoint(x:230,y:66)); c.addLine(to:CGPoint(x:230,y:150))
            c.addLine(to:CGPoint(x:70,y:150)); c.closePath(); c.fillPath()
            if grid {
                c.setStrokeColor(UIColor.white.withAlphaComponent(0.6).cgColor); c.setLineWidth(0.6)
                for t:CGFloat in [1.0/3.0,2.0/3.0] {
                    c.move(to:CGPoint(x:f.minX+w*t,y:f.minY)); c.addLine(to:CGPoint(x:f.minX+w*t,y:f.maxY))
                    c.move(to:CGPoint(x:f.minX,y:f.minY+f.height*t)); c.addLine(to:CGPoint(x:f.maxX,y:f.minY+f.height*t))
                }
                c.strokePath()
            }
            if level { UIColor.systemYellow.setFill(); c.fill(CGRect(x:131,y:73,width:42,height:2)) }
            if live { UIColor.systemYellow.setStroke(); c.strokeEllipse(in:CGRect(x:f.minX+6,y:15,width:11,height:11)) }
            c.restoreGState()
            let text = ratios[ratio]+"  "+(format == 1 ? "HEIF":"JPEG")
            (text as NSString).draw(at:CGPoint(x:4,y:67),withAttributes:[.font:UIFont.systemFont(ofSize:12),.foregroundColor:UIColor.white])
        }
    }
    private func render(keepPosition:Bool = false) {
        page.arrangedSubviews.forEach { $0.removeFromSuperview() }
        back.isEnabled = step > 0; back.alpha = step == 0 ? 0 : 1
        stepLabel.text = "澄影   \(step+1) / 3"; progress.setProgress(Float(step+1)/3,animated:true)
        nextButton.setTitle(step == 2 ? "保存并开始拍摄" : "下一步",for:.normal)
        let titles = ["欢迎使用澄影","设置取景和照片","选择界面风格"]
        let subtitles = ["先选一个常用的拍摄规格。之后可以在取景器左上角随时更改。",
            "网格和水平仪只辅助构图，不会出现在成片中。","进入相机后，可以在「设置 → 个人方案」保存、导入和切换整套设置。"]
        page.addArrangedSubview(label(titles[step],.largeTitle))
        page.addArrangedSubview(label(subtitles[step],.body,.secondaryLabel))
        if step == 0 {
            let notes = ["1080p · 30 帧，兼顾清晰度和空间","1080p · 60 帧，适合运动和宠物","4K · 30 帧，占用更多存储空间"]
            for i in qualities.indices {
                option(qualities[i],notes[i],["camera","figure.run","viewfinder"][i],quality == i) { [weak self] in
                    self?.quality = i; self?.render(keepPosition:true)
                }
            }
            let load = UIButton(type:.system)
            load.setTitle("已有方案？从 JSON 导入",for:.normal)
            load.heightAnchor.constraint(greaterThanOrEqualToConstant:44).isActive = true
            load.addAction(UIAction { [weak self] _ in self?.importPlan() },for:.touchUpInside)
            page.addArrangedSubview(load)
            page.addArrangedSubview(label("设备不支持所选规格时会自动降档。跳过将使用默认设置。",.footnote,.secondaryLabel))
        } else if step == 1 {
            sample.contentMode = .scaleAspectFit; sample.accessibilityLabel = "取景效果示意"
            sample.heightAnchor.constraint(equalToConstant:148).isActive = true
            page.addArrangedSubview(sample); updateSample()
            segmented("画幅",ratios,ratio) { [weak self] in self?.ratio = $0; self?.updateSample() }
            segmented("静态照片格式",["JPEG","HEIF"],format) { [weak self] in self?.format = $0; self?.updateSample() }
            toggle("取景网格线",grid) { [weak self] in self?.grid = $0; self?.updateSample() }
            toggle("水平仪",level) { [weak self] in self?.level = $0; self?.updateSample() }
            toggle("实况照片",live) { [weak self] in self?.live = $0; self?.updateSample() }
            page.addArrangedSubview(label("JPEG 兼容性更好，HEIF 更省空间。实况会额外记录短视频和声音。",.footnote,.secondaryLabel))
        } else {
            let names = ["液态玻璃","毛玻璃","简洁深色"]
            let notes = ["iOS 26 及以上优先使用系统玻璃","用柔和的模糊背景衬托按钮","关闭玻璃效果，减少画面干扰"]
            for i in names.indices {
                option(names[i],notes[i],["drop","square.stack","moon"][i],style == i) { [weak self] in
                    self?.style = i; self?.render(keepPosition:true)
                }
            }
            page.addArrangedSubview(label("开始拍摄时会申请相机和麦克风权限。麦克风用于录像和实况收音。",.footnote,.secondaryLabel))
        }
        if !keepPosition { scroll.contentOffset = .zero; UIAccessibility.post(notification:.screenChanged,argument:page.arrangedSubviews.first) }
    }
    private func importPlan() {
        let manager = PlanManager(style:.insetGrouped)
        manager.onboarding = true
        manager.applyPlan = { [weak self] plan,done in
            plan.apply(); done(true,nil)
            self?.dismiss(animated:true) { [weak self] in self?.finish(save:false) }
        }
        present(UINavigationController(rootViewController:manager),animated:true)
    }
    private func finish(save:Bool) {
        guard !leaving else { return }
        leaving = true
        if save {
            let values = ["res":quality == 2 ? "2160":"1080","fps":quality == 1 ? "60":"30",
                          "sLiveFps":quality == 1 ? "60":"30","ratio":ratios[ratio],"heif":format == 1 ? "1":"0",
                          "grid":grid ? "1":"0","level":level ? "1":"0","live":live ? "1":"0",
                          "glassStyle":["liquid","frosted","plain"][style]]
            for (key,value) in values { SettingsStore.set(key,value) }
        }
        CameraFirstRun.finish(.standard)
        completed?()
    }
}
