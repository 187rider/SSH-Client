import Foundation

struct CountryGeoInfo: Codable, Hashable, Sendable {
    let countryCode: String   // ISO 3166-1 alpha-2, e.g. "US", "RU", "DE"
    let countryName: String

    var flagEmoji: String {
        Self.flag(for: countryCode)
    }

    var localizedName: String {
        if let local = Locale.current.localizedString(forRegionCode: countryCode), !local.isEmpty {
            return local
        }
        return countryName
    }

    static func flag(for countryCode: String) -> String {
        let code = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 2 else { return "🌐" }
        let base: UInt32 = 127397
        var scalars = String.UnicodeScalarView()
        for scalar in code.unicodeScalars {
            guard scalar.value >= 65 && scalar.value <= 90,
                  let regional = UnicodeScalar(base + scalar.value) else {
                return "🌐"
            }
            scalars.append(regional)
        }
        return String(scalars)
    }
}

@MainActor
final class CountryGeoService: ObservableObject {
    static let shared = CountryGeoService()

    @Published private(set) var cache: [String: CountryGeoInfo] = [:]

    private var inFlight: Set<String> = []
    private let cacheURL: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("SSHClient", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Remove v1 cache that could contain mis-geolocated legacy ARIN blocks from ipapi.co.
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("geo_cache.json"))
        self.cacheURL = dir.appendingPathComponent("geo_cache_v2.json")
        loadDiskCache()
    }

    func info(for host: String) -> CountryGeoInfo? {
        let key = normalizedKey(host)
        return cache[key]
    }

    func resolveIfNeeded(for hosts: [SSHHost]) {
        var uniqueHosts: [String] = []
        var seen: Set<String> = []
        for h in hosts {
            let key = normalizedKey(h.host)
            guard !key.isEmpty,
                  !seen.contains(key),
                  cache[key] == nil,
                  !inFlight.contains(key),
                  !IPClassifier.classify(key).isLocal else {
                continue
            }
            seen.insert(key)
            uniqueHosts.append(key)
        }

        for hostKey in uniqueHosts {
            inFlight.insert(hostKey)
            Task.detached(priority: .utility) { [weak self] in
                let result = await Self.fetchCountryInfo(for: hostKey)
                await MainActor.run {
                    guard let self else { return }
                    self.inFlight.remove(hostKey)
                    if let result {
                        self.cache[hostKey] = result
                        self.saveDiskCache()
                    }
                }
            }
        }
    }

    private func normalizedKey(_ host: String) -> String {
        host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func loadDiskCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let decoded = try? JSONDecoder().decode([String: CountryGeoInfo].self, from: data) else {
            return
        }
        self.cache = decoded
    }

    private func saveDiskCache() {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }

    nonisolated private static func fetchCountryInfo(for host: String) async -> CountryGeoInfo? {
        let ip: String
        if DNSResolverService.isIPAddress(host) {
            ip = host
        } else {
            let resolved = await IPLookupService.resolveDNS(query: host)
            guard let firstIP = resolved.resolvedIPs.first(where: { !IPClassifier.classify($0).isLocal }) else {
                return nil
            }
            ip = firstIP
        }

        guard DNSResolverService.isIPAddress(ip),
              !IPClassifier.classify(ip).isLocal,
              let encoded = ip.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) else {
            return nil
        }

        // Primary: RIPE Stat RIR-Geo (authoritative global RIR registry data: RIPE/ARIN/APNIC/LACNIC/AFRINIC, HTTPS)
        if let info = await queryRipeStatRIRGeo(encodedIP: encoded) {
            return info
        }
        // Fallback 1: ipwho.is (HTTPS)
        if let info = await queryIPWhoIs(encodedIP: encoded) {
            return info
        }
        // Fallback 2: ipapi.co (HTTPS)
        return await queryIPApiCo(encodedIP: encoded)
    }

    nonisolated private static func queryRipeStatRIRGeo(encodedIP: String) async -> CountryGeoInfo? {
        guard let url = URL(string: "https://stat.ripe.net/data/rir-geo/data.json?resource=\(encodedIP)") else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6.0)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let dataObj = obj["data"] as? [String: Any],
                  let located = dataObj["located_resources"] as? [[String: Any]],
                  let first = located.first,
                  let loc = first["location"] as? String else {
                return nil
            }
            let code = loc.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard code.count == 2, code != "EU", code != "ZZ" else { return nil }
            let name = Locale.current.localizedString(forRegionCode: code) ?? code
            return CountryGeoInfo(countryCode: code, countryName: name)
        } catch {
            return nil
        }
    }

    nonisolated private static func queryIPWhoIs(encodedIP: String) async -> CountryGeoInfo? {
        guard let url = URL(string: "https://ipwho.is/\(encodedIP)") else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5.0)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (obj["success"] as? Bool) == true,
                  let code = obj["country_code"] as? String, code.count == 2 else {
                return nil
            }
            let name = (obj["country"] as? String) ?? code
            return CountryGeoInfo(countryCode: code.uppercased(), countryName: name)
        } catch {
            return nil
        }
    }

    nonisolated private static func queryIPApiCo(encodedIP: String) async -> CountryGeoInfo? {
        guard let url = URL(string: "https://ipapi.co/\(encodedIP)/json/") else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5.0)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let code = obj["country_code"] as? String, code.count == 2 else {
                return nil
            }
            let name = (obj["country_name"] as? String) ?? code
            return CountryGeoInfo(countryCode: code.uppercased(), countryName: name)
        } catch {
            return nil
        }
    }
}
