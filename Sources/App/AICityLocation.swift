import CoreLocation
import Foundation

@MainActor final class AICityLocation: NSObject, @preconcurrency CLLocationManagerDelegate {
    enum Result { case city(String), denied, unavailable }

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var waiter: CheckedContinuation<Result,Never>?
    private var deadline: Task<Void,Never>?
    private var resolving = false

    override init() {
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.delegate = self
    }

    func read() async -> Result {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning:.unavailable);return }
                waiter=continuation
                advance(requestPermission:true)
            }
        } onCancel: {
            Task { @MainActor in self.finish(.unavailable) }
        }
    }

    private func advance(requestPermission:Bool) {
        guard waiter != nil else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            if requestPermission { manager.requestWhenInUseAuthorization() }
        case .authorizedWhenInUse,.authorizedAlways:
            guard !resolving else { return }
            resolving=true
            deadline=Task {
                do { try await Task.sleep(nanoseconds:15_000_000_000) }
                catch { return }
                finish(.unavailable)
            }
            manager.requestLocation()
        case .restricted,.denied: finish(.denied)
        @unknown default: finish(.unavailable)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager:CLLocationManager) { advance(requestPermission:false) }

    func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]) {
        guard waiter != nil,let location=locations.last(where:{ $0.horizontalAccuracy >= 0 }) else { return }
        Task {
            let placemark=try? await geocoder.reverseGeocodeLocation(location).first
            let city=[placemark?.locality,placemark?.subAdministrativeArea]
                .compactMap { $0?.trimmingCharacters(in:.whitespacesAndNewlines) }.first { !$0.isEmpty }
            finish(city.map { .city(String($0.prefix(80))) } ?? .unavailable)
        }
    }

    func locationManager(_ manager:CLLocationManager,didFailWithError error:Error) {
        finish(manager.authorizationStatus == .denied ? .denied : .unavailable)
    }

    private func finish(_ result:Result) {
        guard let continuation=waiter else { return }
        waiter=nil
        deadline?.cancel();deadline=nil
        manager.stopUpdatingLocation()
        geocoder.cancelGeocode()
        resolving=false
        continuation.resume(returning:result)
    }
}
