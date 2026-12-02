# AI Desktop Launcher

A macOS menu bar app for launching and managing multiple **Claude Desktop** and **Codex/ChatGPT Desktop** profiles side by side. Each profile has its own account and data.

The app lives only in the menu bar; it has no Dock icon.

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

The app's UI is in Vietnamese; menu labels are shown in quotes below.

Click the menu bar icon:

- Each app (Claude, Codex) has its own list of profiles. Click a name to open it. `●` means running, `○` means not running.
- **"Quản lý Claude" / "Quản lý Codex"** (Manage):
  - **"Thêm profile…"** (Add profile): enter a name (letters, digits, `-`, `_`); the app opens right away so you can sign in.
  - **"Tạo launcher cho Dock"** (Create Dock launcher): creates `~/Applications/<App> (<name>).app` using the original app's icon, which you can drag to the Dock.
  - **"Hiện thư mục dữ liệu"** (Show data folder): reveals the profile folder in Finder.
  - **"Copy lệnh Codex CLI"** (Copy Codex CLI command): copies `CODEX_HOME="…" codex` so you can use the Codex CLI with the same profile.
  - **"Xoá profile…"** (Delete profile): moves the profile folder and its launcher to the Trash. The `default` profile cannot be deleted.
- **"Mở cùng macOS"** (Open at login): start automatically when you log in.
- **"Làm mới"** (Refresh, `⌘R`), **"Thoát"** (Quit, `⌘Q`).

## Profile data

| | `default` | profile `<name>` |
|---|---|---|
| Claude | `~/Library/Application Support/Claude` | `--user-data-dir=~/.claude-<name>` |
| Codex | `~/.codex` | `CODEX_HOME=~/.codex-<name>`, Electron: `~/.codex-<name>/electron-user-data` |

The folder layout matches the `claude-mac-profile` and `codex-mac-profile` scripts, so profiles created with those scripts show up in the menu automatically.

## Notes

- First sign-in to a new profile: close other windows of the same app first, then sign in with email/magic link.
- The app is ad-hoc signed. If macOS blocks it, right-click the app → **Open**.
- When launching Codex, the app removes the `CODEX_ACCESS_TOKEN` environment variable so each profile uses its own credentials.

## Project structure

```
Sources/AIDesktopLauncher.swift   # the whole app (SwiftUI MenuBarExtra)
Info.plist                        # bundle: local.phuongbv.ai-desktop-launcher
build.sh                          # build, ad-hoc sign, install
Assets/                           # app icon & menu bar icon
```

## Icons

- `Assets/AppIcon.svg`: the app icon (Finder, Spotlight, Launchpad). `AppIcon.iconset` is pre-rendered from it; `build.sh` uses `iconutil` to produce the `.icns`.
- `Assets/MenuBarIcon.svg`: the menu bar icon. It is a template image, so it adapts to light and dark menu bars.
- After editing an SVG, re-render the PNGs (e.g. `rsvg-convert -w 36 -h 36 MenuBarIcon.svg -o MenuBarIcon@2x.png`) and run `./build.sh --install`.
