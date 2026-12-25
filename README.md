# SSH Client

A native macOS 15+ SSH, SFTP, Docker, Port Forwarding, and Server Telemetry workspace built with SwiftUI, AppKit, SwiftTerm, and SwiftNIO SSH.

[![macOS 15+](https://img.shields.io/badge/macOS-15.0%2B-blue?logo=apple)](https://github.com/187rider/SSH-Client/releases)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-orange?logo=swift)](https://swift.org)
[![Release](https://img.shields.io/github/v/release/187rider/SSH-Client)](https://github.com/187rider/SSH-Client/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

---

## Features

### Unified Workspace
- **Four Side-Rail Modes** — Switch seamlessly between **Desktop** (multi-pane Terminal + SFTP layouts), **Terminal**, **SFTP**, and **Docker**; your selected mode persists across restarts and force quits.
- **Native Terminal (`SwiftTerm`)** — Full PTY resizing (`TIOCSWINSZ` + SSH window-change), horizontal & vertical split panes, scrollback search, **Broadcast Input** to all panes in a tab, customizable themes/fonts/opacity/mesh backdrops, and local macOS login shells.
- **SFTP File Browser** — List, grid, and tree views, drag-and-drop transfers, inline and external-editor support (isolated `0700` temp workspaces), `chmod`, rename, and `.tar.gz`/`.zip` archive operations.
- **Docker & Podman Manager** — Inspect containers and images, stream container logs, start/stop/restart/remove containers, and exec directly into a container shell.
- **Live Telemetry Inspector** — Real-time CPU, memory, disk, network throughput, and SSH banner monitoring with automatic backoff for BusyBox/Dropbear routers.
- **Smart Host Organization** — Group hosts manually, by LAN, or automatically by country flag via authoritative RIPE Stat RIR-Geo lookups, plus Quick Connect and Jump Host / Proxy (HTTP CONNECT / SOCKS5) chaining.
- **Port Forwarding Tunnels** — Local (`-L`), Remote (`-R`), and Dynamic SOCKS5 (`-D`) forwarding with optional RFC 1929 SOCKS5 auth, destination filtering (loopback/RFC1918/cloud-metadata protection), explicit non-loopback bind opt-in, and active connection tracking.
- **Built-In Utilities** — SSH key generation & vault management (`Ed25519`, `ECDSA P-256`, `RSA 2048/4096`), command snippets, Wake-on-LAN, ping/DNS tools, and SSH trace logging.

### Security & Privacy
- **Keychain-Only Credential Storage** — Passwords, private keys, and passphrases are stored exclusively in macOS Keychain (`com.187rider.ssh-client`) with zero plaintext credential mirrors.
- **Service-Layer App Lock** — Lock manually (`⌘⇧L`), on launch, or after inactivity using Touch ID / macOS authentication (with an optional Touch ID-only mode). Locking blanks the entire workspace behind an opaque lock screen and gates terminal input, Keychain reads/writes, SFTP, Docker, and active tunnels.
- **Host Key Verification** — Strict TOFU fingerprint verification with loud warnings on host key changes and canonical IPv6 `[host]:port` pinning.
- **Encrypted Backups (`.sshcbak`)** — Authenticated **AES-256-GCM** encrypted backups supporting both per-vault Keychain Recovery Keys (HKDF-SHA256, portable across Macs) and passphrase-protected exports (PBKDF2-HMAC-SHA256, 600,000 iterations).
- **Hardened Local Operations** — Key operations use `SSH_ASKPASS` instead of CLI passphrase arguments, temporary artifacts use `0700`/`0600` permissions with symlink-safe `O_NOFOLLOW` wiping, and container/SFTP commands enforce POSIX shell quoting and strict identifier validation.

---

## Installation

### Download Prebuilt Release
1. Download the latest `SSH-Client-vX.Y.Z-macOS.zip` from the [Releases](https://github.com/187rider/SSH-Client/releases/latest) page.
2. Unzip and move **`SSH Client.app`** into `/Applications`.
3. On macOS 15+, grant **Local Network** access when connecting to LAN hosts (`System Settings → Privacy & Security → Local Network`).

> **Note on ad-hoc signed builds:** Prebuilt releases without an Apple Developer ID certificate are ad-hoc signed. If macOS Gatekeeper blocks the first launch, right-click `SSH Client.app` → **Open**, or run `xattr -dr com.apple.quarantine "/Applications/SSH Client.app"`.

### Build from Source

**Requirements:** macOS 15.0+ and Xcode / Swift 6.0+.

```bash
git clone https://github.com/187rider/SSH-Client.git
cd SSH-Client
./build_app.sh
open "SSH Client.app"
```

To sign with your own Apple Developer / Apple Development certificate (enabling hardware-backed Data Protection Keychain ACLs):

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./build_app.sh
```

---

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘T` | New Local Terminal |
| `⌘D` | Split Terminal Horizontally |
| `⌘⇧D` | Split Terminal Vertically |
| `⌘F` | Find in Terminal Scrollback |
| `⌘K` | Clear Screen & Scrollback |
| `⌘⇧B` | Toggle Broadcast Input |
| `⌘⇧L` | Lock SSH Client |
| `⌘⌃S` | Toggle Host Sidebar |
| `⌘W` | Close Active Session |
| `⌘+` / `⌘-` / `⌘0` | Increase / Decrease / Reset Terminal Font Size |
| `⌘1` – `⌘9` | Switch Open Session Tab |
| `⌘,` | Open Settings |

---

## Data & Configuration

Application metadata, host definitions (non-secret), known hosts, and preferences are stored locally at:

```text
~/Library/Application Support/SSHClient/
```

All sensitive secrets (passwords, private keys, passphrases, SOCKS5 credentials, and the backup Recovery Key) are stored in macOS Keychain under service `com.187rider.ssh-client`.

---

## Tech Stack

- **[SwiftUI & AppKit](https://developer.apple.com/xcode/swiftui/)** — Native macOS 15 UI, unified toolbar chrome, and non-activating floating hover tooltips
- **[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm)** — Native VT100/Xterm terminal emulator & local PTY
- **[Citadel](https://github.com/orlandos-nl/Citadel)** — High-level async/await SSH & SFTP client
- **[swift-nio](https://github.com/apple/swift-nio)** & **[swift-nio-ssh](https://github.com/apple/swift-nio-ssh)** — Non-blocking SSH2 transport and port forwarding
- **[swift-crypto](https://github.com/apple/swift-crypto)** — AES-256-GCM, HKDF-SHA256, and PBKDF2-HMAC-SHA256

---

## License

Released under the [MIT License](LICENSE).
