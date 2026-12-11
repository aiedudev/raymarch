import Foundation
import Testing
@testable import RaymarchCore

@Suite struct DiskEjectorTests {
    @Test func selectsOnlyEjectableVolumesUnderVolumesAndSkipsSystemDisks() {
        let volumes: [MountedVolume] = [
            // Root filesystem -> skip
            MountedVolume(url: URL(fileURLWithPath: "/"), name: "Macintosh HD", isRoot: true, isInternal: true, isRemovable: false, isEjectable: false, isLocal: true),
            // Internal APFS data volume -> skip
            MountedVolume(url: URL(fileURLWithPath: "/System/Volumes/Data"), name: "Data", isRoot: false, isInternal: true, isRemovable: false, isEjectable: false, isLocal: true),
            // Non-ejectable internal partition under /Volumes -> skip
            MountedVolume(url: URL(fileURLWithPath: "/Volumes/InternalScratch"), name: "InternalScratch", isRoot: false, isInternal: true, isRemovable: false, isEjectable: false, isLocal: true),
            // External USB SSD -> eject
            MountedVolume(url: URL(fileURLWithPath: "/Volumes/SamsungT7"), name: "SamsungT7", isRoot: false, isInternal: false, isRemovable: false, isEjectable: true, isLocal: true),
            // SD card -> eject
            MountedVolume(url: URL(fileURLWithPath: "/Volumes/EOS_DIGITAL"), name: "EOS_DIGITAL", isRoot: false, isInternal: true, isRemovable: true, isEjectable: true, isLocal: true),
            // Mounted DMG -> eject
            MountedVolume(url: URL(fileURLWithPath: "/Volumes/RaymarchInstaller"), name: "RaymarchInstaller", isRoot: false, isInternal: true, isRemovable: false, isEjectable: true, isLocal: true),
            // Network SMB share -> eject
            MountedVolume(url: URL(fileURLWithPath: "/Volumes/NAS"), name: "NAS", isRoot: false, isInternal: true, isRemovable: false, isEjectable: false, isLocal: false),
        ]

        let selected = DiskEjector.ejectableVolumes(from: volumes)
        #expect(selected.map(\.name) == ["SamsungT7", "EOS_DIGITAL", "RaymarchInstaller", "NAS"])
        #expect(selected.map(DiskEjector.kindLabel(for:)) == ["External Drive", "Removable", "Disk Image", "Network Volume"])
    }

    @Test func formatsSummariesForEmptySuccessPartialAndFailure() {
        let empty = DiskEjector.summary(ejected: [], failed: [])
        #expect(empty.title == "No Ejectable Disks")

        let one = DiskEjector.summary(ejected: ["SamsungT7"], failed: [])
        #expect(one.title == "Ejected 1 Disk")
        #expect(one.body == "SamsungT7")

        let many = DiskEjector.summary(ejected: ["SamsungT7", "NAS"], failed: [])
        #expect(many.title == "Ejected 2 Disks")
        #expect(many.body == "SamsungT7, NAS")

        let partial = DiskEjector.summary(ejected: ["SamsungT7"], failed: [("Backup", "Disk in use")])
        #expect(partial.title == "Ejected 1 of 2 Disks")
        #expect(partial.body == "Failed: Backup")

        let failedOnly = DiskEjector.summary(ejected: [], failed: [("Backup", "Disk in use")])
        #expect(failedOnly.title == "Failed to Eject Disk")
        #expect(failedOnly.body == "Backup — Disk in use")
    }

    @Test func parsesAndDeduplicatesLsofBlockers() {
        let sample = """
        p632
        cFinder
        f14
        n/Volumes/SamsungT7/Photos
        f15
        n/Volumes/SamsungT7/Other
        p18655
        czsh
        fcwd
        n/Volumes/SamsungT7
        p632
        cFinder
        f20
        n/Volumes/SamsungT7/Dup
        """
        let blockers = DiskEjector.parseLsofBlockers(sample)
        #expect(blockers == [
            DiskBlocker(pid: 632, command: "Finder", path: "/Volumes/SamsungT7/Photos"),
            DiskBlocker(pid: 18655, command: "zsh", path: "/Volumes/SamsungT7"),
        ])
        #expect(DiskEjector.parseLsofBlockers("").isEmpty)
    }

    @Test func filtersProtectedSystemProcessesAndSelfFromKillableBlockers() {
        let blockers = [
            DiskBlocker(pid: 1, command: "launchd", path: "/Volumes/USB"),
            DiskBlocker(pid: 200, command: "Finder", path: "/Volumes/USB"),
            DiskBlocker(pid: 201, command: "mds_stores", path: "/Volumes/USB"),
            DiskBlocker(pid: 202, command: "WindowServer", path: "/Volumes/USB"),
            DiskBlocker(pid: 500, command: "raymarch", path: "/Volumes/USB"),
            DiskBlocker(pid: 600, command: "zsh", path: "/Volumes/USB"),
            DiskBlocker(pid: 600, command: "zsh", path: "/Volumes/USB/other"),
            DiskBlocker(pid: 601, command: "python3", path: "/Volumes/USB/script.py"),
        ]
        #expect(DiskEjector.isProtectedSystemProcess("Finder") == true)
        #expect(DiskEjector.isProtectedSystemProcess("mds_stores") == true)
        #expect(DiskEjector.isProtectedSystemProcess("zsh") == false)
        let killable = DiskEjector.killableBlockers(from: blockers, excludingPID: 500)
        #expect(killable.map(\.pid) == [600, 601])
    }
}
