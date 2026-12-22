<p align="center">
  <img src="docs/images/app-icon.png" width="120" height="120" alt="FolderMonitor App Icon" />
</p>

<h1 align="center">FolderMonitor</h1>

<p align="center">
  <strong>A native macOS menu-bar utility that watches folders and automatically OCRs, renames, moves, and scripts incoming documents — 100% locally with Ollama.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B%20(Universal)-007AFF?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+ Universal" />
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/AI-Local%20Ollama-111111?style=flat-square" alt="Local Ollama" />
  <a href="https://github.com/cmd-christopher/FolderMonitor/releases/latest"><img src="https://img.shields.io/github/v/release/cmd-christopher/FolderMonitor?style=flat-square&label=Download%20DMG" alt="Latest Release" /></a>
  <a href="https://github.com/cmd-christopher/FolderMonitor/actions/workflows/ci.yml"><img src="https://github.com/cmd-christopher/FolderMonitor/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-green?style=flat-square" alt="MIT License" /></a>
</p>

---

Stop manually renaming `SCAN_0042.pdf` and running OCR on every paper you scan. Point **FolderMonitor** at your scanner inbox (Synology Drive, iCloud Drive, Dropbox, NAS share, or any local folder) and let it turn generic scanned PDFs into searchable, cleanly named files automatically in the background — without ever uploading personal, medical, or financial paperwork to the cloud.

| Incoming Scan | Automated Result |
|---|---|
| `SCAN_20261215_0042.pdf` *(image-only)* | `2026-12-15 - State Farm Auto Policy Renewal.pdf` *(searchable PDF)* |
| `IMG_0019.pdf` *(image-only)* | `2026-12-12 - City Water Utility Statement.pdf` *(searchable PDF)* |
| `Receipt_088.pdf` *(already searchable)* | `2026-12-10 - Home Depot Hardware Receipt.pdf` *(OCR skipped, renamed)* |

---

## How It Works

```mermaid
flowchart LR
    A["📄 New File Arrives<br/>(Scanner / Cloud Sync)"] --> B["⏳ Sync & Stability Check<br/>(FSEvents + size/mtime + %PDF/%%EOF)"]
    B --> C["🔍 OCR PDF (if needed)<br/>(pdftotext check → ocrmypdf)"]
    C --> D["✨ Smart Rename<br/>(Local Ollama text + vision fallback)"]
    D --> E["📁 Optional Actions<br/>(Move/Copy · Shell Script)"]
    E --> F["🔔 macOS Notification<br/>& One-Click Undo Log"]
```

1. **Watches only new arrivals by default** — Enabling a rule snapshots existing files so nothing in your folder is unexpectedly touched. Files that arrive later while FolderMonitor is closed or paused are caught up on when it's running again. Whenever you want to catch up on older files, click **Process Existing Files**.
2. **Waits for scanners and cloud sync to finish** — Ignores hidden and sync temp files (`.tmp`, `.part`, `.SynologyWorkingDirectory`, `.ocr_tmp`, `.DS_Store`), detects cloud Files-On-Demand placeholders, and verifies PDF headers (`%PDF-`) and trailers (`%%EOF`) before processing.
3. **Runs an ordered, composable pipeline** — Reorder, enable, or disable actions per folder, and preview changes safely with **Test on Sample File… (Dry Run)** before touching a single real document.
4. **Lives quietly in your menu bar** — Close the Settings window anytime and FolderMonitor stays running in the background with optional Launch at Login.

---

## Screenshots

### Per-Folder Rules & Ordered Action Pipeline
Configure multiple watched folders with extension filters, regex matching, drag/reorderable actions, and a built-in **Test on Sample File…** dry-run previewer.

<p align="center">
  <img src="docs/images/rule-pipeline.png" width="880" alt="FolderMonitor Rule Configuration and Action Pipeline" />
</p>

### Menu Bar Popover & Activity Log with One-Click Undo
Monitor live status, pause/resume watching, reveal processed files in Finder, or revert any rename or move with a single click.

<p align="center">
  <img src="docs/images/menubar-popover.png" width="380" alt="FolderMonitor Menu Bar Popover" />
</p>

<p align="center">
  <img src="docs/images/activity-log.png" width="880" alt="FolderMonitor Activity Log with One-Click Undo" />
</p>

### Local Ollama AI & Tool Health Checks
Pick any model installed on your local or LAN Ollama server, tune sync stability timing, and verify Homebrew OCR prerequisites at a glance.

<p align="center">
  <img src="docs/images/general-settings.png" width="880" alt="FolderMonitor General and Local AI Settings" />
</p>

---

## Key Features

- **100% Local & Private AI**: Connects directly to your local (or LAN) [Ollama](https://ollama.com) server (`http://127.0.0.1:11434` by default). Automatically strips reasoning blocks (`<think>`), enforces JSON output, supports Page-1 vision fallback for image-only scans, and instructs the model never to embed SSNs or full account numbers in filenames.
- **Smart OCR Only When Needed**: Inspects each PDF page with `pdftotext` (falling back to Apple `PDFKit`). Already-searchable PDFs are skipped immediately; image-only or mixed PDFs run `ocrmypdf --skip-text --deskew --rotate-pages` in a local system temp directory and atomically replace the original so cloud sync clients never churn on temporary files.
- **Composable Action Pipeline**:
  | Action | What It Does |
  |---|---|
  | **OCR PDF (if needed)** | Checks text layer per page; configurable deskew, auto-rotate, PDF/A output type, force re-OCR, and `.bak` backup |
  | **Smart Rename with Ollama** | Formats as `YYYY-MM-DD - Title`, `YYYY-MM-DD_Title`, `Title Only`, or custom `{date}`/`{title}` templates with collision deduplication (` (2)`) and per-rule model override |
  | **Move or Copy File** | Moves or copies processed files with conflict policies (`rename`, `skip`, `overwrite`) and an **unmounted `/Volumes/...` safety guard** that refuses to create phantom directories if a NAS share is disconnected |
  | **Run Shell Script** | Executes `/bin/zsh` scripts receiving the file path as `$1` plus `FM_FILE_PATH`, `FM_ORIGINAL_PATH`, `FM_FILE_NAME`, `FM_FOLDER_PATH`, `FM_RULE_NAME`, `FM_OCR_PERFORMED`, and `FM_RENAMED` |
  | **macOS Notification** | Sends native macOS notifications on completion and/or errors |
- **Loop-Proof & Reversible**: Tracks self-initiated writes/inodes so OCR and renaming never re-trigger the watcher, and keeps persistent rename/move history with one-click **Undo**.
- **Retries Failures**: If Ollama or a destination is unavailable, the file is retried automatically (after 1, 5, and 15 minutes, then 1 and 6 hours), or on demand with **Retry** in the Activity Log. Rules that already ran a script or made a copy are only retried by hand, so side effects don't repeat.
- **Native SwiftUI Footprint**: Built with Swift 6, SwiftUI, FSEvents, PDFKit, and `SMAppService` — no Electron runtime or background Docker containers required.

---

## Quick Start

### Option A: Download the `.dmg` Installer (Recommended)

1. Download the latest Universal macOS installer (**Apple Silicon + Intel**) from **[GitHub Releases](https://github.com/cmd-christopher/FolderMonitor/releases/latest)**.
2. Open the `.dmg` and drag **FolderMonitor** into your **Applications** folder.
3. Because this open-source build is ad-hoc signed rather than Apple Developer notarized, clear macOS quarantine once in Terminal before first launch:
   ```bash
   xattr -cr /Applications/FolderMonitor.app
   ```
4. Launch **FolderMonitor** from Applications or Spotlight.

### Option B: Build From Source (Xcode Required)

```bash
git clone https://github.com/cmd-christopher/FolderMonitor.git
cd FolderMonitor

# Build release FolderMonitor.app (with generated AppIcon.icns) and install to /Applications
./scripts/build_app.sh --install

# Or build a Universal drag-to-Applications DMG locally
./scripts/build_dmg.sh --universal

# Launch FolderMonitor
open /Applications/FolderMonitor.app
```

### Install OCR & Local AI Prerequisites

- **macOS 14 (Sonoma) or later**
- **Homebrew OCR tools** (for the OCR PDF action):
  ```bash
  brew install ocrmypdf poppler tesseract
  ```
- **Local Ollama** (for Smart Rename):
  Install [Ollama](https://ollama.com) and pull any capable local model (vision-capable models also enable Page-1 image fallback):
  ```bash
  ollama pull gemma3:12b
  # or: ollama pull qwen2.5:14b / ollama pull llama3.2
  ```

### Configure Your First Folder

1. Click **Add Watched Folder…** in the sidebar and choose your scanner or inbox folder (if you have `~/SynologyDrive/Scanner`, a one-click preset appears automatically).
2. Confirm your Ollama model and tool paths under **General & AI**.
3. Click **Test on Sample File…** with **Dry Run Preview** enabled to verify OCR detection and Ollama's suggested filename without modifying anything.
4. Close the window anytime — FolderMonitor stays active in the menu bar. Enable **Launch FolderMonitor automatically at login** under **General & AI** to survive reboots.

---

## Development & Testing

FolderMonitor is split into a pure, testable Swift library (`FolderMonitorCore`), the SwiftUI macOS app target (`FolderMonitorApp`), and a Swift Testing suite (`FolderMonitorCoreTests`).

```bash
# Run all unit and integration tests (includes real ocrmypdf & FSEvents tests)
swift test
```

*(If your active `xcode-select` points to Command Line Tools instead of Xcode, prefix with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`.)*

### Data Storage Locations

- **Configuration:** `~/Library/Application Support/FolderMonitor/config.json`
- **Activity & Undo History:** `~/Library/Application Support/FolderMonitor/history.json`
- **Processed File State:** `~/Library/Application Support/FolderMonitor/processed_state.json`

---

## License

Released under the [MIT License](LICENSE).
