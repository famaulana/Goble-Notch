import CoreLocation
import Foundation
import Observation

struct WeatherNow: Equatable {
    var city: String
    var temperature: Double
    var feelsLike: Double
    var high: Double
    var low: Double
    var code: Int
    var isDay: Bool
    var hours: [(time: Date, temp: Double, code: Int)]
    var fetched: Date

    static func == (a: Self, b: Self) -> Bool { a.fetched == b.fetched && a.city == b.city }
}

/// Weather from Open-Meteo (free, no API key, open data). Location: the city typed in
/// Settings, else one CoreLocation fix (city-level accuracy). Fetched only when the Widgets
/// page opens and the cached value is older than 30 minutes.
@Observable
@MainActor
final class WeatherService: NSObject, CLLocationManagerDelegate {
    private(set) var now: WeatherNow?
    private(set) var status = "Loading weather…"
    /// Created on first location need (not at launch): a CLLocationManager fires an auth
    /// callback on creation, which used to trigger a weather fetch at every launch.
    @ObservationIgnored private var _manager: CLLocationManager?
    @ObservationIgnored private var pendingLocation: CheckedContinuation<CLLocation?, Never>?
    /// Last auth status seen; a refetch only happens on a transition to "authorized".
    @ObservationIgnored private var lastAuth: CLAuthorizationStatus?
    @ObservationIgnored weak var settings: AppSettings?
    /// Set by WidgetsHub while the Widgets page is visible.
    @ObservationIgnored var pageActive = false

    private var manager: CLLocationManager {
        if let m = _manager { return m }
        let m = CLLocationManager()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyKilometer
        lastAuth = m.authorizationStatus
        _manager = m
        return m
    }

    func refreshIfStale(force: Bool = false) {
        // Demo mode: a fixed forecast, so the video never shows (or asks for) the real location.
        if DemoMode.isEnabled {
            now = DemoData.weather(fahrenheit: settings?.useFahrenheit ?? false)
            status = ""
            return
        }
        if !force, let n = now, Date.now.timeIntervalSince(n.fetched) < 30 * 60 { return }
        Task { await refresh() }
    }

    private func refresh() async {
        do {
            let (lat, lon, city) = try await resolvePlace()
            let unit = (settings?.useFahrenheit ?? false) ? "fahrenheit" : "celsius"
            var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
            c.queryItems = [
                .init(name: "latitude", value: String(lat)), .init(name: "longitude", value: String(lon)),
                .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day"),
                .init(name: "hourly", value: "temperature_2m,weather_code"),
                .init(name: "forecast_hours", value: "6"),
                .init(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
                .init(name: "forecast_days", value: "1"),
                .init(name: "timezone", value: "auto"),
                .init(name: "temperature_unit", value: unit),
            ]
            let (data, _) = try await URLSession.shared.data(from: c.url!)
            let r = try JSONDecoder().decode(Response.self, from: data)
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd'T'HH:mm"
            fmt.timeZone = TimeZone(identifier: r.timezone) ?? .current
            let hours = zip(r.hourly.time, zip(r.hourly.temperature_2m, r.hourly.weather_code))
                .compactMap { t, v -> (time: Date, temp: Double, code: Int)? in
                    fmt.date(from: t).map { (time: $0, temp: v.0, code: v.1) }
                }
                .filter { $0.time > .now }
                .prefix(3)
            now = WeatherNow(city: city, temperature: r.current.temperature_2m, feelsLike: r.current.apparent_temperature,
                             high: r.daily.temperature_2m_max.first ?? r.current.temperature_2m,
                             low: r.daily.temperature_2m_min.first ?? r.current.temperature_2m,
                             code: r.current.weather_code, isDay: r.current.is_day == 1,
                             hours: Array(hours), fetched: .now)
            status = ""
        } catch {
            status = now == nil ? "Weather unavailable" : ""
            Log.feature.error("Weather: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Place

    private func resolvePlace() async throws -> (Double, Double, String) {
        if let name = settings?.weatherCity.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
            c.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "1")]
            let (data, _) = try await URLSession.shared.data(from: c.url!)
            let g = try JSONDecoder().decode(Geo.self, from: data)
            guard let hit = g.results?.first else { throw URLError(.cannotFindHost) }
            return (hit.latitude, hit.longitude, hit.name)
        }
        guard let loc = await currentLocation() else {
            status = "Set a city in Settings → Widgets, or allow Location"
            throw URLError(.userAuthenticationRequired)
        }
        let placemark = try? await CLGeocoder().reverseGeocodeLocation(loc).first
        return (loc.coordinate.latitude, loc.coordinate.longitude, placemark?.locality ?? "Here")
    }

    private func currentLocation() async -> CLLocation? {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted { return nil }
        if let l = manager.location, Date.now.timeIntervalSince(l.timestamp) < 3600 { return l }
        return await withCheckedContinuation { cont in
            pendingLocation?.resume(returning: nil)
            pendingLocation = cont
            manager.requestLocation()
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let l = locations.last
        Task { @MainActor in self.pendingLocation?.resume(returning: l); self.pendingLocation = nil }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.pendingLocation?.resume(returning: nil); self.pendingLocation = nil }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            let s = m.authorizationStatus
            let authorized = s != .notDetermined && s != .denied && s != .restricted
            let wasAuthorized = self.lastAuth.map { $0 != .notDetermined && $0 != .denied && $0 != .restricted } ?? false
            self.lastAuth = s
            // Only refetch when access was just granted and someone is waiting for weather.
            if authorized && !wasAuthorized && (self.pendingLocation != nil || self.pageActive) {
                self.refreshIfStale(force: true)
            }
        }
    }

    // MARK: JSON

    private struct Response: Decodable {
        struct Current: Decodable { let temperature_2m: Double; let apparent_temperature: Double; let weather_code: Int; let is_day: Int }
        struct Hourly: Decodable { let time: [String]; let temperature_2m: [Double]; let weather_code: [Int] }
        struct Daily: Decodable { let temperature_2m_max: [Double]; let temperature_2m_min: [Double] }
        let timezone: String
        let current: Current
        let hourly: Hourly
        let daily: Daily
    }

    private struct Geo: Decodable {
        struct Hit: Decodable { let name: String; let latitude: Double; let longitude: Double }
        let results: [Hit]?
    }

    /// WMO weather code → SF Symbol + label.
    static func describe(_ code: Int, isDay: Bool) -> (symbol: String, text: String) {
        switch code {
        case 0: (isDay ? "sun.max.fill" : "moon.stars.fill", "Clear")
        case 1, 2: (isDay ? "cloud.sun.fill" : "cloud.moon.fill", "Partly cloudy")
        case 3: ("cloud.fill", "Cloudy")
        case 45, 48: ("cloud.fog.fill", "Fog")
        case 51...57: ("cloud.drizzle.fill", "Drizzle")
        case 61...67, 80...82: ("cloud.rain.fill", "Rain")
        case 71...77, 85, 86: ("cloud.snow.fill", "Snow")
        case 95...99: ("cloud.bolt.rain.fill", "Thunderstorm")
        default: ("cloud.fill", "—")
        }
    }
}
