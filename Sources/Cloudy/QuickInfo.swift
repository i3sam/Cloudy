import AppKit
import CloudyCore
import IOKit.ps

/// Answers "what's the time / date / battery / weather" on the card, without the AI.
@MainActor
enum QuickInfo {
    static func show(_ info: Info) async -> InstantRunner.Outcome {
        let f = DateFormatter()
        func card(_ title: String, _ big: String, _ text: String) { ReaderController.shared?.show(title: title, text: text, headline: big, autoHide: 9) }
        switch info {
        case .time:
            f.timeStyle = .short; let t = f.string(from: Date())
            f.dateFormat = "EEEE, d MMMM"; card("Time", t, f.string(from: Date()))
            return .done("Time")
        case .date:
            f.dateFormat = "EEEE, d MMMM"; let d = f.string(from: Date())
            f.dateFormat = "yyyy"; card("Today", d, f.string(from: Date()))
            return .done("Today")
        case .battery:
            guard let b = battery() else { return .failed("No battery found") }
            card("Battery", "\(b.percent)%", b.charging ? "Plugged in" : "On battery")
            return .done("Battery")
        case .weather(let city):
            do {
                let w = try await Weather.now(city: city)
                card("Weather in \(w.place)", w.headline, w.detail + (city == nil ? "\n\nFrom your Mac's time zone. Say “weather in…” for another city." : ""))
                return .done("Weather")
            } catch { return .failed(city.map { "Couldn't get the weather for \($0.capitalized)" } ?? "Couldn't get the weather") }
        }
    }

    private static func battery() -> (percent: Int, charging: Bool)? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(blob, s)?.takeUnretainedValue() as? [String: Any],
                  let c = d[kIOPSCurrentCapacityKey] as? Int, let m = d[kIOPSMaxCapacityKey] as? Int, m > 0 else { continue }
            return (c * 100 / m, d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }
}

/// Open-Meteo: free, no key, no account. Only a city name is sent.
enum Weather {
    struct Now { var place: String; var headline: String; var detail: String }

    static func now(city: String?) async throws -> Now {
        let zone = TimeZone.current.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "London"
        var geo = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        geo.queryItems = [.init(name: "name", value: city ?? zone), .init(name: "count", value: "1")]
        guard let hit = (try await json(geo.url!)["results"] as? [[String: Any]])?.first,
              let lat = hit["latitude"] as? Double, let lon = hit["longitude"] as? Double else { throw RPCError(message: "Unknown city") }
        let fahrenheit = Locale.current.measurementSystem == .us
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [.init(name: "latitude", value: "\(lat)"), .init(name: "longitude", value: "\(lon)"),
                        .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code"),
                        .init(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
                        .init(name: "forecast_days", value: "1"), .init(name: "timezone", value: "auto"),
                        .init(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius")]
        let r = try await json(c.url!)
        guard let cur = r["current"] as? [String: Any], let t = cur["temperature_2m"] as? Double,
              let feels = cur["apparent_temperature"] as? Double else { throw RPCError(message: "No weather") }
        let day = r["daily"] as? [String: Any]
        var detail = "Feels like \(Int(feels.rounded()))°"
        if let hi = (day?["temperature_2m_max"] as? [Double])?.first, let lo = (day?["temperature_2m_min"] as? [Double])?.first {
            detail += "  ·  High \(Int(hi.rounded()))°  ·  Low \(Int(lo.rounded()))°"
        }
        return Now(place: hit["name"] as? String ?? city ?? zone, headline: "\(Int(t.rounded()))° \(words(cur["weather_code"] as? Int ?? 0))", detail: detail)
    }

    private static func json(_ u: URL) async throws -> [String: Any] {
        var q = URLRequest(url: u); q.timeoutInterval = 6
        let (d, _) = try await URLSession.shared.data(for: q)
        return (try JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }

    private static func words(_ code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1, 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61...67, 80...82: return "Rain"
        case 71...77, 85, 86: return "Snow"
        case 95...99: return "Thunderstorms"
        default: return ""
        }
    }
}
