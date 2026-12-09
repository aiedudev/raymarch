import Foundation
import Testing
@testable import RaymarchCore

struct SourceCheckoutTests {
    @Test func aWorktreeGivesItsMainCheckout() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("raymarch-checkout-" + UUID().uuidString).path
        defer { try? fm.removeItem(atPath: root) }
        let main = root + "/main", tree = root + "/main/.build/worktrees/blue", other = root + "/other"
        for d in [main + "/.git/worktrees/blue", tree, other] { try fm.createDirectory(atPath: d, withIntermediateDirectories: true) }
        try "".write(toFile: main + "/Package.swift", atomically: true, encoding: .utf8)
        try "gitdir: \(main)/.git/worktrees/blue\n".write(toFile: tree + "/.git", atomically: true, encoding: .utf8)
        #expect(SourceCheckout.main(of: tree) == main)
        // The main checkout (.git is a directory) and a directory with no .git are themselves.
        #expect(SourceCheckout.main(of: main) == main)
        #expect(SourceCheckout.main(of: other) == other)
        // A submodule's .git file points somewhere else.
        try "gitdir: ../.git/modules/other\n".write(toFile: other + "/.git", atomically: true, encoding: .utf8)
        #expect(SourceCheckout.main(of: other) == other)
    }
}
