import UIKit
import Photos

/// 只有主线程能发布快照。预热不申请权限，也不下载 iCloud 原件。
final class AlbumCache: NSObject, PHPhotoLibraryChangeObserver {
    static let shared = AlbumCache()
    static let updated = Notification.Name("lucida.album.index")
    private let worker = DispatchQueue(label:"lucida.album.fetch",qos:.utility)
    private(set) var index:AlbumIndex?
    private var access:PHAuthorizationStatus?
    private var observing = false
    private var generation = 0
    private var building:AlbumIndex?
    private var pending = false

    private override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self,selector:#selector(preheat),name:UIApplication.didBecomeActiveNotification,object:nil)
        nc.addObserver(self,selector:#selector(invalidate),name:UIApplication.significantTimeChangeNotification,object:nil)
        nc.addObserver(self,selector:#selector(trim),name:UIApplication.didReceiveMemoryWarningNotification,object:nil)
    }

    @objc func preheat() {
        let current = PHPhotoLibrary.authorizationStatus(for:.readWrite)
        let readable = current == .authorized || current == .limited
        if access != current {
            let previouslyKnown = access != nil
            access = current
            generation &+= 1; pending = false; building = nil; index = nil
            if readable && !observing { PHPhotoLibrary.shared().register(self); observing = true }
            if !readable && observing { PHPhotoLibrary.shared().unregisterChangeObserver(self); observing = false }
            if previouslyKnown { notify() }
        }
        if readable && index == nil && !pending { schedule(delay:0) }
    }

    func photoLibraryDidChange(_ changeInstance:PHChange) {
        DispatchQueue.main.async { self.invalidate() }
    }

    @objc private func trim() {
        // 打开的页面保留当前索引。收到内存警告时释放额外的共享引用。
        index = nil
    }

    @objc func invalidate() {
        if access != PHPhotoLibrary.authorizationStatus(for:.readWrite) { preheat(); return }
        guard observing else { return }
        // 连拍、导入和 PhotoKit 回调合并，后台只执行最后一轮。
        schedule(delay:0.35)
    }

    private func schedule(delay:TimeInterval) {
        generation &+= 1
        let ticket = generation
        pending = true
        DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
            guard let self = self, self.generation == ticket else { return }
            self.worker.async {
                let entries = DualLibrary.fetch().map(DualEntry.asset)
                DispatchQueue.main.async {
                    guard self.generation == ticket else { return }
                    self.pending = false
                    guard self.access == PHPhotoLibrary.authorizationStatus(for:.readWrite), PhotoSaver.canRead else {
                        self.preheat(); return
                    }
                    // Refresh in the background. Never publish an empty interim catalogue.
                    if self.index == nil {
                        self.building = nil
                        self.index = AlbumIndex(entries)
                        self.notify()
                    } else {
                        self.building = AlbumIndex(entries) { [weak self] fresh in
                            guard let self = self, self.building === fresh else { return }
                            self.building = nil
                            guard self.generation == ticket, self.access == PHPhotoLibrary.authorizationStatus(for:.readWrite) else { return }
                            self.index = fresh
                            self.notify()
                        }
                    }
                }
            }
        }
    }

    private func notify() { NotificationCenter.default.post(name:Self.updated,object:nil) }
}
