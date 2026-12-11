import AppKit
import RaymarchCore
import UserNotifications

/// Ejects all mounted external drives, removable media, disk images, and network volumes.
enum Disks {
    static func ejectAll() {
        Task.detached(priority: .userInitiated) {
            let volumes = mountedVolumes()
            let targets = DiskEjector.ejectableVolumes(from: volumes)
            var ejected: [String] = []
            var failed: [(name: String, error: String)] = []

            for vol in targets {
                // A sibling partition on the same physical disk may already have been unmounted.
                guard FileManager.default.fileExists(atPath: vol.url.path) else {
                    ejected.append(vol.name)
                    continue
                }
                do {
                    try NSWorkspace.shared.unmountAndEjectDevice(at: vol.url)
                    ejected.append(vol.name)
                } catch {
                    // Check if it unmounted anyway before reporting failure.
                    if !FileManager.default.fileExists(atPath: vol.url.path) {
                        ejected.append(vol.name)
                    } else {
                        NSLog("raymarch: failed to eject \(vol.name): \(error.localizedDescription)")
                        failed.append((vol.name, error.localizedDescription))
                    }
                }
            }

            let msg = DiskEjector.summary(ejected: ejected, failed: failed)
            NSLog("raymarch: eject_all_disks: \(msg.title) — \(msg.body)")
            await notify(title: msg.title, body: msg.body)
        }
    }

    private static func mountedVolumes() -> [MountedVolume] {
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

    private static func notify(title: String, body: String) async {
        guard Bundle.main.bundlePath.hasSuffix(".app"), Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .provisional])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        try? await center.add(UNNotificationRequest(identifier: "eject-all-disks", content: content, trigger: nil))
    }
}
