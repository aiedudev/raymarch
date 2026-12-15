import Foundation

public enum ProcessLists {
    public enum SortOrder: Sendable {
        case cpu, memory
    }

    public struct RunningProcess: Decodable, Sendable {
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

    public struct ListeningPort: Decodable, Hashable, Sendable {
        public let pid: Int32
        public let name: String
        public let transport: Transport
        public let port: UInt16

        public enum Transport: String, Decodable, Sendable { case tcp = "TCP", udp = "UDP" }

        public func matches(_ query: String) -> Bool {
            !ProcessLists.filtered([self], query: query).isEmpty
        }
    }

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

    public static func listeningPorts(_ output: String) -> [ListeningPort] {
        let rows = (try? LuaPlugin.call("macos:ports", "parse", ["raw": output], as: [ListeningPort].self)) ?? []
        return rows.filter { $0.pid > 0 }
    }

    public static func filtered(_ rows: [RunningProcess], query: String) -> [RunningProcess] {
        filtered(rows, query: query, plugin: "macos:procs") {
            ["pid": Int($0.pid), "name": folded($0.name)]
        }
    }

    public static func filtered(_ rows: [ListeningPort], query: String) -> [ListeningPort] {
        filtered(rows, query: query, plugin: "macos:ports") {
            ["port": Int($0.port), "name": folded($0.name), "transport": $0.transport.rawValue]
        }
    }

    // Lua's string library only folds ASCII. Normalize both sides before a literal search.
    private static func folded(_ text: String) -> String {
        text.folding(options: .caseInsensitive, locale: .current).precomposedStringWithCanonicalMapping
    }

    private static func filtered<Row>(_ rows: [Row], query: String, plugin: String,
                                      fields: (Row) -> [String: Any]) -> [Row] {
        guard !query.isEmpty else { return rows }
        let input: [String: Any] = ["query": folded(query), "rows": rows.map(fields)]
        let indices = (try? LuaPlugin.call(plugin, "filter", input, as: [Int].self)) ?? []
        return indices.compactMap { $0 > 0 && $0 <= rows.count ? rows[$0 - 1] : nil }
    }
}
