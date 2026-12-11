import AppKit
import RaymarchCore

extension AppDelegate {
    // MARK: Modes

    /// `--clipboard` makes `--show` and `--snapshot` open clipboard history instead of apps, and
    /// `--pick-icon` the icon styles.
    var startMode: PanelMode {
        if CommandLine.arguments.contains("--pick-icon") { return raymarch.iconMode }
        // For looking at the views that ask a question in the launcher, and at raymarch:usage.
        if CommandLine.arguments.contains("--usage") { return raymarch.usageMode }
        if let i = CommandLine.arguments.firstIndex(of: "--uninstall") {
            let next = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : ""
            if next.hasSuffix(".app") { return uninstaller.reviewMode(forAppAt: next) }
        }
        if CommandLine.arguments.contains("--prompt") {
            return PanelPrompt(host: extensionHost).stepMode("Unlock the vault", "Raymarch keeps the vault's key in your keychain. This is asked once.",
                                                             [.secret("Master password")], "Unlock")
        }
        if CommandLine.arguments.contains("--prompt-file") {
            return PanelPrompt(host: extensionHost).fileMode("Choose the Passwords export", "In Passwords: File › Export All Passwords to File.",
                                                             types: ["csv"], button: "Import")
        }
        // For looking at dictionary:search and dictionary:reverse, with --query.
        if CommandLine.arguments.contains("--dictionary") { return dictionary.searchMode }
        if CommandLine.arguments.contains("--reverse") { return dictionary.reverseMode }
        if CommandLine.arguments.contains("--symbols"), activeExtensions.contains(where: { $0 === symbols }) { return symbols.mode(.emoji) }
        if CommandLine.arguments.contains("--unicode"), activeExtensions.contains(where: { $0 === symbols }) { return symbols.mode(.unicode) }
        return CommandLine.arguments.contains("--clipboard") ? clipboard.mode : appsMode
    }

    // MARK: Commands

    var commands: [Command] {
        let list = [
            Command(id: "pick_color", title: "Pick Color") { [unowned self] in colorPicker.pick() },
            Command(id: "color_history", title: "Color History") { [unowned self] in
                toggle(colorMode, named: "colors")
            },
            Command(id: "macos:sleep", title: "macos:sleep") { Power.sleep() },
            Command(id: "macos:restart", title: "macos:restart") { Power.restart() },
            Command(id: "macos:shut_down", title: "macos:shut_down") { Power.shutDown() },
            Command(id: "macos:empty_trash", title: "macos:empty_trash") { Trash.empty() },
            Command(id: "macos:eject", title: "macos:eject", keepsOpen: true,
                    withText: { [unowned self] typed in diskEjector.open(query: typed) }) { [unowned self] in
                diskEjector.open()
            },
            Command(id: "macos:caffeinate", title: "macos:caffeinate", keepsOpen: true,
                    stateSymbol: { (Caffeinate.isOn || Caffeinate.sleepDisabledByUs) ? "cup.and.heat.waves.fill" : nil },
                    stateTitle: { (Caffeinate.isOn || Caffeinate.sleepDisabledByUs) ? "macos:decaffeinate" : nil }) {
                Caffeinate.toggle()
            },
            Command(id: "macos:caffeinate_for", title: "macos:caffeinate_for", keepsOpen: true,
                    stateSymbol: { Caffeinate.isOn ? "cup.and.heat.waves.fill" : nil },
                    withText: { [unowned self] typed in
                        if CaffeinateDuration.isIndefinite(typed) {
                            panel.dismiss()
                            Caffeinate.on(for: nil)
                        } else if let secs = CaffeinateDuration.parse(typed) {
                            panel.dismiss()
                            Caffeinate.on(for: secs)
                        } else {
                            panel.present(caffeinatePickerMode(lockScreen: false), query: typed)
                        }
                    }) { [unowned self] in
                panel.present(caffeinatePickerMode(lockScreen: false), query: "")
            },
            Command(id: "macos:caffeinate_lock", title: "macos:caffeinate_lock", keepsOpen: true,
                    stateSymbol: { (Caffeinate.isOn && Caffeinate.isSystemOnly) ? "lock.fill" : nil },
                    withText: { [unowned self] typed in
                        if CaffeinateDuration.isIndefinite(typed) {
                            panel.dismiss()
                            Caffeinate.on(for: nil, lockScreen: true)
                        } else if let secs = CaffeinateDuration.parse(typed) {
                            panel.dismiss()
                            Caffeinate.on(for: secs, lockScreen: true)
                        } else {
                            panel.present(caffeinatePickerMode(lockScreen: true), query: typed)
                        }
                    }) { [unowned self] in
                panel.present(caffeinatePickerMode(lockScreen: true), query: "")
            },
            Command(id: "macos:caffeinate_lid", title: "macos:caffeinate_lid", keepsOpen: true,
                    stateSymbol: { Caffeinate.allowLidClosed ? "checkmark.square" : nil }) {
                Caffeinate.toggleLidClosed()
            },
            Command(id: "macos:kill", title: "macos:kill", keepsOpen: true) { [unowned self] in
                processMonitor.open(.kill)
            },
            Command(id: "raymarch:dredge", title: "raymarch:dredge", keepsOpen: true, defaultSymbol: "tray.and.arrow.up") { [unowned self] in
                extensionHost.present(dredgeMode, "")
            },
            Command(id: "macos:procs", title: "macos:procs", keepsOpen: true) { [unowned self] in
                processMonitor.open(.procs)
            },
            Command(id: "macos:ports", title: "macos:ports", keepsOpen: true) { [unowned self] in
                processMonitor.open(.ports)
            },
        ]
        let scripts = config.scripts.sorted { $0.key < $1.key }.map { scriptCommands.command($0.key, $0.value) }
        return (list + activeExtensions.flatMap { $0.qualifiedCommands } + scripts).filter { !config.disabledCommands.contains($0.id) }
    }

    /// Picker for `macos:caffeinate_for` and `macos:caffeinate_lock`:
    /// presets + freeform duration parsing (e.g. "30m", "2h", "1h30m", "1:30", "until 5pm").
    func caffeinatePickerMode(lockScreen: Bool) -> PanelMode {
        let modeName = lockScreen ? "caffeinate-lock" : "caffeinate-for"
        let placeholder = lockScreen
            ? "keep awake & lock for (e.g. 2h, 1h30m, until 5pm, 0)"
            : "type a duration (e.g. 25m, 1h30m, 1:30, until 5pm)"
        return PanelMode(name: modeName, placeholder: placeholder) { q in
            let trimmed = q.trimmingCharacters(in: .whitespaces)
            var items: [PanelItem] = []

            if Caffeinate.isOn && trimmed.isEmpty {
                let status = Caffeinate.remaining.map { "\(CaffeinateDuration.format($0)) left" } ?? "Indefinitely"
                items.append(PanelItem(
                    title: "Turn Off Caffeinate",
                    iconPath: nil,
                    symbol: "cup.and.saucer",
                    kind: ItemKind(label: status, standalone: true)
                ) {
                    Caffeinate.off()
                })
            }

            let matchedIndefinite = CaffeinateDuration.isIndefinite(trimmed)
            if matchedIndefinite {
                items.append(PanelItem(
                    title: lockScreen ? "Indefinitely & Lock Screen" : "Indefinitely",
                    iconPath: nil,
                    symbol: lockScreen ? "lock.fill" : "infinity",
                    kind: ItemKind(label: lockScreen ? "Lock · No limit" : "No limit", standalone: true)
                ) {
                    Caffeinate.on(for: nil, lockScreen: lockScreen)
                })
            }

            if !trimmed.isEmpty, let secs = CaffeinateDuration.parse(trimmed) {
                let formatted = CaffeinateDuration.format(secs)
                items.append(PanelItem(
                    title: lockScreen ? "Keep awake & lock for \(formatted)" : "Keep awake for \(formatted)",
                    iconPath: nil,
                    symbol: lockScreen ? "lock.fill" : "cup.and.heat.waves.fill",
                    kind: ItemKind(label: lockScreen ? "Lock · Custom" : "Custom", standalone: true)
                ) {
                    Caffeinate.on(for: secs, lockScreen: lockScreen)
                })
            }

            if trimmed.isEmpty {
                items.append(PanelItem(
                    title: "Keep awake with lid closed",
                    iconPath: nil,
                    symbol: Caffeinate.allowLidClosed ? "checkmark.square" : "square",
                    kind: ItemKind(label: Caffeinate.allowLidClosed ? "On" : "Off", standalone: true),
                    keepsOpen: true
                ) {
                    Caffeinate.toggleLidClosed()
                })
            }

            let matchingPresets = trimmed.isEmpty
                ? CaffeinateDuration.presets
                : CaffeinateDuration.presets.filter { preset in
                    if matchedIndefinite && preset.seconds == nil { return false }
                    return preset.title.localizedCaseInsensitiveContains(trimmed)
                }
            for preset in matchingPresets {
                let baseLabel = preset.seconds.map(CaffeinateDuration.format) ?? "No limit"
                let label = lockScreen ? "Lock · \(baseLabel)" : baseLabel
                items.append(PanelItem(
                    title: preset.title,
                    iconPath: nil,
                    symbol: lockScreen ? "lock.fill" : (preset.seconds == nil ? "infinity" : "timer"),
                    kind: ItemKind(label: label)
                ) {
                    Caffeinate.on(for: preset.seconds, lockScreen: lockScreen)
                })
            }

            if items.isEmpty {
                items.append(PanelItem(
                    title: "Try a duration like 30m, 2h, 1h30m, 1:30, or until 5pm",
                    iconPath: nil,
                    symbol: "exclamationmark.circle",
                    keepsOpen: true
                ) {})
            }
            return PanelResults(items)
        } onClose: { [unowned self] in
            panel.present(appsMode, query: "")
        }
    }

    /// Adds a command to commands.disabled in the config file, then reloads. Returns a message for the footer.
    func disableCommand(_ id: String) -> String {
        guard let url = configURL, let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "Couldn't read the config"
        }
        let ids = config.disabledCommands.union([id]).sorted()
        let new = ConfigWriter.set(text, table: "commands", key: "disabled",
                                   literal: "[" + ids.map(ConfigWriter.quote).joined(separator: ", ") + "]")
        do {
            _ = try Config.parse(new)
            try new.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            return "Couldn't save: \(error)"
        }
        reloadNow()
        return "Disabled \(id)"
    }
}
