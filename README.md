# Raymarch

Personal fork of [sylvanfranklin/raymarch](https://github.com/sylvanfranklin/raymarch) (`prod` branch): Raycast lite, declarative TOML config, native Swift/AppKit, no Electron, no accounts, **zero AI**.

> **Zero AI:** All AI features from upstream (`ai:ask`, `ai:self_modify`, `ai:close_self_modify`, `ai:pick_agent`, `spotify:ai`, `[extensions.semantic]`, `[extensions.rex]`, `[extensions.herdr]`, and `[extensions.transcribe]`) have been completely removed in this fork.

![Apps and commands](docs/screenshots/apps.png)

## Fork Additions

- **Zero AI:** All LLM chat, semantic embeddings, self-modify agents, Rex/Herdr agent managers, Spotify AI, and Parakeet ML dictation code and submodules are removed.
- **Snippets (`[extensions.snippets]`):** Text snippets with an in-panel two-column GUI editor, `~/.config/raymarch/snippets.toml` with live reload, global keyword auto-expansion, and dynamic placeholders (`{date}`, `{date format="..."}`, `{date offset="+1d"}`, `{time}`, `{datetime}`, `{day}`, `{iso}`, `{uuid}`, `{clipboard}`, `{cursor}`, `{snippet name="..."}`).
- **Timed, Lid-Closed, & Lock-Screen Caffeinate:**
  - `macos:caffeinate_for` — presets or custom durations (`25m`, `1h30m`, `1:30`, `until 5pm`) with a live menu bar countdown.
  - `macos:caffeinate_lid` — keeps the MacBook awake with the lid closed via `pmset -a disablesleep 1` (auto-restored on stop, expiry, or quit). Automatically downgrades to system-only (`PreventUserIdleSystemSleep`) when the lid shuts so the display & GPU can sleep while SSH/Rex/servers stay reachable, plus a thermal safety guard.
  - `macos:caffeinate_lock` — system-only awake + native macOS Lock Screen, with a 15% battery floor auto-stop.
- **Screenshot Gallery & On-Device OCR (`screenshot:gallery`):** Saves `screenshot:screen` and `screenshot:area` to `extensions.screenshot.save_path` (`~/Pictures/Screenshots`) while keeping clipboard support. Includes an in-panel gallery, cached Apple Vision OCR search, `Copy Text (OCR)`, and a floating lightbox that hides Raymarch while open (`↑`/`↓` or `⌃K`/`⌃J` to browse, `+`/`-` zoom, `0` reset, `⌘C` copy, `Esc` close).
- **Kill Process (`macos:kill`) & Disk Ejector (`macos:eject`):** Grouped `btop`-style process killer with real app icons (`→`/`⌃L` expand, `←`/`⌃H` collapse, instant `SIGKILL` on Enter, `⌘C` copy PID, `⌘K` actions) and an interactive disk ejector with **Eject All Disks**, live progress, and `lsof` blocker detection.
- **No Private Submodules Required:** Builds cleanly without upstream’s private `Vault` submodule.

## Commands & Extensions

Press `⌥Space` to open the launcher, `⌘K` for actions, `⌥V` for clipboard history.

| Extension | Commands | What it does |
| --- | --- | --- |
| **Snippets** | `snippets:search`, `snippets:create` | Search/paste snippets, global auto-expansion, in-panel editor |
| **Caffeinate** | `macos:caffeinate`, `macos:caffeinate_for`, `macos:caffeinate_lock`, `macos:caffeinate_lid` | Keep Mac awake with timers, lid-closed screen-off mode, lock screen, battery & thermal guards |
| **Screenshots** | `screenshot:screen`, `screenshot:area`, `screenshot:ocr`, `screenshot:gallery` | Capture, OCR, and browse saved screenshots with fullscreen lightbox |
| **macOS** | `macos:kill`, `macos:eject`, `macos:procs`, `macos:ports`, `macos:sleep`, `macos:restart`, `macos:shut_down`, `macos:empty_trash` | Kill processes, eject disks, inspect ports, power controls |
| **Clipboard** | `clipboard:history`, `clipboard:typewrite` | Encrypted clipboard history (text & images) and keystroke typing |
| **Symbols** | `symbols:emoji`, `symbols:unicode` | Search emoji & Unicode symbols (`Return` paste, `⌘C` copy) |
| **Words** | `words:dictionary`, `words:synonym_search` | Offline macOS dictionary definitions, spelling suggestions, and synonyms |
| **Apps & Files** | `files`, `pdf:open`, `downloads:show_last`, `downloads:show_last_media`, `steam:games`, `[extensions.uninstall]` | Search apps/files/PDFs/Steam games, reveal latest download, uninstall apps & Homebrew casks (`⌘X`) |
| **System & Media** | `system_settings:search`, `menu_bar:search`, `spotify:play_pause`, `bluetooth:devices`, `wifi:join`, `brew:install`, `brew:upgrade`, `brew:uninstall` | System settings, menu bar items, Spotify toggle, Bluetooth, Wi-Fi, Homebrew |
| **Sharing** | `airdrop:send`, `airdrop:clipboard`, `airdrop:receive`, `taildrop:send`, `taildrop:clipboard`, `taildrop:receive` | Share files or clipboard over AirDrop or Tailscale Taildrop |
| **Calculators** | `[extensions.calculator]`, `[extensions.natural_calc]` | Inline math, unit conversions, dates, and currency conversion |
| **Raymarch** | `raymarch:settings`, `raymarch:keybinds`, `raymarch:extensions`, `raymarch:pick_icon`, `raymarch:usage`, `raymarch:dredge`, `raymarch:restart` | Manage config, keybinds, extensions, app icon, and buried items |

## Install (from source)

Requires macOS 13+ (Apple Silicon) and Xcode Command Line Tools:

```sh
git clone https://github.com/aiedudev/raymarch.git
cd raymarch
git submodule update --init Vendor/Lua
make test
make install   # builds, installs ~/Applications/Raymarch.app, and restarts it
```

## Configuration & Custom Commands

Open `raymarch:settings` or edit `~/.config/raymarch/config.toml` (`$XDG_CONFIG_HOME/raymarch/config.toml`).

- **Shell commands:** Add `[scripts.<id>]` with `name`, `run` (`{query}` placeholder), and optional `argument`, `cwd`, `output`.
- **Link groups:** Add `[link_groups.<id>]` with `"Label" = "https://..."` entries to create a searchable `<id>:search` command.
- **Lua commands:** Drop `.lua` files into `~/.config/raymarch/commands/` (see [examples/lua/](examples/lua/)) or override built-in [plugins/](plugins/) under `~/.config/raymarch/plugins/`.

## Development

| Command | Use |
| --- | --- |
| `make test` | Run the test suite |
| `make check` | Validate config and Lua command headers |
| `make run` | Build and run from source |
| `make install` | Build, replace `~/Applications/Raymarch.app`, and restart |
| `make watch` | Reinstall automatically on source changes |
| `make bench` | Benchmark launcher search performance |
