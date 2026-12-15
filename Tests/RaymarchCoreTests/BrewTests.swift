import Testing
@testable import RaymarchCore

@Suite struct BrewPluginTests {
    @Test func jobArgumentsAndCompletion() {
        #expect(Brew.arguments(.install, ["--cask", "firefox"]) == ["install", "--cask", "firefox"])
        #expect(Brew.arguments(.uninstall, []) == nil)
        #expect(Brew.arguments(.uninstall, ["wget"]) == ["uninstall", "wget"])
        #expect(Brew.arguments(.upgrade, []) == ["upgrade"])
        #expect(Brew.completion(.upgrade, [], last: "Installed wget") == "Upgraded everything")
        #expect(Brew.completion(.uninstall, ["wget"], last: "Removed wget 1.2") == "Removed wget 1.2")
    }

    @Test func batchedProgress() {
        let result = Brew.progress(["Error: first", " Error: second ", "==> Downloading https://example.org/My%20App.zip?q=1"])
        #expect(result?.reason == "second")
        #expect(result?.latest == "Downloading My App.zip")
    }
}
