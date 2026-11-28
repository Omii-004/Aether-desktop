# ✦ AETHER ✦

> *A cinematic, anime/fantasy-inspired login and lockscreen environment for Arch Linux and Hyprland.*

AETHER replaces the disjointed login and locking experience with a coordinated, cinematic interface built with Qt 6 QML and native Hyprlock PAM security.

---

## ✦ Key Features

- **Coordinated Visual Identity**: Deep midnight blue (`#080D1C`), glowing violet (`#7054C8`), soft lavender (`#A99AFF`), and anime glassmorphism with soft white typography (`#E9E8F5`).
- **SDDM Login Theme (Qt 6)**:
  - **Cinematic Artwork Engine**: Supports image, looping video, and fallback gradient backgrounds with 4 fit modes (`Cover`, `Contain`, `Center`, `Fill`), 9-point alignment, and an adjustable contrast scrim.
  - **Flexible Layout Docking**: Configurable `LayoutPosition` (`center`, `left`, `right`, or `auto`) to prevent UI elements from blocking central anime character art.
  - **Soft Ambient Radial Aura**: Feathered breathing backlight that tracks the active card position.
  - **High-Contrast Cinematic Clock**: Responsive typography with ExtraLight date/time hierarchy.
  - **Native SDDM Authentication**: Safe PAM login with responsive error toast feedback and busy indicators.
  - **Integrated Audio & Session Bar**: Audio player with volume fade-out on login, session selector, and power controls.
- **Hyprlock Lockscreen**:
  - Native PAM authentication with matched anime glass tokens and 14px rounding.
  - Frosted void background with multi-pass live desktop blur.
  - Now-playing media marquee ticker and clickable media controls (`⟨`, `Ⅱ`, `⟩`).
  - Resilient design: degrades cleanly if players or `playerctl` are absent.
- **Automated Safety & Recovery**:
  - Non-destructive installer using SDDM drop-in configurations (`/etc/sddm.conf.d/`).
  - Mandatory atomic backup before installation.
  - Single-command emergency rollback at any time (`./scripts/restore.sh`).

---

## ✦ Requirements

- **OS**: Arch Linux
- **Compositor**: Hyprland
- **Display Manager**: SDDM (`0.21+`) with `sddm-greeter-qt6`
- **Dependencies**:
  ```bash
  sudo pacman -S qt6-declarative qt6-multimedia qt6-multimedia-ffmpeg hyprlock sddm
  ```
  *(Optional: `playerctl` for lockscreen media controls)*

---

## ✦ Live Testing (Without Modifying System)

You can test both components live right out of the box:

**Test SDDM Greeter:**
```bash
/usr/bin/sddm-greeter-qt6 --test-mode --theme ./sddm
```
*(Press `Esc` to exit test mode)*

**Test Hyprlock Lockscreen:**
```bash
hyprlock --config ./hyprlock/aether-hyprlock.conf
```
*(Type your normal user password and press `Enter` to unlock)*

---

## ✦ Installation & Recovery

**1. Install AETHER:**
```bash
./scripts/install.sh
```
*Runs a staged, atomic pre-installation backup first, cleanly installs the theme without stale file merging, edits only `[Theme] Current=` if present in `/etc/sddm.conf` (or creates `/etc/sddm.conf.d/10-theme-aether.conf`), and links Hyprlock safely without touching external dotfiles.*

**2. Emergency Rollback / Exact Restore:**
```bash
./scripts/restore.sh
```
*Validates the backup manifest & payloads first, then restores exact pre-installation regular files, directories, permissions, and raw symlinks (including relative/dangling links) across SDDM and Hyprlock.*

**3. Clean Uninstallation:**
```bash
./scripts/uninstall.sh
```
*Validates `install_manifest.txt` and the matched backup before modifying anything, lists affected targets, and prompts to restore original state. If restoration is declined, AETHER refuses to delete files still referenced by `hyprlock.conf` or active SDDM configs and preserves all pre-existing files.*

### Backup Scope & Storage Location

- **Backup Directory:** `~/.config/aether/backups/<TIMESTAMP>_<PID>/` (with `~/.config/aether/backups/latest` pointing atomically to the newest valid snapshot) and install tracking in `~/.config/aether/install_manifest.txt`.
- **Snapshotted Targets:** Exact pre-install state (`file`, `symlink`, `dir`, or `none`) for:
  - `/etc/sddm.conf`, `/etc/sddm.conf.d/`, `/etc/sddm.conf.d/10-theme-aether.conf`, and `/usr/share/sddm/themes/aether`
  - `~/.config/hypr/hyprlock.conf`, `~/.config/hypr/aether-hyprlock.conf`, `~/.config/hypr/aether-colors.conf`, and `~/.config/hypr/scripts/aether-media-status.sh`
  - `~/.config/hypr/hyprlock-colors.conf` and external dotfile targets are never modified or conflated with `aether-colors.conf`.

### Recovering Manually or After an Interrupted Install

- **Interrupted install:** Run `./scripts/restore.sh` to roll back immediately, or re-run `./scripts/install.sh` (which detects `INSTALL_STATUS=in_progress` and preserves your clean pre-AETHER baseline backup).
- **Manual restore:** Copy backed-up payloads directly from `~/.config/aether/backups/latest/` (`.file` entries back to their destination after unlinking any symlink, `.dir` back to `/usr/share/sddm/themes/aether`, and base64-decoded `*_TARGET_B64` strings from `manifest.txt` via `ln -sfn --`). See [Troubleshooting & Recovery](docs/TROUBLESHOOTING.md) for step-by-step instructions.

---

## ✦ Architecture

```text
aether-desktop/
├── sddm/                   # Qt 6 QML SDDM Greeter Theme
│   ├── theme/              # Centralized QML design tokens (AetherTheme)
│   ├── components/         # Clock, Inputs, Buttons, Background, Music, Power
│   └── Main.qml            # Assembled greeter entry point
├── hyprlock/               # Standalone Hyprlock Configuration
│   ├── aether-colors.conf  # Hyprlock color tokens
│   ├── aether-hyprlock.conf
│   └── scripts/            # Resilient media query script
├── scripts/                # lib.sh, backup.sh, install.sh, restore.sh, uninstall.sh
├── tests/                  # Isolated lifecycle & QML UI regression suites
└── docs/                   # TROUBLESHOOTING.md & recovery guides
```

## ✦ License

Released under the [MIT License](LICENSE).