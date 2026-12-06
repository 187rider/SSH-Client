import Foundation

enum ShellQuoting {
    /// POSIX single-quote escaping safe for remote `/bin/sh` and `bash` commands.
    nonisolated static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Strict allowlist for Docker / Podman container identifiers (12-64 hex chars or valid container names).
    nonisolated static func isSafeDockerIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 128 else { return false }
        let scalars = value.unicodeScalars
        guard let first = scalars.first,
              (first >= "a" && first <= "z") || (first >= "A" && first <= "Z") || (first >= "0" && first <= "9") else {
            return false
        }
        for s in scalars {
            let ok = (s >= "a" && s <= "z")
                || (s >= "A" && s <= "Z")
                || (s >= "0" && s <= "9")
                || s == "_" || s == "." || s == "-"
            if !ok { return false }
        }
        return true
    }
}
