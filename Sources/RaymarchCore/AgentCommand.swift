import Foundation

/// A supported coding agent CLI for `raymarch:self_modify` and `raymarch:home_agent`.
public struct AgentPreset: Equatable, Sendable {
    public let id: String
    public let title: String
    public let command: String
    public let defaultModel: String
    public let defaultEffort: String

    public init(id: String, title: String, command: String, defaultModel: String = "", defaultEffort: String = "") {
        self.id = id
        self.title = title
        self.command = command
        self.defaultModel = defaultModel
        self.defaultEffort = defaultEffort
    }

    public static let all: [AgentPreset] = [
        AgentPreset(id: "agy", title: "Antigravity (agy)", command: "agy", defaultModel: "gemini-4-neon-medium", defaultEffort: "medium"),
        AgentPreset(id: "claude", title: "Claude Code", command: "claude", defaultModel: "claude-opus-5-5", defaultEffort: "medium"),
        AgentPreset(id: "codex", title: "Codex", command: "codex"),
        AgentPreset(id: "pi", title: "Pi", command: "pi"),
        AgentPreset(id: "gemini", title: "Gemini CLI", command: "gemini"),
        AgentPreset(id: "opencode", title: "OpenCode", command: "opencode"),
    ]

    public static func matching(command: String) -> AgentPreset? {
        let base = (command as NSString).lastPathComponent.lowercased()
        return all.first { $0.command.lowercased() == base }
    }
}

/// Builds the CLI invocation for each supported coding agent (`agy`, `claude`, `codex`, `pi`, `gemini`, `opencode`).
public enum AgentCommand {
    public static func build(
        command: String,
        model: String = "",
        effort: String = "",
        permissionMode: String = "",
        context: String = "",
        task: String
    ) -> [String] {
        let base = (command as NSString).lastPathComponent.lowercased()
        let combinedPrompt = context.isEmpty ? task : "\(context)\n\n\(task)"

        switch base {
        case "agy":
            var args = [command]
            if !model.isEmpty { args += ["--model", model] }
            if !effort.isEmpty { args += ["--effort", effort] }
            switch permissionMode {
            case "bypassPermissions":
                args.append("--dangerously-skip-permissions")
            case "acceptEdits", "accept-edits":
                args += ["--mode", "accept-edits"]
            case "auto", "plan":
                args += ["--mode", permissionMode]
            default:
                break
            }
            args += ["-i", combinedPrompt]
            return args

        case "claude":
            var args = [command]
            if !model.isEmpty { args += ["--model", model] }
            if !effort.isEmpty { args += ["--effort", effort] }
            if !permissionMode.isEmpty { args += ["--permission-mode", permissionMode] }
            if !context.isEmpty { args += ["--append-system-prompt", context] }
            if task.hasPrefix("-") { args.append("--") }
            args.append(task)
            return args

        case "gemini":
            var args = [command]
            if !model.isEmpty { args += ["--model", model] }
            args += ["-i", combinedPrompt]
            return args

        case "opencode":
            var args = [command]
            if !model.isEmpty { args += ["--model", model] }
            args += ["--prompt", combinedPrompt]
            return args

        case "codex", "pi":
            var args = [command]
            if !model.isEmpty { args += ["--model", model] }
            if combinedPrompt.hasPrefix("-") { args.append("--") }
            args.append(combinedPrompt)
            return args

        default:
            var args = [command]
            if !model.isEmpty { args += ["--model", model] }
            if !effort.isEmpty { args += ["--effort", effort] }
            if combinedPrompt.hasPrefix("-") { args.append("--") }
            args.append(combinedPrompt)
            return args
        }
    }
}
