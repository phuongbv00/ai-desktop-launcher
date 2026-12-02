# AI Desktop Launcher

Menu bar app cho macOS để mở và quản lý nhiều profile **Claude Desktop** và **Codex/ChatGPT Desktop** song song, mỗi profile một tài khoản và dữ liệu riêng.

App chỉ có icon trên thanh menu, không hiện ở Dock.

## Yêu cầu

- macOS 13 trở lên
- Xcode Command Line Tools: `xcode-select --install`
- Đã cài Claude Desktop (`Claude.app`) và/hoặc Codex/ChatGPT Desktop (`Codex.app` hoặc `ChatGPT.app`) trong `/Applications` hoặc `~/Applications`

## Cài đặt

```bash
git clone https://github.com/phuongbv00/ai-desktop-launcher.git
cd ai-desktop-launcher
./build.sh --install
```

- `./build.sh`: chỉ build ra `build/AI Desktop Launcher.app`.
- `./build.sh --install`: build, cài vào `~/Applications/AI Desktop Launcher.app` rồi mở app. Bản cũ (`claudex-desktop-mac-profile.app`) nếu có sẽ bị gỡ.

Sửa code xong thì chạy lại `./build.sh --install`.

## Sử dụng

Bấm icon trên thanh menu:

- Mỗi app (Claude, Codex) có một danh sách profile. Bấm vào tên để mở. `●` là đang chạy, `○` là chưa chạy.
- **Quản lý Claude / Quản lý Codex**:
  - **Thêm profile…**: đặt tên (chữ, số, `-`, `_`), app mở ngay để bạn đăng nhập.
  - **Tạo launcher cho Dock**: tạo `~/Applications/<App> (<tên>).app` dùng icon của app gốc, kéo vào Dock để mở nhanh.
  - **Hiện thư mục dữ liệu**: mở thư mục profile trong Finder.
  - **Copy lệnh Codex CLI**: copy `CODEX_HOME="…" codex` để dùng Codex CLI với cùng profile.
  - **Xoá profile…**: chuyển thư mục profile và launcher vào Thùng rác. Profile `default` không xoá được.
- **Mở cùng macOS**: tự chạy khi đăng nhập.
- **Làm mới** (`⌘R`), **Thoát** (`⌘Q`).

## Dữ liệu profile

| | `default` | profile `<tên>` |
|---|---|---|
| Claude | `~/Library/Application Support/Claude` | `--user-data-dir=~/.claude-<tên>` |
| Codex | `~/.codex` | `CODEX_HOME=~/.codex-<tên>`, Electron: `~/.codex-<tên>/electron-user-data` |

Dùng chung định dạng thư mục với các script `claude-mac-profile` và `codex-mac-profile`, nên profile đã tạo bằng script sẽ tự hiện trong menu.

## Lưu ý

- Lần đầu đăng nhập profile mới: tắt các cửa sổ khác của cùng app, rồi đăng nhập bằng email/magic link.
- App được ký ad-hoc. Nếu macOS chặn, chuột phải vào app → **Open**.
- Khi mở Codex, app bỏ biến môi trường `CODEX_ACCESS_TOKEN` để mỗi profile dùng đúng thông tin đăng nhập của nó.

## Cấu trúc

```
Sources/AIDesktopLauncher.swift   # toàn bộ app (SwiftUI MenuBarExtra)
Info.plist                        # bundle: local.phuongbv.ai-desktop-launcher
build.sh                          # build, ký ad-hoc, cài
Assets/                           # icon app & icon menu bar
```

## Icon

- `Assets/AppIcon.svg`: icon app (Finder, Spotlight, Launchpad). `AppIcon.iconset` được render sẵn từ file này, `build.sh` dùng `iconutil` để tạo `.icns`.
- `Assets/MenuBarIcon.svg`: icon thanh menu, dạng template nên tự đổi màu theo menu bar sáng/tối.
- Sửa SVG xong thì render lại PNG (vd: `rsvg-convert -w 36 -h 36 MenuBarIcon.svg -o MenuBarIcon@2x.png`) rồi chạy `./build.sh --install`.
