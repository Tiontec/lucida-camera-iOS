import UIKit
import CoreLocation
import ImageIO

struct CaptureFix: Codable {
    let latitude: Double
    let longitude: Double
    var location: CLLocation? {
        guard CapturePreferences.enabled else { return nil }
        return CLLocation(latitude:latitude,longitude:longitude)
    }
}

final class CapturePreferences: NSObject, CLLocationManagerDelegate {
    static let shared = CapturePreferences()
    static var enabled:Bool { UserDefaults.standard.bool(forKey:"captureGPS") }
    private let manager = CLLocationManager()
    private var last:CLLocation?
    private override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 25
        manager.delegate = self
        NotificationCenter.default.addObserver(self,selector:#selector(stop),name:UIApplication.didEnterBackgroundNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(refresh),name:UIApplication.didBecomeActiveNotification,object:nil)
    }
    @objc private func stop() { manager.stopUpdatingLocation(); last = nil }
    func toggle(_ value:Bool) {
        UserDefaults.standard.set(value,forKey:"captureGPS")
        if value && manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        refresh()
    }
    @objc func refresh() {
        guard Self.enabled, UIApplication.shared.applicationState == .active else { stop(); return }
        if [.authorizedAlways,.authorizedWhenInUse].contains(manager.authorizationStatus) { manager.startUpdatingLocation() }
        else { stop() }
    }
    func locationManagerDidChangeAuthorization(_ manager:CLLocationManager) { refresh() }
    func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]) { last = locations.last }
    var fix:CaptureFix? {
        guard Self.enabled, let p = last, p.horizontalAccuracy >= 0, abs(p.timestamp.timeIntervalSinceNow)<120,
              CLLocationCoordinate2DIsValid(p.coordinate) else { return nil }
        return CaptureFix(latitude:p.coordinate.latitude,longitude:p.coordinate.longitude)
    }
    static func mark(_ image:CIImage) -> CIImage {
        let prefs = UserDefaults.standard
        guard prefs.bool(forKey:"captureMark") else { return image }
        var plan = AlbumEditPlan()
        plan.values = AlbumEditPlan.defaultValues
        plan.values["版式"] = prefs.bool(forKey:"plainMark") ? 5 : 0
        plan.values["大小"] = 52
        plan.values["透明度"] = prefs.bool(forKey:"darkMark") ? 68 : 35
        let e = image.extent
        let base = image.transformed(by:CGAffineTransform(translationX:-e.minX,y:-e.minY))
        return plan.finish(base,action:.watermark).transformed(by:CGAffineTransform(translationX:e.minX,y:e.minY)).cropped(to:e)
    }
}
