# AI Desktop Launcher

A macOS menu bar app for launching and managing multiple **Claude Desktop** and **Codex/ChatGPT Desktop** profiles side by side. Each profile has its own account and data.

The app lives only in the menu bar; it has no Dock icon. Its panel is built with SwiftUI and uses **Liquid Glass** on macOS 26 and later (it falls back to standard materials on macOS 13–15).

## Requirements

- macOS 13 or later
- Xcode Command Line Tools: `xcode-select --install`
- Claude Desktop (`Claude.app`) and/or Codex/ChatGPT Desktop (`Codex.app` or `ChatGPT.app`) installed in `/Applications` or `~/Applications`

## Installation

```bash
git clone https://github.com/phuongbv00/ai-desktop-launcher.git
cd ai-desktop-launcher
./build.sh --install
```

- `./build.sh`: build only, into `build/AI Desktop Launcher.app`.
- `./build.sh --install`: build, install to `~/Applications/AI Desktop Launcher.app`, and launch it. Any previous version (`claudex-desktop-mac-profile.app`) is removed.

After changing the code, run `./build.sh --install` again.

## Usage

### Menu bar panel

Click the menu bar icon. The panel is for launching:

- Each app (Claude, Codex) lists its profiles with the app's own icon. Click a profile row to open it. A green dot on the icon means it is running; clicking a running profile switches to that instance instead of starting a new one.
- **+** next to an app's name adds a profile: enter a name (letters, digits, `-`, `_`); the app opens right away so you can sign in.
- Bottom bar: **⏻ Quit** on the left (`⌘Q`), **⚙ Settings** on the right (`⌘,`).
- The list refreshes when the panel opens and every 5 seconds; `⌘R` refreshes it on demand.

### Settings

- **General**: **Open at Login** (start automatically when you log in), version, link to this repository.
- **Profiles**: every profile with its status and actions:
  - **Create Dock Launcher**: creates `~/Applications/<App> (<name>).app` using the original app's icon, which you can drag to the Dock.
  - **Show Data Folder**: reveals the profile folder in Finder.
  - **Copy Codex CLI Command** (Codex only): copies `CODEX_HOME="…" codex` so you can use the Codex CLI with the same profile.
  - **Delete Profile…**: moves the profile folder and its launcher to the Trash. The `default` profile cannot be deleted.
  - **Add Profile…**

## Profile data

| | `default` | profile `<name>` |
|---|---|---|
| Claude | `~/Library/Application Support/Claude` | `--user-data-dir=~/.claude-<name>` |
| Codex | `~/.codex` | `CODEX_HOME=~/.codex-<name>`, Electron: `~/.codex-<name>/electron-user-data` |

The folder layout matches the `claude-mac-profile` and `codex-mac-profile` scripts, so profiles created with those scripts show up in the menu automatically.

## Notes

- Sign-in links (magic link, SSO): every instance of an app shares one bundle id, so macOS would hand a `claude://` link to whichever instance it picks (usually `default`). With **Send sign-in links to the right profile** on (Settings → General, on by default), the launcher registers as the handler for `claude://` and `codex://` and forwards each link to the right instance: if only one is running it gets the link, and if several are running you choose, with the profile you opened most recently selected first. The first time, macOS asks whether the launcher may control Claude/Codex (Automation); allow it.
- The app is ad-hoc signed. If macOS blocks it, right-click the app → **Open**.
- When launching Codex, the app removes the `CODEX_ACCESS_TOKEN` environment variable so each profile uses its own credentials.

## Project structure

```
Sources/AIDesktopLauncher.swift   # the whole app (SwiftUI MenuBarExtra, Liquid Glass UI)
Info.plist                        # bundle: local.phuongbv.ai-desktop-launcher
build.sh                          # build, ad-hoc sign, install
Assets/                           # app icon & menu bar icon
```

## Icons

- `Assets/AppIcon.svg`: the app icon (Finder, Spotlight, Launchpad). `AppIcon.iconset` is pre-rendered from it; `build.sh` uses `iconutil` to produce the `.icns`.
- `Assets/MenuBarIcon.svg`: the menu bar icon. It is a template image, so it adapts to light and dark menu bars.
- After editing an SVG, re-render the PNGs (e.g. `rsvg-convert -w 36 -h 36 MenuBarIcon.svg -o MenuBarIcon@2x.png`) and run `./build.sh --install`.

## License

[MIT](LICENSE)
