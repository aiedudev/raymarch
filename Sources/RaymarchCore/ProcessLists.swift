import Foundation

public enum ProcessLists {
    public enum SortOrder: Sendable {
        case cpu, memory
    }

    public struct RunningProcess: Sendable {
        public let pid: Int32
        public let name: String
        /// Full executable path as reported by `ps` (`comm`).
        public let path: String
        public let cpu: Double
        public let residentKiB: Int64
        /// The start time and command as printed by ps. A second read can detect a reused PID.
        public let identity: String

        /// The enclosing `.app` bundle path when this process belongs to a macOS app, for showing its real icon.
        public var appPath: String? {
            if let range = path.range(of: ".app/") {
                return String(path[..<range.upperBound].dropLast())
            }
            if path.hasSuffix(".app") { return path }
            return nil
        }

        public func matches(_ query: String) -> Bool {
            query.isEmpty
                || name.localizedCaseInsensitiveContains(query)
                || path.localizedCaseInsensitiveContains(query)
                || String(pid).contains(query)
        }
    }

    /// Critical macOS system processes & daemons that `macos:kill` hides so the user cannot accidentally
    /// crash their login session or break OS services.
    public static let protectedSystemProcessNames: Set<String> = [
        "kernel_task", "launchd", "windowserver", "loginwindow", "finder", "dock",
        "systemuiserver", "controlcenter", "notificationcenter", "windowmanager",
        "spotlight", "coreservicesuiagent", "coreservicesd", "mds", "mds_stores",
        "mds_sync", "fseventsd", "diskarbitrationd", "distnoted", "cfprefsd",
        "usereventagent", "powerd", "logd", "configd", "opendirectoryd",
        "securityd", "trustd", "tccd", "bluetoothd", "airportd", "coreaudiod",
        "corebrightnessd", "hidd", "notifyd", "syslogd", "runningboardd",
        "launchservicesd", "lsd", "secd", "keybagd", "biometrickitd",
        "watchdogd", "thermald", "universalaccessd",
    ]

    /// Returns true if `process` is a critical macOS system process that should not be offered in `macos:kill`.
    public static func isProtectedSystemProcess(_ process: RunningProcess) -> Bool {
        if process.pid <= 1 { return true }
        if protectedSystemProcessNames.contains(process.name.lowercased()) { return true }
        let p = process.path
        if p.hasPrefix("/System/Library/PrivateFrameworks/")
            || p.hasPrefix("/System/Library/Frameworks/")
            || p.hasPrefix("/System/Library/DriverExtensions/")
            || p.hasPrefix("/usr/libexec/")
            || p.hasPrefix("/sbin/") {
            return true
        }
        return false
    }

    /// SF Symbol name for popular CLI/terminal tools and agents when no `.app` icon or brand SVG applies.
    public static func toolSymbol(for name: String) -> String {
        let lower = name.lowercased()
        switch lower {
        case "agy", "antigravity":
            return "sparkles"
        case "pi":
            return "function"
        case "ollama", "omlx", "llama-server", "llama-cli", "vllm":
            return "cpu"
        case "nvim", "vim", "vi", "hx", "helix", "nano", "emacs", "python", "python3", "uv", "ipython":
            return "chevron.left.forwardslash.chevron.right"
        case "btop", "htop", "top", "asitop", "mactop", "nvtop", "glances":
            return "waveform.path.ecg"
        case "tmux", "zellij", "screen":
            return "rectangle.split.2x2"
        case "git", "lazygit", "gh", "jj":
            return "arrow.triangle.branch"
        case "docker", "colima", "podman", "kubectl", "containerd":
            return "shippingbox"
        case "node", "bun", "deno", "npm", "pnpm", "yarn", "tsx":
            return "cube"
        case "cargo", "rustc", "go", "swift", "swiftc", "clang", "make", "cmake", "zig":
            return "hammer"
        case "ssh", "mosh", "tailscaled", "cloudflared", "ngrok":
            return "network"
        case "postgres", "psql", "redis-server", "mongod", "sqlite3", "mysqld":
            return "cylinder.split.1x2"
        case "ffmpeg", "mpv", "yt-dlp":
            return "film"
        default:
            if lower.hasPrefix("python") { return "chevron.left.forwardslash.chevron.right" }
            if lower.hasPrefix("mlx") || lower.hasPrefix("llama") { return "cpu" }
            return "terminal"
        }
    }

    public struct ProcessGroup: Sendable {
        /// Stable grouping key (`appPath` for `.app` bundles, otherwise executable `path`).
        public let key: String
        /// Display name (app bundle name without `.app`, e.g. `"Google Chrome"`, or executable basename).
        public let name: String
        public let appPath: String?
        public let processes: [RunningProcess]
        public let totalCPU: Double
        public let totalResidentKiB: Int64

        public func matches(_ query: String) -> Bool {
            query.isEmpty
                || name.localizedCaseInsensitiveContains(query)
                || processes.contains { $0.matches(query) }
        }
    }

    /// Bundles processes sharing the same `.app` bundle name (e.g. `Versions/Current/Rex Server.app`
    /// and `Versions/2338/Rex Server.app` both group under `Rex Server`, separate from `Rex.app`)
    /// or executable path for non-app processes, summing CPU and memory and sorting by `order`.
    public static func grouped(
        _ processes: [RunningProcess],
        by order: SortOrder,
        resolvePath: (String) -> String = { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
    ) -> [ProcessGroup] {
        var buckets: [String: [RunningProcess]] = [:]
        for p in processes {
            let key: String
            if let appPath = p.appPath {
                key = "app:\((appPath as NSString).lastPathComponent)"
            } else {
                key = resolvePath(p.path)
            }
            buckets[key, default: []].append(p)
        }
        let groups: [ProcessGroup] = buckets.map { key, list in
            let ordered = sorted(list, by: order)
            let appPath = ordered.first?.appPath
            let name: String
            if let appPath {
                let last = (appPath as NSString).lastPathComponent
                name = last.hasSuffix(".app") ? String(last.dropLast(4)) : last
            } else {
                name = ordered.first?.name ?? (key as NSString).lastPathComponent
            }
            let totalCPU = ordered.reduce(0.0) { $0 + $1.cpu }
            let totalKiB = ordered.reduce(Int64(0)) { acc, p in
                let (sum, overflow) = acc.addingReportingOverflow(p.residentKiB)
                return overflow ? Int64.max : sum
            }
            return ProcessGroup(key: key, name: name, appPath: appPath, processes: ordered,
                                totalCPU: totalCPU, totalResidentKiB: totalKiB)
        }
        switch order {
        case .cpu:
            return groups.sorted { lhs, rhs in
                lhs.totalCPU == rhs.totalCPU ? lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending : lhs.totalCPU > rhs.totalCPU
            }
        case .memory:
            return groups.sorted { lhs, rhs in
                lhs.totalResidentKiB == rhs.totalResidentKiB ? lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending : lhs.totalResidentKiB > rhs.totalResidentKiB
            }
        }
    }

    public static func sorted(_ processes: [RunningProcess], by order: SortOrder) -> [RunningProcess] {
        switch order {
        case .cpu:
            processes.sorted { lhs, rhs in
                lhs.cpu == rhs.cpu ? lhs.pid < rhs.pid : lhs.cpu > rhs.cpu
            }
        case .memory:
            processes.sorted { lhs, rhs in
                lhs.residentKiB == rhs.residentKiB ? lhs.pid < rhs.pid : lhs.residentKiB > rhs.residentKiB
            }
        }
    }

    public struct ListeningPort: Hashable, Sendable {
        public let pid: Int32
        public let name: String
        public let transport: Transport
        public let port: UInt16

        public enum Transport: String, Sendable { case tcp = "TCP", udp = "UDP" }

        public func matches(_ query: String) -> Bool {
            if query.isEmpty { return true }
            if let number = UInt16(query) { return port == number }
            return name.localizedCaseInsensitiveContains(query) || transport.rawValue.localizedCaseInsensitiveContains(query)
        }
    }

    /// Parses ps -axww -o pid=,pcpu=,rss=,lstart=,comm= in the C locale.
    public static func processes(_ output: String) -> [RunningProcess] {
        output.split(whereSeparator: \.isNewline).compactMap { line -> RunningProcess? in
            let fields = line.split(maxSplits: 3, whereSeparator: \.isWhitespace)
            guard fields.count == 4, let pid = Int32(fields[0]), pid > 0,
                  let cpu = Double(fields[1]), cpu.isFinite, cpu >= 0,
                  let residentKiB = Int64(fields[2]), residentKiB >= 0 else { return nil }
            let identity = fields[3].trimmingCharacters(in: .whitespaces)
            let startAndCommand = identity.split(maxSplits: 5, whereSeparator: \.isWhitespace)
            guard startAndCommand.count == 6 else { return nil }
            let command = startAndCommand[5].trimmingCharacters(in: .whitespaces)
            let name = (command as NSString).lastPathComponent
            guard !name.isEmpty else { return nil }
            return RunningProcess(pid: pid, name: name, path: command, cpu: cpu, residentKiB: residentKiB, identity: identity)
        }.sorted { lhs, rhs in
            lhs.cpu == rhs.cpu ? lhs.pid < rhs.pid : lhs.cpu > rhs.cpu
        }
    }

    /// Parses lsof -F0pcPn. Each process or file ends with a newline, and each field with a NUL.
    /// Collapse sockets that have the same transport, port and owner (e.g. IPv4 and IPv6).
    public static func listeningPorts(_ output: String) -> [ListeningPort] {
        var ports: Set<ListeningPort> = []
        var pid: Int32?
        var name: String?
        for record in output.split(separator: "\n") {
            let fields = record.split(separator: "\0")
            guard let first = fields.first else { continue }
            if first.first == "p" {
                pid = Int32(first.dropFirst())
                name = fields.first(where: { $0.first == "c" }).map { String($0.dropFirst()) }
                continue
            }
            guard first.first == "f", let pid, pid > 0, let name, !name.isEmpty,
                  let proto = fields.first(where: { $0.first == "P" }),
                  let transport = ListeningPort.Transport(rawValue: String(proto.dropFirst())),
                  let endpoint = fields.first(where: { $0.first == "n" }),
                  !endpoint.contains("->"), let colon = endpoint.lastIndex(of: ":"),
                  let port = UInt16(endpoint[endpoint.index(after: colon)...]), port > 0 else { continue }
            ports.insert(ListeningPort(pid: pid, name: name, transport: transport, port: port))
        }
        return ports.sorted { ($0.port, $0.transport.rawValue, $0.pid, $0.name) < ($1.port, $1.transport.rawValue, $1.pid, $1.name) }
    }
}
