import UIKit

/// 澄影重构版 · iOS。没有网页：打开就是原生相机（双摄系统提取而来），所有功能和设置都是原生界面。
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application:UIApplication,open url:URL,options:[UIApplication.OpenURLOptionsKey:Any] = [:])->Bool {
        guard url.scheme == "lucidacamera",url.host == "slot",let slot = Int(url.lastPathComponent),(1...3).contains(slot) else { return false }
        PlanTools.slot = slot
        (window?.rootViewController as? DualCamViewController)?.applyWidget()
        return true
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        let needsSetup = CameraFirstRun.shouldShow(.standard,support:support)
        AppLog.boot()
        SessionHealth.shared.start()
        if SettingsStore.bool("uiReset") {
            SettingsStore.set("uiScale","100"); SettingsStore.set("fontScale","100")
        }
        let w = CameraWindow(frame: UIScreen.main.bounds)
        w.backgroundColor = .black
        w.overrideUserInterfaceStyle = .dark
        if needsSetup {
            let guide = CameraSetup()
            guide.completed = { [weak w] in
                guard let window = w else { return }
                UIView.transition(with:window,duration:UIAccessibility.isReduceMotionEnabled ? 0 : 0.25,
                                  options:.transitionCrossDissolve,animations:{
                    window.rootViewController = DualCamViewController()
                })
            }
            w.rootViewController = guide
        } else {
            w.rootViewController = DualCamViewController()
        }
        w.makeKeyAndVisible()
        window = w
        application.isIdleTimerDisabled = true      // 取景时不自动锁屏
        return true
    }

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { .portrait }
}
