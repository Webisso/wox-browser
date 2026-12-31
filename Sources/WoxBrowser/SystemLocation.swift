import CoreLocation

/// macOS'in konum servisi. Kaç sayfa dinlerse dinlesin tek yönetici çalışır; dinleyen kalmayınca durur.
/// İlk kullanımda macOS, WoxBrowser'ın konuma erişmesine izin verilip verilmeyeceğini sorar.
final class SystemLocation: NSObject, CLLocationManagerDelegate {
    static let shared = SystemLocation()

    private var manager: CLLocationManager?
    private var listeners: [UUID: AsyncStream<LocationUpdate>.Continuation] = [:]
    private var exact: Set<UUID> = []
    /// Henüz hiçbir şey öğrenememiş dinleyiciler.
    private var unserved: Set<UUID> = []
    private var last: LocationFix?

    func updates(exact wantsExact: Bool) -> AsyncStream<LocationUpdate> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: LocationUpdate.self, bufferingPolicy: .bufferingNewest(1))
        listeners[id] = continuation
        unserved.insert(id)
        if wantsExact { exact.insert(id) }
        continuation.onTermination = { _ in Task { @MainActor in self.drop(id) } }
        // Taze bir konum varsa beklemeden verilir.
        if let last, last.date.timeIntervalSinceNow > -15 { send(.fix(last), to: id) }
        start()
        // Konum hiç gelmezse sayfa sonsuza dek beklemesin.
        Task {
            try? await Task.sleep(for: .seconds(30))
            if unserved.contains(id) { send(.unavailable, to: id) }
        }
        return stream
    }

    private func start() {
        let m = manager ?? {
            let m = CLLocationManager()
            m.delegate = self
            manager = m
            return m
        }()
        m.desiredAccuracy = exact.isEmpty ? kCLLocationAccuracyHundredMeters : kCLLocationAccuracyBest
        switch m.authorizationStatus {
        case .notDetermined: m.requestWhenInUseAuthorization()      // yanıt `locationManagerDidChangeAuthorization` ile gelir
        case .denied, .restricted: refuse()
        default: m.startUpdatingLocation()
        }
    }

    private func send(_ update: LocationUpdate, to id: UUID) {
        unserved.remove(id)
        listeners[id]?.yield(update)
    }

    private func refuse() {
        for (id, c) in listeners { send(.systemDenied, to: id); c.finish() }
    }

    private func drop(_ id: UUID) {
        listeners[id] = nil
        exact.remove(id)
        unserved.remove(id)
        if listeners.isEmpty { manager?.stopUpdatingLocation() } else if exact.isEmpty { manager?.desiredAccuracy = kCLLocationAccuracyHundredMeters }
    }

    // CoreLocation, yöneticinin kurulduğu ana iş parçacığında haber verir.

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { if !listeners.isEmpty { start() } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0 else { return }
        let fix = LocationFix(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude, accuracy: l.horizontalAccuracy,
                              altitude: l.verticalAccuracy > 0 ? l.altitude : nil, altitudeAccuracy: l.verticalAccuracy > 0 ? l.verticalAccuracy : nil,
                              heading: l.course >= 0 ? l.course : nil, speed: l.speed >= 0 ? l.speed : nil, date: l.timestamp)
        MainActor.assumeIsolated {
            last = fix
            for id in listeners.keys { send(.fix(fix), to: id) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // "Henüz bulunamadı" geçicidir; yönetici denemeyi sürdürür.
        let denied = (error as? CLError)?.code == .denied
        MainActor.assumeIsolated { if denied { refuse() } }
    }
}
