import Foundation

// MARK: - Proxy

enum ProxyType: String, Codable, CaseIterable, Identifiable, Sendable {
    case none = "None"
    case httpConnect = "HTTP CONNECT"
    case socks5 = "SOCKS5"

    var id: String { rawValue }
}

struct ProxyConfig: Codable, Hashable, Sendable {
    var type: ProxyType = .none
    var host: String = ""
    var port: Int = 1080
    var username: String = ""

    var isConfigured: Bool {
        type != .none && !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && port > 0
    }
}

// MARK: - Host & Group

struct HostGroup: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var icon: String
    var colorHex: String

    init(id: UUID = UUID(), name: String, icon: String = "folder.fill", colorHex: String = "#4F8EF7") {
        self.id = id
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
    }
}

enum AuthType: Codable, Hashable, Sendable {
    case none
    case password
    case privateKey(UUID)
    case keyFile(String)
    case inlineKey
    case keyboardInteractive
}

enum KeychainAuthKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case password = "Password"
    case publicKey = "Public Key"
    case keyboardInteractive = "Keyboard Interactive"

    var id: String { rawValue }
}

struct KeychainEntry: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var username: String
    var authKind: KeychainAuthKind
    var publicKey: String
    var fingerprint: String
    var hasPassphrase: Bool
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        username: String = "",
        authKind: KeychainAuthKind = .password,
        publicKey: String = "",
        fingerprint: String = "",
        hasPassphrase: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.username = username
        self.authKind = authKind
        self.publicKey = publicKey
        self.fingerprint = fingerprint
        self.hasPassphrase = hasPassphrase
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        authKind = try c.decodeIfPresent(KeychainAuthKind.self, forKey: .authKind) ?? .password
        publicKey = try c.decodeIfPresent(String.self, forKey: .publicKey) ?? ""
        fingerprint = try c.decodeIfPresent(String.self, forKey: .fingerprint) ?? ""
        hasPassphrase = try c.decodeIfPresent(Bool.self, forKey: .hasPassphrase) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

enum ContainerRuntime: String, Codable, CaseIterable, Identifiable, Sendable {
    case docker
    case podman

    var id: String { rawValue }
}

struct SSHHost: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var host: String
    var port: Int
    var fallbackHost: String
    var fallbackPort: Int
    var username: String
    var groupId: UUID?
    var icon: String
    var tags: [String]
    var authType: AuthType
    var useKeychainAccess: Bool
    var keychainEntryId: UUID?
    var jumpHostId: UUID?
    var proxyConfig: ProxyConfig
    var skipGlobalProxy: Bool
    var compressionEnabled: Bool
    var keepAliveEnabled: Bool
    var keepAliveSeconds: Int
    var connectTimeoutSeconds: Int
    var environmentVariables: String
    var customAppearanceEnabled: Bool
    var startupCommand: String
    var defaultRemotePath: String
    var useRmRecursive: Bool
    var containerRuntime: ContainerRuntime
    var themeId: String?
    var remark: String
    var createdAt: Date
    var lastConnectedAt: Date?

    init(
        id: UUID = UUID(),
        name: String = "",
        host: String,
        port: Int = 22,
        fallbackHost: String = "",
        fallbackPort: Int = 22,
        username: String = "root",
        groupId: UUID? = nil,
        icon: String = "server.rack",
        tags: [String] = [],
        authType: AuthType = .password,
        useKeychainAccess: Bool = false,
        keychainEntryId: UUID? = nil,
        jumpHostId: UUID? = nil,
        proxyConfig: ProxyConfig = ProxyConfig(),
        skipGlobalProxy: Bool = false,
        compressionEnabled: Bool = true,
        keepAliveEnabled: Bool = true,
        keepAliveSeconds: Int = 30,
        connectTimeoutSeconds: Int = 20,
        environmentVariables: String = "",
        customAppearanceEnabled: Bool = false,
        startupCommand: String = "",
        defaultRemotePath: String = "",
        useRmRecursive: Bool = false,
        containerRuntime: ContainerRuntime = .docker,
        themeId: String? = nil,
        remark: String = "",
        createdAt: Date = Date(),
        lastConnectedAt: Date? = nil
    ) {
        self.id = id
        self.name = name.isEmpty ? host : name
        self.host = host
        self.port = port
        self.fallbackHost = fallbackHost
        self.fallbackPort = fallbackPort
        self.username = username
        self.groupId = groupId
        self.icon = icon
        self.tags = tags
        self.authType = authType
        self.useKeychainAccess = useKeychainAccess
        self.keychainEntryId = keychainEntryId
        self.jumpHostId = jumpHostId
        self.proxyConfig = proxyConfig
        self.skipGlobalProxy = skipGlobalProxy
        self.compressionEnabled = compressionEnabled
        self.keepAliveEnabled = keepAliveEnabled
        self.keepAliveSeconds = keepAliveSeconds
        self.connectTimeoutSeconds = connectTimeoutSeconds
        self.environmentVariables = environmentVariables
        self.customAppearanceEnabled = customAppearanceEnabled
        self.startupCommand = startupCommand
        self.defaultRemotePath = defaultRemotePath
        self.useRmRecursive = useRmRecursive
        self.containerRuntime = containerRuntime
        self.themeId = themeId
        self.remark = remark
        self.createdAt = createdAt
        self.lastConnectedAt = lastConnectedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        host = try c.decode(String.self, forKey: .host)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? host
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 22
        fallbackHost = try c.decodeIfPresent(String.self, forKey: .fallbackHost) ?? ""
        fallbackPort = try c.decodeIfPresent(Int.self, forKey: .fallbackPort) ?? 22
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? "root"
        groupId = try c.decodeIfPresent(UUID.self, forKey: .groupId)
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "server.rack"
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        authType = try c.decodeIfPresent(AuthType.self, forKey: .authType) ?? .password
        useKeychainAccess = try c.decodeIfPresent(Bool.self, forKey: .useKeychainAccess) ?? false
        keychainEntryId = try c.decodeIfPresent(UUID.self, forKey: .keychainEntryId)
        jumpHostId = try c.decodeIfPresent(UUID.self, forKey: .jumpHostId)
        proxyConfig = try c.decodeIfPresent(ProxyConfig.self, forKey: .proxyConfig) ?? ProxyConfig()
        skipGlobalProxy = try c.decodeIfPresent(Bool.self, forKey: .skipGlobalProxy) ?? false
        compressionEnabled = try c.decodeIfPresent(Bool.self, forKey: .compressionEnabled) ?? true
        keepAliveEnabled = try c.decodeIfPresent(Bool.self, forKey: .keepAliveEnabled) ?? true
        keepAliveSeconds = try c.decodeIfPresent(Int.self, forKey: .keepAliveSeconds) ?? 30
        connectTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .connectTimeoutSeconds) ?? 20
        environmentVariables = try c.decodeIfPresent(String.self, forKey: .environmentVariables) ?? ""
        customAppearanceEnabled = try c.decodeIfPresent(Bool.self, forKey: .customAppearanceEnabled) ?? false
        startupCommand = try c.decodeIfPresent(String.self, forKey: .startupCommand) ?? ""
        defaultRemotePath = try c.decodeIfPresent(String.self, forKey: .defaultRemotePath) ?? ""
        useRmRecursive = try c.decodeIfPresent(Bool.self, forKey: .useRmRecursive) ?? false
        containerRuntime = try c.decodeIfPresent(ContainerRuntime.self, forKey: .containerRuntime) ?? .docker
        themeId = try c.decodeIfPresent(String.self, forKey: .themeId)
        remark = try c.decodeIfPresent(String.self, forKey: .remark) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        lastConnectedAt = try c.decodeIfPresent(Date.self, forKey: .lastConnectedAt)
    }

    var displayTitle: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? host : name
    }

    var hostPortKey: String {
        "\(host.lowercased()):\(port)"
    }
}

// MARK: - SSH Keys

enum SSHKeyAlgorithm: String, Codable, CaseIterable, Identifiable, Sendable {
    case ed25519 = "Ed25519"
    case ecdsaP256 = "ECDSA P-256"
    case rsa2048 = "RSA 2048"
    case rsa4096 = "RSA 4096"

    var id: String { rawValue }
}

struct SSHKeyItem: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var algorithm: SSHKeyAlgorithm
    var comment: String
    var publicKey: String
    var fingerprint: String
    var hasPassphrase: Bool
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        algorithm: SSHKeyAlgorithm,
        comment: String = "",
        publicKey: String,
        fingerprint: String,
        hasPassphrase: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.algorithm = algorithm
        self.comment = comment
        self.publicKey = publicKey
        self.fingerprint = fingerprint
        self.hasPassphrase = hasPassphrase
        self.createdAt = createdAt
    }
}

// MARK: - Snippets

struct CommandSnippet: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var command: String
    var category: String
    var autoExecute: Bool

    init(
        id: UUID = UUID(),
        name: String,
        command: String,
        category: String = "General",
        autoExecute: Bool = true
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.category = category
        self.autoExecute = autoExecute
    }
}

// MARK: - Port Forwarding

enum PortForwardKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case local = "Local (-L)"
    case remote = "Remote (-R)"
    case dynamicSOCKS5 = "SOCKS5 (-D)"

    var id: String { rawValue }
}

struct PortForwardRule: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var hostId: UUID
    var kind: PortForwardKind
    var bindHost: String
    var bindPort: Int
    var targetHost: String
    var targetPort: Int
    var autoStart: Bool
    var allowNonLoopbackBind: Bool
    var allowPrivateDestinations: Bool
    var socksAuthUsername: String

    init(
        id: UUID = UUID(),
        name: String,
        hostId: UUID,
        kind: PortForwardKind = .local,
        bindHost: String = "127.0.0.1",
        bindPort: Int,
        targetHost: String = "127.0.0.1",
        targetPort: Int = 80,
        autoStart: Bool = false,
        allowNonLoopbackBind: Bool = false,
        allowPrivateDestinations: Bool = false,
        socksAuthUsername: String = ""
    ) {
        self.id = id
        self.name = name
        self.hostId = hostId
        self.kind = kind
        self.bindHost = bindHost
        self.bindPort = bindPort
        self.targetHost = targetHost
        self.targetPort = targetPort
        self.autoStart = autoStart
        self.allowNonLoopbackBind = allowNonLoopbackBind
        self.allowPrivateDestinations = allowPrivateDestinations
        self.socksAuthUsername = socksAuthUsername
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Tunnel"
        hostId = try c.decode(UUID.self, forKey: .hostId)
        kind = try c.decodeIfPresent(PortForwardKind.self, forKey: .kind) ?? .local
        bindHost = try c.decodeIfPresent(String.self, forKey: .bindHost) ?? "127.0.0.1"
        bindPort = try c.decode(Int.self, forKey: .bindPort)
        targetHost = try c.decodeIfPresent(String.self, forKey: .targetHost) ?? "127.0.0.1"
        targetPort = try c.decodeIfPresent(Int.self, forKey: .targetPort) ?? 80
        autoStart = try c.decodeIfPresent(Bool.self, forKey: .autoStart) ?? false
        allowNonLoopbackBind = try c.decodeIfPresent(Bool.self, forKey: .allowNonLoopbackBind) ?? false
        allowPrivateDestinations = try c.decodeIfPresent(Bool.self, forKey: .allowPrivateDestinations) ?? false
        socksAuthUsername = try c.decodeIfPresent(String.self, forKey: .socksAuthUsername) ?? ""
    }
}

// MARK: - Wake on LAN

struct WoLDevice: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var macAddress: String
    var broadcastIP: String
    var port: Int

    init(
        id: UUID = UUID(),
        name: String,
        macAddress: String,
        broadcastIP: String = "255.255.255.255",
        port: Int = 9
    ) {
        self.id = id
        self.name = name
        self.macAddress = macAddress
        self.broadcastIP = broadcastIP
        self.port = port
    }
}

// MARK: - Known Hosts

struct KnownHostEntry: Identifiable, Codable, Hashable, Sendable {
    var id: String { hostPort }
    var hostPort: String
    var keyType: String
    var fingerprint: String
    var rawPublicKey: String
    var trustedAt: Date

    init(hostPort: String, keyType: String, fingerprint: String, rawPublicKey: String, trustedAt: Date = Date()) {
        self.hostPort = hostPort
        self.keyType = keyType
        self.fingerprint = fingerprint
        self.rawPublicKey = rawPublicKey
        self.trustedAt = trustedAt
    }
}

// MARK: - Settings & App Data

enum TerminalCursorStyleSetting: String, Codable, CaseIterable, Identifiable, Sendable {
    case block = "Block"
    case bar = "Bar"
    case underline = "Underline"

    var id: String { rawValue }
}

enum AppAppearance: String, Codable, CaseIterable, Identifiable, Sendable {
    case system = "System"
    case dark = "Dark"
    case light = "Light"

    var id: String { rawValue }
}

enum MeshPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case aurora = "Aurora"
    case oceanic = "Oceanic"
    case sunsetNeon = "Sunset Neon"
    case emeraldVoid = "Emerald Void"
    case violetPulse = "Violet Pulse"
    case obsidian = "Obsidian"

    var id: String { rawValue }
}

enum HostViewStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case card = "Card"
    case list = "List"
    case table = "Table"

    var id: String { rawValue }
}

enum DesktopSplitLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case topBottom = "Top / Bottom"
    case leftRight = "Left / Right"
    case threeColumns = "3 Columns"
    case topTwoBottom = "1 Top / 2 Bottom"
    case grid2x2 = "2×2 Grid"

    var id: String { rawValue }
}

enum DesktopPaneRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case terminal = "Terminal"
    case sftp = "SFTP"

    var id: String { rawValue }
}

struct TerminalSettings: Codable, Equatable, Sendable {
    var themeId: String = "sshterm-dark"
    var fontName: String = "SF Mono"
    var fontSize: Double = 12.0
    var cursorStyle: TerminalCursorStyleSetting = .block
    var blinkCursor: Bool = true
    var scrollbackLines: Int = 10_000
    var allowMouseReporting: Bool = true
    var optionAsMetaKey: Bool = true
    var bellEnabled: Bool = true
    var backgroundOpacity: Double = 1.0
    var useMeshBackdrop: Bool = false
    var meshPreset: MeshPreset = .aurora
    var showStatusBar: Bool = true
    var soundEffectsEnabled: Bool = true
    var hostViewStyle: HostViewStyle = .card
    var desktopLayout: DesktopSplitLayout = .topBottom
    var primaryPaneRole: DesktopPaneRole = .terminal
    var secondaryPaneRole: DesktopPaneRole = .sftp
    var tertiaryPaneRole: DesktopPaneRole = .terminal
    var quaternaryPaneRole: DesktopPaneRole = .sftp
    var showHostSidebar: Bool = true
    var showRightInspector: Bool = true
    var lastRailMode: RailMode = .desktop
    var requireBiometricLock: Bool = false
    var biometricsOnlyLock: Bool = false
    var autoLockMinutes: Int = 0
    var globalProxy: ProxyConfig = ProxyConfig()
    var syncFolderPath: String = ""
    var autoSyncEnabled: Bool = false
    var appearance: AppAppearance = .dark
    var confirmCloseActiveTab: Bool = true
    var notifyOnConnect: Bool = false
    var notifyOnDisconnect: Bool = true
    var notifyOnTransferComplete: Bool = true
    var sshBanner: String = "SSH-2.0-SSHClient_1.0"
    var traceKeyExchange: Bool = false
    var traceAuth: Bool = false
    var traceConnection: Bool = false
    var traceSCP: Bool = false
    var traceSFTP: Bool = false
    var traceError: Bool = true
    var tracePublicKey: Bool = false
    var traceSocket: Bool = false
    var terminalMethod: String = "Xterm"
    var sftpListStyle: String = "Table"
    var sftpAutoStartTransfers: Bool = true
    var externalEditorPath: String = ""
    var statusIntervalSeconds: Int = 3
    var temperatureUnit: String = "C"
    var dnsEnabled: Bool = false
    var dnsMethod: String = "DOH"
    var dnsProvider: String = "Google"
    var dnsCustomIPs: String = ""
    var dnsCustomHost: String = ""
    var proxyEnabled: Bool = false
    var quitOnLastWindowClosed: Bool = false
    var translucentWindow: Bool = false
    var showIPGroups: Bool = true
    var customForegroundHex: String = ""
    var customBackgroundHex: String = ""
    var customCursorHex: String = ""
    var customAnsiOverrides: [Int: String] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        themeId = try c.decodeIfPresent(String.self, forKey: .themeId) ?? "sshterm-dark"
        fontName = try c.decodeIfPresent(String.self, forKey: .fontName) ?? "SF Mono"
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 12.0
        cursorStyle = try c.decodeIfPresent(TerminalCursorStyleSetting.self, forKey: .cursorStyle) ?? .block
        blinkCursor = try c.decodeIfPresent(Bool.self, forKey: .blinkCursor) ?? true
        scrollbackLines = try c.decodeIfPresent(Int.self, forKey: .scrollbackLines) ?? 10_000
        allowMouseReporting = try c.decodeIfPresent(Bool.self, forKey: .allowMouseReporting) ?? true
        optionAsMetaKey = try c.decodeIfPresent(Bool.self, forKey: .optionAsMetaKey) ?? true
        bellEnabled = try c.decodeIfPresent(Bool.self, forKey: .bellEnabled) ?? true
        backgroundOpacity = try c.decodeIfPresent(Double.self, forKey: .backgroundOpacity) ?? 1.0
        useMeshBackdrop = try c.decodeIfPresent(Bool.self, forKey: .useMeshBackdrop) ?? false
        meshPreset = try c.decodeIfPresent(MeshPreset.self, forKey: .meshPreset) ?? .aurora
        showStatusBar = try c.decodeIfPresent(Bool.self, forKey: .showStatusBar) ?? true
        soundEffectsEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEffectsEnabled) ?? true
        hostViewStyle = try c.decodeIfPresent(HostViewStyle.self, forKey: .hostViewStyle) ?? .card
        desktopLayout = try c.decodeIfPresent(DesktopSplitLayout.self, forKey: .desktopLayout) ?? .topBottom
        primaryPaneRole = try c.decodeIfPresent(DesktopPaneRole.self, forKey: .primaryPaneRole) ?? .terminal
        secondaryPaneRole = try c.decodeIfPresent(DesktopPaneRole.self, forKey: .secondaryPaneRole) ?? .sftp
        tertiaryPaneRole = try c.decodeIfPresent(DesktopPaneRole.self, forKey: .tertiaryPaneRole) ?? .terminal
        quaternaryPaneRole = try c.decodeIfPresent(DesktopPaneRole.self, forKey: .quaternaryPaneRole) ?? .sftp
        showHostSidebar = try c.decodeIfPresent(Bool.self, forKey: .showHostSidebar) ?? true
        showRightInspector = try c.decodeIfPresent(Bool.self, forKey: .showRightInspector) ?? true
        lastRailMode = try c.decodeIfPresent(RailMode.self, forKey: .lastRailMode) ?? .desktop
        requireBiometricLock = try c.decodeIfPresent(Bool.self, forKey: .requireBiometricLock) ?? false
        biometricsOnlyLock = try c.decodeIfPresent(Bool.self, forKey: .biometricsOnlyLock) ?? false
        autoLockMinutes = try c.decodeIfPresent(Int.self, forKey: .autoLockMinutes) ?? 0
        globalProxy = try c.decodeIfPresent(ProxyConfig.self, forKey: .globalProxy) ?? ProxyConfig()
        syncFolderPath = try c.decodeIfPresent(String.self, forKey: .syncFolderPath) ?? ""
        autoSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoSyncEnabled) ?? false
        appearance = try c.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .dark
        confirmCloseActiveTab = try c.decodeIfPresent(Bool.self, forKey: .confirmCloseActiveTab) ?? true
        notifyOnConnect = try c.decodeIfPresent(Bool.self, forKey: .notifyOnConnect) ?? false
        notifyOnDisconnect = try c.decodeIfPresent(Bool.self, forKey: .notifyOnDisconnect) ?? true
        notifyOnTransferComplete = try c.decodeIfPresent(Bool.self, forKey: .notifyOnTransferComplete) ?? true
        sshBanner = try c.decodeIfPresent(String.self, forKey: .sshBanner) ?? "SSH-2.0-SSHClient_1.0"
        traceKeyExchange = try c.decodeIfPresent(Bool.self, forKey: .traceKeyExchange) ?? false
        traceAuth = try c.decodeIfPresent(Bool.self, forKey: .traceAuth) ?? false
        traceConnection = try c.decodeIfPresent(Bool.self, forKey: .traceConnection) ?? false
        traceSCP = try c.decodeIfPresent(Bool.self, forKey: .traceSCP) ?? false
        traceSFTP = try c.decodeIfPresent(Bool.self, forKey: .traceSFTP) ?? false
        traceError = try c.decodeIfPresent(Bool.self, forKey: .traceError) ?? true
        tracePublicKey = try c.decodeIfPresent(Bool.self, forKey: .tracePublicKey) ?? false
        traceSocket = try c.decodeIfPresent(Bool.self, forKey: .traceSocket) ?? false
        terminalMethod = try c.decodeIfPresent(String.self, forKey: .terminalMethod) ?? "Xterm"
        sftpListStyle = try c.decodeIfPresent(String.self, forKey: .sftpListStyle) ?? "Table"
        sftpAutoStartTransfers = try c.decodeIfPresent(Bool.self, forKey: .sftpAutoStartTransfers) ?? true
        externalEditorPath = try c.decodeIfPresent(String.self, forKey: .externalEditorPath) ?? ""
        statusIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .statusIntervalSeconds) ?? 3
        temperatureUnit = try c.decodeIfPresent(String.self, forKey: .temperatureUnit) ?? "C"
        dnsEnabled = try c.decodeIfPresent(Bool.self, forKey: .dnsEnabled) ?? false
        dnsMethod = try c.decodeIfPresent(String.self, forKey: .dnsMethod) ?? "DOH"
        dnsProvider = try c.decodeIfPresent(String.self, forKey: .dnsProvider) ?? "Google"
        dnsCustomIPs = try c.decodeIfPresent(String.self, forKey: .dnsCustomIPs) ?? ""
        dnsCustomHost = try c.decodeIfPresent(String.self, forKey: .dnsCustomHost) ?? ""
        proxyEnabled = try c.decodeIfPresent(Bool.self, forKey: .proxyEnabled) ?? false
        quitOnLastWindowClosed = try c.decodeIfPresent(Bool.self, forKey: .quitOnLastWindowClosed) ?? false
        translucentWindow = try c.decodeIfPresent(Bool.self, forKey: .translucentWindow) ?? false
        showIPGroups = try c.decodeIfPresent(Bool.self, forKey: .showIPGroups) ?? true
        customForegroundHex = try c.decodeIfPresent(String.self, forKey: .customForegroundHex) ?? ""
        customBackgroundHex = try c.decodeIfPresent(String.self, forKey: .customBackgroundHex) ?? ""
        customCursorHex = try c.decodeIfPresent(String.self, forKey: .customCursorHex) ?? ""
        customAnsiOverrides = try c.decodeIfPresent([Int: String].self, forKey: .customAnsiOverrides) ?? [:]
    }
}

struct AppData: Codable, Sendable {
    var groups: [HostGroup] = []
    var hosts: [SSHHost] = []
    var keys: [SSHKeyItem] = []
    var keychainEntries: [KeychainEntry] = []
    var snippets: [CommandSnippet] = []
    var portForwards: [PortForwardRule] = []
    var wolDevices: [WoLDevice] = []
    var knownHosts: [KnownHostEntry] = []
    var settings: TerminalSettings = TerminalSettings()

    init(
        groups: [HostGroup] = [],
        hosts: [SSHHost] = [],
        keys: [SSHKeyItem] = [],
        keychainEntries: [KeychainEntry] = [],
        snippets: [CommandSnippet] = [],
        portForwards: [PortForwardRule] = [],
        wolDevices: [WoLDevice] = [],
        knownHosts: [KnownHostEntry] = [],
        settings: TerminalSettings = TerminalSettings()
    ) {
        self.groups = groups
        self.hosts = hosts
        self.keys = keys
        self.keychainEntries = keychainEntries
        self.snippets = snippets
        self.portForwards = portForwards
        self.wolDevices = wolDevices
        self.knownHosts = knownHosts
        self.settings = settings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        groups = try c.decodeIfPresent([HostGroup].self, forKey: .groups) ?? []
        hosts = try c.decodeIfPresent([SSHHost].self, forKey: .hosts) ?? []
        keys = try c.decodeIfPresent([SSHKeyItem].self, forKey: .keys) ?? []
        keychainEntries = try c.decodeIfPresent([KeychainEntry].self, forKey: .keychainEntries) ?? []
        snippets = try c.decodeIfPresent([CommandSnippet].self, forKey: .snippets) ?? []
        portForwards = try c.decodeIfPresent([PortForwardRule].self, forKey: .portForwards) ?? []
        wolDevices = try c.decodeIfPresent([WoLDevice].self, forKey: .wolDevices) ?? []
        knownHosts = try c.decodeIfPresent([KnownHostEntry].self, forKey: .knownHosts) ?? []
        settings = try c.decodeIfPresent(TerminalSettings.self, forKey: .settings) ?? TerminalSettings()
    }
}
