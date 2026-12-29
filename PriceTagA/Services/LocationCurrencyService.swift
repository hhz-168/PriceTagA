import CoreLocation
import Foundation

/// 用所在地判斷幣別：定位一次 → 反查國家 → 對應幣別。
/// 不持續追蹤位置，判完就停。
@MainActor
final class LocationCurrencyService: NSObject, ObservableObject {
    @Published private(set) var countryCode: String?
    @Published private(set) var countryName: String?
    @Published private(set) var currencyCode: String?
    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    @Published private(set) var isLocating = false
    @Published private(set) var errorMessage: String?

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var wantsLocationAfterAuthorization = false
    private var retriedForStaleLocation = false

    override init() {
        authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer // 判國家而已，不需精確
    }

    var isAuthorized: Bool {
        authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways
    }

    /// 使用者按下「依地點判斷」或已授權時自動呼叫。
    func locate() {
        errorMessage = nil
        switch authorizationStatus {
        case .notDetermined:
            wantsLocationAfterAuthorization = true
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            isLocating = true
            retriedForStaleLocation = false
            manager.requestLocation()
        case .denied, .restricted:
            errorMessage = String(localized: "定位權限未開啟，可到「設定」允許，或手動選幣別。")
        @unknown default:
            errorMessage = String(localized: "定位狀態不明，請手動選幣別。")
        }
    }

    private func resolveCountry(from location: CLLocation) {
        geocoder.reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "zh_Hant_TW")) { [weak self] placemarks, error in
            Task { @MainActor in
                guard let self else { return }
                self.isLocating = false
                if let error {
                    self.errorMessage = String(localized: "所在地查詢失敗：\(error.localizedDescription)")
                    return
                }
                guard let placemark = placemarks?.first, let code = placemark.isoCountryCode else {
                    self.errorMessage = String(localized: "查不到所在地國家，請手動選幣別。")
                    return
                }
                self.countryCode = code
                self.countryName = placemark.country
                self.currencyCode = CurrencyInfo.currencyCode(forCountryCode: code)
                if self.currencyCode == nil {
                    self.errorMessage = String(localized: "無法判斷 \(placemark.country ?? code) 的幣別，請手動選。")
                }
            }
        }
    }
}

extension LocationCurrencyService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            authorizationStatus = status
            if wantsLocationAfterAuthorization {
                wantsLocationAfterAuthorization = false
                if isAuthorized {
                    locate()
                } else {
                    errorMessage = String(localized: "定位權限未開啟，可手動選幣別。")
                }
            }
        }
    }

    nonisolated func locationManager(_: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            // requestLocation 可能先回傳上一個國家留下的舊快取位置；
            // 太舊或無效的位置重抓一次，避免判錯幣別。
            let age = Date().timeIntervalSince(location.timestamp)
            if (age > 600 || location.horizontalAccuracy < 0), !retriedForStaleLocation {
                retriedForStaleLocation = true
                self.manager.requestLocation()
                return
            }
            resolveCountry(from: location)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            isLocating = false
            errorMessage = String(localized: "定位失敗：\(error.localizedDescription)")
        }
    }
}
