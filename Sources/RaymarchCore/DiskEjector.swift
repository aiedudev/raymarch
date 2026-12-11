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

/// Pure volume-selection and notification-summary logic for `macos:eject_all_disks`.
public enum DiskEjector {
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
