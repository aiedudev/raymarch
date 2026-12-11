import AppKit
import RaymarchCore

/// The process and port lists in the macos: command group.
@MainActor
final class ProcessMonitor {
    enum List: String {
        case kill, procs, ports

        var command: String { "macos:\(rawValue)" }
        var placeholder: String {
            switch self {
            case .kill: "search processes to kill"
            case .procs: "search by name or PID"
            case .ports: "search by port or process"
            }
        }
        var emptyMessage: String { self == .ports ? "No matching ports" : "No matching processes" }
        var symbol: String {
            switch self {
            case .kill: "xmark.octagon"
            case .procs: "waveform.path.ecg"
            case .ports: "network"
            }
        }
    }

    private enum Signal: Int32 {
        case terminate = 15, kill = 9

        var title: String { self == .terminate ? "Terminate" : "Force Kill" }
        var name: String { self == .terminate ? "SIGTERM" : "SIGKILL" }
    }

    private struct Snapshot: Sendable {
        let processes: [ProcessLists.RunningProcess]
        var ports: [ProcessLists.ListeningPort] = []
        var rexByPID: [Int32: RexAgents.Terminal] = [:]
    }

    private enum SignalResult: Sendable {
        case sent, needsAdmin, gone, failed(String)
    }

    private final class Listing {
        let list: List
        var snapshot: Result<Snapshot, Error>?
        var watch: Task<Void, Never>?
        var sortOrder: ProcessLists.SortOrder = .cpu
        var expandedGroups: Set<String> = []

        init(_ list: List) { self.list = list }
    }

    private final class Confirmation {
        enum Step {
            case confirm, administrator, working, failed(String)
        }

        var step = Step.confirm
        var active = true
    }

    private let host: ExtensionHost
    private let interval: () -> Double
    private let rexCLI: () -> String?
    private let dismiss: () -> Void

    init(host: ExtensionHost, interval: @escaping () -> Double, rexCLI: @escaping () -> String? = { nil }, dismiss: @escaping () -> Void) {
        self.host = host
        self.interval = interval
        self.rexCLI = rexCLI
        self.dismiss = dismiss
    }

    func open(_ list: List) {
        host.present(mode(Listing(list)), "")
    }

    private func mode(_ listing: Listing) -> PanelMode {
        let list = listing.list
        var mode = PanelMode(name: list.command, placeholder: list.placeholder) { [unowned self] query in
            if listing.watch == nil { watch(listing) }
            switch listing.snapshot {
            case nil:
                return PanelResults([PanelItem(title: "Loading…", iconPath: nil, keepsOpen: true, busy: true) {}])
            case .failure:
                return PanelResults([message(list == .ports ? "Could not list ports" : "Could not list processes")])
            case .success(let snapshot):
                return rows(snapshot, listing: listing, query: query)
            }
        } onClose: { [unowned self] in
            host.root("")
        }
        mode.onLeave = {
            listing.watch?.cancel()
            listing.watch = nil
        }
        return mode
    }

    private func watch(_ listing: Listing) {
        let list = listing.list
        listing.watch = Task { [weak self, weak listing] in
            while !Task.isCancelled {
                let cli = self?.rexCLI()
                let snapshot = await Task.detached(priority: .userInitiated) {
                    await Self.scan(list, rexCLI: cli)
                }.value
                guard !Task.isCancelled, let delay = self?.publish(snapshot, to: listing) else { return }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func publish(_ snapshot: Result<Snapshot, Error>, to listing: Listing?) -> Double? {
        guard let listing else { return nil }
        listing.snapshot = snapshot
        host.refresh(listing.list.command)
        return interval()
    }

    private func rows(_ snapshot: Snapshot, listing: Listing, query: String) -> PanelResults {
        let typed = query.trimmingCharacters(in: .whitespaces)
        let list = listing.list
        let symbol = host.symbol(list.command, list.symbol)
        switch list {
        case .kill:
            let myPID = ProcessInfo.processInfo.processIdentifier
            let eligible = snapshot.processes.filter {
                $0.pid != myPID && !ProcessLists.isProtectedSystemProcess($0)
            }
            let rexByPID = snapshot.rexByPID
            let currentRexCLI = rexCLI()

            func matchesRex(_ pid: Int32, query: String) -> Bool {
                guard !query.isEmpty, let term = rexByPID[pid] else { return false }
                return "rex".localizedCaseInsensitiveContains(query)
                    || term.displayLocation.localizedCaseInsensitiveContains(query)
                    || term.sessionLabel.localizedCaseInsensitiveContains(query)
                    || term.windowLabel.localizedCaseInsensitiveContains(query)
            }

            let groups = ProcessLists.grouped(eligible, by: listing.sortOrder).filter { group in
                group.matches(typed) || group.processes.contains { matchesRex($0.pid, query: typed) }
            }
            guard !groups.isEmpty else { break }

            let sortLabel = listing.sortOrder == .cpu ? "Sort by Memory" : "Sort by CPU"
            var entries: [(id: String, item: PanelItem)] = []
            entries.reserveCapacity(groups.count)

            func formatMemory(_ kiB: Int64) -> String {
                let bytes = kiB.multipliedReportingOverflow(by: 1024)
                return ByteCountFormatter.string(
                    fromByteCount: bytes.overflow ? Int64.max : bytes.partialValue,
                    countStyle: .memory
                )
            }

            func iconFields(name: String, appPath: String?) -> (iconPath: String?, symbol: String?, image: NSImage?) {
                if let appPath { return (appPath, nil, nil) }
                if let brand = HarnessLogo.image(for: name) { return (nil, nil, brand) }
                return (nil, ProcessLists.toolSymbol(for: name), nil)
            }

            func rexPrefix(for pid: Int32) -> String {
                guard let term = rexByPID[pid] else { return "" }
                return "Rex: \(term.displayLocation) · "
            }

            for group in groups {
                if group.processes.count == 1, let process = group.processes.first {
                    let cpu = String(format: "%.1f%%", process.cpu)
                    let memory = formatMemory(process.residentKiB)
                    let icon = iconFields(name: process.name, appPath: process.appPath)
                    let rexTerm = rexByPID[process.pid]
                    var extra: [(title: String, keys: [String], run: () -> Void)] = [
                        (title: "Terminate Process (Graceful)", keys: [], run: { [unowned self] in
                            instantKill([process], signal: .terminate, listing: listing)
                        }),
                    ]
                    if let rexTerm, let cli = currentRexCLI {
                        extra.append((title: "Focus in Rex (\(rexTerm.displayLocation))", keys: [], run: { [unowned self] in
                            dismiss()
                            RexExtension.focus(rexTerm, cli: cli)
                        }))
                        extra.append((title: "Close Rex Pane", keys: [], run: { [unowned self] in
                            dismiss()
                            RexExtension.closeBlock(rexTerm, cli: cli)
                        }))
                    }
                    extra += [
                        (title: "Copy Process Name", keys: [], run: { [unowned self] in
                            Self.copyToPasteboard(process.name)
                            dismiss()
                        }),
                        (title: "Copy Full Path", keys: [], run: { [unowned self] in
                            Self.copyToPasteboard(process.path)
                            dismiss()
                        }),
                        (title: sortLabel, keys: [], run: { [unowned self] in
                            listing.sortOrder = listing.sortOrder == .cpu ? .memory : .cpu
                            host.refresh(list.command)
                        }),
                    ]
                    let openRex: (String, () -> Void)? = if let rexTerm, let cli = currentRexCLI {
                        ("Focus in Rex", { RexExtension.focus(rexTerm, cli: cli) })
                    } else { nil }
                    let item = PanelItem(
                        title: process.name,
                        iconPath: icon.iconPath,
                        symbol: icon.symbol,
                        image: icon.image,
                        kind: ItemKind(label: "\(rexPrefix(for: process.pid))\(cpu) · \(memory) · PID \(process.pid)", standalone: true),
                        keepsOpen: false,
                        openInApp: openRex,
                        copy: (title: "Copy PID", run: { Self.copyToPasteboard(String(process.pid)) }),
                        launchTitle: "Kill Process",
                        extraActions: extra
                    ) { [unowned self] in
                        instantKill([process], signal: .kill, listing: listing)
                    }
                    entries.append(("proc:\(process.pid) \(process.identity)", item))
                    continue
                }

                // Multi-process app / executable bundle (btop-style collapsible group)
                let autoExpand = !typed.isEmpty && !group.name.localizedCaseInsensitiveContains(typed)
                let isExpanded = listing.expandedGroups.contains(group.key) || autoExpand
                let glyph = isExpanded ? "▾" : "▸"
                let cpu = String(format: "%.1f%%", group.totalCPU)
                let memory = formatMemory(group.totalResidentKiB)
                let groupKey = group.key
                let groupPath = group.appPath ?? group.processes.first?.path ?? group.key
                let icon = iconFields(name: group.name, appPath: group.appPath)

                let rexLocations = Set(group.processes.compactMap { rexByPID[$0.pid]?.displayLocation })
                let groupRexTag: String
                if rexLocations.count == 1, let only = rexLocations.first {
                    groupRexTag = "Rex: \(only) · "
                } else if rexLocations.count > 1 {
                    groupRexTag = "Rex (\(rexLocations.count) windows) · "
                } else {
                    groupRexTag = ""
                }

                let toggleExpand: () -> Void = { [unowned self] in
                    if listing.expandedGroups.contains(groupKey) {
                        listing.expandedGroups.remove(groupKey)
                    } else {
                        listing.expandedGroups.insert(groupKey)
                    }
                    host.refresh(list.command)
                }

                let groupExtra: [(title: String, keys: [String], run: () -> Void)] = [
                    (title: isExpanded ? "Collapse \(group.name)" : "Expand \(group.name)", keys: [], run: toggleExpand),
                    (title: "Terminate All \(group.name) (\(group.processes.count))", keys: [], run: { [unowned self] in
                        instantKill(group.processes, signal: .terminate, listing: listing)
                    }),
                    (title: "Copy App Name", keys: [], run: { [unowned self] in
                        Self.copyToPasteboard(group.name)
                        dismiss()
                    }),
                    (title: "Copy Full Path", keys: [], run: { [unowned self] in
                        Self.copyToPasteboard(groupPath)
                        dismiss()
                    }),
                    (title: sortLabel, keys: [], run: { [unowned self] in
                        listing.sortOrder = listing.sortOrder == .cpu ? .memory : .cpu
                        host.refresh(list.command)
                    }),
                ]

                let header = PanelItem(
                    title: "\(glyph) \(group.name) (\(group.processes.count))",
                    iconPath: icon.iconPath,
                    symbol: icon.symbol,
                    image: icon.image,
                    kind: ItemKind(label: "\(groupRexTag)\(cpu) · \(memory) · \(group.processes.count) procs", standalone: true),
                    keepsOpen: false,
                    copy: (title: "Copy PIDs", run: {
                        Self.copyToPasteboard(group.processes.map { String($0.pid) }.joined(separator: " "))
                    }),
                    launchTitle: "Kill All (\(group.processes.count))",
                    extraActions: groupExtra,
                    onExpand: isExpanded ? nil : { [unowned self] in
                        listing.expandedGroups.insert(groupKey)
                        host.refresh(list.command)
                    },
                    onCollapse: isExpanded ? { [unowned self] in
                        listing.expandedGroups.remove(groupKey)
                        host.refresh(list.command)
                    } : nil
                ) { [unowned self] in
                    instantKill(group.processes, signal: .kill, listing: listing)
                }
                entries.append(("group:\(group.key)", header))

                if isExpanded {
                    let children = autoExpand
                        ? group.processes.filter { $0.matches(typed) || matchesRex($0.pid, query: typed) }
                        : group.processes
                    for child in children {
                        let childCPU = String(format: "%.1f%%", child.cpu)
                        let childMem = formatMemory(child.residentKiB)
                        let childRex = rexByPID[child.pid]
                        var childExtra: [(title: String, keys: [String], run: () -> Void)] = [
                            (title: "Terminate Process (Graceful)", keys: [], run: { [unowned self] in
                                instantKill([child], signal: .terminate, listing: listing)
                            }),
                            (title: "Kill All \(group.name) (\(group.processes.count))", keys: [], run: { [unowned self] in
                                instantKill(group.processes, signal: .kill, listing: listing)
                            }),
                        ]
                        if let childRex, let cli = currentRexCLI {
                            childExtra.append((title: "Focus in Rex (\(childRex.displayLocation))", keys: [], run: { [unowned self] in
                                dismiss()
                                RexExtension.focus(childRex, cli: cli)
                            }))
                            childExtra.append((title: "Close Rex Pane", keys: [], run: { [unowned self] in
                                dismiss()
                                RexExtension.closeBlock(childRex, cli: cli)
                            }))
                        }
                        childExtra += [
                            (title: "Collapse \(group.name)", keys: [], run: { [unowned self] in
                                listing.expandedGroups.remove(groupKey)
                                host.refresh(list.command)
                            }),
                            (title: "Copy Process Name", keys: [], run: { [unowned self] in
                                Self.copyToPasteboard(child.name)
                                dismiss()
                            }),
                            (title: "Copy Full Path", keys: [], run: { [unowned self] in
                                Self.copyToPasteboard(child.path)
                                dismiss()
                            }),
                            (title: sortLabel, keys: [], run: { [unowned self] in
                                listing.sortOrder = listing.sortOrder == .cpu ? .memory : .cpu
                                host.refresh(list.command)
                            }),
                        ]
                        let openChildRex: (String, () -> Void)? = if let childRex, let cli = currentRexCLI {
                            ("Focus in Rex", { RexExtension.focus(childRex, cli: cli) })
                        } else { nil }
                        let childItem = PanelItem(
                            title: "  \(child.name)",
                            iconPath: nil,
                            symbol: "arrow.turn.down.right",
                            kind: ItemKind(label: "\(rexPrefix(for: child.pid))\(childCPU) · \(childMem) · PID \(child.pid)", standalone: true),
                            keepsOpen: false,
                            openInApp: openChildRex,
                            copy: (title: "Copy PID", run: { Self.copyToPasteboard(String(child.pid)) }),
                            launchTitle: "Kill Process",
                            extraActions: childExtra,
                            onCollapse: { [unowned self] in
                                listing.expandedGroups.remove(groupKey)
                                host.refresh(list.command)
                            }
                        ) { [unowned self] in
                            instantKill([child], signal: .kill, listing: listing)
                        }
                        entries.append(("proc:\(child.pid) \(child.identity)", childItem))
                    }
                }
            }

            let finalEntries = entries
            return PanelResults(count: finalEntries.count, selectionIDs: finalEntries.map(\.id)) { i in
                finalEntries[i].item
            }
        case .procs:
            let ordered = ProcessLists.sorted(snapshot.processes, by: listing.sortOrder)
            let shown = ordered.filter { $0.matches(typed) }
            guard !shown.isEmpty else { break }
            let ids = shown.map { "\($0.pid) \($0.identity)" }
            return PanelResults(count: shown.count, selectionIDs: ids) { [unowned self] i in
                let process = shown[i]
                let cpu = String(format: "%.1f%%", process.cpu)
                let bytes = process.residentKiB.multipliedReportingOverflow(by: 1024)
                let memory = ByteCountFormatter.string(fromByteCount: bytes.overflow ? Int64.max : bytes.partialValue,
                                                       countStyle: .memory)
                return row(process.name, "\(cpu) · \(memory) · PID \(process.pid)", iconPath: process.appPath, symbol: symbol,
                           target: process, listing: listing, query: query)
            }
        case .ports:
            let shown = snapshot.ports.filter { $0.matches(typed) }
            guard !shown.isEmpty else { break }
            let processes = Swift.Dictionary(snapshot.processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
            let ids = shown.map { "\($0.transport.rawValue) \($0.port) \($0.pid) \(processes[$0.pid]?.identity ?? $0.name)" }
            return PanelResults(count: shown.count, selectionIDs: ids) { [unowned self] i in
                let port = shown[i]
                let process = processes[port.pid]
                let title = "\(port.transport.rawValue) \(port.port) · \(port.name)"
                return row(title, "PID \(port.pid)", iconPath: process?.appPath, symbol: symbol, target: process, listing: listing, query: query)
            }
        }
        return PanelResults([message(list.emptyMessage)])
    }

    private func row(_ title: String, _ label: String, iconPath: String?, symbol: String, target: ProcessLists.RunningProcess?,
                     listing: Listing, query: String) -> PanelItem {
        var item = PanelItem(title: title, iconPath: iconPath, symbol: iconPath == nil ? symbol : nil,
                             kind: ItemKind(label: label, standalone: true), keepsOpen: true,
                             launchTitle: "Terminate") { [unowned self] in
            confirm(target, signal: .terminate, listing: listing, query: query)
        }
        item.forceKill = { [unowned self] in confirm(target, signal: .kill, listing: listing, query: query) }
        return item
    }

    /// Instant Raycast-style kill: sends the signal immediately (elevating via admin dialog only if EPERM)
    /// and dismisses the panel so reopening Raymarch with ⌘Space always starts in the default root state.
    private func instantKill(_ targets: [ProcessLists.RunningProcess], signal: Signal, listing: Listing) {
        listing.snapshot = nil
        dismiss()
        Task.detached(priority: .userInitiated) {
            for target in targets {
                let first = Self.send(signal, to: target, admin: false)
                if case .needsAdmin = first {
                    let elevated = Self.send(signal, to: target, admin: true)
                    if case .failed(let msg) = elevated, msg.localizedCaseInsensitiveContains("cancel") {
                        break
                    }
                }
            }
        }
    }

    private static func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    private func confirm(_ target: ProcessLists.RunningProcess?, signal: Signal, listing: Listing, query: String) {
        let state = Confirmation()
        let name = "\(listing.list.command)-confirm"
        func back() { host.show(mode(listing), query) }
        var confirmationMode = PanelMode(name: name, placeholder: "confirm process action") { [unowned self] _ in
            guard let target else {
                return PanelResults([message("Could not verify the process. The list will refresh.", action: back)])
            }
            let label = "PID \(target.pid) · \(signal.name)"
            let title = "\(signal.title) \(target.name)?"
            let button: PanelItem
            switch state.step {
            case .confirm:
                button = PanelItem(title: title, iconPath: nil, symbol: "exclamationmark.circle",
                                   kind: ItemKind(label: label, standalone: true), keepsOpen: true,
                                   launchTitle: signal.title) {
                    send(admin: false)
                }
            case .administrator:
                button = PanelItem(title: "Retry as administrator?", iconPath: nil, symbol: "lock",
                                   kind: ItemKind(label: label, standalone: true), keepsOpen: true,
                                   launchTitle: "Retry as Administrator") {
                    send(admin: true)
                }
            case .working:
                button = PanelItem(title: "Sending \(signal.name)…", iconPath: nil, keepsOpen: true, busy: true) {}
            case .failed(let error):
                button = message(error, action: back)
            }
            return PanelResults([button])

            @MainActor func send(admin: Bool) {
                state.step = .working
                host.refresh(name)
                Task {
                    let result = await Task.detached(priority: .userInitiated) {
                        Self.send(signal, to: target, admin: admin)
                    }.value
                    guard state.active else { return }
                    switch result {
                    case .sent:
                        listing.snapshot = nil
                        dismiss()
                        return
                    case .needsAdmin:
                        state.step = .administrator
                    case .gone:
                        state.step = .failed("The process has exited or changed")
                    case .failed(let error):
                        state.step = .failed(error)
                    }
                    host.refresh(name)
                }
            }
        } onClose: {
            back()
        }
        // The system authorization sheet can take focus during an administrator retry.
        confirmationMode.staysOpen = true
        confirmationMode.onLeave = { state.active = false }
        confirmationMode.allowsLaunchRepeat = false
        host.show(confirmationMode, "")
    }

    private func message(_ title: String, action: @escaping () -> Void = {}) -> PanelItem {
        PanelItem(title: title, iconPath: nil, symbol: "info.circle", keepsOpen: true, action: action)
    }

    // MARK: System calls (off the main thread)

    private nonisolated static func scan(_ list: List, rexCLI: String?) async -> Result<Snapshot, Error> {
        do {
            // Read process identities (+ PPID for Rex ancestry) and Rex terminal PIDs in parallel.
            async let rexTask: [(terminal: RexAgents.Terminal, pids: [Int32])] = {
                guard list == .kill, let cli = rexCLI else { return [] }
                return await RexExtension.terminalPIDs(cli)
            }()
            let result = try run("/bin/ps", ["-axww", "-o", "pid=,ppid=,pcpu=,rss=,lstart=,comm="])
            guard result.status == 0 else { throw CocoaError(.fileReadUnknown) }
            let processes = ProcessLists.processesWithPPID(result.output)
            var ports: [ProcessLists.ListeningPort] = []
            if list == .ports {
                // TCP and UDP are ORed by lsof. The LISTEN state applies to TCP only.
                let result = try run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-iUDP", "-F0pcPn"])
                ports = ProcessLists.listeningPorts(result.output)
                // lsof exits 1 if no files match its selectors.
                guard result.status == 0 || (result.status == 1 && (result.output.isEmpty || !ports.isEmpty)) else {
                    NSLog("raymarch: lsof: \(result.output)")
                    throw CocoaError(.fileReadUnknown)
                }
            }
            let rexTerminals = await rexTask
            let rexByPID = ProcessLists.resolveRexLocations(processes: processes, terminalPIDs: rexTerminals)
            return .success(Snapshot(processes: processes, ports: ports, rexByPID: rexByPID))
        } catch {
            return .failure(error)
        }
    }

    private nonisolated static func send(_ signal: Signal, to target: ProcessLists.RunningProcess, admin: Bool) -> SignalResult {
        let pid = String(target.pid)
        do {
            let current = try run("/bin/ps", ["-ww", "-p", pid, "-o", "lstart=,comm="])
            guard current.status == 0, current.output.trimmingCharacters(in: .whitespacesAndNewlines) == target.identity else {
                return .gone
            }
            if admin {
                // Recheck inside the elevated shell, after macOS has asked for authorization.
                let script = """
                on run argv
                    set pidArg to quoted form of (item 1 of argv)
                    set expected to quoted form of (item 3 of argv)
                    set checkProcess to "current=$(LC_ALL=C TZ=UTC /bin/ps -ww -p " & pidArg & " -o lstart=,comm=) && [ \\"$current\\" = " & expected & " ]"
                    do shell script checkProcess & " && /bin/kill -" & (item 2 of argv) & " " & pidArg with administrator privileges
                end run
                """
                let result = try run("/usr/bin/osascript", ["-e", script, pid, String(signal.rawValue), target.identity])
                if result.status == 0 { return .sent }
                if result.output.contains("(-128)") { return .failed("Administrator authorization canceled") }
                NSLog("raymarch: signal \(signal.name) to PID \(pid): \(result.output)")
                return .failed("Could not send \(signal.name) as administrator")
            }
            if Darwin.kill(target.pid, signal.rawValue) == 0 { return .sent }
            let code = errno
            switch code {
            case EPERM: return .needsAdmin
            case ESRCH: return .gone
            default: return .failed("Could not send \(signal.name): \(String(cString: strerror(code)))")
            }
        } catch {
            return .failed("Could not send \(signal.name): \(error.localizedDescription)")
        }
    }

    private nonisolated static func run(_ path: String, _ arguments: [String]) throws -> (output: String, status: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        environment["TZ"] = "UTC"
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), process.terminationStatus)
    }
}
