# Raymarch

Raycast lite, declarative TOML config, no Electron, no accounts, BYOM AI, fully customizable UI.

![Apps and commands](docs/screenshots/apps.png)

## Fork Changes

Personal fork of [sylvanfranklin/raymarch](https://github.com/sylvanfranklin/raymarch) (`prod` branch) adding:

- ~~**Keychain-encrypted clipboard history:** Persisted `clipboard.json` and `clipboard-images/*.png` are encrypted at rest with a 256-bit `AES.GCM` key stored in the macOS login Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), with automatic one-time migration from legacy plaintext history.~~ *(Now in upstream — [PR #1](https://github.com/sylvanfranklin/raymarch/pull/1))*
- **Snippets (`[extensions.snippets]`):** Raycast-style text snippets with an in-panel two-column GUI editor, plain-text TOML config (`~/.config/raymarch/snippets.toml`) with live reload, dynamic placeholders, and global keyword auto-expansion.
- **Timed, lid-closed, & lock-screen Caffeinate:** Extends `macos:caffeinate` with presets, custom duration input, a live menu bar countdown, a lid-closed awake toggle, `macos:caffeinate_lock` (system-only awake + native macOS Lock Screen with 15% battery floor auto-stop), and `macos:lock`.
- **Saved Screenshots & Viewer (`screenshot:history`):** Saves `screenshot:screen` and `screenshot:area` to `extensions.screenshot.save_path` (`~/Pictures/Screenshots` by default) while keeping them in the clipboard and `clipboard:history`, adds an in-panel screenshot browser with live preview and copy-back, and fixes crosshair (`+`) cursor reliability during region selection.
- **Multi-agent `self_modify` & `home_agent` (`raymarch:pick_agent`):** Choose per-task or default coding agents (`agy` / Antigravity, `claude`, `codex`, `pi`, `gemini`, `opencode`) with per-CLI flag mapping.
- **Raycast-style Kill Process (`macos:kill`):** Instant process killer with real app icons, CPU/memory sorting, Kill All Instances, Copy PID/Name/Path, and automatic dismissal back to the default root launcher state on reopen.
- **Optional `Vault` submodule:** Guards `VaultKit` behind `#if canImport(VaultKit)` so the fork builds and bundles cleanly without access to the private `raymarch-vault` submodule.

### Bring Your Own Model / Agent (BYOM)

Raymarch ships with **no bundled AI accounts, subscriptions, or proprietary cloud backends**. Every AI-assisted feature is strictly opt-in and **BYOM**:

- **Coding agents (`raymarch:self_modify`, `raymarch:home_agent`, `raymarch:pick_agent`):** Delegates to whichever CLI agent and model you already have installed (`agy`, `claude`, `codex`, `pi`, `gemini`, `opencode`) inside a Rex terminal — switch defaults or pick a different agent per task.
- **Semantic search & reverse dictionary (`[extensions.semantic]`, `dictionary:reverse`):** Uses any local OpenAI-compatible embeddings endpoint you configure (`url`, `model`, e.g. [oMLX](https://github.com/jundot/omlx) with EmbeddingGemma 2) — off by default, never phones home.
- **Voice transcription (`[extensions.transcribe]`):** Runs 100% on-device via the optional `raymarch-transcribe` extension (Phonon-2 / NVIDIA Parakeet).

### Fork Commands

| Command | Does |
| --- | --- |
| `snippets:search` | fuzzy-search snippets with live placeholder preview; Enter pastes, ⌘C copies, ⌘K edits/deletes/opens `snippets.toml` |
| `snippets:create` | opens the two-column in-panel snippet editor (`Tab` cycles fields, `⌘↩` saves, `Esc` cancels) |
| `macos:caffeinate_for` | keep awake with presets or custom durations (`25m`, `1h30m`, `1:30`, `until 5pm`), live menu bar countdown, and lid-closed toggle |
| `macos:caffeinate_lock` | keep the Mac awake in the background (`PreventUserIdleSystemSleep`) while immediately locking the screen, with optional duration and 15% battery floor auto-stop |
| `macos:caffeinate_lid` | toggles keeping the MacBook awake with the lid closed via `pmset -a disablesleep` (auto-restored on stop, timer expiry, or quit) |
| `macos:lock` | locks the Mac screen immediately |
| `screenshot:history` | browse saved screenshots in `save_path` with thumbnails and live preview; Enter / `⌘C` copies back to clipboard, `⌘↩` opens in Preview, `⌘K` reveals in Finder or trashes |
| `raymarch:pick_agent` | sets the default coding agent (`agy`, `claude`, `codex`, `pi`, `gemini`, `opencode`) for `self_modify` and `home_agent` (also selectable per-task) |
| `macos:kill` | Raycast-style Kill Process: real app icons, instant `SIGKILL` on Enter (dismisses to root so ⌘Space reopens clean), `⌘C` copies PID, `⌘K` for Terminate / Kill All / Copy Name & Path / Sort by CPU or Memory |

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

### Fork Benchmarks

Medians (p95) from `--bench` on an Apple M1 Max with 232 apps and 100 clipboard entries:

| Operation | Time |
| --- | --- |
| Search one query (`"actmon"`) | 15 µs (17 µs) |
| Search whole list (`""`) | 9 µs (9 µs) |
| Clipboard search (`"the"`, 100 entries) | 66 µs (71 µs) |
| Keystroke to drawn frame (same results) | 0.66 ms (0.89 ms) |
| Move the selection to drawn frame | 0.25 ms (0.84 ms) |
| Page down, every row new | 0.65 ms (0.97 ms) |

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
| Devices | `bluetooth:devices`, `wifi:join` | Connect a paired device or join a network. |
| Vault | `passwords:search`, `passwords:username`, `passwords:add` | Paste a password or username, or create a login. |
| Vault management | `passwords:import`, `passwords:audit`, `passwords:sync`, `passwords:lock` | Import logins, review weak or reused passwords, sync across your tailnet, or lock this device. |
| Browser autofill | `passwords:browser_setup`, `passwords:sites` | Set up autofill in a Chromium browser or open a saved site. |
| App removal | `[extensions.uninstall]` | Select an app and press `⌘X`. Review its files before removal. For a Homebrew cask, Raymarch also runs `brew uninstall --zap --force`. |
| Semantic search | `[extensions.semantic]`, `dictionary:reverse` | Find an app, command, or word by meaning. Both need a local embeddings server. For reverse lookup, set `reverse = true` in `[extensions.dictionary]`. |
| Transcription | `transcribe:record`, `transcribe:history`, `transcribe:models` | Dictate on device, browse past transcripts, or check model downloads. |

**Browser setup.** Run `passwords:browser_setup`. Open `chrome://extensions`, enable **Developer mode**, select **Load unpacked**, and choose the folder shown in Finder. Press `⌘⇧L` to fill the last login used on a site.

**Transcription install.** Run `brew install sylvanfranklin/raymarch/raymarch-transcribe`. The first model download is about 820 MB.

## Configuration

Open `raymarch:settings` or edit `$XDG_CONFIG_HOME/raymarch/config.toml`. To add a command that speaks the text you enter, add:

```toml
[scripts.say]
name = "Speak text"
run = "say -- {query}"
argument = "text to speak"
```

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
