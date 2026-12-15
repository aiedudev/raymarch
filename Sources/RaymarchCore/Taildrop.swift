import Foundation

/// Reading the output of the tailscale CLI's `file` commands.
public enum Taildrop {
    /// A device files can be sent to, from `tailscale file cp --targets`.
    public struct Target: Decodable, Equatable, Sendable {
        public let name: String
        public let address: String
        /// Why it may not receive right now, e.g. "offline; last seen 28m0s ago"; empty when online.
        public let note: String
        public let online: Bool
    }

    public static func targets(fromListing text: String) -> [Target] {
        (try? LuaPlugin.call("taildrop:send", "targets", text, as: [Target].self)) ?? []
    }

    public static func arguments(paths: [String], name: String) -> [String] {
        let input: [String: Any] = ["paths": paths, "name": name]
        return (try? LuaPlugin.call("taildrop:send", "send", input, as: [String].self)) ?? []
    }
}
