# AETHER — Troubleshooting & FAQ Guide

This guide covers common questions, configuration tips, and solutions for running AETHER on Arch Linux.

---

## 1. SDDM Login Screen

### Q: I see `Failed to open VDPAU backend libvdpau_nvidia.so` in the terminal.
- **Explanation**: This is a harmless warning from FFmpeg attempting to query NVIDIA hardware video acceleration.
- **Impact**: None. Qt 6 Multimedia automatically falls back to standard FFmpeg decoding. The theme and all animations continue running smoothly.

### Q: How do I enable background music on the login screen?
1. Open `sddm/theme.conf` (or `/usr/share/sddm/themes/aether/theme.conf` if installed).
2. Set:
   ```ini
   PlayMusic=true
   MusicFile="/path/to/your/audio.mp3"
   Volume=0.5
   ```
3. Restart or test the SDDM greeter. The floating music player pill will appear at the bottom center.

### Q: How do I change the clock format from 24-hour to 12-hour?
In `theme.conf`, change:
```ini
TimeFormat="hh:mm AP"
```

---

## 2. Hyprlock Lockscreen

### Q: Media controls or song title are not appearing on the lockscreen.
- **Check 1**: Make sure a media player (Spotify, browser, mpv) is actively playing audio. When no music is playing, the media bar remains cleanly hidden.
- **Check 2**: Ensure `playerctl` is installed:
  ```bash
  sudo pacman -S playerctl
  ```

### Q: How do I test the lockscreen without installing it to my system?
Run:
```bash
hyprlock --config ./hyprlock/aether-hyprlock.conf
```
Type your password to unlock.

---

## 3. Backup, Recovery & Rollback

### Q: What is backed up and where are backups stored?
Before modifying any file, `./scripts/backup.sh` writes an atomic snapshot to:
- **Backups:** `~/.config/aether/backups/<TIMESTAMP>_<PID>/` (symlinked at `~/.config/aether/backups/latest`)
- **Manifest:** `~/.config/aether/install_manifest.txt`

Every destination the installer can replace is snapshotted by exact type (`file`, `symlink`, `dir`, or `none`):
- **SDDM:** `/etc/sddm.conf`, `/etc/sddm.conf.d/`, `/etc/sddm.conf.d/10-theme-aether.conf`, `/usr/share/sddm/themes/aether`
- **Hyprlock:** `~/.config/hypr/hyprlock.conf`, `~/.config/hypr/aether-hyprlock.conf`, `~/.config/hypr/aether-colors.conf`, `~/.config/hypr/scripts/aether-media-status.sh`

*(Note: `~/.config/hypr/hyprlock-colors.conf` and external dotfiles targets are left untouched by AETHER.)*

### Q: What if I want to revert completely to my previous theme?
Run our validated restore script:
```bash
./scripts/restore.sh
# Or target a specific snapshot directory:
./scripts/restore.sh ~/.config/aether/backups/<TIMESTAMP>_<PID>
```
This validates `manifest.txt` and all required payloads first, unlinks AETHER symlinks cleanly without writing through them, and restores exact pre-installation files, symlinks (including relative or dangling links), permissions, and theme directories.

### Q: What happens if I run `./scripts/uninstall.sh` and decline restoration (`n`)?
- If `~/.config/hypr/hyprlock.conf` still points to `~/.config/hypr/aether-hyprlock.conf`, `aether-hyprlock.conf`, `aether-colors.conf`, and `aether-media-status.sh` are **preserved** so your lockscreen does not break.
- Any pre-existing `/etc/sddm.conf.d/10-theme-aether.conf` or `/usr/share/sddm/themes/aether` is **preserved**, and `/usr/share/sddm/themes/aether` is kept if `/etc/sddm.conf` still sets `Current=aether`.
- Unreferenced AETHER-created files are removed safely, and `install_manifest.txt` is retained whenever active references remain so you can still restore later.

### Q: How do I recover from an interrupted installation?
- **Automated rollback:** Run `./scripts/restore.sh` directly.
- **Retry install safely:** Re-running `./scripts/install.sh` detects `INSTALL_STATUS=in_progress` and reuses your clean pre-AETHER baseline backup instead of overwriting it with partial files.

### Q: How do I restore manually from a TTY (`Ctrl + Alt + F3`) if scripts fail?
1. Press `Ctrl + Alt + F3` and log in.
2. Inspect `~/.config/aether/backups/latest/manifest.txt`:
   - `*_STATE=file`: remove any symlink at the destination (`rm -f <dest>`) and `cp -a ~/.config/aether/backups/latest/<KEY>.file <dest>`.
   - `*_STATE=dir`: `sudo rm -rf /usr/share/sddm/themes/aether && sudo cp -a ~/.config/aether/backups/latest/AETHER_THEME.dir /usr/share/sddm/themes/aether`.
   - `*_STATE=symlink`: decode target (`echo "<TARGET_B64>" | base64 -d`) and recreate (`ln -sfn -- "<target>" <dest>`).
   - `*_STATE=none`: remove the AETHER-created file/symlink (`rm -rf <dest>`).
3. Restart SDDM:
   ```bash
   sudo systemctl restart sddm
   ```

### Q: How do I run automated lifecycle & UI regression tests safely?
```bash
./tests/lifecycle/test_lifecycle.sh
QT_QPA_PLATFORM=offscreen qml6 tests/ui/test_hardening_ui.qml
```
*(All lifecycle tests run strictly inside an isolated `/tmp` sandbox and never modify host `/etc`, `/usr/share`, or `~/.config`.)*