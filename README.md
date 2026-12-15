# Raymarch

Raycast lite, declarative TOML config, no Electron, no accounts, BYOM AI, fully customizable UI.

![Apps and commands](docs/screenshots/apps.png)

## Fork Changes

Personal fork of [sylvanfranklin/raymarch](https://github.com/sylvanfranklin/raymarch) (`prod` branch) adding:

- ~~**Keychain-encrypted clipboard history:** Persisted `clipboard.json` and `clipboard-images/*.png` are encrypted at rest with a 256-bit `AES.GCM` key stored in the macOS login Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), with automatic one-time migration from legacy plaintext history.~~ *(Now in upstream — [PR #1](https://github.com/sylvanfranklin/raymarch/pull/1))*
- **Snippets (`[extensions.snippets]`):** Raycast-style text snippets with an in-panel two-column GUI editor, plain-text TOML config (`~/.config/raymarch/snippets.toml`) with live reload, dynamic placeholders, and global keyword auto-expansion.
- **Timed, lid-closed, & lock-screen Caffeinate:** Extends `macos:caffeinate` with presets, custom duration input, a live menu bar countdown, a lid-closed awake toggle, and `macos:caffeinate_lock` (system-only awake + native macOS Lock Screen with 15% battery floor auto-stop).
- **Saved Screenshots & Gallery (`screenshot:gallery`):** Saves `screenshot:screen` and `screenshot:area` to `extensions.screenshot.save_path` (`~/Pictures/Screenshots` by default) while keeping them in the clipboard and `clipboard:history`. Includes an in-panel gallery with live previews, cached background **on-device Apple Vision OCR** text search (no model/server required, tolerant of sans-serif `I`/`l` OCR quirks), live OCR text snippets in the detail pane, `Copy Text (OCR)`, and reliable crosshair (`+`) cursor handling during region selection.
- **Multi-agent `ai:self_modify` (`ai:pick_agent`):** Choose per-task or default coding agents (`agy` / Antigravity, `claude`, `codex`, `pi`, `gemini`, `opencode`) with per-CLI flag mapping.
- **Raycast-style Kill Process (`macos:kill`) & Disk Ejector (`macos:eject`):** Instant process killer with real app icons, CPU/memory sorting, Kill All Instances, Copy PID/Name/Path, and automatic dismissal back to root; plus interactive `macos:eject` to pick and eject individual drives or **Eject All Disks** with live progress, `lsof` blocker detection, and `Force Kill All Blockers & Eject`.
- **Optional `Vault` submodule:** Guards `VaultKit` behind `#if canImport(VaultKit)` so the fork builds and bundles cleanly without access to the private `raymarch-vault` submodule.

### Fork Commands

| Command | Does |
| --- | --- |
| `snippets:search` | fuzzy-search snippets with live placeholder preview; Enter pastes, ⌘C copies, ⌘K edits/deletes/opens `snippets.toml` |
| `snippets:create` | opens the two-column in-panel snippet editor (`Tab` cycles fields, `⌘↩` saves, `Esc` cancels) |
| `macos:caffeinate_for` | keep awake with presets or custom durations (`25m`, `1h30m`, `1:30`, `until 5pm`), live menu bar countdown, and lid-closed toggle |
| `macos:caffeinate_lock` | keep the Mac awake in the background (`PreventUserIdleSystemSleep`) while immediately locking the screen, with optional duration and 15% battery floor auto-stop |
| `macos:caffeinate_lid` | toggles keeping the MacBook awake with the lid closed via `pmset -a disablesleep` (auto-restored on stop, timer expiry, or quit) |
| `screenshot:gallery` | browse saved screenshots in `save_path` with thumbnails, live preview, and cached on-device Apple Vision OCR text search; Enter / `⌘C` copies image back to clipboard, `⌘↩` opens in Preview, `⌘K` runs `Copy Text (OCR)`, `Reveal in Finder`, or `Move to Trash` |
| `ai:pick_agent` | sets the default coding agent (`agy`, `claude`, `codex`, `pi`, `gemini`, `opencode`) for `ai:self_modify` (also selectable per-task) |
| `macos:kill` | Raycast + `btop`-style Kill Process: bundles app helpers & multi-instance processes with summed CPU/memory (`→` / `Ctrl+L` expands, `←` / `Ctrl+H` collapses), real app icons, instant `SIGKILL` on Enter, `⌘C` copies PID(s), `⌘K` for Terminate / Copy Name & Path / Sort by CPU or Memory |
| `macos:eject` | interactive disk ejector: select any mounted external drive, SD card, DMG, or network share to eject individually, or choose **Eject All Disks** at the top; shows live progress, `lsof` blocking processes, and `Force Kill All Blockers & Eject` / `Force Eject` |

**Snippets placeholders:** `{date}`, `{date format="yyyy-MM-dd"}`, `{date offset="+1d"}`, `{time}`, `{datetime}`, `{day}`, `{iso}`, `{uuid}`, `{clipboard}`, `{cursor}`, `{snippet name="..."}`.

**Install this fork (from source):**
```sh
git clone https://github.com/aiedudev/raymarch.git
cd raymarch
make test
INSTALL_BRANCH=1 make install   # builds and installs ~/Applications/Raymarch.app (macOS 13+, Apple Silicon)
```

To pull future updates from upstream (`sylvanfranklin/raymarch`):
```sh
git remote add upstream https://github.com/sylvanfranklin/raymarch.git  # once
git fetch upstream && git merge upstream/main
make test && INSTALL_BRANCH=1 make install
```

---

## Install

On an Apple silicon Mac with macOS 13 or later, run:

```sh
brew tap sylvanfranklin/raymarch
brew trust sylvanfranklin/raymarch
brew install --cask raymarch
open -a Raymarch
```

Press `⌥Space` to open the launcher. Type an app or command name and press `Return`. Use `⌘K` for actions or `⌥V` for clipboard history.

![Raymarch launcher showing apps and commands](docs/screenshots/apps.png)

## Extensions

| Extension | Commands or settings | Use |
| --- | --- | --- |
| Symbols | `symbols:emoji`, `symbols:unicode` | Find a character by name or code point. Press `Return` to paste or `⌘C` to copy. |
| Clipboard | `clipboard:history`, `clipboard:typewrite` | Paste an earlier copy or type the clipboard as keystrokes. |
| macOS | `macos:procs`, `macos:ports` | Find a process by CPU use or see which process owns a port. |
| Spotify | `spotify:ai`, `spotify:play_pause` | Describe a mood to start a playlist, or toggle playback. |
| Devices | `bluetooth:devices`, `wifi:join` | Connect a paired device or join a network. |
| Vault | `passwords:search`, `passwords:username`, `passwords:add` | Paste a password or username, or create a login. |
| Vault management | `passwords:import`, `passwords:audit`, `passwords:sync`, `passwords:lock` | Import logins, review weak or reused passwords, sync across your tailnet, or lock this device. |
| Browser autofill | `passwords:browser_setup`, `passwords:sites` | Set up autofill in a Chromium browser or open a saved site. |
| App removal | `[extensions.uninstall]` | Select an app and press `⌘X`. Review its files before removal. For a Homebrew cask, Raymarch also runs `brew uninstall --zap --force`. |
| Words | `words:dictionary`, `words:synonym_search` | Look up definitions or synonyms in the macOS dictionaries. Press Enter to copy a result. |
| Semantic search | `[extensions.semantic]` | Find an app or command by meaning with a local embeddings server. |
| Transcription | `transcribe:record`, `transcribe:history`, `transcribe:models` | Dictate on device, browse past transcripts, or check model downloads. |

**Browser setup.** Run `passwords:browser_setup`. Open `chrome://extensions`, enable **Developer mode**, select **Load unpacked**, and choose the folder shown in Finder. Press `⌘⇧L` to fill the last login used on a site. Credential reads and writes require macOS authentication. Entries match exact origins; choose a login in the popup search to explicitly link another origin.

**Vault security.** The master password is asked once every 7 days (`extensions.passwords.unlock_days`; 0 = until quit). The unlock lasts across sleep, screen lock and restarts: the vault key stays in a keychain item that only Raymarch reads without a prompt. `auto_lock_after` (seconds of inactivity) and `lock_on_sleep` lock sooner; both are off by default. `passwords:lock` locks and removes the kept key. The browser extension fills with ⌘↩ and needs no prompt when a signed Chromium browser started its host; any other caller gets a Touch ID prompt (`browser_confirm = true` prompts for the browser too). For a compromised key, use the vault CLI’s `recover NEW_DIRECTORY` command to create a fresh key and sync identity; changing the master password alone does not revoke a stolen key.

**Audit actions.** On an individual password in `passwords:audit`, open `⌘K` for **Dismiss from Audit** (`⌘⇧D`) or **Set as Guaranteed Current** (`⌘⇧G`). Dismissal keeps the password saved; `passwords:search` offers **Restore to Audit**. Confirmation records your assertion, ranks it before guesses, and leaves weakness/reuse warnings active. Reviews are encrypted and synced, and expire when credentials change.

**Transcription install.** Run `brew install sylvanfranklin/raymarch/raymarch-transcribe`. The first model download is about 820 MB.

### spotify:ai

Enable `[extensions.spotify]` and sign into the Spotify desktop app. Type
**play ambient music** in Raymarch and press Return. Or open **spotify:ai**
and describe what you want to hear, such as “something quiet for a rainy
afternoon” or “fast electronic music for running”. Allow Automation access
when macOS asks.

With `[extensions.ai]` enabled, Raymarch sends your request to the configured
chat model only after you press Return. The model picks a mood from a
[fixed catalog](plugins/spotify/ai.lua) and Raymarch starts the
corresponding existing playlist in the background. If Spotify is closed,
Raymarch starts it hidden. It doesn't create or save playlists.
If the model is off or unreachable, Raymarch tries keyword matching.
If nothing fits, you can open the request in Spotify search.

## Configuration

Open `raymarch:settings` or edit `$XDG_CONFIG_HOME/raymarch/config.toml`. To add a command that speaks the text you enter, add:

```toml
[scripts.say]
name = "Speak text"
run = "say -- {query}"
argument = "text to speak"
```

To group web links under one command, add a table under `[link_groups]`. The example below adds `work:search`, which lists its links. Type to filter them and press `Return` to open one:

```toml
[link_groups.work]
"Issue tracker" = "https://tracker.example.com"
"Build status" = "https://ci.example.com"
```

### Lua plugins

Raymarch ships with Lua and [23 built-in modules](plugins/). To add your own
command, save a Lua file in the `commands` folder next to `config.toml`.
Raymarch reads the TOML header to register it and starts a separate Lua
process when you select it.

The [Lua examples](examples/lua/) are ready to copy into your commands folder.

| Plugin | What it does | Output mode |
| --- | --- | --- |
| [Lua Ports](examples/lua/ports.lua) | Find the process listening on a TCP port, like `macos:ports`. | `items` |
| [Lua Activity](examples/lua/activity.lua) | Filter a snapshot of running processes sorted by CPU use, like `macos:procs`. | `show` |
| [Copy Slug](examples/lua/slug.lua) | Turn “My First Post” into `my-first-post` and copy it. | `copy` |

To try Lua Ports, run these commands from the repository root. Substitute
`activity.lua` or `slug.lua` to install another example.

```sh
dir="${XDG_CONFIG_HOME:-$HOME/.config}/raymarch/commands"
mkdir -p "$dir"
cp -i examples/lua/ports.lua "$dir/"
```

Open **Lua Ports** and type a port number, process name or PID. The plugin runs
`lsof` once and returns a row for each listening TCP address and process.
Raymarch filters the rows locally. Press Return to copy a row or ⌘K to copy
just the PID or address. Reopen the command to refresh the list.

#### Override a built-in

To replace `macos:ports` while keeping its aliases, usage history and shortcuts,
put a standalone command at `plugins/macos/ports.lua` next to your config.

```sh
dir="${XDG_CONFIG_HOME:-$HOME/.config}/raymarch/plugins/macos"
mkdir -p "$dir"
cp -i examples/lua/ports.lua "$dir/ports.lua"
```

This example replaces the live process panel with a read-only snapshot.
Remove the override to restore the original. Only IDs in the [bundled
directory](plugins/) support overrides. Extension toggles and disabled commands
still apply. An override changes the command itself. Other extension features,
such as Steam results in root search, remain active.

#### Write a command

Save this file as `~/.config/raymarch/commands/slug.lua`
(or use `$XDG_CONFIG_HOME/raymarch/commands/`). Search for **Copy Slug** and enter some text.

```lua
--[[raymarch
name = "Copy Slug"
description = "Turn a title into a lowercase URL slug and copy it to the clipboard."
argument = "Text"
output = "copy"
symbol = "link"
]]
return raymarch.query:lower():gsub("[^a-z0-9]+", "-"):gsub("^%-", ""):gsub("%-$", "")
```

Each top-level `.lua` file adds one command. Use letters, digits, hyphens and underscores
in the filename. Its ID is `script:lua:slug` for aliases, hotkeys, symbols and disabling.
Delete the file to remove the command. With `live_reload` on, saves take effect automatically.

- Add a short `description` using words you would search for. With semantic search
  enabled, Raymarch sends the command name and description to your configured
  embeddings server. Editing the description updates the index on the next search.
  The same optional field works in `[scripts.<id>]` for shell commands.
- The optional TOML header starts on the first line. It accepts `name`, `description`, `symbol`, `argument`
  (prompt label), `confirm`, `timeout` (seconds, default 30), `cwd` and `output`.
- `raymarch.query` holds the input verbatim or an empty string. `raymarch.directory` is
  the commands folder. For shared code, put a module in `commands/lib/text.lua` and
  call `require("lib.text")`. Files in subdirectories never appear as commands.
- Return text, a number or a list of lines. Printed output also counts. The default
  `show` opens a filterable list. Other modes are `copy`, `paste`, `notify` and `silent`.
- Discovery runs in the background. Only invoking a command starts a fresh Lua process.
  To support installed Lua modules, Raymarch checks `/opt/homebrew/bin`,
  `/usr/local/bin` and `/opt/local/bin` before using the bundled interpreter.
  For an unbundled development build, install Lua with `brew install lua`.
  Run `raymarch --check` to validate headers and compile command files without executing them.

For a filterable list of links, use **items**. The script runs once when opened.
Raymarch filters the returned titles and addresses locally.

```lua
--[[raymarch
name = "Project Links"
output = "items"
argument = "Filter links"
]]
return {
    {title = "Issues", url = "https://example.org/issues"},
    {title = "Docs", url = "https://example.org/docs"}
}
```

Use **search** for live results. Raymarch waits for a 150 ms pause in typing,
runs at most one query at a time per panel, and discards stale results. The argument
sets the search placeholder. Return a list of records with a required title and
optional label, detail text, and HTTP or HTTPS URL. Enter opens the URL or copies
the title. The detail pane appears in search mode. Helpers can write the same
records as one JSON array to stdout. Keep diagnostic messages on stderr.

#### Helpers and actions

- `raymarch.exec({"/usr/bin/printf", "%s", raymarch.query})` returns stdout.
  Pass each argument separately. On failure it returns `nil`, an error and stdout.
- `raymarch.open(target)` opens a file or URL with the default macOS application.
- `raymarch.clipboard.read()` and `raymarch.clipboard.write(text)` access plain text.
- In `items` or `search`, give each row an optional SF Symbol and a list of actions.
  Return runs the first action. The others appear in ⌘K. Each action takes
  either text to copy or an HTTP or HTTPS URL to open.

```lua
return {{
    title = "Raymarch", symbol = "link",
    actions = {
        {title = "Open Repository", url = "https://github.com/SylvanFranklin/raymarch"},
        {title = "Copy Install Command", copy = "brew install --cask raymarch"}
    }
}}
```

Only install trusted scripts. They run with your account's access. Keep untrusted
input out of shell commands such as `os.execute`.

## Development

```sh
git clone --recurse-submodules https://github.com/SylvanFranklin/raymarch.git
cd raymarch
make run
```

| Command | Use |
| --- | --- |
| `make check` | Validate the config and print its path. |
| `make test`, `make bench` | Run tests or measure launcher performance on your Mac. |
| `make install` | Integrate the current branch into local `main`, build, install, and restart. |
| `make watch` | Reinstall after source changes. |
