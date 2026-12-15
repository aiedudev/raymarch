import Testing
@testable import RaymarchCore

@Suite struct ProcessListsTests {
    @Test func processesKeepNamesAndSortByCPU() {
        let output = """
               42  10.2  16000 Wed Dec  9 18:43:00 2026     /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
                1   0.1   2048 Mon Dec  7 19:00:46 2026     /sbin/launchd
               31 240.0  12288 Wed Dec  9 18:43:01 2026     python3
               10  10.2   4096 Wed Dec  9 18:43:02 2026     /bin/zsh
               30   NaN   4096 Wed Dec  9 18:43:03 2026     /bin/zsh
               12   0.1
            """
        let rows = ProcessLists.processes(output)
        #expect(rows.map(\.pid) == [31, 10, 42, 1])
        #expect(rows.map(\.name) == ["python3", "zsh", "Google Chrome", "launchd"])
        #expect(rows.first?.cpu == 240)
        #expect(rows.first?.residentKiB == 12288)
        #expect(rows.first?.identity == "Wed Dec  9 18:43:01 2026     python3")
        #expect(rows.filter { $0.matches("CHROME") }.map(\.pid) == [42])
        #expect(rows.filter { $0.matches("31") }.map(\.name) == ["python3"])
    }

    @Test func portsKeepLocalListenersAndCollapseDuplicates() {
        let output = [
            "p42\0cDev Server\0", "f8\0PTCP\0n127.0.0.1:3000\0", "f9\0PTCP\0n[::1]:3000\0",
            "f10\0PUDP\0n*:3000\0", "f11\0PUDP\0n*:13000\0",
            "f12\0PUDP\0n*:*\0", "f13\0PUDP\0n127.0.0.1:3001->127.0.0.1:4000\0",
            "f14\0PUDP\0n*:65536\0", "f15\0PTCP\0n*:0\0",
            "p11\0cOther Server\0", "f5\0PTCP\0n*:3000\0", "f6\0PUDP\0n[fe80::1%en0]:53\0",
            "p12\0", "f4\0PUDP\0n*:123\0",
        ].joined(separator: "\n")
        let rows = ProcessLists.listeningPorts(output)
        #expect(rows.map(\.port) == [53, 3000, 3000, 3000, 13000])
        #expect(rows.map(\.pid) == [11, 11, 42, 42, 42])
        #expect(rows.map(\.transport) == [.udp, .tcp, .tcp, .udp, .udp])
        #expect(rows.filter { $0.matches("3000") }.count == 3)
        #expect(rows.filter { $0.matches("dev server") }.count == 3)
        #expect(ProcessLists.listeningPorts("").isEmpty)
    }

    @Test func invalidOwnersAndMetricsDoNotDiscardValidRows() {
        let identity = "Wed Dec  9 18:43:02 2026     /bin/Café [1]"
        let raw = ["0 1 1", "-1 1 1", "2147483648 1 1", "1 inf 1", "2 1 9223372036854775808", "3 1 0"]
            .map { "\($0) \(identity)" }.joined(separator: "\n")
        let rows = ProcessLists.processes(raw)
        #expect(rows.map(\.pid) == [3])
        #expect(ProcessLists.filtered(rows, query: "CAFÉ [").map(\.pid) == [3])
        #expect(ProcessLists.filtered(rows, query: ".*").isEmpty)
    }

    @Test func portsResetOwnerAndMatchNumericQueriesExactly() {
        let raw = ["p1\0cServer 80\0", "f1\0PTCP\0n*:8080\0", "p0\0cbad\0", "f1\0PTCP\0n*:80\0",
                   "p2147483648\0cbad\0", "f2\0PTCP\0n*:80\0"].joined(separator: "\n")
        let rows = ProcessLists.listeningPorts(raw)
        #expect(rows.map(\.pid) == [1])
        #expect(ProcessLists.filtered(rows, query: "80").isEmpty)
        #expect(ProcessLists.filtered(rows, query: "TcP") == rows)
    }

    @Test func macOSListsHaveRefreshAndSymbolDefaults() throws {
        let defaults = Config.standard
        #expect(defaults.macosRefresh == 2)
        #expect(defaults.commandSymbols["macos:procs"] == "waveform.path.ecg")
        #expect(defaults.commandSymbols["macos:ports"] == "network")
        #expect(defaults.commandSymbols["macos:kill"] == "xmark.octagon")
        #expect(try Config.parse("[macos]\nrefresh = 5.5").macosRefresh == 5.5)
        #expect(throws: ConfigError.self) { try Config.parse("[macos]\nrefresh = 0") }
    }

    @Test func extractsAppPathAndSortsByMemory() {
        let output = """
               42  10.2  16000 Wed Dec  9 18:43:00 2026     /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
               31 240.0  12288 Wed Dec  9 18:43:01 2026     /usr/bin/python3
               10   1.0  64000 Wed Dec  9 18:43:02 2026     /Applications/Zed.app/Contents/MacOS/zed
            """
        let rows = ProcessLists.processes(output)
        let chrome = rows.first { $0.pid == 42 }
        let py = rows.first { $0.pid == 31 }
        #expect(chrome?.appPath == "/Applications/Google Chrome.app")
        #expect(chrome?.path == "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        #expect(py?.appPath == nil)
        #expect(ProcessLists.sorted(rows, by: .memory).map(\.pid) == [10, 42, 31])
        #expect(ProcessLists.sorted(rows, by: .cpu).map(\.pid) == [31, 42, 10])
    }

    @Test func groupsAppHelpersAndExecutableInstancesByOrder() {
        let output = """
               42  10.0  10000 Wed Dec  9 18:43:00 2026     /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
               43  25.0  50000 Wed Dec  9 18:43:01 2026     /Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)
               10   5.0  20000 Wed Dec  9 18:43:02 2026     /bin/zsh
               11  15.0  30000 Wed Dec  9 18:43:03 2026     /bin/zsh
               99  40.0   5000 Wed Dec  9 18:43:04 2026     /Applications/Zed.app/Contents/MacOS/zed
            """
        let rows = ProcessLists.processes(output)
        let byCPU = ProcessLists.grouped(rows, by: .cpu)
        #expect(byCPU.map(\.name) == ["Zed", "Google Chrome", "zsh"])
        #expect(byCPU[1].processes.map(\.pid) == [43, 42])
        #expect(byCPU[1].totalCPU == 35.0)
        #expect(byCPU[1].totalResidentKiB == 60000)

        let byMem = ProcessLists.grouped(rows, by: .memory)
        #expect(byMem.map(\.name) == ["Google Chrome", "zsh", "Zed"])
        #expect(byMem[1].processes.map(\.pid) == [11, 10])
        #expect(byMem[0].matches("renderer") == true)
        #expect(byMem[0].matches("43") == true)
    }

    @Test func protectsCriticalMacOSProcessesAndMapsToolSymbols() {
        let output = """
                1   0.1   2048 Mon Dec  7 19:00:46 2026     /sbin/launchd
              120   8.0  90000 Mon Dec  7 19:00:47 2026     /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer
              250   1.0  30000 Mon Dec  7 19:00:48 2026     /System/Library/CoreServices/Finder.app/Contents/MacOS/Finder
              310   0.5  12000 Mon Dec  7 19:00:49 2026     /usr/libexec/logd
              400   2.0  40000 Mon Dec  7 19:00:50 2026     /System/Applications/Safari.app/Contents/MacOS/Safari
              401   5.0  20000 Mon Dec  7 19:00:51 2026     /opt/homebrew/bin/nvim
            """
        let rows = ProcessLists.processes(output)
        let killable = rows.filter { !ProcessLists.isProtectedSystemProcess($0) }
        #expect(killable.map(\.name) == ["nvim", "Safari"])

        #expect(ProcessLists.toolSymbol(for: "nvim") == "chevron.left.forwardslash.chevron.right")
        #expect(ProcessLists.toolSymbol(for: "btop") == "waveform.path.ecg")
        #expect(ProcessLists.toolSymbol(for: "tmux") == "rectangle.split.2x2")
        #expect(ProcessLists.toolSymbol(for: "agy") == "sparkles")
        #expect(ProcessLists.toolSymbol(for: "pi") == "function")
        #expect(ProcessLists.toolSymbol(for: "ollama") == "cpu")
        #expect(ProcessLists.toolSymbol(for: "zsh") == "terminal")
    }

    @Test func resolvesVersionedBundlesSoRexServerGroupsSeparatelyFromRexClient() {
        let output = """
              844   2.0  15000 Mon Dec  7 19:00:46 2026     /Users/me/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex
             1047   1.0  10000 Mon Dec  7 19:00:47 2026     /Users/me/Library/Application Support/com.superlogical.rex/RexServer/Versions/2338/Rex Server.app/Contents/MacOS/rex
              952   8.0  80000 Mon Dec  7 19:00:48 2026     /Users/me/Applications/Rex.app/Contents/MacOS/Rex
              579   0.3  43000 Mon Dec  7 19:00:49 2026     /System/Library/DriverExtensions/com.apple.DriverKit-AppleBCMWLAN.dext/com.apple.DriverKit-AppleBCMWLAN
            """
        let rows = ProcessLists.processes(output).filter { !ProcessLists.isProtectedSystemProcess($0) }
        // No custom symlink resolver needed: `.app` bundles group by bundle name (`Rex Server.app` vs `Rex.app`)
        let groups = ProcessLists.grouped(rows, by: .cpu)
        #expect(groups.map(\.name) == ["Rex", "Rex Server"])
        #expect(groups[0].processes.map(\.pid) == [952])
        #expect(groups[1].processes.map(\.pid) == [844, 1047])
    }
}
