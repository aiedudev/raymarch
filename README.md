# Raymarch 

Raycast lite, declerative toml config, no electron, no accounts
no AI features, fully customizable UI. 

![Apps and commands](docs/screenshots/apps.png)

## Fork Changes

Personal fork of [sylvanfranklin/raymarch](https://github.com/sylvanfranklin/raymarch) (`prod` branch) adding:

- **Keychain-encrypted clipboard history:** Persisted `clipboard.json` and `clipboard-images/*.png` are encrypted at rest with a 256-bit `AES.GCM` key stored in the macOS login Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), with automatic one-time migration from legacy plaintext history.
- **Snippets (`[extensions.snippets]`):** Raycast-style text snippets with an in-panel two-column GUI editor, plain-text TOML config (`~/.config/raymarch/snippets.toml`) with live reload, dynamic placeholders, and global keyword auto-expansion.
- **Timed & lid-closed Caffeinate:** Extends `macos:caffeinate` with presets, custom duration input, a live menu bar countdown, and a lid-closed awake toggle.
- **Multi-agent `self_modify` & `home_agent` (`raymarch:pick_agent`):** Choose per-task or default coding agents (`agy` / Antigravity, `claude`, `codex`, `pi`, `gemini`, `opencode`) with per-CLI flag mapping.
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
| `macos:caffeinate_lid` | toggles keeping the MacBook awake with the lid closed via `pmset -a disablesleep` (auto-restored on stop, timer expiry, or quit) |
| `raymarch:pick_agent` | sets the default coding agent (`agy`, `claude`, `codex`, `pi`, `gemini`, `opencode`) for `self_modify` and `home_agent` (also selectable per-task) |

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

Medians from `make bench` on an Apple silicon Mac with 111 apps 

| Operation | Time |
| --- | --- |
| Search one query | 5 µs (8 µs) |
| Keystroke to drawn frame | 0.5 ms (0.7 ms) |
| Move the selection to drawn frame | 0.08 ms (0.4 ms) |
| Page down, every row new | 0.45 ms (0.76 ms) |
| Open the panel | 0.42 ms (0.57 ms) |

Run `make bench` to measure against your own apps and PR the result.

## Install

```sh
brew tap sylvanfranklin/raymarch
brew trust sylvanfranklin/raymarch   # newer Homebrew only loads casks from trusted taps
brew install --cask raymarch
```

Apple Silicon, macOS 13 or later. `make release` publishes a new version to the tap.

## Usage

```sh
make run     # start the launcher (default hotkey: alt+space; clipboard history: alt+v)
make check   # validate the config and print where it lives
make test    # run the unit tests
make bench   # time searching, typing, moving the selection and opening against your own apps
make install # build Raymarch.app, install it to ~/Applications and (re)start it; on a branch, merges it into main first
make watch   # reinstall automatically whenever the sources change
```

The config is `$XDG_CONFIG_HOME/raymarch/config.toml` 

## Passwords

Submodule: [raymarch-vault](https://github.com/SylvanFranklin/raymarch-vault) (`Vault/`), a password manager
in Swift. Clone with `git clone --recurse-submodules`, or run `git submodule update --init`.

`[extensions.passwords]` turns it on. Entries are sealed on disk with a key that the master password opens;
the key stays in the macOS keychain. Your devices in one tailnet that run Raymarch keep the same entries:
they sync directly, with no server and no account.

| Command | Does |
| --- | --- |
| `passwords:search` | lists the entries; Enter pastes the password, ⌘C copies it and does not paste |
| `passwords:username` | the same list; Enter pastes the user name, ⌘C copies it |
| `passwords:add` | makes an entry with a random password |
| `passwords:import` | copies in a KeePassXC database, a Proton Pass export (Settings › Export, no passphrase) or the CSV of Apple Passwords (File › Export All Passwords to File) |
| `passwords:browser_setup` | writes the browser extension and shows how to load it |
| `passwords:sites` | lists the pages where a login was filled; Enter opens one |
| `passwords:audit` | lists what to clean up: copies of a login, different passwords for one login (the one filled or changed last first), one password for more than one site, no password, weak passwords, and entries not filled or changed for 2 years. Enter on one shows its entries beside their details (a letter for each password: the same letter, the same password). ⌘C copies a password and ⌘↩ opens the site, to try it. Enter on an entry: keep it and delete the others, or delete it |
| `passwords:sync` | syncs now and lists each device |
| `passwords:lock` | forgets the key on this device |

The first use makes a vault, or joins the one another device of yours has: it asks for that vault's
master password.

### Browser extension

For Chrome and browsers made from it (Brave, Edge, Arc, Vivaldi, Helium). Run `passwords:browser_setup`,
then in the browser open `chrome://extensions`, turn on Developer mode, click Load unpacked and choose the
folder that Finder shows.

- A login field shows the logins of that site. A click fills one. ⌘⇧L fills the one used last.
- On a log-in page of a site the vault has a login for, the list shows by itself under the first field,
  its first login chosen: ↩ fills it. The foot of the list shows the keys.
- The toolbar button lists them too, and searches all logins. A login chosen from the search is filled
  and linked to the site, so the field offers it there from then on.
- When you sign in with a login that the vault does not have, a bar on the page asks to save it. With a
  new password for a login that it has, the bar asks to update it.
- A sign-up or new-password field, and any password field of a site with no login in the vault, offers
  "Make a strong password". It saves a random password for the site in the vault first, then types it
  into the page, so it is never lost. Find these entries with `passwords:search` or `passwords:audit`.
- The email field of a sign-up form, and of a site with no login in the vault, offers the email addresses
  used most in the vault. Typing narrows them; a click fills the field.
- The list, the save bar and the popup have the colors, font, border and corners under `[appearance]`.
  `browser_theme = false` under `[extensions.passwords]` gives them the browser's own look.
- Keys: in the list under a field, ↓ or ⌃N and ↑ or ⌃P choose a login, ↩ fills it, ⎋ closes the list and
  ⌥↓ shows it again. On the save bar, ⌥↩ saves and ⌥⎋ says no. Change them with `browser_*` under
  `[extensions.passwords]`. Set ⌘⇧L and the key of the popup at `chrome://extensions/shortcuts`.
- ⋯ on a login shows the pages it was used on, as links. × removes one. The history syncs with the vault.
- A password goes only to an HTTPS page of the login's site, and only after your click.

The browser starts Raymarch's binary as the extension's host; the host passes each request to the running
app through a socket that only your user can open. The key stays in the app. A locked vault fills nothing.

## Uninstall

`[extensions.uninstall]` adds Uninstall to the actions of each app (⌘K, or ⌘X on the app). It shows what goes: the app, and
its files in `~/Library` (settings, caches, containers, saved state, logs, launch agents), each with its
size. Enter on a file keeps it. Enter on the first row uninstalls:

- The app and its files go to the Trash. You can put them back.
- For an app that a Homebrew cask installed, `brew uninstall --zap --force` then removes the cask, so Homebrew knows.
  brew is stopped if it is not done after 2 minutes.
- Finder asks for an administrator when an item needs one. Apps of macOS are not listed.

## Semantic search

`[extensions.semantic]` finds apps and commands by what they are: "video editor" finds iMovie, "turn off
computer" finds `macos:shut_down`. It needs an OpenAI-compatible embeddings server on this Mac, e.g.
[oMLX](https://github.com/jundot/omlx) with EmbeddingGemma 2 (`url`, `model`). Each app (name, category,
document kinds) and command (name) is embedded once. The matches show after the ones found by name.
Files are not searched.

`dictionary:reverse` (`reverse = true` under `[extensions.dictionary]`) finds a word from its meaning with
the same kind of server: "fear of small spaces" finds claustrophobia. Each word of `/usr/share/dict/words`
that the macOS dictionary has is embedded once, from its definitions: 50,000 words in about 90 seconds,
the first time the command opens or with `raymarch --index-words`. The pane beside the words shows the
entry of the selected one. Enter copies the word.

## Transcription

The optional [transcription extension](extensions/transcribe) records the microphone and transcribes
it on device with Phonon-2 and NVIDIA Parakeet. It is a Git submodule with its own releases.

```sh
brew install sylvanfranklin/raymarch/raymarch-transcribe
```

`[extensions.transcribe]` runs it. `transcribe:toggle` starts and stops recording, then pastes the
text; `transcribe:history` lists past transcriptions.

The models (820 MB, and 100 MB more with a vocabulary) are fetched the first time. Until they are ready
nothing records: a record command opens `transcribe:models`, which lists each model and its download
progress. A row at the top of the search and the menu bar show the progress too.

## Extension development

Clone the app and its extensions with `git clone --recurse-submodules https://github.com/SylvanFranklin/raymarch.git`.
For an existing checkout, run `git submodule update --init --recursive`. To update an extension,
pull its changes in its directory, then commit the new submodule revision in Raymarch.

Extensions are optional installs, not build flags. The app and transcription tool have separate
release versions and packages in the same `sylvanfranklin/raymarch` Homebrew tap. The
`extensions/password-manager` directory is reserved for a future extension.


