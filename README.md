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
  # Required — installer verifies these:
  sudo pacman -S sddm hyprlock qt6-multimedia qt6-multimedia-ffmpeg

  # Recommended — UI symbols (❖ ♪ Ⅱ ⏾) render as boxes without these:
  sudo pacman -S noto-fonts noto-fonts-emoji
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
*Runs a staged pre-installation backup first (preserving `BASELINE_BACKUP_PATH` across re-installations and interrupted retries), cleanly installs the theme, edits only `[Theme] Current=` if present in `/etc/sddm.conf` (or creates `/etc/sddm.conf.d/10-theme-aether.conf`), and links Hyprlock safely without modifying external dotfiles.*

**2. Emergency Rollback / Exact Restore:**
```bash
./scripts/restore.sh
# Explicit opt-in only if you also want saved user-owned/external symlink target files overwritten:
./scripts/restore.sh --restore-external-targets
```
*Validates authoritative `BASELINE_BACKUP_PATH`, SHA-256 symlink target payloads, and backup manifests first, then performs crash-safe staged swaps (with rollback on failure and `.aether_tx` recovery).*

**3. Clean Uninstallation:**
```bash
./scripts/uninstall.sh
```
*Verifies manifest and baseline consistency first. If restoration is declined, AETHER protects active Hyprlock/SDDM references and retains `install_manifest.txt` + `baseline` whenever any overwritten pre-existing file remains.*

### What Is and Is Not Restored

- **Backup Directory & Authority:** Snapshots are stored in `~/.config/aether/backups/<TIMESTAMP>_<PID>/`. On first install, `BASELINE_BACKUP_PATH` in `~/.config/aether/install_manifest.txt` and convenience link `~/.config/aether/backups/baseline` lock in the pre-AETHER state until full restoration succeeds.
- **Restored Automatically:**
  - Exact regular files, directories (with permissions/symlinks), and removal of AETHER-created files (`none`).
  - Exact raw symlink pointers (`relative`, `absolute`, and `dangling`).
  - Target file contents **only** for AETHER-owned destinations (`aether-hyprlock.conf`, `aether-colors.conf`, `aether-media-status.sh`, SDDM configs/theme) or targets detected as modified during installation (`TARGET_MODIFIED_*=true`).
- **Preserved (Not Overwritten Automatically):**
  - External dotfiles (`~/dotfiles/.config/hypr/hyprlock.conf`), user-owned local symlink targets (`user_external`), and `~/.config/hypr/hyprlock-colors.conf` are **never** overwritten by default `restore.sh` unless you explicitly pass `--restore-external-targets`.

### Recovering Manually or After an Interrupted Install

- **Interrupted or Repeated Install:** Run `./scripts/restore.sh` to restore your authoritative baseline, or re-run `./scripts/install.sh` (neither overwrites `BASELINE_BACKUP_PATH` with AETHER files).
- **Missing Install Manifest:** Neither `restore.sh` nor `uninstall.sh` restores automatically from `latest`/`baseline`; both validate candidate backups, display affected targets, and require explicit `(y/N)` confirmation.
- **Manual Restore:** Copy payloads directly from `~/.config/aether/backups/baseline/` (`.file` entries after removing any symlink, `.dir` back to `/usr/share/sddm/themes/aether`, and base64-decoded `*_TARGET_B64` links via `ln -sfn --`). See [Troubleshooting & Recovery](docs/TROUBLESHOOTING.md).

## ✦ Assets & Fonts

AETHER ships with empty placeholder asset folders (`assets/`, `sddm/assets/`, `hyprlock/assets/`) and an empty placeholder `shared/` folder (the active QML singleton lives in `sddm/theme/AetherTheme.qml` for self-contained SDDM installation).

- **Default look:** Procedural midnight-violet gradients, glassmorphism cards, live Hyprlock blur, and system `"Sans Serif"` fontconfig fallback require zero external media or bundled fonts.
- **Custom wallpapers, video loops & audio:** Supply your own permitted local media files via `sddm/theme.conf` (`BackgroundMode`, `BackgroundImage`, `BackgroundVideo`, `PlayMusic`, `MusicFile`). See [Asset Structure, User Media & Licensing](docs/ASSETS.md) and [Design System Specification](docs/DESIGN_SYSTEM.md).

## ✦ Architecture

```text
aether-desktop/
├── sddm/                   # Qt 6 QML SDDM Greeter Theme
│   ├── theme/              # Self-contained QML design tokens (AetherTheme)
│   ├── components/         # Clock, Inputs, Buttons, Background, Music, Power
│   └── Main.qml            # Assembled greeter entry point
├── hyprlock/               # Standalone Hyprlock Configuration
│   ├── aether-colors.conf  # Hyprlock color tokens
│   ├── aether-hyprlock.conf
│   └── scripts/            # UTF-8-safe resilient media query script
├── scripts/                # lib.sh, backup.sh, install.sh, restore.sh, uninstall.sh
├── tests/                  # Isolated lifecycle (30 cases) & QML UI regression suites
├── docs/                   # ASSETS.md, DESIGN_SYSTEM.md & TROUBLESHOOTING.md
├── assets/                 # Empty user-supplied media placeholder dirs (git-untracked)
└── shared/                 # Empty Phase 0 skeleton dir (tokens live in sddm/theme/)
```

## ✦ License

Released under the [MIT License](LICENSE).