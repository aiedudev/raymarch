import Foundation

/// Metadata for a mounted macOS volume used to decide whether it should be ejected.
public struct MountedVolume: Equatable, Sendable {
    public let url: URL
    public let name: String
    public let isRoot: Bool
    public let isInternal: Bool
    public let isRemovable: Bool
    public let isEjectable: Bool
    public let isLocal: Bool

    public init(url: URL, name: String, isRoot: Bool, isInternal: Bool, isRemovable: Bool, isEjectable: Bool, isLocal: Bool) {
        self.url = url
        self.name = name
        self.isRoot = isRoot
        self.isInternal = isInternal
        self.isRemovable = isRemovable
        self.isEjectable = isEjectable
        self.isLocal = isLocal
    }
}

/// A process holding a file or working directory open on a volume that failed to eject.
public struct DiskBlocker: Equatable, Sendable {
    public let pid: Int32
    public let command: String
    public let path: String?

    public init(pid: Int32, command: String, path: String?) {
        self.pid = pid
        self.command = command
        self.path = path
    }
}

/// Pure volume-selection, lsof parsing, and notification-summary logic for `macos:eject_all_disks`.
public enum DiskEjector {
    /// Parses machine-readable `lsof -F pcn` output into deduplicated processes (one entry per PID).
    public static func parseLsofBlockers(_ output: String) -> [DiskBlocker] {
        var result: [DiskBlocker] = []
        var seenPIDs: Set<Int32> = []
        var currentPID: Int32?
        var currentCommand: String?
        var currentPath: String?

        func flush() {
            guard let pid = currentPID, pid > 0, !seenPIDs.contains(pid) else { return }
            let cmd = (currentCommand?.isEmpty == false ? currentCommand! : "PID \(pid)")
            seenPIDs.insert(pid)
            result.append(DiskBlocker(pid: pid, command: cmd, path: currentPath))
        }

        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard let tag = rawLine.first else { continue }
            let value = String(rawLine.dropFirst())
            switch tag {
            case "p":
                flush()
                currentPID = Int32(value)
                currentCommand = nil
                currentPath = nil
            case "c":
                currentCommand = value
            case "n":
                if currentPath == nil && !value.isEmpty {
                    currentPath = value
                }
            default:
                break
            }
        }
        flush()
        return result
    }

    /// Critical macOS system daemons / session processes that must never be bulk-killed by `macos:eject`.
    public static let protectedSystemProcesses: Set<String> = [
        "launchd", "kernel_task", "windowserver", "loginwindow", "finder",
        "mds", "mds_stores", "mds_sync", "fseventsd", "diskarbitrationd",
        "distnoted", "cfprefsd", "usereventagent",
    ]

    /// True when `command` is a protected macOS system process that should not be force-killed.
    public static func isProtectedSystemProcess(_ command: String) -> Bool {
        let base = (command as NSString).lastPathComponent.lowercased()
        return protectedSystemProcesses.contains(base)
    }

    /// Returns deduplicated, user-killable blockers (excluding PID <= 1, `excludingPID`, and protected system daemons).
    public static func killableBlockers(from blockers: [DiskBlocker], excludingPID: Int32) -> [DiskBlocker] {
        var seen: Set<Int32> = []
        return blockers.filter { b in
            guard b.pid > 1, b.pid != excludingPID, !isProtectedSystemProcess(b.command) else { return false }
            return seen.insert(b.pid).inserted
        }
    }

    /// Human-readable category label for a mounted ejectable volume.
    public static func kindLabel(for volume: MountedVolume) -> String {
        if !volume.isLocal { return "Network Volume" }
        if !volume.isInternal { return "External Drive" }
        if volume.isRemovable { return "Removable" }
        return "Disk Image"
    }

    /// Returns volumes safe and appropriate to eject: external drives, removable media,
    /// mounted disk images (DMGs), and network shares under `/Volumes/`.
    /// Always skips the root filesystem and non-ejectable internal system volumes.
    public static func ejectableVolumes(from volumes: [MountedVolume]) -> [MountedVolume] {
        volumes.filter { v in
            guard !v.isRoot, v.url.path != "/", v.url.path.hasPrefix("/Volumes/") else { return false }
            return !v.isInternal || v.isRemovable || v.isEjectable || !v.isLocal
        }
    }

    /// Formats a notification title and body summarizing an eject-all run.
    public static func summary(ejected: [String], failed: [(name: String, error: String)]) -> (title: String, body: String) {
        if ejected.isEmpty && failed.isEmpty {
            return ("No Ejectable Disks", "No external drives, disk images, or network volumes are mounted.")
        }
        if failed.isEmpty {
            let count = ejected.count
            let title = count == 1 ? "Ejected 1 Disk" : "Ejected \(count) Disks"
            return (title, ejected.joined(separator: ", "))
        }
        let failedNames = failed.map(\.name).joined(separator: ", ")
        if ejected.isEmpty {
            let title = failed.count == 1 ? "Failed to Eject Disk" : "Failed to Eject \(failed.count) Disks"
            let firstErr = failed.first?.error ?? ""
            let body = firstErr.isEmpty ? failedNames : "\(failedNames) — \(firstErr)"
            return (title, body)
        }
        let total = ejected.count + failed.count
        return ("Ejected \(ejected.count) of \(total) Disks", "Failed: \(failedNames)")
    }
}
