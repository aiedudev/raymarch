import Testing
@testable import RaymarchCore

@Suite struct AgentCommandTests {
    @Test func buildsAgyArgsCorrectly() {
        let args = AgentCommand.build(
            command: "agy",
            model: "gemini-4-neon-medium",
            effort: "medium",
            permissionMode: "auto",
            context: "System context",
            task: "Fix bug"
        )
        #expect(args == [
            "agy",
            "--model", "gemini-4-neon-medium",
            "--effort", "medium",
            "--mode", "auto",
            "-i", "System context\n\nFix bug",
        ])

        let bypass = AgentCommand.build(command: "agy", permissionMode: "bypassPermissions", task: "Do it")
        #expect(bypass == ["agy", "--dangerously-skip-permissions", "-i", "Do it"])

        let acceptEdits = AgentCommand.build(command: "agy", permissionMode: "acceptEdits", task: "Edit")
        #expect(acceptEdits == ["agy", "--mode", "accept-edits", "-i", "Edit"])
    }

    @Test func buildsClaudeArgsWithSystemPrompt() {
        let args = AgentCommand.build(
            command: "claude",
            model: "claude-opus-5-5",
            effort: "high",
            permissionMode: "auto",
            context: "Ctx",
            task: "Ship it"
        )
        #expect(args == [
            "claude",
            "--model", "claude-opus-5-5",
            "--effort", "high",
            "--permission-mode", "auto",
            "--append-system-prompt", "Ctx",
            "Ship it",
        ])
    }

    @Test func buildsCodexPiGeminiAndOpenCodeArgs() {
        #expect(AgentCommand.build(command: "codex", context: "C", task: "T") == ["codex", "C\n\nT"])
        #expect(AgentCommand.build(command: "pi", model: "qwen", task: "T") == ["pi", "--model", "qwen", "T"])
        #expect(AgentCommand.build(command: "gemini", task: "T") == ["gemini", "-i", "T"])
        #expect(AgentCommand.build(command: "opencode", task: "T") == ["opencode", "--prompt", "T"])
    }

    @Test func presetLookupMatchesByBasename() {
        #expect(AgentPreset.matching(command: "/opt/homebrew/bin/agy")?.id == "agy")
        #expect(AgentPreset.matching(command: "claude")?.id == "claude")
        #expect(AgentPreset.matching(command: "codex")?.id == "codex")
        #expect(AgentPreset.matching(command: "pi")?.id == "pi")
    }

    @Test func guardsLeadingDashTasksAgainstFlagInjection() {
        #expect(AgentCommand.build(command: "claude", task: "--dangerously-skip-permissions") == [
            "claude", "--", "--dangerously-skip-permissions",
        ])
        #expect(AgentCommand.build(command: "codex", task: "- fix crash") == [
            "codex", "--", "- fix crash",
        ])
        #expect(AgentCommand.build(command: "pi", task: "-h") == [
            "pi", "--", "-h",
        ])
    }
}
