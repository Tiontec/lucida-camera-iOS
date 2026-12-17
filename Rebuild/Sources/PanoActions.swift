import UIKit

/// 全景的共用操作：列表页和查看页都会用到，写在一起，两处的文案和行为就不会跑偏。
extension UIViewController {
    func panoAlert(_ title: String, _ message: String) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "好", style: .default))
        present(a, animated: true)
    }

    /// 重命名：弹出输入框，确认后写进索引，再回调新名字
    func panoRename(_ m: PanoMeta, done: @escaping (String) -> Void) {
        let a = UIAlertController(title: "重命名", message: nil, preferredStyle: .alert)
        a.addTextField { tf in tf.text = m.name; tf.clearButtonMode = .whileEditing; tf.returnKeyType = .done }
        a.addAction(UIAlertAction(title: "取消", style: .cancel))
        a.addAction(UIAlertAction(title: "好", style: .default) { [weak self, weak a] _ in
            var nm = (a?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespaces)
            if nm.isEmpty { return }
            if nm.count > 60 { nm = String(nm.prefix(60)) }
            do { try PanoStore.shared.rename(m.id, nm) } catch { self?.panoAlert("重命名失败", error.localizedDescription); return }
            done(nm)
        })
        present(a, animated: true)
    }

    func panoConfirmDelete(_ m: PanoMeta, done: @escaping () -> Void) {
        let msg = "会从本机删除这份全景。" + (m.exported > 0 ? "你之前导出过 .sphere 文件，那份不受影响。" : "它还没有导出过，删除后无法找回。")
        let a = UIAlertController(title: "删除「\(m.name)」？", message: msg, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "取消", style: .cancel))
        a.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
            do { try PanoStore.shared.delete(m.id) } catch { self?.panoAlert("删除失败", error.localizedDescription); return }
            done()
        })
        present(a, animated: true)
    }

    /// 导出菜单：.sphere（推荐）或只导出全景图 JPG
    func panoExportMenu(_ m: PanoMeta, source: UIView?) {
        let s = UIAlertController(title: "导出「\(m.name)」", message: nil, preferredStyle: .actionSheet)
        s.addAction(UIAlertAction(title: "导出 .sphere 文件（推荐）", style: .default) { [weak self] _ in self?.panoExport(m, sphere: true, source: source) })
        for (name,mode) in [("小行星 JPG",SphereOutput.Mode.planet),("淡化三脚架与底部遮挡",.patch),("自动校正地平线",.level)] {
            s.addAction(UIAlertAction(title:name,style:.default) { _ in self.panoExport(m,sphere:false,source:source,mode:mode) })
        }
        s.addAction(UIAlertAction(title: "全景 JPG（含 GPano 元数据）", style: .default) { [weak self] _ in self?.panoExport(m, sphere: false, source: source) })
        s.addAction(UIAlertAction(title: "取消", style: .cancel))
        panoAnchor(s, source)
        present(s, animated: true)
    }

    /// 生成文件 → 系统分享面板（存到「文件」、AirDrop、发给别人都在里面）；真的分享 / 保存成功后才标记「已导出」
    func panoExport(_ m: PanoMeta, sphere: Bool, source: UIView?, mode:SphereOutput.Mode = .normal) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var url: URL? = nil, err: String? = nil
            do {
                let data: Data, ext: String
                if sphere { data = try PanoStore.shared.buildExport(m.id); ext = "sphere" }
                else { let r = try PanoStore.shared.readPanorama(m.id); data = try SphereOutput.render(r.0,mode:mode); ext = "jpg" }
                let u = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(PanoStore.safeFile(m.name) + "." + ext)
                try? FileManager.default.removeItem(at: u)
                try data.write(to: u, options: .atomic)
                url = u
            } catch { err = error.localizedDescription }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let e = err { self.panoAlert("导出失败", e); return }
                guard let u = url else { return }
                let vc = UIActivityViewController(activityItems: [u], applicationActivities: nil)
                vc.completionWithItemsHandler = { _, completed, _, _ in
                    if completed && sphere { PanoStore.shared.markExported(m.id) }
                    try? FileManager.default.removeItem(at: u)
                }
                self.panoAnchor(vc, source)
                self.present(vc, animated: true)
            }
        }
    }

    func panoInfo(_ m: PanoMeta) {
        var s = "名称：\(m.name)\n创建时间：\(PanoStore.fmtDate(m.created))\n文件大小：\(PanoStore.fmtSize(m.size))（.sphere）\n分辨率：\(m.w) × \(m.h)\n来源：" +
            (m.source == PanoFormat.sourceSphere ? "导入 .sphere" : (m.source == "camera" ? "相机拍摄" : "导入 2:1 全景图"))
        if m.hasOrig { s += "\n原始照片：\(m.nShots) 张" }
        if let c = m.coverage, c >= 0 { s += "\n拍到的范围：\(Int((c * 100).rounded()))%" }
        s += "\n保存状态：" + (m.exported > 0 ? "已导出（\(PanoStore.fmtDate(m.exported))）" : "仅在本机，请导出备份")
        panoAlert("全景信息", s)
    }

    /// iPad 上动作表 / 分享面板要锚在一个视图上，否则会崩；iPhone 上这一步没有影响
    private func panoAnchor(_ vc: UIViewController, _ source: UIView?) {
        if let pop = vc.popoverPresentationController {
            let v = source ?? view!
            pop.sourceView = v
            pop.sourceRect = source == nil ? CGRect(x: v.bounds.midX, y: v.bounds.midY, width: 1, height: 1) : v.bounds
        }
    }
}
