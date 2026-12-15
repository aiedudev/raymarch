import AppKit
import Foundation
import Testing
import RaymarchCore
import VaultKit
@testable import Raymarch

@MainActor
private final class PasswordHarness {
    var mode: PanelMode?
    lazy var host = ExtensionHost(
        present: { [unowned self] mode, _ in self.mode = mode },
        show: { [unowned self] mode, _ in self.mode = mode },
        root: { [unowned self] _ in self.mode = nil },
        setQuery: { _ in }, refresh: { _ in }, paste: {}, symbol: { _, fallback in fallback },
        iconPoints: { 24 }, warming: { false }, catalog: { ([], [], [:]) }, uses: { _ in 0 },
        catalogRows: { _, _ in [] }, clearSecrets: { [unowned self] in self.mode = nil },
        appearance: { Config.standard.appearance })
    lazy var passwords = PasswordsExtension(host: host)

    func configure(_ directory: URL, plaintext: Bool = false) throws {
        let config = try Config.parse("""
        [extensions.passwords]
        enabled = true
        dir = "\(directory.path)"
        browser = false
        sync = false
        audit_plaintext = \(plaintext)
        """)
        try passwords.apply(try #require(config.extensions["passwords"]))
    }

    func beginUnlockingAudit() throws {
        try #require(passwords.commands.first { $0.id == "audit" }).run()
        let prompt = try #require(mode)
        #expect(prompt.secret)
        try #require(prompt.search("test").first).action()
    }

    func waitForAudit() async throws {
        for _ in 0..<200 {
            if mode?.name == "passwords-audit" { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        Issue.record("Audit did not finish unlocking")
    }
}

@Suite @MainActor
struct PasswordsSecurityTests {
    @Test func auditContextActionsConfirmDismissAndRestoreWithoutDeletingPasswords() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = try Vault.create(at: dir, password: "test", iterations: 1000)
        let old = try vault.save(Entry(title: "Old Bank", username: "me", password: "old-password-12!", url: "https://example.com"))
        _ = try vault.save(Entry(title: "New Bank", username: "me", password: "new-password-34!", url: "https://example.com"))
        let harness = PasswordHarness()
        try harness.configure(dir)
        defer { harness.passwords.disable() }
        try harness.beginUnlockingAudit()
        try await harness.waitForAudit()
        try #require(harness.mode?.search("").first).action() // finding -> individual passwords
        let entries = try #require(harness.mode?.search(""))
        let oldItem = try #require((0..<entries.count).map { entries[$0] }.first { $0.title.hasPrefix("Old Bank") })
        let confirm = try #require(oldItem.extraActions.first { $0.title == "Set as Guaranteed Current" })
        #expect(confirm.shortcut == (try KeyCombo(parsing: "cmd+shift+g")))
        confirm.run()
        #expect(try Vault.unlock(at: dir, password: "test").isConfirmedCurrent(old.id))
        let confirmed = try #require(harness.mode?.search("").first)
        #expect(confirmed.title.hasPrefix("Old Bank"))
        #expect(confirmed.kind?.label.contains("guaranteed current") == true)
        let dismiss = try #require(confirmed.extraActions.first { $0.title == "Dismiss from Audit" })
        #expect(dismiss.shortcut == (try KeyCombo(parsing: "cmd+shift+d")))
        dismiss.run()
        let reopened = try Vault.unlock(at: dir, password: "test")
        #expect(reopened.entry(old.id)?.password == "old-password-12!")
        #expect(reopened.audit().allSatisfy { !$0.entries.contains { $0.id == old.id } })
        try #require(harness.passwords.commands.first { $0.id == "search" }).run()
        let search = try #require(harness.mode?.search("Old Bank"))
        let saved = try #require((0..<search.count).map { search[$0] }.first { $0.title.hasPrefix("Old Bank") })
        try #require(saved.extraActions.first { $0.title == "Restore to Audit" }).run()
        #expect(try Vault.unlock(at: dir, password: "test").audit().contains { $0.kind == .outdated })
    }

    @Test func plaintextAuditRevealsPasswordsOnlyAfterUnlocking() async throws {
        #expect(try Config.standard.extensions["passwords"]?.bool("audit_plaintext") == true)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let vault = try Vault.create(at: dir, password: "test", iterations: 1000)
        _ = try vault.save(Entry(title: "Bank", username: "me", password: "synthetic-old-12!", url: "https://example.com"))
        _ = try vault.save(Entry(title: "Bank", username: "me", password: "synthetic-new-34!", url: "https://example.com"))
        let harness = PasswordHarness()
        try harness.configure(dir, plaintext: true)
        defer { harness.passwords.disable() }
        try harness.beginUnlockingAudit()
        try await harness.waitForAudit()
        try #require(harness.mode?.search("").first).action()
        let rows = try #require(harness.mode?.search(""))
        let titles = (0..<rows.count).map { rows[$0].title }
        #expect(titles.contains { $0.contains("synthetic-old-12!") })
        #expect(titles.contains { $0.contains("synthetic-new-34!") })
    }

    @Test func lockCancelsPendingUnlockInsteadOfReopeningTheVault() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try Vault.create(at: dir, password: "test", iterations: 1000)
        let harness = PasswordHarness()
        try harness.configure(dir)
        defer { harness.passwords.disable() }
        try harness.beginUnlockingAudit()
        try #require(harness.passwords.commands.first { $0.id == "lock" }).run()
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(harness.mode?.name == "passwords-status")
        try #require(harness.passwords.commands.first { $0.id == "search" }).run()
        #expect(harness.mode?.name == "passwords-prompt")
        #expect(harness.mode?.secret == true)
    }
}

@Suite(.serialized) @MainActor
struct SecretClipboardSecurityTests {
    @Test func restoringOurSecretCannotDefeatItsOriginalExpiry() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        SecretClipboard.copy("synthetic-secret", clearAfter: 0.05, pasteboard: pasteboard)
        let saved = try #require(pasteboard.pasteboardItems?.first)
        let restore = NSPasteboardItem()
        for type in saved.types { if let data = saved.data(forType: type) { restore.setData(data, forType: type) } }
        pasteboard.clearContents()
        pasteboard.setString("temporary selection", forType: .string)
        pasteboard.clearContents()
        pasteboard.writeObjects([restore])
        try await Task.sleep(nanoseconds: 150_000_000)
        #expect(pasteboard.string(forType: .string) == nil)
    }

    @Test func expiryAndLockLeaveUnrelatedClipboardContentsAlone() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        SecretClipboard.copy("synthetic-secret", clearAfter: 0.02, pasteboard: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("ordinary replacement", forType: .string)
        try await Task.sleep(nanoseconds: 100_000_000)
        SecretClipboard.clearOwned()
        #expect(pasteboard.string(forType: .string) == "ordinary replacement")
        SecretClipboard.copy("synthetic-secret", clearAfter: 30, pasteboard: pasteboard)
        SecretClipboard.clearOwned()
        #expect(pasteboard.string(forType: .string) == nil)
    }
}
