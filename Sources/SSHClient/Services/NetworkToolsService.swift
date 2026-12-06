import Darwin
import Foundation

// MARK: - Ping

@MainActor
final class PingRunner: ObservableObject {
    @Published var isRunning = false
    @Published var lines: [String] = []
    @Published var rttSamples: [Double] = []

    private var process: Process?

    func start(host: String, count: Int = 10) {
        stop()
        lines = []
        rttSamples = []

        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 253,
              !trimmed.hasPrefix("-"),
              !trimmed.unicodeScalars.contains(where: { $0.value < 0x21 || $0.value == 0x7F }) else {
            lines.append("Invalid host address.")
            return
        }

        isRunning = true

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/sbin/ping")
        proc.arguments = ["-c", "\(max(1, min(100, count)))", "--", trimmed]

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        self.process = proc

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
            let newLines = chunk.components(separatedBy: .newlines).filter { !$0.isEmpty }
            Task { @MainActor in
                guard let self else { return }
                self.lines.append(contentsOf: newLines)
                for line in newLines {
                    if let rtt = Self.extractRTT(from: line) {
                        self.rttSamples.append(rtt)
                    }
                }
            }
        }

        proc.terminationHandler = { [weak self] _ in
            pipe.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor in
                self?.isRunning = false
                self?.process = nil
            }
        }

        do {
            try proc.run()
        } catch {
            lines.append("Failed to start ping: \(error.localizedDescription)")
            isRunning = false
            process = nil
        }
    }

    func stop() {
        process?.terminate()
        process = nil
        isRunning = false
    }

    nonisolated private static func extractRTT(from line: String) -> Double? {
        guard let range = line.range(of: "time=") else { return nil }
        let after = line[range.upperBound...]
        let numStr = after.split(separator: " ").first ?? ""
        return Double(numStr)
    }
}

// MARK: - Wake on LAN

enum WakeOnLANError: LocalizedError {
    case invalidMAC
    case invalidAddress
    case socketFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .invalidMAC: return "Invalid MAC address. Expected format like AA:BB:CC:DD:EE:FF."
        case .invalidAddress: return "Invalid broadcast IP address."
        case .socketFailed(let code): return "UDP broadcast failed (errno \(code))."
        }
    }
}

enum WakeOnLANService {
    static func buildMagicPacket(macAddress: String) throws -> [UInt8] {
        let hex = macAddress.filter { $0.isHexDigit }
        guard hex.count == 12 else { throw WakeOnLANError.invalidMAC }

        var macBytes: [UInt8] = []
        macBytes.reserveCapacity(6)
        var idx = hex.startIndex
        for _ in 0..<6 {
            let next = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<next], radix: 16) else {
                throw WakeOnLANError.invalidMAC
            }
            macBytes.append(byte)
            idx = next
        }

        var packet = [UInt8](repeating: 0xFF, count: 6)
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }
        return packet
    }

    static func sendMagicPacket(macAddress: String, broadcastIP: String = "255.255.255.255", port: Int = 9) throws {
        let packet = try buildMagicPacket(macAddress: macAddress)

        let sock = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else { throw WakeOnLANError.socketFailed(errno) }
        defer { Darwin.close(sock) }

        var broadcastEnable: Int32 = 1
        Darwin.setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &broadcastEnable, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian
        guard inet_pton(AF_INET, broadcastIP, &addr.sin_addr) == 1 else {
            throw WakeOnLANError.invalidAddress
        }

        let sent = packet.withUnsafeBytes { bufPtr in
            withUnsafePointer(to: &addr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.sendto(sock, bufPtr.baseAddress, packet.count, 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        if sent < 0 {
            throw WakeOnLANError.socketFailed(errno)
        }
    }
}

// MARK: - IP & DNS Lookup

struct IPLookupResult: Sendable {
    let query: String
    let resolvedIPs: [String]
    let reverseHostnames: [String]
    var geoSummary: String?
}

enum IPLookupService {
    static func resolveDNS(query: String) async -> IPLookupResult {
        await Task.detached {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            var hints = addrinfo()
            hints.ai_family = AF_UNSPEC
            hints.ai_socktype = SOCK_STREAM

            var res: UnsafeMutablePointer<addrinfo>?
            let status = getaddrinfo(trimmed, nil, &hints, &res)
            guard status == 0, let first = res else {
                return IPLookupResult(query: trimmed, resolvedIPs: [], reverseHostnames: [])
            }
            defer { freeaddrinfo(res) }

            var ips: [String] = []
            var hostnames: [String] = []

            var ptr: UnsafeMutablePointer<addrinfo>? = first
            while let infoPtr = ptr {
                let info = infoPtr.pointee
                var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(info.ai_addr, info.ai_addrlen, &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = Self.decodeCString(hostBuffer)
                    if !ip.isEmpty && !ips.contains(ip) { ips.append(ip) }
                }
                var revBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(info.ai_addr, info.ai_addrlen, &revBuffer, socklen_t(revBuffer.count), nil, 0, NI_NAMEREQD) == 0 {
                    let name = Self.decodeCString(revBuffer)
                    if !name.isEmpty && !hostnames.contains(name) { hostnames.append(name) }
                }
                ptr = info.ai_next
            }
            return IPLookupResult(query: trimmed, resolvedIPs: ips, reverseHostnames: hostnames)
        }.value
    }

    private static func decodeCString(_ buffer: [CChar]) -> String {
        let bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func fetchGeoIP(ip: String) async throws -> String {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard DNSResolverService.isIPAddress(trimmed),
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) else {
            return "Invalid IP"
        }

        // Primary: authoritative RIPE Stat RIR-Geo + prefix overview
        if let url = URL(string: "https://stat.ripe.net/data/rir-geo/data.json?resource=\(encoded)"),
           let (data, response) = try? await URLSession.shared.data(from: url),
           let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let dataObj = obj["data"] as? [String: Any],
           let located = dataObj["located_resources"] as? [[String: Any]],
           let first = located.first,
           let code = (first["location"] as? String)?.uppercased(), code.count == 2 {
            let country = Locale.current.localizedString(forRegionCode: code) ?? code
            let prefix = first["resource"] as? String
            let flag = CountryGeoInfo.flag(for: code)
            return [ "\(flag) \(country) (\(code))", prefix ].compactMap { $0 }.joined(separator: " · ")
        }

        guard let url = URL(string: "https://ipwho.is/\(encoded)") else {
            return "Invalid IP"
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return "No data"
        }
        if (obj["success"] as? Bool) != true {
            return obj["message"] as? String ?? "Lookup failed"
        }
        let conn = obj["connection"] as? [String: Any]
        let parts = [
            obj["country"] as? String,
            obj["region"] as? String,
            obj["city"] as? String,
            conn?["isp"] as? String,
            conn?["org"] as? String,
        ].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.joined(separator: " · ")
    }
}
