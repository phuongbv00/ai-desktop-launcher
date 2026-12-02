# AI Desktop Launcher

Menu bar app cho macOS để mở và quản lý nhiều profile **Claude Desktop** và **Codex/ChatGPT Desktop** song song.

## Build & cài

Cần macOS 13+ và Xcode Command Line Tools (`xcode-select --install`).

```bash
cd ai-desktop-launcher
chmod +x build.sh
./build.sh --install
```

App được cài vào `~/Applications/AI Desktop Launcher.app` và hiện icon trên thanh menu (không có icon ở Dock).

## Tính năng

- Danh sách profile Claude và Codex, bấm một lần để mở. `●` là đang chạy, `○` là chưa chạy.
- **Quản lý ▸**: thêm profile, tạo launcher cho Dock, mở thư mục dữ liệu, copy lệnh Codex CLI, xoá profile (chuyển vào Thùng rác).
- Bật "Mở cùng macOS" để app tự chạy khi đăng nhập.

## Dữ liệu

Dùng chung thư mục với `claude-mac-profile` và `codex-mac-profile`:

| | default | profile `<tên>` |
|---|---|---|
| Claude | dữ liệu mặc định của app | `~/.claude-<tên>` |
| Codex | `~/.codex` | `CODEX_HOME=~/.codex-<tên>`, Electron: `~/.codex-<tên>/electron-user-data` |

## Lưu ý

- Lần đầu đăng nhập profile mới: tắt các cửa sổ cùng app khác, đăng nhập bằng email/magic link.
- App được ký ad-hoc. Nếu macOS chặn, bấm chuột phải vào app → **Open**.
- Đổi hoặc sửa code thì chạy lại `./build.sh --install`.

## Icon

- `Assets/AppIcon.svg`: icon app (Finder, Spotlight, Launchpad). `AppIcon.iconset` được render sẵn từ file này, `build.sh` dùng `iconutil` để tạo `.icns`.
- `Assets/MenuBarIcon.svg`: icon trên thanh menu, dạng template nên tự đổi màu theo menu bar sáng/tối.
- Sửa SVG xong thì render lại PNG (vd: `rsvg-convert -w 36 -h 36 MenuBarIcon.svg -o MenuBarIcon@2x.png`) rồi chạy `./build.sh --install`.
