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

### Q: What is backed up, and what does `restore.sh` restore automatically?
Before modifying files, `./scripts/backup.sh` writes an atomic staged snapshot to `~/.config/aether/backups/<TIMESTAMP>_<PID>/` (updated via `latest`). On first installation, `./scripts/install.sh` records `BASELINE_BACKUP_PATH` in `~/.config/aether/install_manifest.txt` and links `~/.config/aether/backups/baseline` to that initial pre-AETHER snapshot.

- **Restored automatically:**
  - Regular files, directories (preserving permissions & internal symlinks), and clean removal of AETHER-created paths.
  - Exact raw symlink pointers (`relative`, `absolute`, and `dangling`).
  - Target file contents **only** for AETHER-owned paths or symlink targets modified by the installer (`TARGET_MODIFIED_*=true`).
- **Preserved untouched by default:**
  - External user dotfiles (`~/dotfiles/.config/hypr/hyprlock.conf`), unmodified user-owned symlink targets (`user_external`), and `~/.config/hypr/hyprlock-colors.conf`.
  - To explicitly overwrite external targets from a verified backup payload, pass `--restore-external-targets`:
    ```bash
    ./scripts/restore.sh --restore-external-targets
    ```

### Q: What happens if I run `./scripts/install.sh` multiple times before restoring?
Re-running `./scripts/install.sh` detects your active/interrupted `install_manifest.txt`, validates `BASELINE_BACKUP_PATH`, takes a non-overwriting diagnostic backup (`--no-latest`), and keeps your original pre-AETHER baseline untouched. If `BASELINE_BACKUP_PATH` and `~/.config/aether/backups/baseline` ever disagree, `restore.sh` and `uninstall.sh` abort safely so you can verify and pass `./scripts/restore.sh <BACKUP_DIR>` explicitly.

### Q: What happens if I run `./scripts/uninstall.sh` and decline restoration (`n`)?
- If `~/.config/hypr/hyprlock.conf` still points to `~/.config/hypr/aether-hyprlock.conf`, AETHER Hyprlock files remain intact.
- Pre-existing `/etc/sddm.conf.d/10-theme-aether.conf`, `/usr/share/sddm/themes/aether`, or overwritten helper files (`aether-colors.conf`, etc.) remain preserved, and `install_manifest.txt` + `baseline` are retained so you can restore later.
- `/usr/share/sddm/themes/aether` is also preserved if `/etc/sddm.conf` still sets `Current=aether` (quoted or unquoted).

### Q: What happens if `install_manifest.txt` is missing?
AETHER never auto-restores solely from `latest` or `baseline`. Both `./scripts/uninstall.sh` and `./scripts/restore.sh` (without an explicit path) validate the candidate backup, display its path and per-target changes, warn if `baseline` and `latest` differ, and require positive `(y/N)` confirmation.

### Q: How do I restore manually from a TTY (`Ctrl + Alt + F3`) if scripts fail?
1. Press `Ctrl + Alt + F3` and log in.
2. Inspect `~/.config/aether/backups/baseline/manifest.txt` (or `latest/manifest.txt`):
   - `*_STATE=file`: remove any symlink (`rm -f <dest>`) and `cp -a ~/.config/aether/backups/baseline/<KEY>.file <dest>`.
   - `*_STATE=dir`: `sudo rm -rf /usr/share/sddm/themes/aether && sudo cp -a ~/.config/aether/backups/baseline/AETHER_THEME.dir /usr/share/sddm/themes/aether`.
   - `*_STATE=symlink`: decode target (`echo "<TARGET_B64>" | base64 -d`) and recreate (`ln -sfn -- "<target>" <dest>`).
   - `*_STATE=none`: remove the AETHER-created path (`rm -rf <dest>`).
3. Restart SDDM:
   ```bash
   sudo systemctl restart sddm
   ```

### Q: How do I run automated lifecycle & UI regression tests safely?
```bash
./tests/lifecycle/test_lifecycle.sh
QT_QPA_PLATFORM=offscreen qml6 tests/ui/test_hardening_ui.qml
```
*(All lifecycle tests execute strictly inside an isolated `/tmp` sandbox and never touch host `/etc`, `/usr/share`, or `~/.config`.)*