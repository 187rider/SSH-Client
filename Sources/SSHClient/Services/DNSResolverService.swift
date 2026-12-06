import Darwin
import Foundation

enum DNSResolverService {
    nonisolated static func isIPAddress(_ host: String) -> Bool {
        var addr4 = in_addr()
        var addr6 = in6_addr()
        return host.withCString { cstr in
            inet_pton(AF_INET, cstr, &addr4) == 1 || inet_pton(AF_INET6, cstr, &addr6) == 1
        }
    }

    static func resolveHostIfEnabled(_ host: String, settings: TerminalSettings) async -> String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.dnsEnabled,
              !trimmed.isEmpty,
              !isIPAddress(trimmed),
              settings.dnsMethod != "System"
        else {
            return trimmed
        }

        let baseEndpoint: String
        switch settings.dnsProvider {
        case "Cloudflare":
            baseEndpoint = "https://cloudflare-dns.com/dns-query"
        case "Quad9":
            baseEndpoint = "https://dns.quad9.net:5053/dns-query"
        case "Custom":
            let custom = settings.dnsCustomHost.trimmingCharacters(in: .whitespacesAndNewlines)
            baseEndpoint = custom.isEmpty ? "https://dns.google/resolve" : custom
        default: // Google
            baseEndpoint = "https://dns.google/resolve"
        }

        if let ipv4 = await queryDoH(hostname: trimmed, recordType: "A", endpoint: baseEndpoint) {
            await MainActor.run {
                SSHTraceLogService.shared.log(.socket, "DoH resolved \(trimmed) → \(ipv4)")
            }
            return ipv4
        }
        if let ipv6 = await queryDoH(hostname: trimmed, recordType: "AAAA", endpoint: baseEndpoint) {
            await MainActor.run {
                SSHTraceLogService.shared.log(.socket, "DoH resolved \(trimmed) → \(ipv6)")
            }
            return ipv6
        }

        await MainActor.run {
            SSHTraceLogService.shared.log(.socket, "DoH fallback to system resolver for \(trimmed)")
        }
        return trimmed
    }

    private struct DoHResponse: Decodable {
        struct Answer: Decodable {
            let type: Int
            let data: String
        }
        let Answer: [Answer]?
    }

    nonisolated private static func queryDoH(hostname: String, recordType: String, endpoint: String) async -> String? {
        guard var comps = URLComponents(string: endpoint),
              comps.scheme?.lowercased() == "https",
              let host = comps.host, !host.isEmpty else {
            return nil
        }
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: "name", value: hostname))
        items.append(URLQueryItem(name: "type", value: recordType))
        comps.queryItems = items
        guard let url = comps.url else { return nil }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4.0)
        request.setValue("application/dns-json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            let decoded = try JSONDecoder().decode(DoHResponse.self, from: data)
            let wantedType = (recordType == "AAAA") ? 28 : 1
            return decoded.Answer?.first(where: { $0.type == wantedType && isIPAddress($0.data) })?.data
        } catch {
            return nil
        }
    }
}
