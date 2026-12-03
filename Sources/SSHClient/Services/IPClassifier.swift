import Foundation

struct IPClassification: Sendable {
    let badge: String
    let detail: String
    let isLocal: Bool
}

enum IPClassifier {
    static func classify(_ host: String) -> IPClassification {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed == "localhost" || trimmed == "::1" || trimmed.hasPrefix("127.") {
            return IPClassification(badge: "Loopback", detail: "Local loopback interface", isLocal: true)
        }
        if trimmed.contains(":") {
            if trimmed.hasPrefix("fe80:") {
                return IPClassification(badge: "Link-Local IPv6", detail: "IPv6 link-local", isLocal: true)
            }
            if trimmed.hasPrefix("fc") || trimmed.hasPrefix("fd") {
                return IPClassification(badge: "ULA IPv6", detail: "Private IPv6 unique local", isLocal: true)
            }
            return IPClassification(badge: "IPv6", detail: "IPv6 address", isLocal: false)
        }

        let octets = trimmed.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else {
            return IPClassification(badge: "Domain", detail: "DNS hostname", isLocal: false)
        }

        let a = octets[0], b = octets[1]
        if a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) {
            return IPClassification(badge: "LAN", detail: "Private RFC 1918 network", isLocal: true)
        }
        if a == 100 && (64...127).contains(b) {
            return IPClassification(badge: "CGNAT / VPN", detail: "Tailscale / RFC 6598 range", isLocal: true)
        }
        if a == 169 && b == 254 {
            return IPClassification(badge: "Link-Local", detail: "APIPA 169.254.0.0/16", isLocal: true)
        }
        if (a == 1 && (b == 1 || b == 0)) || (a == 104 && (16...31).contains(b)) || (a == 172 && (64...71).contains(b)) {
            return IPClassification(badge: "Cloudflare", detail: "Cloudflare IP range", isLocal: false)
        }
        if (a == 8 && b == 8) || a == 34 || a == 35 {
            return IPClassification(badge: "Google / GCP", detail: "Google Cloud / DNS", isLocal: false)
        }
        if a == 3 || a == 13 || a == 18 || a == 52 || a == 54 {
            return IPClassification(badge: "AWS", detail: "Amazon Web Services", isLocal: false)
        }
        return IPClassification(badge: "Public IP", detail: "Public IPv4 address", isLocal: false)
    }
}
