import Foundation

/// Where Raymarch's source is, for the agents of raymarch:self_modify.
public enum SourceCheckout {
    /// The main checkout of the repository that `dir` is a linked worktree of; `dir` itself if it is
    /// not one. A build made in a worktree thus starts its agents in the main checkout, not in a
    /// worktree that has only one branch's work.
    public static func main(of dir: String) -> String {
        // In a linked worktree .git is a file: "gitdir: <main>/.git/worktrees/<name>".
        guard let text = try? String(contentsOfFile: dir + "/.git", encoding: .utf8), text.hasPrefix("gitdir:"),
              let end = text.range(of: "/.git/worktrees/") else { return dir }
        let main = text[text.index(text.startIndex, offsetBy: 7)..<end.lowerBound].trimmingCharacters(in: .whitespaces)
        return FileManager.default.fileExists(atPath: main + "/Package.swift") ? main : dir
    }
}
