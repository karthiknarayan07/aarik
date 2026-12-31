# Aarik — Product Strategy, Market Research & Expansion Roadmap

**Role:** Product Owner Analysis & Master Product Blueprint  
**Date:** 2026-12-03  
**Status:** Proposed Product Direction  

---

## 1. Executive Diagnosis: Why Aarik Feels "Basic" Today

Aarik currently has an **exceptionally well-engineered foundation**, yet **weak everyday product pull**.

### What Aarik Actually Has Today (Observed in Codebase)
- **Clean modular architecture:** Strict one-way boundaries (`Apps -> Tools -> Core`) with Swift 6 strict concurrency, Apple Silicon native execution, zero third-party dependencies besides Sparkle, and an offline/zero-telemetry guarantee.
- **Unusually strong safety guarantees (`STABILITY.md`):** Atomic `.partial` writes (`AtomicOutput`), verify-before-replace (`MetadataDiff`, `PhotoSaver`), Trash/Recently Deleted only (no silent overwrite or permanent delete), stall watchdogs, thermal/battery pressure throttling, and iCloud lazy download without pre-fetching entire libraries.
- **Two narrow tools:**
  1. **`Convert`** (`Packages/Tools/Convert`): Shrinks/compresses Photos & local videos (preserving Dolby Vision RPU + metadata) and converts/resizes images/Live Photos, with Quick Runs (Dock, Menu Bar, Finder Services, Shortcuts) and on-device Apple Intelligence helpers (`Ask`, `Why?`, `Smart Picks`).
  2. **`PDFTool`** (`Packages/Tools/PDF`): 5 basic actions (Lock, Unlock, Merge, Extract Pages, Rotate Pages) plus basic iOS camera scanning (`PDFScanWriter`) and a Merge Shortcut.

### Why Users Still Experience It as Basic (The 5 Core Gaps)
1. **Low-frequency "chore" syndrome:** Shrinking 4K iPhone videos to save iCloud storage is something a normal person does **once every 3–6 months** when Apple warns their storage is full. Apps without a *daily* hook get forgotten or uninstalled.
2. **An unfinished PDF tool that fails real-world documents:** `PDFTool` covers only 5 basic operations, runs *outside* `JobQueue` (`PDFWorkspace` is separate), and explicitly refuses PDFs with forms, annotations, outlines, or signatures (`PDFStructuralSafety`). Real users open PDF tools for **Compress PDF**, **OCR**, **Split**, **Reorder/Delete**, **Sign/Fill**, **Redact**, and **PDF ↔ Image/Office** — the top workflows driving millions of daily visits to iLovePDF and PDFgear.
3. **One-sided positioning ("Archive-only" vs. "Share-ready"):** Aarik's current promise is *"keep everything"*. That is great for personal archiving, but **50% of daily file work is preparing files to send to other people** (email, Slack, Discord, WhatsApp, government portals, Reddit), where users want the *exact opposite*: **strip GPS/EXIF/author metadata**, **hit an exact MB cap** (e.g., 2 MB / 8 MB / 25 MB), **convert HEIC/MOV to universal JPEG/MP4/GIF**, and **burn in redactions**.
4. **Siloed entry points instead of a Unified File Studio:** Dropping a PDF vs. a video vs. an audio file does not land in one intelligent workspace. There is no clipboard auto-optimizer, no watched-folder automation, no multi-step workflow ("Recipes"), and no Mac ↔ iOS local handoff.
5. **High adoption friction:** Unsigned ad-hoc DMG (`xattr -dr com.apple.quarantine` required), no Mac App Store / Homebrew distribution, no public iOS TestFlight/App Store release, and no "instant value" dashboard beyond video/image savings.

---

## 2. Market Research Synthesis (2025–2026)

Research across `r/macapps`, `r/mac`, `r/ApplePhotos`, `r/iosapps`, Setapp utility trends, and competitor products reveals **five clear market truths**:

### 2.1 Why Users Hate Current Solutions
| Category | Incumbents | Verified User Pain Points |
|---|---|---|
| **Web PDF & Converters** | iLovePDF, Smallpdf, CloudConvert | **Privacy anxiety** (uploading tax returns, contracts, IDs to third-party servers), strict file-size/daily limits, aggressive paywalls, useless offline on flights/restricted networks. |
| **Desktop PDF Suites** | Adobe Acrobat Pro, UPDF | **Subscription fatigue**, slow bloated Electron/legacy UIs, background daemons, confusing upsells. (Why free/local **PDFgear** and self-hosted **Stirling-PDF** exploded in popularity.) |
| **iCloud & Media Compressors** | App Store "Phone Cleaners", KeepFeather, HandBrake | Native Apple Photos **cannot sort by file size**; "Optimize Storage" offloads cause apps to fail with unreadable-file errors; shady iOS cleaners charge predatory weekly subscriptions; HandBrake is too technical and not Photos-aware. **Critical edge case:** when iCloud is 100% full, Apple skips Recently Deleted and permanently deletes originals unless handled carefully. |
| **Daily Mac Utilities** | Clop, Permute, LosslessCut, MacWhisper, Hazel, ImageOptim, ExifTool | Users must install, learn, update, and pay for **8 to 12 separate single-purpose apps** ($15–$65 each) to cover compression, format conversion, trimming, transcription, OCR, duplicate cleanup, EXIF scrubbing, and folder automation. |

### 2.2 What Makes Users Fall in Love & Use an App Daily
1. **Zero-thought background magic (The *Clop* effect):** Users rave about Clop not because of its settings window, but because it **watches the clipboard, screenshots, and Downloads/Desktop folders** — you copy an 8 MB PNG screenshot and paste a crisp 350 KB image into Slack 1 second later without ever opening an app.
2. **Instant drag-and-drop simplicity (The *Permute* & *LosslessCut* effect):** Drop any media/document, pick one plain-English outcome, done. Lossless video trimming/splitting takes 1 second with zero re-encoding.
3. **Private on-device AI with tiny app footprint (The *MacWhisper* + Apple Silicon effect):** Users increasingly refuse cloud transcription/OCR/AI tools for meetings, legal docs, and personal notes. In **macOS 26 & iOS 26**, Apple's native **`SpeechAnalyzer`** (`SpeechTranscriber` + `SpeechDetector` with OS-managed `AssetInventory`), **VisionKit / Vision OCR**, and **`FoundationModels`** allow Aarik to deliver fast offline transcription, OCR, semantic search, and smart naming with **zero bundled multi-GB model weights**.
4. **Trust through transparency & reversibility:** On Reddit, users abandon duplicate cleaners and converters that silently drop quality, corrupt EXIF capture dates (replacing capture time with import time), or delete the wrong file. Aarik's existing `STABILITY.md` architecture is a massive competitive moat if extended across *every* new tool.

### 2.3 Strategic Positioning for Aarik
> **Product Identity:** **Aarik is the private, native Apple-Silicon Studio for everything you do with files, media, and documents — offline, fast, and reversible.**

Instead of competing as "just an iPhone 4K video shrinker with 5 PDF buttons", Aarik becomes **one unified offline toolbox replacing 8 everyday Mac/iOS utilities**:
- **Clop + ImageOptim** (instant clipboard/screenshot/folder optimization)
- **Permute + LosslessCut** (universal media convert, trim, extract audio, GIF)
- **KeepFeather + PhotoSweeper** (iCloud/Photos size audit, lossless-looking shrink, near-duplicate & clutter cleanup)
- **iLovePDF / PDFgear / PDFify** (compress, Vision OCR, merge, split, reorder, sign, fill, true redact, convert)
- **MacWhisper** (local `SpeechAnalyzer` transcription & subtitles)
- **ExifCleaner + NameChanger + Hazel-lite** (privacy scrubbing, date repair, smart batch rename, watched-folder recipes)

### 2.4 Non-Goals & Tool Boundaries (Complementing Vorssaint)
- **Do not duplicate Vorssaint:** The primary user already uses **Vorssaint**, so do **not** invest in building new tools or utilities that replicate what Vorssaint already does well (including standalone audio tooling or overlapping single-purpose utilities).
- **Focus on complementary strengths:** Prioritize workflows where Aarik adds distinct native Apple-ecosystem value — deep **Apple Photos & iCloud-safe** 4K video/image shrinking with verified metadata preservation, unified **Mac + iPhone/iPad** parity (iOS Share Extension, Live Activities, Control Center, Photos Audit), **zero-friction UX simplification** (Control Center hub, floating HUDs, Drop Shelf, Global Quick Launcher), multi-step **Workflow Recipes**, **Autopilot** watched folders, and **offline privacy/PDF/storage** workflows built on Aarik's `STABILITY.md` guarantees.

---

## 3. Product Architecture: Turning Aarik into a Large, Cohesive Platform

To grow into a large multi-tool suite without becoming bloated or breaking `Apps -> Tools -> Core`:

```
┌─────────────────────────────────────────────────────────────────────────┐
│ 1. DAILY ENTRY SURFACES (Always reachable without opening full app)    │
│    Universal Drop Zone • Clipboard Guard • Watched Folders • Share Ext  │
│    Command Palette (⌘K) • Shortcuts / Siri • Finder Quick Actions       │
└────────────────────────────────────┬────────────────────────────────────┘
                                     ▼
┌─────────────────────────────────────────────────────────────────────────┐
│ 2. UNIFIED ENGINE & AUTOMATION LAYER (AppCore + AppServices)            │
│    Unified JobQueue • ActionRouter (UTType → Tools) • Workflow Recipes  │
│    AtomicOutput & Verify Gate • PressureCoordinator • Local Continuity  │
└────────────────────────────────────┬────────────────────────────────────┘
                                     ▼
┌─────────────────────────────────────────────────────────────────────────┐
│ 3. SIX FEATURE SUITES (Each an isolated Tool module in Packages/Tools)  │
│  [Media Studio]  [PDF Workbench]  [Audio & Voice]                       │
│  [Library Hygiene]  [Privacy & Rename]  [File & Dev Utilities]          │
└────────────────────────────────────┬────────────────────────────────────┘
                                     ▼
┌─────────────────────────────────────────────────────────────────────────┐
│ 4. ON-DEVICE INTELLIGENCE (Packages/Core/Assistant + Vision + Speech)   │
│    FoundationModels • SpeechAnalyzer • Vision OCR & FeaturePrints       │
└─────────────────────────────────────────────────────────────────────────┘
```

### Key Product Principle: Two Explicit Safety Modes
Every tool that modifies or exports files operates under one of two user-chosen intents:
1. **Archive Mode (Default for Library/Originals):** Preserve every piece of metadata (EXIF, GPS, Dolby Vision, ICC, dates, albums), verify read-back, Trash/Recently Deleted only.
2. **Share-Safe Mode (Default for Quick Share / Portal Uploads):** Intentionally scrub identifying metadata (GPS, serial numbers, author, hidden XMP), flatten annotations/redactions, enforce target MB limits, and output universally compatible formats (`JPEG`, `MP4 H.264`, `PDF`).

---

## 4. Comprehensive Feature & Tool Catalog

### Suite 1: Media Studio (`Convert` Evolved)
*Current state: 4K→1080p video downscale, bitrate compress, image resize/format convert, Live Photos.*  
*What is needed to make it best-in-class:*

| Feature | Why Users Need It | Implementation Notes |
|---|---|---|
| **Share-Ready Target File Size for Video** | "Shrink this 90 MB clip under 10 MB for Discord / 25 MB for Email / 16 MB for WhatsApp." Currently only Image has `targetByteSize`. | Two-pass bitrate calculation + verify/retry in `VideoDownscaler` (`MediaEngine`). |
| **Lossless Video Trim, Cut & Split** | Users hate opening iMovie/Final Cut just to chop 5 seconds off a screen recording or split a long clip. LosslessCut is beloved for instant zero-reencode cuts. | `AVAssetExportSession` / `AVAssetReader`+`Writer` passthrough (`kCMTimeRange`) preserving Dolby Vision & metadata without re-encoding. |
| **Extract Audio & Mute Video** | Pull audio out of a lecture/video (`.m4a`/`.mp3`) or strip awkward mic audio before sharing a screen recording. | Audio track passthrough/transcode or strip audio track in `MediaEngine`. |
| **Video → GIF / Animated WebP / APNG** | Top daily workflow for developers, designers, and product teams sharing demos in GitHub PRs, Slack, and Notion. | Palette/frame-rate controlled `ImageIO` animated export + size estimate. |
| **Interactive Quality Compare (Video & Image)** | Users don't trust compression until they *see* 4K vs 1080p or HEIC 80% side-by-side. | Split-slider / scrubbable frame-accurate compare view (upgrade `CompareSheet`). |
| **Universal Format & Container Matrix** | Permute-style "drop anything → get anything": `MOV/MP4/M4V/HEVC/H.264/ProRes`, frame-rate & speed change (2x timelapse), HDR-to-SDR tone-map preview, batch frame/thumbnail extractor. | Extend `DownscaleSpec` → `MediaTransformSpec`. |
| **iCloud 100%-Full Guardrail** | Prevent the Apple Photos edge case where deleting originals at 100% iCloud capacity bypasses Recently Deleted. | Pre-check available storage / warn clearly before `OriginalsDeleter` triggers if quota risk detected. |

---

### Suite 2: Document & PDF Workbench (`PDFTool` Upgraded)
*Current state: Lock, Unlock, Merge, Extract Pages, Rotate Pages + basic iOS scanner.*  
*What is needed to rival iLovePDF, PDFgear, and Stirling-PDF offline:*

| Feature | Why Users Need It | Implementation Notes |
|---|---|---|
| **Compress PDF (with Target Size)** | #2 most-used PDF tool globally. Scanned PDFs balloon to 40 MB and fail visa/bank/university upload portals (often 2–5 MB caps). | Re-encode embedded raster images via `CoreGraphics`/`ImageIO` (configurable DPI 72/150/300 + JPEG quality), strip redundant metadata, preview estimated size. |
| **On-Device Vision OCR (Searchable PDF + Text Export)** | Turn camera scans, receipts, and image PDFs into selectable, searchable text — zero cloud uploads. | Apple `Vision` (`VNRecognizeTextRequest`) embedding an invisible selectable text layer into PDF pages, plus 1-click Copy Text / Export `.txt` / `.md`. |
| **Visual Page Organizer (Split, Reorder, Delete)** | Users want to drag pages to reorder, delete junk cover/blank pages, and split a 50-page PDF into separate files (every N pages, by range, or one file per page). | Upgrade `PDFActionView` thumbnail grid with drag-reorder, multi-delete, and multi-file split output. |
| **PDF ↔ Images & Document Conversions** | Convert photos/screenshots into a clean multi-page PDF (with page size A4/Letter/Fit & margins), or export PDF pages as crisp PNG/JPEG/TIFF. Also **Markdown / HTML / RTF / WebArchive → PDF**. | `CoreGraphics` / `PDFKit` + `WKWebView` / `NSAttributedString` (zero third-party deps). |
| **Fill, Sign & Stamp** | Signing contracts/forms offline without Adobe Acrobat. Store reusable local signatures/initials in Keychain/secure local store (never synced), date stamps, text boxes. | PDF annotation overlay + optional **Flatten to Static PDF** so recipients cannot move signatures. |
| **True Irreversible Redaction** | Drawing a black rectangle in Preview is famously insecure (text stays selectable underneath!). | Rasterize/scrub underlying PDF text & vector objects inside redacted bounding boxes, verified by text re-inspection. |
| **Safe Handling of Complex PDFs** | Currently `PDFStructuralSafety` blocks any PDF with annotations, outlines, or forms. Real-world PDFs almost always have links/bookmarks/annotations. | Support safe preservation where possible, and offer an explicit **"Flatten Copy (Keep Visuals, Drop Interactive Fields)"** choice instead of hard-blocking the user. |
| **Watermark & Page Numbers** | Add confidential/draft diagonal watermarks or Bates/page numbering for legal/academic packets. | `PDFPage` CoreGraphics stamp pass. |

---

### Suite 3: Audio & Voice Studio (`AudioTool` — New)
*Leverages Apple's macOS 26 / iOS 26 `SpeechAnalyzer` for an unfair native advantage.*

| Feature | Why Users Need It | Implementation Notes |
|---|---|---|
| **Offline Transcription (`SpeechAnalyzer`)** | Turn Voice Memos, interviews, lectures, and videos into accurate text offline — competing directly with MacWhisper ($64) without shipping multi-GB model weights inside the app. | New `SpeechPipeline` in `Packages/Core` using `SpeechTranscriber` + `AssetInventory` (OS downloads & caches models transparently). |
| **Subtitle Generator & Burner (`.srt` / `.vtt`)** | Creators and students want instant subtitles from any video, plus an option to mux soft subtitles or burn captions in. | Timestamped transcript segments → `.srt`/`.vtt` export or `AVAssetWriter` track/overlay. |
| **On-Device Meeting/Lecture Summary** | Turn a 45-minute transcript into key takeaways, action items, and a clean title completely offline. | Feed transcript chunks into `Assistant` (`FoundationModels`), gated cleanly behind `AssistantAvailability`. |
| **Silence Trimmer & Audio Cleanup** | Remove awkward dead air from voice recordings (`SpeechDetector` VAD) and normalize loudness. | `SpeechDetector` timestamps + `AVAudioEngine` / `AVAssetExportSession`. |
| **Audio Format & Bitrate Converter** | Convert `.wav`/`.aiff`/`.flac`/`.caf` ↔ `.m4a` (AAC/ALAC) / `.mp3` / `.opus`, plus ringtone trimming (`.m4r`). | `AVAudioConverter` / `AudioToolbox`. |

---

### Suite 4: Library Hygiene & Deduplication (`CleanerTool` — New)
*Solves the #1 complaint on `r/ApplePhotos` & `r/macapps` without predatory cleaner subscriptions.*

| Feature | Why Users Need It | Implementation Notes |
|---|---|---|
| **Exact & Near-Duplicate / Burst Cleaner** | Apple Photos' built-in Duplicates album misses burst shots, near-identical poses, and WhatsApp re-saves. Users want smart "best shot" selection (sharpest focus, open eyes, highest resolution). | On-device `VNGenerateImageFeaturePrintRequest` cosine similarity + Laplacian sharpness / face-quality scoring (`Vision`). Never auto-deletes: presents grouped side-by-side review → `OriginalsDeleter` / Trash. |
| **Library Bloat & Clutter Audit** | Show *all* wasted space at a glance: **Oversized 4K Videos**, **Giant Screen Recordings**, **Old Screenshots (>30 days)**, **Blurry/Pocket Shots**, **Live Photos whose video is static**, **RAW+JPEG pairs**. | Extend `SavingsAnalyzer` & `OverviewSummary` into a holistic **Storage Health Dashboard**. |
| **Live Photo Still-Only Reclaim** | Many Live Photos were accidental captures where the 3-second `.mov` wastes 3–5 MB for no meaningful motion. Convert selected Live Photos to pure HEIC stills safely. | Already half-specced in `ImageConversion` (`livePhotoMode = .stillOnly`); surface as a bulk Hygiene action! |
| **Large Folder / External Drive Treemap** | Quickly find what folders/media on a Mac or external SSD are eating 200 GB before deciding what to shrink or trash. | Fast recursive `URLResourceKey.totalFileAllocatedSizeKey` scanner in `LocalLibrary`. |

---

### Suite 5: Privacy, Metadata & Batch Rename Lab (`MetadataTool` — New)
*Captures the huge ExifTool / ExifCleaner / A Better Finder Rename audience with zero Terminal commands.*

| Feature | Why Users Need It | Implementation Notes |
|---|---|---|
| **Share-Safe Metadata Scrubber** | Strip GPS coordinates, camera serial numbers, lens/device identifiers, and PDF Author/Creator tags in batch before posting online or emailing clients. | Reuse `MetadataInventory` + `ImageIO`/`AVFoundation`/`PDFKit` rewrite with post-scrub verification ("0 location/device tags remaining"). |
| **Metadata Inspector & Diff Viewer** | Power users want to inspect *every* EXIF, IPTC, XMP, QuickTime, Color Profile, and PDF attribute of any file, and compare two files side-by-side. | Expose Aarik's existing `MetadataInventory` & `MetadataDiff` directly as a first-class Inspector tool! |
| **Batch Capture-Date & Timezone Fixer** | Fix thousands of WhatsApp/Messenger/scanned/recovered photos where `Date Created` was overwritten by today's import date, or shift timestamps by ±hours after travel. | Rewrite EXIF `DateTimeOriginal` + QuickTime creation date + filesystem `creationDate` atomically. |
| **Smart Batch Renamer (with AI & EXIF)** | Rename `IMG_4211.MOV` or `Scan_003.pdf` using structured tokens (`{YYYY-MM-DD}_{City}_{Camera}`) or **On-Device Smart Naming** (reads PDF/receipt text via Vision + `FoundationModels` to suggest `2026-11-14_Acme_Invoice_420.pdf`). | Dry-run preview table, collision-proof atomic rename, full **Undo** history! |

---

### Suite 6: Everyday File & Developer Utilities (`FileLabTool` — Later Phase)
*Turns Aarik into a true "Swiss Army Knife" Mac/iOS workspace alongside DevToys/Keka/CleanShot helpers.*

- **Smart Archive & Encrypted Vaults:** Create/extract `.zip`, `.tar.gz`, password-protected `.zip` (AES-256) cleanly without macOS `.DS_Store` clutter (`AppleArchive` framework — zero third-party deps!).
- **QR & Barcode Studio:** Generate crisp SVG/PNG QR codes (Wi-Fi, URL, vCard) and decode QR/barcodes from dropped images or screen captures (`CoreImage` + `Vision`).
- **File Integrity & Diff:** Instant SHA-256 / SHA-512 checksum generator & verifier for downloaded DMGs/ISOs, plus visual image diff and text/PDF page diff.
- **Screen Text Grabber (Quick OCR Hotkey):** Global Mac shortcut (`⌘⇧2` or configurable) to drag a region on screen and copy text instantly offline via `Vision` (like TextSniper).

---

## 5. Daily-Use Platform Capabilities (The "10x Usability" Multiplier)

Features alone don't make a product great — **how effortlessly they fit into the user's day** does. These cross-cutting capabilities turn Aarik from an app you open manually into an indispensable OS layer:

### 5.1 Universal "Drop Anything" & Floating Shelf (Mac)
- **Smart Action Router:** Drop *any* combination of videos, images, audio, PDFs, or folders onto the Menu Bar icon, Dock icon, or a floating **Drop Shelf** (pop-out drawer near screen edge when dragging files, inspired by Dropover/Yoink).
- Instead of silently running one hard-coded tool, show a fast, keyboard-navigable **Action Pill**: e.g., drop a `.pdf` → `[Compress <5 MB] [OCR Searchable] [Merge] [Lock]`; drop a `.mov` → `[Shrink 1080p] [Trim] [Make GIF] [Transcribe]`.

### 5.2 Clipboard Guard ("Copy Large, Paste Small" — Mac)
- Opt-in menu bar toggle: **Optimize Clipboard Automatically** (or show a tiny non-intrusive HUD pill for 3 seconds after copying an image/screenshot):
  - Shrinks bloated 8 MB Retina PNG screenshots to 350 KB WebP/JPEG/PNG automatically before pasting into Slack/GitHub/Linear.
  - Optional **"Strip EXIF on Copy"** toggle for privacy-conscious users.
  - Optional **"OCR Text from Clipboard Image"** 1-click button.

### 5.3 Watched Folders ("Autopilot" — Mac)
- Let users attach rules to `~/Desktop`, `~/Downloads`, or any folder:
  - *Example 1:* "When a Screen Recording lands on Desktop → compress to 1080p MP4 + move original to Trash after 24h."
  - *Example 2:* "When a PDF lands in `~/Documents/To File` → run Vision OCR + smart-rename `{Date}_{Vendor}`."
  - *Example 3:* "When PNG screenshots > 2 MB appear → optimize losslessly in place (keep copy in Archive if enabled)."
- Runs safely through `JobQueue` with `PressureCoordinator` (pauses on low battery/thermal heat) and `STABILITY.md` verification.

### 5.4 Multi-Step Workflow Recipes (Mac & iOS)
- Let users chain tools into reusable **Recipes** (available in UI, Menu Bar, Finder Quick Actions, and Shortcuts):
  - **Example Recipe — "Client Delivery":** `Merge PDFs` → `OCR Searchable` → `Compress < 5 MB` → `Strip Author Metadata` → `Save to Desktop`.
  - **Example Recipe — "Share iPhone Clip":** `Trim` → `Downscale 1080p H.264` → `Strip GPS Location` → `Copy / Share`.
  - **Example Recipe — "Lecture Pack":** `Extract Audio` → `Transcribe (.md + .srt)` → `FoundationModels Summary`.
- Recipes save as portable JSON files so users can share them.

### 5.5 Local Mac ↔ iPhone Continuity Bridge (Offline Peer Handoff)
- Many users have a **Mac with Apple Silicon** and an **iPhone full of 4K videos / scanned docs**, and either don't pay for iCloud+ or hate waiting for slow iCloud uploads/downloads.
- Add **Local Studio Handoff** (via Bonjour / `MultipeerConnectivity` / local Wi-Fi):
  - Browse or pick heavy 4K videos / batches on iPhone → stream directly to Aarik on your Mac over local Wi-Fi → Mac encodes at blazing Apple Silicon speed → pushes verified smaller files or transcripts back to iPhone. **Zero cloud, zero iCloud dependency.**

### 5.6 Unified Command Palette (`⌘K`) & On-Device Assistant
- Today's `Ask` sidebar is scoped only to querying the Convert library.
- Upgrade `Assistant` into a **global `⌘K` Command + Natural-Language Bar** across all suites:
  - *"Compress this PDF under 2 MB and remove metadata"* → builds and previews the exact Recipe.
  - *"Find blurry or burst photos from October and show how much space they waste"* → opens Cleaner audit.
  - *"Transcribe last 3 voice memos in Downloads"* → queues `AudioTool`.

---

## 6. Required Architectural & Codebase Changes

To support this roadmap cleanly while honoring every constraint in `AGENTS.md`, `STABILITY.md`, and `PERFORMANCE.md`:

| Area | Current State | Required Change |
|---|---|---|
| **Home / App Shell** (`Apps/macOS`, `Apps/iOS`, `AppUI`) | App opens on Convert's savings dashboard (`MacShell`, `IOSRootView`). App-level screens forbid tool names (`scripts/text-lint.py`). | Evolve Home into a true **Multi-Suite Command Center**: Universal Drop Target, Storage/Clutter Health Audit, Quick Recipes, and Recent Results across all tools. Update `app-level-screens.txt` / copy guidelines as Aarik transitions from single-tool wrapper to unified studio. |
| **PDF Queue Integration** (`Packages/Tools/PDF`, `AppCore`) | `PDFWorkspace` runs outside `JobQueue`; only holds one pending result at a time (`STABILITY.md`). | Split ephemeral credential ops (Lock/Unlock — memory-only passwords, foreground) from batchable ops (Compress, OCR, Merge, Split, Images↔PDF) so batch PDF ops enter `JobQueue`, survive relaunch, show Dock/Menu Bar/Live Activity progress, and participate in Recipes. |
| **Universal Action Router** (`Packages/Core/AppServices`, `QuickRunService`) | `QuickRunService` is coupled to `Convert` (`ShrinkVideosIntent`, media types). | Extract a generic `ActionRouter` in `AppServices` that maps dropped `UTType`s / clipboard payloads to registered `Tool` capabilities (`[ToolAction]`) across Convert, PDF, Audio, Metadata, and Recipes. |
| **Shared Apple Intelligence & Vision/Speech Engines** (`Packages/Core`) | `Assistant` only wraps `LanguageModelClient`; `MediaEngine` only does Video/Image conversion. | Add `VisionEngine` (OCR, `VNGenerateImageFeaturePrintRequest` similarity, blur/face quality, barcode/document detection) and `SpeechEngine` (`SpeechAnalyzer` / `SpeechTranscriber` / `SpeechDetector`) inside `Packages/Core` so PDF, Cleaner, Audio, and Metadata tools share them with zero duplicate code. |
| **Background Watchers** (`Apps/macOS` / `AppServices`) | No clipboard or folder watching exists. | Add opt-in `ClipboardGuard` (`NSPasteboard` changeCount polling/observer) and `FolderWatcher` (`DispatchSourceFileSystemObject` / `FSEvents` with security-scoped bookmarks) behind Mac-only capability seams. |
| **Local CLI (`devtool` → `aarik` CLI)** (`Packages/Core`) | `devtool` exists only as an internal engine test harness. | Expose a clean optional CLI installed from Settings (`aarik shrink`, `aarik pdf compress`, `aarik pdf ocr`, `aarik transcribe`, `aarik scrub`) reusing the exact `Packages/Tools` logic for developers and power users. |

---

## 7. Distribution, Trust & Sustainability Strategy

Even a 10/10 feature set will fail if nobody can install or trust the app:

1. **Developer ID Signing & Notarization (Immediate P0 Blocker):**
   - Today's README instructs users to bypass Gatekeeper via Privacy & Security or `xattr -dr com.apple.quarantine`. Most mainstream Mac users abandon an app immediately at *"Apple cannot verify this app is free of malware"*, and unsigned builds break Shortcuts/Services/Photos permissions on every Sparkle update.
   - **Action:** Obtain Apple Developer Program membership ($99/yr), notarize GitHub DMGs, publish a **Homebrew Cask** (`brew install --cask aarik`), and open an **iOS TestFlight / App Store** channel.
2. **Sustainable Business Model (Without Violating Privacy/Open-Source Trust):**
   - Keep the **offline, zero-telemetry, zero-account** promise permanent (this is Aarik's strongest differentiator on Reddit & Hacker News).
   - Proven indie model (used by IINA, Maccy, LocalSend, Ice, Keka):
     - **macOS:** Free & open-source DMG + Homebrew from GitHub (builds massive word-of-mouth and contributor momentum).
     - **iOS / Mac App Store:** Paid upfront ($9.99–$19.99 one-time "Supporter / App Store Convenience Edition") or optional one-time Supporter Pack — zero subscriptions, zero ads.
3. **OS Requirement Strategy (`macOS 26` / `iOS 26`):**
   - Explicitly market *why* Aarik requires macOS 26 / iOS 26: it unlocks **native `SpeechAnalyzer` offline transcription**, **on-device `FoundationModels` smart naming & search**, and **Liquid Glass**, keeping the entire multi-tool app **under ~15–20 MB** instead of bundling 2 GB of Python/FFmpeg/Whisper binaries.

---

## 8. Phased Execution Roadmap (Recommended Sequence)

### Phase 1 — Make Existing Tools Complete & Undeniable (Months 1–2)
- **Goal:** Anyone who tries Aarik for Media or PDF immediately replaces iLovePDF, HandBrake, and ImageOptim.
- **Deliverables:**
  1. **Developer ID signing + Notarization + Homebrew Cask** (unblocks real adoption and fixes permission resets on update).
  2. **PDF Workbench v2:** Compress PDF (with target MB), Vision OCR (searchable PDF + text copy), PDF ↔ Images, Visual Reorder/Delete/Multi-Split, Safe Annotation Flatten, Sign & True Redact.
  3. **Media Studio v2:** Target MB size for Video (Discord/Email/WhatsApp presets), Lossless Trim/Cut & Extract Audio, Video → GIF/WebP, interactive Video/Image Compare slider, iCloud 100%-full replacement safeguard.

### Phase 2 — Daily-Use Habit Hooks & Voice Studio (Months 3–4)
- **Goal:** Users interact with Aarik **every day**, not once a quarter.
- **Deliverables:**
  1. **Universal Drop Shelf & Clipboard Guard (Mac):** Auto-shrink screenshots/clipboard images, 1-click OCR from clipboard, unified drop action pill across all tools.
  2. **Audio & Voice Studio (`SpeechAnalyzer`):** Drag any audio/video → offline transcript, `.srt`/`.vtt` subtitles, silence trim, and optional on-device `FoundationModels` summary.
  3. **Watched Folders ("Autopilot"):** Background rules for Desktop/Downloads/Screenshots.
  4. **iOS App Store / TestFlight Launch:** Full Share Sheet action router (Compress PDF, OCR scan, Scrub GPS & Share, Shrink Video, Transcribe Voice Memo).

### Phase 3 — Large-Scale Library Hygiene & Privacy Suite (Months 5–6)
- **Goal:** Become the definitive Mac + iOS space-reclamation and file-privacy suite.
- **Deliverables:**
  1. **Privacy & Metadata Lab:** Batch EXIF/GPS/PDF scrubber ("Share-Safe"), batch capture-date/timezone repair, smart batch renamer (EXIF + AI receipt/doc naming).
  2. **Library Hygiene & Deduplication:** `VNGenerateImageFeaturePrintRequest` near-duplicate/burst finder, blurry/screenshot/Live Photo clutter audit, folder size radar.

### Phase 4 — Power Platform & Ecosystem (Months 7+)
- **Goal:** Cement Aarik as a flagship "very large" indie platform.
- **Deliverables:**
  1. **Visual Workflow Recipes:** Chain multi-tool pipelines (Save/Export `.aarikrecipe`, run from Menu Bar, Finder, Shortcuts).
  2. **Global `⌘K` Command Bar** across all tools + **Offline Mac ↔ iPhone Local Wi-Fi Transfer** for heavy batch jobs.
  3. **File & Dev Lab:** Encrypted AppleArchive `.zip`, SHA-256 verify, Screen OCR hotkey, Markdown/HTML/Office → PDF, and optional `aarik` CLI.

---

## 9. North Star Success Metrics (Without Telemetry)

Because Aarik is strictly offline with zero analytics, product health is measured through **user-observable outcomes and community signals**:
- **Time-to-First-Win:** < 15 seconds from app launch or file drop to first verified output.
- **Daily Active Hook Adoption:** % of workflow runs triggered from Clipboard Guard, Watched Folders, Menu Bar Drop, or Share Sheet (high-frequency surfaces) vs. manual window opens.
- **Zero Data-Loss Incidents:** 0 reports of corrupted outputs, lost metadata in Archive Mode, or accidental original deletion (`STABILITY.md` invariants maintained across all 6 suites).
- **Community Replacement Rate:** Users organically citing Aarik on `r/macapps`, Hacker News, and Product Hunt as replacing 3+ separate paid/web tools (e.g., iLovePDF + Clop + Permute + MacWhisper).
