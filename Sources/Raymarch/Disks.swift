import AppKit
import Darwin
import RaymarchCore
import UserNotifications

/// Interactive disk ejector: lists mounted external drives, removable media, disk images, and
/// network volumes so you can eject an individual drive or "Eject All Disks", with live progress,
/// 10s timeouts, `lsof` blocker detection, and one-shot force-kill/force-eject actions.
@MainActor
final class DiskEjectorController {
    enum DiskState {
        case ready
        case ejecting
        case ejected
        case failed(reason: String, blockers: [DiskBlocker])
    }

    struct DiskRow {
        let volume: MountedVolume
        var state: DiskState
    }

    private let host: ExtensionHost
    private var rows: [DiskRow] = []
    private var isRunning = false
    private var runTask: Task<Void, Never>?

    init(host: ExtensionHost) {
        self.host = host
    }

    /// Opens the disk picker listing mounted ejectable volumes (without ejecting yet).
    /// If `query` is `"all"`, immediately starts ejecting all mounted drives.
    func open(query: String = "") {
        runTask?.cancel()
        isRunning = false
        let volumes = Self.mountedVolumes()
        let targets = DiskEjector.ejectableVolumes(from: volumes)
        rows = targets.map { DiskRow(volume: $0, state: .ready) }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased() == "all", !rows.isEmpty {
            host.present(mode, "")
            startEjectAll()
        } else {
            host.present(mode, trimmed)
        }
    }

    private func startEjectAll() {
        guard !isRunning, !rows.isEmpty else { return }
        runTask?.cancel()
        runTask = Task { [weak self] in
            guard let self else { return }
            await self.ejectAllRows()
        }
    }

    private func ejectAllRows() async {
        isRunning = true
        host.refresh("eject-disks")

        for i in rows.indices {
            if Task.isCancelled { return }
            if case .ejected = rows[i].state { continue }
            await ejectRow(at: i, force: false)
        }

        isRunning = false
        host.refresh("eject-disks")
        postSummaryNotification()
    }

    private func ejectSingle(at index: Int, force: Bool) {
        guard !isRunning, rows.indices.contains(index) else { return }
        isRunning = true
        runTask = Task { [weak self] in
            guard let self else { return }
            await self.ejectRow(at: index, force: force)
            self.isRunning = false
            self.host.refresh("eject-disks")
        }
    }

    private func ejectRow(at index: Int, force: Bool) async {
        guard rows.indices.contains(index) else { return }
        let vol = rows[index].volume
        rows[index].state = .ejecting
        host.refresh("eject-disks")

        let outcome = await Task.detached(priority: .userInitiated) {
            Self.ejectVolume(vol, force: force)
        }.value

        guard rows.indices.contains(index) else { return }
        switch outcome {
        case .success:
            rows[index].state = .ejected
        case .failure(let reason):
            let blockers = await Task.detached(priority: .userInitiated) {
                Self.findBlockers(for: vol.url.path)
            }.value
            guard rows.indices.contains(index) else { return }
            rows[index].state = .failed(reason: reason, blockers: blockers)
        }
        host.refresh("eject-disks")
    }

    private func killBlocker(_ blocker: DiskBlocker, signal: Int32, diskIndex: Int) {
        let myPID = ProcessInfo.processInfo.processIdentifier
        guard blocker.pid > 1 && blocker.pid != myPID else { return }
        guard !isRunning else { return }
        isRunning = true
        runTask = Task { [weak self] in
            await Task.detached(priority: .userInitiated) {
                Self.signalVerifiedBlocker(blocker, signal: signal)
            }.value
            try? await Task.sleep(for: .milliseconds(350))
            guard let self else { return }
            await self.ejectRow(at: diskIndex, force: false)
            self.isRunning = false
            self.host.refresh("eject-disks")
        }
    }

    private func forceKillAllBlockers(_ blockers: [DiskBlocker], thenRetryDisk index: Int?) {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let targets = DiskEjector.killableBlockers(from: blockers, excludingPID: myPID)
        guard !targets.isEmpty, !isRunning else { return }
        isRunning = true
        runTask = Task { [weak self] in
            // Graceful SIGTERM first on verified processes, then SIGKILL any that remain alive.
            await Task.detached(priority: .userInitiated) {
                for b in targets { Self.signalVerifiedBlocker(b, signal: SIGTERM) }
            }.value
            try? await Task.sleep(for: .milliseconds(450))
            await Task.detached(priority: .userInitiated) {
                for b in targets where Darwin.kill(b.pid, 0) == 0 {
                    Self.signalVerifiedBlocker(b, signal: SIGKILL)
                }
            }.value
            try? await Task.sleep(for: .milliseconds(250))
            guard let self else { return }
            if let index {
                await self.ejectRow(at: index, force: false)
                self.isRunning = false
                self.host.refresh("eject-disks")
            } else {
                await self.ejectAllRows()
            }
        }
    }

    /// Verifies that `blocker.pid` still belongs to the same command before sending `signal`
    /// to prevent PID-reuse mis-kills.
    nonisolated private static func signalVerifiedBlocker(_ blocker: DiskBlocker, signal: Int32) {
        let res = runWithTimeout(executable: "/bin/ps", arguments: ["-ww", "-p", String(blocker.pid), "-o", "comm="], timeoutSeconds: 2)
        guard res.exitCode == 0 else { return }
        let runningPath = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !runningPath.isEmpty else { return }
        let runningBase = (runningPath as NSString).lastPathComponent.lowercased()
        let expectedBase = (blocker.command as NSString).lastPathComponent.lowercased()
        // lsof truncates command names to 15 chars on macOS (`MAXCOMLEN`), so prefix match is required.
        guard runningBase == expectedBase || runningBase.hasPrefix(expectedBase) else { return }
        _ = Darwin.kill(blocker.pid, signal)
    }

    private func postSummaryNotification() {
        let ejected = rows.compactMap { row -> String? in
            if case .ejected = row.state { return row.volume.name }
            return nil
        }
        let failed = rows.compactMap { row -> (name: String, error: String)? in
            if case .failed(let reason, _) = row.state { return (row.volume.name, reason) }
            return nil
        }
        let msg = DiskEjector.summary(ejected: ejected, failed: failed)
        NSLog("raymarch: eject: \(msg.title) — \(msg.body)")
        Task.detached(priority: .utility) {
            await Self.notify(title: msg.title, body: msg.body)
        }
    }

    private var mode: PanelMode {
        PanelMode(name: "eject-disks", placeholder: "select a disk to eject, or choose Eject All Disks") { [unowned self] q in
            let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if rows.isEmpty {
                return PanelResults([PanelItem(
                    title: "No ejectable disks found",
                    iconPath: nil,
                    symbol: "eject",
                    kind: ItemKind(label: "Nothing mounted", standalone: true),
                    keepsOpen: true
                ) {}])
            }

            var items: [PanelItem] = []

            let remainingCount = rows.filter {
                if case .ejected = $0.state { return false }
                return true
            }.count
            let ejectedCount = rows.count - remainingCount
            let failedCount = rows.filter {
                if case .failed = $0.state { return true }
                return false
            }.count

            let matchesAllAction = trimmed.isEmpty || "eject all disks".contains(trimmed)
            if isRunning {
                if trimmed.isEmpty {
                    items.append(PanelItem(
                        title: "Ejecting disks…",
                        iconPath: nil,
                        kind: ItemKind(label: "\(ejectedCount)/\(rows.count) done", standalone: true),
                        keepsOpen: true,
                        busy: true
                    ) {})
                }
            } else if remainingCount == 0 {
                if trimmed.isEmpty {
                    items.append(PanelItem(
                        title: ejectedCount == 1 ? "Ejected 1 disk" : "Ejected all \(ejectedCount) disks",
                        iconPath: nil,
                        symbol: "checkmark.circle.fill",
                        kind: ItemKind(label: "Safe to unplug", standalone: true),
                        keepsOpen: false
                    ) {})
                }
            } else {
                if matchesAllAction {
                    let title = failedCount > 0 && remainingCount == failedCount
                        ? "Retry Failed Disks (\(failedCount))"
                        : (remainingCount == 1 ? "Eject All Disks (1)" : "Eject All Disks (\(remainingCount))")
                    items.append(PanelItem(
                        title: title,
                        iconPath: nil,
                        symbol: failedCount > 0 && remainingCount == failedCount ? "arrow.clockwise" : "eject.fill",
                        kind: ItemKind(label: "All mounted", standalone: true),
                        keepsOpen: true,
                        launchTitle: "Eject All"
                    ) { [unowned self] in
                        startEjectAll()
                    })
                }
                if failedCount > 0 && trimmed.isEmpty {
                    let allBlockers = rows.flatMap { row -> [DiskBlocker] in
                        if case .failed(_, let blockers) = row.state { return blockers }
                        return []
                    }
                    let killable = DiskEjector.killableBlockers(from: allBlockers, excludingPID: ProcessInfo.processInfo.processIdentifier)
                    if !killable.isEmpty {
                        items.append(PanelItem(
                            title: "Kill All Blocking Apps (\(killable.count)) & Eject",
                            iconPath: nil,
                            symbol: "xmark.octagon.fill",
                            kind: ItemKind(label: "TERM → KILL", standalone: true),
                            keepsOpen: true
                        ) { [unowned self] in
                            forceKillAllBlockers(killable, thenRetryDisk: nil)
                        })
                    }
                }
            }

            for (i, row) in rows.enumerated() {
                let vol = row.volume
                let kindLabel = DiskEjector.kindLabel(for: vol)
                let matchesDisk = trimmed.isEmpty
                    || vol.name.lowercased().contains(trimmed)
                    || kindLabel.lowercased().contains(trimmed)

                switch row.state {
                case .ready:
                    if matchesDisk {
                        items.append(PanelItem(
                            title: vol.name,
                            iconPath: vol.url.path,
                            symbol: "externaldrive",
                            kind: ItemKind(label: kindLabel, standalone: true),
                            keepsOpen: true,
                            launchTitle: "Eject",
                            extraActions: [
                                PanelAction(title: "Force Eject \(vol.name)") { [unowned self] in ejectSingle(at: i, force: true) },
                                PanelAction(title: "Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([vol.url]) },
                            ]
                        ) { [unowned self] in
                            ejectSingle(at: i, force: false)
                        })
                    }
                case .ejecting:
                    if matchesDisk {
                        items.append(PanelItem(
                            title: "Ejecting \(vol.name)…",
                            iconPath: nil,
                            kind: ItemKind(label: "Working", standalone: true),
                            keepsOpen: true,
                            busy: true
                        ) {})
                    }
                case .ejected:
                    if matchesDisk {
                        items.append(PanelItem(
                            title: vol.name,
                            iconPath: nil,
                            symbol: "checkmark.circle",
                            kind: ItemKind(label: "Ejected", standalone: true),
                            keepsOpen: true
                        ) {})
                    }
                case .failed(let reason, let blockers):
                    let matchingBlockers = trimmed.isEmpty ? blockers : blockers.filter {
                        $0.command.lowercased().contains(trimmed)
                            || String($0.pid).contains(trimmed)
                            || ($0.path?.lowercased().contains(trimmed) ?? false)
                    }
                    if matchesDisk || !matchingBlockers.isEmpty {
                        let shortReason = reason.count > 44 ? String(reason.prefix(43)) + "…" : reason
                        let killableForDisk = DiskEjector.killableBlockers(from: blockers, excludingPID: ProcessInfo.processInfo.processIdentifier)
                        var diskExtra: [PanelAction] = []
                        if !killableForDisk.isEmpty {
                            diskExtra.append(PanelAction(title: "Kill All Blockers (\(killableForDisk.count)) & Eject") { [unowned self] in
                                forceKillAllBlockers(killableForDisk, thenRetryDisk: i)
                            })
                        }
                        diskExtra.append(PanelAction(title: "Force Eject \(vol.name)") { [unowned self] in ejectSingle(at: i, force: true) })
                        diskExtra.append(PanelAction(title: "Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([vol.url]) })
                        items.append(PanelItem(
                            title: "\(vol.name) — could not eject",
                            iconPath: nil,
                            symbol: "exclamationmark.triangle.fill",
                            kind: ItemKind(label: shortReason, standalone: true),
                            keepsOpen: true,
                            launchTitle: "Retry Eject",
                            extraActions: diskExtra
                        ) { [unowned self] in
                            ejectSingle(at: i, force: false)
                        })

                        if killableForDisk.count > 1 && matchesDisk {
                            items.append(PanelItem(
                                title: "  Kill All \(killableForDisk.count) Blockers on \(vol.name) & Eject",
                                iconPath: nil,
                                symbol: "xmark.octagon.fill",
                                kind: ItemKind(label: "TERM → KILL", standalone: true),
                                keepsOpen: true
                            ) { [unowned self] in
                                forceKillAllBlockers(killableForDisk, thenRetryDisk: i)
                            })
                        }

                        if blockers.isEmpty && matchesDisk {
                            items.append(PanelItem(
                                title: "  No user processes found via lsof (may be Spotlight or system daemon)",
                                iconPath: nil,
                                symbol: "info.circle",
                                kind: ItemKind(label: "⌘K → Force Eject", standalone: true),
                                keepsOpen: true
                            ) { [unowned self] in
                                ejectSingle(at: i, force: true)
                            })
                        }

                        for blocker in matchingBlockers {
                            let fileLabel = blocker.path.map { ($0 as NSString).lastPathComponent } ?? vol.name
                            items.append(PanelItem(
                                title: "  Blocked by \(blocker.command) (PID \(blocker.pid))",
                                iconPath: nil,
                                symbol: "hand.raised.fill",
                                kind: ItemKind(label: fileLabel, standalone: true),
                                keepsOpen: true,
                                copy: ("Copy PID", {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(String(blocker.pid), forType: .string)
                                }),
                                launchTitle: "Terminate & Retry",
                                forceKill: { [unowned self] in killBlocker(blocker, signal: SIGKILL, diskIndex: i) },
                                extraActions: [
                                    PanelAction(title: "Force Kill (SIGKILL) & Retry") { [unowned self] in killBlocker(blocker, signal: SIGKILL, diskIndex: i) },
                                ]
                            ) { [unowned self] in
                                killBlocker(blocker, signal: SIGTERM, diskIndex: i)
                            })
                        }
                    }
                }
            }

            return PanelResults(items)
        } onClose: { [unowned self] in
            host.root("")
        }
    }

    // MARK: - Subprocess Helpers (off-main)

    private enum EjectOutcome: Sendable {
        case success
        case failure(String)
    }

    nonisolated private static func ejectVolume(_ vol: MountedVolume, force: Bool) -> EjectOutcome {
        // A sibling partition on the same physical disk may already have been unmounted.
        guard FileManager.default.fileExists(atPath: vol.url.path) else { return .success }

        let executable: String
        let args: [String]
        if vol.isLocal {
            executable = "/usr/sbin/diskutil"
            args = force ? ["unmount", "force", vol.url.path] : ["eject", vol.url.path]
        } else {
            executable = "/sbin/umount"
            args = force ? ["-f", vol.url.path] : [vol.url.path]
        }

        let res = runWithTimeout(executable: executable, arguments: args, timeoutSeconds: 10)
        if res.exitCode == 0 || !FileManager.default.fileExists(atPath: vol.url.path) {
            return .success
        }
        if res.timedOut {
            return .failure("Timed out after 10s (disk busy)")
        }
        let msg = res.output
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last(where: { !$0.isEmpty }) ?? "Disk is in use"
        return .failure(msg)
    }

    nonisolated private static func findBlockers(for mountPath: String) -> [DiskBlocker] {
        // `+f -- <mountPath>` matches by device ID without recursively walking the disk.
        let res = runWithTimeout(executable: "/usr/sbin/lsof", arguments: ["-F", "pcn", "+f", "--", mountPath], timeoutSeconds: 3)
        guard !res.output.isEmpty else { return [] }
        return DiskEjector.parseLsofBlockers(res.output)
    }

    private struct CommandResult: Sendable {
        let exitCode: Int32
        let output: String
        let timedOut: Bool
    }

    nonisolated private static func runWithTimeout(executable: String, arguments: [String], timeoutSeconds: TimeInterval) -> CommandResult {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = pipe
        p.standardError = pipe

        let sem = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in sem.signal() }
        do {
            try p.run()
        } catch {
            return CommandResult(exitCode: -1, output: error.localizedDescription, timedOut: false)
        }

        let lock = NSLock()
        var outputData = Data()
        let readGroup = DispatchGroup()
        readGroup.enter()
        let readHandle = pipe.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async {
            // Cap subprocess output at 2 MiB to prevent unbounded memory growth.
            let data = (try? readHandle.read(upToCount: 2_097_152)) ?? Data()
            lock.lock()
            outputData = data
            lock.unlock()
            readGroup.leave()
        }

        let timedOut = sem.wait(timeout: .now() + timeoutSeconds) == .timedOut
        if timedOut {
            p.terminate()
            _ = sem.wait(timeout: .now() + 1.0)
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
        let readFinished = readGroup.wait(timeout: .now() + 1.0) == .success
        if !readFinished {
            try? readHandle.close()
        }
        lock.lock()
        let safeData = readFinished ? outputData : Data()
        lock.unlock()
        let text = String(decoding: safeData, as: UTF8.self)
        return CommandResult(exitCode: timedOut ? -1 : p.terminationStatus, output: text, timedOut: timedOut)
    }

    nonisolated private static func mountedVolumes() -> [MountedVolume] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeIsRootFileSystemKey,
            .volumeIsInternalKey,
            .volumeIsRemovableKey,
            .volumeIsEjectableKey,
            .volumeIsLocalKey,
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else { return [] }

        let keySet = Set(keys)
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: keySet) else { return nil }
            let name = v.volumeName ?? url.lastPathComponent
            return MountedVolume(
                url: url,
                name: name,
                isRoot: v.volumeIsRootFileSystem ?? false,
                isInternal: v.volumeIsInternal ?? true,
                isRemovable: v.volumeIsRemovable ?? false,
                isEjectable: v.volumeIsEjectable ?? false,
                isLocal: v.volumeIsLocal ?? true
            )
        }
    }

    nonisolated private static func notify(title: String, body: String) async {
        guard Bundle.main.bundlePath.hasSuffix(".app"), Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .provisional])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        try? await center.add(UNNotificationRequest(identifier: "eject-all-disks", content: content, trigger: nil))
    }
}
