# Changelog

All notable changes to this project are listed here. Versions follow [Semantic Versioning](https://semver.org).

## Unreleased

- Fix 7 iOS usability, file-picking, drag-and-drop, and session-lifecycle issues across Studio, Tools, and Outputs:
  - **Multi-Source File & Media Picker (`FileImporterCoordinator`, `ImportSourceCapabilities`):** Offer **Photos & Videos** (via native `PhotosUI` with off-main disk staging), **Browse Files**, **Recent Outputs**, and **Paste from Clipboard** across Studio Home and every compatible tool instead of opening Files only.
  - **Single Cards View per Tool (`IOSToolsCatalogView`, `IOSRootView`, `IOSConvertViews`, `AudioOverviewView`):** Consolidate duplicate list/card suite home screens into one unified cards view, include **Completed** in the Media Studio cards, and remove redundant overview-list detours.
  - **Aligned Dialog, Progress & Empty-State Buttons (`PDFConsentSheet`, `PDFActionView`, `PDFComponents`, `AudioActionView`, `IOSOutputsVaultView`):** Match button styles, heights, capsule shapes, and spacing across the **About PDF Copies** confirmation sheet, progress/banner actions, and empty states.
  - **Eliminate Post-Run Freezes & Reset State on Back Navigation (`PDFToolModel`, `AudioToolModel`, `MetadataToolModel`, `CleanerToolModel`, `FileLabToolModel`, `IOSToolScene.reset(page:)`):** Make `PDFToolModel.isWorking` observable, unlock inputs and add a toolbar **Start Over** action after a run completes, allow immediate new imports/drops without reopening the app, and automatically reset tool state when navigating back while preserving files recorded in the Outputs Vault.
  - **Cross-Tool Output Drag-and-Drop with Compatibility Feedback (`StudioDragSession`, `StudioToolInputCompatibility`, `DragOut`, `IOSToolsCatalogView`, `IOSStudioHomeView`, `IOSOutputsVaultView`, `StudioResultBar`):** Enable dragging tool outputs directly onto Studio Home or any compatible tool card/suite pill in the Tools catalog while graying out unsupported targets in real time.
- Deliver 5 major offline **Video, PDF Layout, Ecosystem Parity & Live Home/Vault** upgrades across macOS, iOS 26, and `studiocli`:
  - **Offline Video Trim & Split Studio** (`VideoTrimStudio`, `VideoTrimStudioView`) in **File & Dev Lab**: interactive multi-frame filmstrip timeline with draggable In/Out handles, chapter split markers, frame-accurate playhead scrubbing, instant lossless passthrough (`AVAssetExportPresetPassthrough`) or re-encode export, and multi-clip collision-free atomic output with `StudioResultBar` chaining.
  - **Offline Video → GIF / Animated PNG Studio** (`VideoGIFStudio`, `VideoGIFStudioView`) in **File & Dev Lab**: trims clips into looping GIF or APNG (`UTType.gif` / `UTType.png`) with configurable FPS, max width, loop count, boomerang reverse mode, live estimated output size meter, and atomic export.
  - **Offline PDF N-Up Sheet Composer, Smart Margin Auto-Crop & Header/Footer Studio** (`PDFPageLayoutStudio`, `PDFPageLayoutStudioView`, plus `PDF N-Up & Auto-Crop` Finder Service) in **PDF**: composes 2-up / 4-up / 6-up / 9-up grid sheets with orientation, gutters, and page borders, auto-crops scanned whitespace margins via per-page luminance bounding boxes, and stamps templated headers/footers (`{page}`, `{total}`, `{filename}`, `{date}`) with live preview and atomic PDF output.
  - **Live Studio Home Active-Work Hero Cards & iOS Outputs Vault Batch Mode:** Surface live running/queued progress hero cards directly on `MacStudioHomeView` and `IOSStudioHomeView` with 1-tap Jump to Queue and per-workspace live status, and add inline search, total size summary, and batch Select mode (Share All / Send Nearby / Remove) to `IOSOutputsVaultView`.
  - **Full Ecosystem & CLI Parity for Data Table Studio & Folder Checksum Manifest:** Wire `.dataTable` and `.checksumManifest` across `StudioUniversalActionLens`, `SmartPasteClassifier`, `MacShell`, `IOSShell` (including `studio-launch://` deep links), and `studiocli` (`studiocli table` and `studiocli manifest generate|verify`).
- Overhaul **Live Status Maintenance & Action Feedback** across every iOS and macOS tool so no operation ever runs silently in the background:
  - **iOS & macOS Media Studio Queue Redirect & Live Status:** Wire `ConvertEnqueueFeedback`, `isPreparingToQueue`, O(1) per-item `LibraryItemJobStatus`, and `ConvertHost` (`openQueue` / `onEnqueued`) hooks into `IOSShell` and `MacShell` — tapping **Convert Now** (or Mac auto-start) immediately redirects to the live **Queue** screen, **Add to Queue** exits select mode cleanly even after `LossConfirmationSheet` / `Replace` prompts (fixing the hidden `jobAccessory` bug on iOS) and shows a 3.5s Liquid Glass toast with a 1-tap **"View Queue"** button, **`LibraryTile`** renders live per-item status badges (`Queued`, `42%` progress pill + bottom progress bar, `Done`, `Kept`, `Failed`) across both iOS and Mac, and persistent **`IOSActiveQueueBanner`** / **`MacActiveQueueBanner`** strips plus a live Queue header card keep progress visible on Photos, Local Files, Overview, and Detail screens.
  - **Global Activity Pill & Non-Colliding iOS Overlays:** Fix the iOS top-edge overlap between `StudioActivityDrawerPill`, `StudioToastOverlay`, and the NavigationBar by docking the Activity Pill above the tab bar and keeping interactive toasts cleanly at the top, add `.allowsHitTesting` guards on Mac toasts, and sync active work from all non-Convert workspaces (`PDF`, `FileLab`, `Cleaner`, `Metadata`, `Continuity Drop`) into `StudioGlobalActivityModel` on both Mac and iOS.
  - **Zero Silent Actions Across PDF, FileLab, Cleaner, Metadata & Continuity Drop:** Add live progress cards, explicit zero-findings completion cards (`"PDFs Match · 0 differences"`, `"All Clean · No duplicates/clutter found"`, `"Folders Are Identical"`, `"Library Looks Clean"`, `"Nothing to move"`), draggable `StudioResultBar` exports (`PDFScanView`, `BatchVisionOCRView`), and `StudioToastCenter` + `StudioHaptics` confirmation across `PDFPageOrganizerView`, `PDFScanView`, `BatchVisionOCRView`, `PDFCompareView`, `VideoCropWatermarkView`, `FileLabActionView`, `CleanerActionView`, `FolderDiffView`, `PhotosDeepHygieneView`, `SmartFolderOrganizerView`, `StorageBreakdownView`, `MediaSpecMatrixView`, and `LocalContinuityDropView`.
- Deliver a 20-item **UX Redesign, Performance/Speed & Cross-Tool Power Upgrade** across macOS, iOS 26, and `studiocli`:
  - **UX & Flow Redesigns (7 items):**
    - Add reusable Liquid Glass **`StudioBeforeAfterSlider`** (`StudioBeforeAfterMetrics`, `StudioBeforeAfterMath`, `StudioComparisonImageLayer`) with draggable split curtain, center haptic detent, `1×`/`2×` zoom, live byte/savings delta pill, keyboard nudging, and VoiceOver adjustable actions, and roll it out across Mac `CompareSheet`, iOS Media Studio (`IOSBeforeAfterCompareSheet`), `ImageStudioView`, `BatchImageWatermarkFrameView`, and `VideoCropWatermarkView`.
    - Redesign **Mac Media Studio (`ConvertUI/Mac`)** across Overview, Trend Charts, Library Tiles, Inspectors, Queue, Local Files, Photos, CompressSheet, OutcomeLists (`.draggable` outputs), and floating `PendingDeletionBar` with `.studioGlassSurface`, `StudioDensity`, `StudioHeroDropCanvas`, and `StudioToastCenter`.
    - Redesign **iOS 26 Media Studio (`ConvertUI/iOS`)** across 19 views with Liquid Glass cards, `StudioHeroDropCanvas`, `.swipeActions` on Queue/Local Files/Search, 1-tap `IOSQuickTargetPills`, thumb-reachable quick-start docks, and live before/after compare sheets.
    - Upgrade **Universal Drop Lens v2, Smart Paste v2 & Context-Aware Output Chaining v2** (`StudioUniversalActionLensEngine`, `SmartPasteClassifier`, `StudioOutputChainTarget.targets(for:)`) with full `.zip` → Archive Peek, PDF → Extract Tables / Outline & Chapters, and image → EXIF Frame routing across Mac and iOS.
    - Add **Persistent Workspace Tabs (`StudioWorkspaceTabStore`)**, `⌘⇧T` Reopen Closed Tab, `⌘1–⌘9` Tab Jump, `"Close Other Tabs"`, and cross-platform **`StudioPresetFavoritesStore`** with 1-click **Pinned Quick Presets** strips on Mac and iOS Home.
    - Complete a **Keyboard-First (`⌘↩`, `⌘F`, `Esc`), Dismissible Error Recovery & VoiceOver/Tooltip Polish Pass** across 10 tool views (`MetadataActionView`, `MediaSpecMatrixView`, `CleanerActionView`, `FolderDiffView`, `SmartFolderOrganizerView`, `PhotosDeepHygieneView`, `DevUtilsView`, `PhotoCollageView`, `ColorPaletteAndSlicerView`, `VideoStoryboardView`).
  - **Performance & Speed (6 items):**
    - Add pressure-aware bounded parallel **`StudioBatchExecutor`** (`StudioBatchPolicy`, `mapOrdered`, `mapResilient` respecting `SpeedSetting`, thermal state, and Low Power Mode) and wire it across `BatchImageResizer`, `BatchImageWatermarkFrame`, `BatchVisionOCR`, and `DuplicateFinder` with race-free collision-safe naming and deterministic ordering.
    - Add cost-bounded **`StudioImageCache` / `StudioLRUCache`** (`Synchronization.Mutex` O(1) LRU + automatic `AppMemoryPressureBus` `.warning` 50% / `.critical` 100% eviction) and back `PDFThumbnailCache` with platform byte budgets.
    - Add pre-indexed fuzzy/synonym **`StudioCatalogSearchIndex`** (zero per-keystroke catalog normalization) across `PDFOverview`, `FileLabOverview`, `CleanerOverview`, and `MetadataOverview`.
    - Complete a **Deep Main-Thread Jank Audit** across 26 files in `PDFTool`, `MetadataTool`, `CleanerTool`, and `FileLabTool`, moving blocking disk I/O, signature JSON persistence, temp-dir cleanup sweeps, and atomic batch exports off `@MainActor`.
  - **Cross-Tool Automation, CLI & Guardrails (5 items):**
    - Upgrade **`studiocli`** with Wave 16 parity: `pdf tables`, `pdf outline` (`--toc`/`--detect`/`--split`), `zip peek` / `zip extract`, and `image frame`.
    - Upgrade **Workflow Recipes v2** on Mac & iOS with 4 new Wave 16 steps (`extractPDFTablesCSV`, `splitPDFByChapters`, `addEXIFFrame`, `checksumManifest`), 4 curated built-in Studio Recipes, category filter pills, and `"Pin to Home"` sync.
    - Upgrade **iOS 26 Power Flows** with Liquid Glass Output Vault filter pills & contextual chaining, `IOSToolsCatalogView` pin-to-home & Wave 16 keywords, 4 new Siri App Intents, and `studio-launch://` deep links.
    - Upgrade **`scripts/check-static-guardrails.py`** to 8 automated checks (adding single `.fileImporter` coordinator gate, `PDFAction` ↔ `Info.plist` `NSServices` & overview parity, `FileLabAction` ↔ overview parity, and duplicate top-level type detector) and expand `ToolContractParityTests`.
  - **2 High-Impact Offline Studios (`FileLabTool`, Mac + iOS):**
    - **Offline Structured Data Table Studio** (`DataTableStudio`, `DataTableStudioView`): RFC-4180 CSV/TSV & ordered JSON array viewer with virtualized rows, numeric-aware sorting, live search filtering, per-column type & summary statistics (min/max/sum/mean/unique), and atomic CSV/TSV/JSON/Markdown export.
    - **Offline Folder Integrity Manifest & Batch Checksum Verifier** (`BatchChecksumManifest`, `BatchChecksumManifestView`): streaming 1 MB-chunk parallel SHA-256/SHA-512 folder manifest generation (`shasum` format) and tamper verification with Verified / Modified / Missing / Extra filters, Zip-Slip protection, and CSV/Markdown audit export.
- Add 4 major offline Mac + iOS productivity & creator tools across **PDF** and **File & Dev Lab**:
  - **Offline PDF Table & Invoice Extractor** (`PDFTableExtractor`, `PDFTableExtractorView`, plus `Extract PDF Tables` Finder Service) in **PDF**: detects structured tables from native PDF text or scanned pages (via Vision OCR fallback), lets users edit cells and delete rows inline in a live preview grid, copies Excel/Numbers-ready TSV in 1 click, and exports collision-free CSV, TSV, JSON, or Markdown files.
  - **Offline PDF Outline / Bookmark Editor & Split by Chapter** (`PDFOutlineEditor`, `PDFOutlineEditorView`, plus `Edit PDF Outline` Finder Service) in **PDF**: inspects and edits hierarchical PDF bookmark trees (`level 0–4`), auto-detects chapter headings from larger/bold text when no outline exists, copies Markdown tables of contents, writes a new PDF with updated bookmarks, and splits PDFs into clean `01 - <Title>.pdf` chapter files.
  - **Offline Batch Image Watermark & Camera EXIF Frame Studio** (`BatchImageWatermarkFrame`, `BatchImageWatermarkFrameView`) in **File & Dev Lab**: reads camera/lens/focal-length/aperture/shutter/ISO metadata via ImageIO, renders customizable Leica/Polaroid-style gallery EXIF borders and single or diagonal-tiled text watermarks across image batches with live preview, optional GPS stripping, and atomic collision-free JPEG/PNG/HEIC export.
  - **Offline Archive Peek & Selective Extract (`.zip` Inspector)** (`ArchiveInspectorService`, `ArchiveInspectorView`) in **File & Dev Lab**: inspects `.zip` Central Directory contents instantaneously without unpacking (supporting Stored and raw Deflate via Apple `Compression`), hides `.DS_Store`/`__MACOSX` junk by default, guards against Zip-Slip path traversal, verifies IEEE CRC-32 checksums, and selectively extracts chosen files with optional subfolder flattening and collision-free atomic moves.
- Re-architect the entire Mac and iOS navigation and workspace experience around a native **Creator Studio Multi-Tab Workbench (Mac)** and **Intent-First 4-Tab Liquid Glass Studio (iOS)**:
  - **macOS Multi-Tab Workbench:** Replace the legacy sidebar-first layout with a sleek 64pt Liquid Glass **Collapsible Icon Rail** (`StudioIconRail`, with live work rings, badges, and drag-onto-suite routing, plus View-menu fallback to Classic Sidebar), a native **Multi-Tool Workspace Tab Bar** (`StudioWorkspaceTabStore`, `StudioTabBar`: `⌘T` New Tab, `⌘W` Close Tab, `⌃Tab`/`⇧⌃Tab` switch tabs, pin/unpin, drag files directly onto any open tab), a collapsible bottom **Session Outputs Tray** (`StudioSessionOutputsTray`, `⇧⌘O`) with `.draggable`, Quick Look, and Output Chaining, and a window-wide **Universal Drop Lens** (`StudioUniversalDropLens`, `StudioUniversalActionLensEngine`).
  - **iOS 26 Intent-First 4-Tab Studio:** Replace the overlapping Home/Browse 3-tap flow with **Studio** (Action-First Command Center with 4-tile Import / Scan / Paste / Nearby Mac dock and instant **Universal Action Lens** sheet), **Tools** (`IOSToolsCatalogView`: sticky horizontal Liquid Glass suite strip + inline filter opening all 40+ offline actions in 1 tap), **Outputs** (`IOSOutputsVaultView`: unified Session Exports + Continuity Drop inbox with Quick Look, `ShareLink`, `.draggable`, and `"Continue in…"` chaining), and upgraded universal **Search** across all actions, Workflow Recipes, and recent outputs.
- Achieve 100% **Apple Pro Studio** smoothness, session continuity, and accessibility parity across all remaining flows:
  - Upgrade core daily tools (`PDFActionView`, `MetadataActionView`, `FileLabActionView`, `BatchImageResizerView`, `DevUtilsView`, `CleanerActionView`) and diff/audit views (`PDFCompareView`, `FolderDiffView`, `PhotosDeepHygieneView`) with `StudioHeroDropCanvas`, draggable `StudioResultBar` (`Continue in…` output chaining + Quick Look), `StudioDensity`, and `StudioToastCenter` feedback.
  - Add **Mac Session State Restoration & Toolbar Navigation** (`MacSessionStateStore`, native Back/Forward toolbar arrows wired to `StudioNavigationHistory`, and `⌘F` search focus + clear buttons in PDF and File Lab Bento galleries).
  - Refresh **Workflow Recipes Studio** on Mac (`RecipesStudioView`) and iOS (`IOSRecipesView`) with Liquid Glass cards, `StudioDensity`, draggable `StudioResultBar` output chaining, and toasts, and move all remaining synchronous `Data(contentsOf:)` file imports off `@MainActor` (`RecipesStudioView`, `SettingsSidebarPages`, `IOSSettingsSheet`).
  - Complete a **VoiceOver & macOS Tooltip Accessibility Sweep** across `MacStudioHomeView`, `IOSStudioHomeView`, and diff/audit toolbars.
- Improve cross-tool fluidity, keyboard navigation, and zero-jank reliability across Mac and iOS:
  - Add **Output Chaining (`Continue in…`), Universal Drag-Out (`.draggable`), and Quick Look** directly on `StudioResultBar` across visual editors (`ImageStudioView`, `VideoStoryboardView`, `VideoCropWatermarkView`, `PhotoCollageView`, `ColorPaletteAndSlicerView`, `PDFPageOrganizerView`) and Recent Outputs cards so finished files can be dragged straight to Finder/Slack/Mail or chained into Strip Metadata, Media Studio, Clean Archive, Continuity Drop, or Floating Drop Shelf in one click.
  - Add **Global Smart Paste (`⇧⌘V` / `⌘V` on Mac, Paste pill on iOS Home)** backed by `SmartPasteClassifier` — instantaneously routing unambiguous JSON/JWT snippets, URLs, and `.aar` vaults while presenting 1-click smart choice chips for pasted images, PDFs, videos, or mixed files.
  - Add **Browser-Grade Mac Keyboard Navigation & History** (`StudioNavigationHistory`: `⌘[` Back, `⌘]` Forward, `⌘1`–`⌘6` direct suite switching, plus updated `StudioShortcutRegistry`).
  - Add a **Unified Top-Center Liquid Glass Micro-Toast** (`StudioToastCenter`, `StudioToastOverlay`) with optional inline action buttons (such as 1-click `"Undo"` after Smart Folder Organize) and upgrade `PDFFormFillerView`, `BatchVisionOCRView`, `SmartFolderOrganizerView`, and `MediaSpecMatrixView` to `StudioHeroDropCanvas` + toast feedback.
  - Complete a **Zero-Jank & Hygiene Sweep**: migrate all 15 remaining raw `.fileImporter` call sites onto `.studioFileImporter`, guard all remaining `withAnimation` transitions behind `accessibilityReduceMotion`, and remove unused legacy `MacHomeHeaderView.swift`.
- Complete the **Apple Pro Studio + Liquid Glass** visual rollout across Mac and iOS:
  - Upgrade all 4 remaining visual editors (`ImageStudioView`, `VideoStoryboardView`, `ColorPaletteAndSlicerView`, `PDFPageOrganizerView`) to the unified `StudioCanvasInspectorLayout` (Mac right-hand `.inspector` / iPhone detent sheet), `StudioHeroDropCanvas`, and `StudioResultBar`.
  - Unify Mac floating surfaces (`MenuBarPanel`, `FloatingDropShelf`, `InstantActionHUD`, `CommandPaletteView`) with `.studioGlassSurface`, `StudioDensity`, and consistent monospaced status badges and keyboard hints.
  - Add a **Studio Quick Launch & Storage Widget** (`StudioQuickLaunchWidget`, `StudioQuickLaunchLink`) for iOS/iPadOS Home Screen (Small/Medium/Large) and Lock Screen (Circular/Rectangular) with `studio-launch://` deep links to Scan Document, Continuity Drop, Photos Deep Hygiene, Video Crop, Workflow Recipes, and Batch OCR.
  - Add a skip-friendly 3-step **Studio Welcome & Setup Flow** (`StudioWelcomeSetupView`, `StudioWelcomeState`) across Mac (`Help → Welcome Guide…`, never interrupting returning users) and iOS onboarding with Starter Preset selection, live Appearance & Density preview, and offline privacy pledge.
- Redesign the Mac and iOS interface around an **Apple Pro Studio + Liquid Glass** visual architecture:
  - Add a shared **Studio Design System & Density Engine** (`StudioDensity`, `StudioGlassSurface`, `StudioHeroDropCanvas`, `StudioSubToolStrip`, `StudioBentoCard`, `StudioCanvasInspectorLayout`, `StudioResultBar`, `StudioHaptics`) with `Comfortable` and `Compact` interface density synced across macOS View menu, Mac Settings, iOS Settings, and portable settings backups.
  - Add a unified **Floating Glass Activity Pill & Multi-Tool Queue Drawer** (`StudioGlobalActivityModel`, `StudioActivityDrawerPill`) across Mac and iOS surfacing live queue progress, studio tasks, Pause/Resume, Reveal in Finder / `ShareLink`, and 1-click Diagnostics Console access.
  - Upgrade macOS navigation to a **Compact Suites-Only Sidebar** (with an optional View-menu toggle to expand sub-tools) and a **Cross-Tool Studio Home** (`MacStudioHomeView`) featuring a magnetic Hero Drop Canvas, `⌘K` Quick Jump bar, compact Storage Saved & Activity pulse card, pinned Bento suite grid, Nearby Continuity status, and Recent Outputs strip.
  - Upgrade **PDF**, **File & Dev Lab**, **Clean & Dedupe**, and **Privacy & Files** overviews into responsive **Visual Bento Galleries** with category/search filtering, sticky Liquid Glass sub-tool switcher bars (`StudioSubToolStrip`), and adaptive **Split Canvas + Native Inspector** editing on flagship visual editors (`VideoCropWatermarkView`, `PhotoCollageView`) that adapt cleanly to detent bottom sheets on iPhone.
  - Upgrade iOS 26 with a unified **Cross-Tool Studio Home** tab (`IOSStudioHomeView`), tactile Liquid Glass Bento cards on **Browse**, `.studioFileImporter` everywhere, sensory haptics, and the floating Activity Drawer pill.
- Add **Offline Mac ↔ iPhone/iPad Continuity Drop** (`LocalContinuityDropModel`, `MultipeerContinuityTransport`, `ContinuityTransferVerifier`, `LocalContinuityDropView`) across Mac and iOS for encrypted peer-to-peer Wi-Fi/Bluetooth file handoff with streaming SHA-256 verification, collision-free inbox staging, and 1-click target tool routing.
- Add **Photos Deep Hygiene Scanner** (`PhotosDeepHygieneScanner`, `PhotosDeepHygieneView`, plus native `PhotoSubtypes.screenshot` detection) in **Clean & Dedupe** on Mac and iOS to detect blurry shots, dark pocket photos, overexposed images, and old screenshots using lightweight thumbnails only (never downloading iCloud originals), protecting favorites by default with explicit Recently Deleted confirmation.
- Add **Interactive Video Crop, Aspect-Ratio Reframe & Watermark Studio** (`VideoCropWatermarkEngine`, `VideoCropWatermarkView`) in **File & Dev Lab** on Mac and iOS with visual drag-to-position crop overlay, `16:9`/`9:16`/`1:1`/`4:5`/`4:3`/`Free` presets, even-aligned CoreImage hardware export, optional corner watermark & capture-date burn-in, and atomic metadata-preserving MP4 output.
- Add **Offline Batch Vision OCR Vault** (`BatchVisionOCRService`, `BatchVisionOCRView`, plus `Batch Vision OCR` Finder Service) in **PDF** on Mac and iOS to OCR up to 50 images and PDFs offline with live progress, deterministic entity extraction (emails, URLs, dates, currency amounts), live search & filter pills, and combined Markdown/TXT/JSON/CSV or collision-free per-file `.txt` folder export.
- Add **Video Contact Sheet & Storyboard Grid Generator** (`VideoStoryboardGenerator`, `VideoStoryboardView`) in **File & Dev Lab** on Mac and iOS to sample evenly spaced video frames into customizable contact-sheet grids (`3×3`, `4×4`, `5×4`, `4×1`, custom) with Dark/Light themes, file metadata headers, timestamp badges, live preview, clipboard copy, and atomic PNG/JPEG/PDF export.
- Add **Image Color Palette, WCAG Contrast & Multi-Size Asset Slicer** (`ColorPaletteAnalyzer`, `AssetSlicerService`, `ColorPaletteAndSlicerView`) in **File & Dev Lab** on Mac and iOS for deterministic dominant-color extraction (HEX/RGB/HSL), WCAG 2.1 contrast auditing (`AA`/`AAA`), CSS/SwiftUI/Tailwind/JSON token export, and 1-click Apple App Icon (`Contents.json`), Favicon, and `@1x/@2x/@3x` asset slicing.
- Add **Offline Photo Collage & Layout Studio** (`PhotoCollageRenderer`, `PhotoCollageView`) in **File & Dev Lab** on Mac and iOS to compose 2–9 photos into Grid, Hero Left, Hero Top, Bento, Strip, and Polaroid Sheet layouts with aspect presets, background themes, spacing/corner-radius sliders, optional captions, live preview, and atomic PNG/JPEG/HEIC export.
- Add **Smart Rule-Based Folder Organizer** (`SmartFolderOrganizer`, `SmartFolderOrganizerView`) in **Clean & Dedupe** on Mac and iOS with customizable offline rules (Category, Extension, Date `YYYY/MM`, Size Buckets, Screenshots & Recordings, Custom Prefix), full dry-run move previews, collision-free moves, and 1-click `UndoableCommandRunner` rollback with empty-folder cleanup.
- Add **Offline PDF Form Filler** (`PDFFormFiller`, `PDFFormFillerView`, plus `Fill PDF Form` Finder Service) in **PDF** on Mac and iOS to inspect interactive AcroForm text, checkbox, and choice fields, fill values offline, and save either editable or flattened verified copies.
- Add **Multi-File Side-by-Side Media & Spec Matrix** (`MediaSpecMatrixAnalyzer`, `MediaSpecMatrixView`, `MediaSpecMatrixExporter`) in **Privacy & Files** on Mac and iOS comparing up to 10 videos, images, audio files, or PDFs with automatic difference highlighting, an "Only Differences" filter, and 1-click Copy Markdown / RFC-4180 CSV export.
- Bring **Workflow Recipes** to iOS (`IOSRecipesView`, `IOSRecipeEditorSheet`, `IOSRecipeExecutor`) so iPhone and iPad users can run built-in or custom multi-step pipelines offline with live progress, Cancel, and 1-tap `ShareLink` export.
- Add a cross-platform **Live Diagnostics Console & Lingering Activity Status Pill** (`DiagnosticsConsoleView`, `ActivityBannerPill`) on Mac and iOS with live error/activity filtering, path redaction toggle, single-entry & full-report copy, and a subtle floating status pill for active background tasks.
- Add Tier 3 engineering & QA harness: zero-build Linux PR CI (`.github/workflows/static-checks.yml`), `scripts/check-static-guardrails.py` (SDEF, plist, localization comment-conflict, and `UserDefaults` main-queue checks), offline JSON `.ips` crash symbolicator (`scripts/symbolicate-crash.sh`), shared `StudioAccessibilityID` registry, macOS Settings layout geometry XCUITests (`StudioLayoutTests`), and table-driven `ToolContractParityTests`.
- Fix stacked `.fileImporter` picker conflicts on iOS across 5 shared tool views by introducing a root `FileImporterCoordinator` (`.studioFileImporter` / `.studioFileImporterHost`) in `AppCore`, and add fault-isolated per-entry decoding (`LossyCodableArray`) in `JobStore` and `BookmarkStore` so a single corrupt entry never discards valid jobs or library items.
- Harden Mac global hotkeys and floating overlays: add ref-counted hotkey suspension during recording and `NSMenu` tracking, live macOS system shortcut conflict checks via Carbon `CopySymbolicHotKeys`, active-keyboard-layout keycaps via `UCKeyTranslate` (`SystemSymbolicHotkeys`), shared RAII `EventMonitor`, Space/display/click-outside hygiene on `OverlayPanel`, and edge-only keyboard scrolling in `CommandPaletteView`.
- Upgrade Mac software updates and lifecycle resilience: add Sparkle gentle scheduled update reminders (`SPUStandardUserDriverDelegate`, `UpdateReminderPolicy`, `automaticallyDownloadsUpdates`, `lastUpdateCheckDate`), DMG-safe running-bundle detection (`AppMovementMonitor`), live auto-refocusing permission watching in `PermissionsManager`, and `applicationSupportsSecureRestorableState`.
- Add a unified offline diagnostics & reliability layer across Mac and iOS: `AppLog`, persistent bounded `DiagnosticErrorLog`, `StudioActivityLog` (with 2-second linger banner), privacy-redacted `DiagnosticsExporter` (Copy/Export/Share in Mac & iOS Settings), idempotent startup `SettingsMigrationRunner`, shared `UndoableCommandRunner`, cross-platform `AppMemoryPressureBus` thumbnail cache eviction, and `NSFilePresenter` live Share Extension handoff on iOS.
- Add live Mac automation IPC via Cocoa Scripting (`Studio.sdef`, `AppScriptingBridge`) and `studiocli app <status|jobs|pause|resume|enqueue|recipe>`, plus a unified cross-platform `StudioShortcutRegistry` powering Mac `KeyboardShortcutsView` and iPadOS/iOS hardware keyboard shortcuts (`⌘1`–`⌘4`, `⌘,`, `⌘O`, `⌥⌘P`, `⌘F`).
- Redesign Mac **Settings** into a searchable sidebar **System Settings** layout (`StudioSettingsView`, `SettingsSearchIndex`, `SettingsCard`, `SettingsRow`) with 7 sections (**General**, **Tools & Modules**, **Output & Safety**, **Shortcuts & HUDs**, **Autopilot & Clipboard**, **Permissions**, **Backup & Data**) and bring matching **iOS Settings & What’s New** parity (`IOSSettingsSheet`, `IOSWhatsNewView`) to iPhone and iPad.
- Add **Modular Tool Toggles & Starter Presets** (`ToolAvailabilityStore`, `ToolSetupPreset`: `Essential`, `Creator & Files`, `All Tools`), **App Appearance** (`System` / `Light` / `Dark` via `AppAppearance`), and a **Translucent Floating Panels** preference (`LiquidGlassPreference`, `AppDesignTokens`) respecting Reduce Transparency across Mac and iOS.
- Add **Portable Settings Backup & XDG Declarative Config** (`SettingsBackupService`, `SettingsBackupRegistry`, plus `studiocli settings export|import|reset`) separating portable preferences from machine-local bookmarks and paths, with atomic owner-only writes and startup overlay from `~/.config/studio-config/settings.json`.
- Add **Launch at Login** (`LaunchAtLoginManager` off-main `SMAppService` with `/Volumes`/`/Downloads`/AppTranslocation guards and startup repair), a live **Permissions Portal** (`PermissionsManager` with unused-permission detection), **App Storage & Temp Cache Inspector** (`AppStorageInspector` guarded by `RelaunchGate`), and version-gated **What’s New** release highlights (`ReleaseHighlightsTracker`, `WhatsNewView`).
- Harden internal reliability and desktop polish: enforce owner-only `0700`/`0600` app-private storage (`PrivateFileStore`), replace blocking `UserDefaults` notification observers with deadlock-free `DefaultsChangeObserver`, add shared tiling-WM-safe `OverlayPanel` and `NonModalAlert`, add a live **Custom Global Shortcut Recorder** (`ShortcutRecorderButton`), add prefix-boosted **Command Bar Query Memory** (`CommandBarQueryMemoryStore`) on Mac Quick Launcher and iOS Search, add display/wake **Status Item Recovery** (`StatusItemRecoveryMonitor`), add `TestLayout` AppKit layout test helpers, and add branded `scripts/make-dmg.sh` and Trash-only `scripts/uninstall-mac.sh`.
- Add **Batch Image Resize & Crop** (`BatchImageResizer`, `BatchImageResizerActionView`) in **File & Dev Lab** with web/social/story/square/custom presets, Fit vs. Fill-Crop modes, JPEG/PNG/HEIC export, EXIF/GPS stripping, and atomic batch saving.
- Add **Offline PDF Compare & Text Diff** (`PDFComparator`, `PDFCompareView`, plus `Compare PDFs` Finder Service) in **PDF** with per-page unified text diffs, optional side-by-side page thumbnails, "Only Changed Pages" filter, and Markdown diff export.
- Add **Smart Folder Diff & Merge Preview** (`FolderDiffAnalyzer`, `FolderDiffView`) in **Clean & Dedupe** with optional streaming SHA-256 verification, status filters (`Only in Left`, `Only in Right`, `Modified`, `Identical`), non-overwriting copy of missing files, and Trash-only cleanup of redundant copies.
- Add **Metadata Privacy Risk Audit & One-Click Profiles** (`MetadataPrivacyAuditor`, `MetadataPrivacyProfile`) in **Privacy & Files** with offline risk badges, rounded GPS/device/author callouts, 1-click `Share-Safe` / `Maximum Anonymity` / `Keep Camera EXIF` pills, and 1-click **Copy JSON** / **Copy CSV** metadata export.
- Expand **`studiocli`** with `pdf merge`, `pdf split --every`, `clean audit [--json]`, and `dev json|base64|url|jwt|uuid` subcommands, and add a Mac **Keyboard Shortcuts Cheat Sheet (`⌘/`)** (`KeyboardShortcutsView`).
- Add **Screenshot & Image Studio** (`ImageStudioProcessor`, `ImageStudioActionView`) in **File & Dev Lab** for offline Vision background removal (`VNGenerateForegroundInstanceMaskRequest`), gradient/padding/corner-radius/shadow screenshot framing, interactive drag-to-draw blur/pixelate redaction, clipboard paste, and 1-click Copy or atomic PNG export.
- Add an interactive **Before/After Split-Slider Image Comparator** (`ImageBeforeAfterCompareView`, `ImageCompareMetrics`) to **Convert** on Mac and iOS with live off-main preview re-encoding, draggable split wipe, `1×`/`2×`/`4×` zoom & pan loupe, and exact original vs. compressed size delta pills.
- Add a **Zero-Window Instant Action HUD** (`InstantActionHUD`, `⇧⌘E`, menu bar header & drop router) on Mac for instant HEIC/JPEG/PNG conversion, PDF compression/OCR/merge, metadata scrubbing, and Clean ZIP with 1-click **Copy File** and **Reveal in Finder** without opening the main window.
- Add native macOS 26 **App Intents & Shortcuts** (`MacStudioIntents`, unified `MacStudioShortcuts` for Control Center, Spotlight, and Siri: Quick Launcher, Floating Drop Shelf, Shrink/OCR Clipboard, Pause/Resume Queue, and Open Tool) and expand iOS 26 **Control Center** controls with `ImageStudioControl` and `PrivacyScrubControl`.
- Upgrade the **Floating Drop Shelf** (`FloatingDropShelf`) into an accumulative Dropover-style multi-file staging basket with live file list & total size, smart contextual 1-click actions, and in-shelf **Workflow Recipe** execution with live progress, Cancel, and Reveal in Finder without opening the main window.
- Add a **Visual Storage Breakdown & Folder Space Visualizer** (`StorageBreakdownAnalyzer`, `StorageBreakdownView`) to **Clean & Dedupe**'s Storage Audit with a stacked proportional category bar, interactive category filters (`Videos`, `Images & Screenshots`, `PDFs & Documents`, `Archives`, `Other`), top subfolder size bars, and safe Trash-only largest-file cleanup.
- Add offline **Text & Dev Utils** (`DevTextUtilities`, `DevUtilsActionView`) to **File & Dev Lab** for local JSON pretty-print/minify/validation, standard & URL-safe Base64, URL encode/decode, local JWT header/payload inspection, Unix timestamp ↔ ISO-8601 conversion, and UUID generation.
- Streamline **Convert** on Mac and iOS with 1-click **Quick Preset** pill cards showing live estimated savings (`QuickPresetPillsView`) and a 1-click **Quick Image Format & Quality** bar (`QuickImageFormatBar`).
- Wire cross-tool **Recent Outputs** (`RecentOutputsStore`) across **PDF**, **Privacy & Files**, **File & Dev Lab**, **Workflow Recipes**, and **Convert** on both Mac (Home Launchpad + Menu Bar Control Center) and iOS (Browse tab with 1-tap `ShareLink`).
- Add a **Unified Studio Launchpad** above Mac Home (`MacHomeHeaderView`) with a `⌘K` Quick Jump bar, inline Drop-Anywhere file router, collapsible tool grid with pinned & recent ordering (`ToolUsageStore`), and 1-click **Recent Outputs** (`RecentOutputsStore`) shared with the Mac menu bar Control Center hub.
- Upgrade the Mac **`⌘K` Quick Launcher** into a system-wide floating Spotlight-style HUD (`QuickLauncherController`) activated from any app via a configurable zero-permission global shortcut (`⌥Space`, `⌃⌥Space`, or `⌥⇧Space` via `GlobalHotkeyManager` in Settings).
- Add a visual **Workflow Recipes Studio** (`RecipesStudioView`, `⇧⌘R`) with drag-onto-card execution, a visual pipeline builder/editor, JSON import/export, and expanded step kinds (`Merge PDFs`, `Images to PDF`, `Convert Audio`, and `Normalize Audio Loudness`).
- Upgrade **PDF Organize Pages** (`PDFPageOrganizerView`) with an interactive visual page thumbnail grid supporting drag-to-reorder, per-page 90° rotation, bulk selection (`All`, `Odd`, `Even`, `Invert`), delete, and extract selected pages to a verified copy.
- Upgrade the iOS **Browse** launchpad with pinned & recent tool ordering, a 1-tap **Quick Import** file router (`UniversalDropClassifier`), and iOS 26 **App Intents / App Shortcuts** (`OpenStudioToolIntent`, `StudioAppShortcuts`) for Siri, Spotlight, and Action Button tool launching.
- Redesign the Mac menu bar popover into a **Control Center tool hub** with a 2×3 1-click tool grid, collapsible live queue module, Drop Shelf and Auto Clipboard toggles, compact universal drop bar, and right-click quick menu; add **Control Center quick-launch controls** (`ScanDocumentControl`, `QuickLaunchControl`) on iOS.
- Simplify navigation and daily workflows: collapse extra tool groups in the Mac sidebar by default, add a **Quick Jump** toolbar button and **Tools** menu, upgrade **`⌘K` Command Palette** with keyboard arrow navigation and all tools/Convert/recipes, add direct drop zones across tool overviews, group the 16 **PDF** actions into 4 scannable sections, and upgrade **iOS Search** to match all tools.
- Upgrade tool polish and usability: add image thumbnails, Quick Look, Reveal in Finder, Cancel controls, and empty-result states to **Clean & Dedupe**; add QR PNG save/copy, SHA copy & file size, progress/cancel bar, and encrypted `.aar` vault decryption UI to **File & Dev Lab**; unlock **Audio** export format switching after transcription; add confirmation dialogs and off-main-thread execution for **Privacy & Files** date/rename mutations.
- Fix critical reliability, safety, and build issues across platforms: resolve Swift 6 compile blockers and workspace package sync, fix iOS Share Extension staged-file deletion and mixed-share drops, fix `MetadataScrubber` multi-track `AVAssetWriter` deadlock and `stripDates`-only bug, fix `BatchRenamer` cyclic rollback, fix `ClipboardGuard` Finder file-copy clobber and concurrent-copy race, move `FolderWatcher` scanning off `@MainActor` with output-loop guards, preserve rotated/cropped PDF boxes and EXIF orientation in PDF workbench, and prevent `studiocli scrub` from overwriting existing files.
- Add **File & Dev Lab** (`FileLabTool`) on Mac and iPhone for clean `.zip` creation (excluding `.DS_Store` and `__MACOSX`), AES-256 encrypted AppleArchive (`.aar`) vaults, offline QR code generation and Vision barcode decoding, and streaming SHA-256 / SHA-512 checksum verification.
- Add portable **Workflow Recipes**, a global **`⌘K` Command Palette** on Mac, and the **`studiocli`** command-line companion (`shrink`, `pdf compress`, `pdf ocr`, `scrub`, `transcribe`, `checksum`, `zip`).
- Add **Autopilot Watched Folders** (`FolderWatcher` + Settings tab) and a **Floating Drop Shelf** on Mac, and expand the **iPhone Share Extension** to accept and route PDFs and audio files in addition to videos and images.
- Add **Photos Library Audit** to **Clean & Dedupe** (metadata-only 4K video, Live Photo paired-video bloat, and RAW photo inspection with Recently Deleted confirmation), on-device **AI Smart Naming** in **Privacy & Files** (`SmartNameSuggester` using Vision OCR + Apple Intelligence), and iPhone ringtone (`.m4r`), loudness normalization, and video caption burning in **Audio**.
- Add **APNG** animated export, **Change Speed** (`0.5×–4×`), **Extract Still Frames**, scrubbable **Video Compare**, and a low-storage Photos guardrail in **Convert**.
- Expand **PDF** with **Page Numbers / Bates Stamp**, **Sign & Stamp** (local-only signature drawing pad and typed signature), **Docs to PDF** (`.md`, `.html`, `.rtf`, `.txt`), **Target Size Limit** compression, and opt-in **Flatten Copy** for complex PDFs with forms, links, or bookmarks.
- Add an offline **Clean & Dedupe** tool on Mac and iPhone for exact SHA-256 duplicate finding, Apple Vision perceptual burst similarity clustering with resolution and sharpness best-pick ranking, and large-file/screenshot/screen-recording clutter scanning (moving confirmed selections strictly to Trash with guardrails keeping at least one copy).
- Expand **PDF** into a full offline workbench on Mac and iPhone with **Split PDF** (every N pages or custom ranges), **Images to PDF** (Fit, A4, or US Letter sizing with drag reorder), **PDF to Images** (PNG/JPEG page export at 100–300 DPI), diagonal **Watermark**, and **Redact Text** (permanent bitmap flattening + text-layer verification for custom words, emails, and phone numbers).
- Add an offline **Privacy & Files** tool on Mac and iPhone to scrub GPS, camera serials, author names and optional timestamps into verified copies (images via ImageIO, video/audio via passthrough container rewrite, and PDFs), inspect & diff file metadata side by side, fix or shift EXIF/QuickTime capture timestamps with Undo, and batch-rename files with collision-free dry-run previews and atomic Undo.
- Add Universal Drop Routing in the Mac menu bar icon and popover to drop videos, images, PDFs or audio files and launch contextual quick actions, plus opt-in Clipboard Guard (shrink copied images, strip GPS/EXIF metadata, Undo restore) and 1-click Vision OCR on clipboard images.
- Add an offline **Audio** tool on Mac and iPhone for on-device speech transcription (`SpeechAnalyzer` with `.txt`, `.md`, `.srt` and `.vtt` export, Copy Text, and optional Apple Intelligence summaries), audio format conversion (M4A AAC, Apple Lossless, WAV, AIFF), time-range trimming, and automatic silence removal, plus Transcribe Audio and Convert Audio Shortcuts.
- Add video target-size options for Discord, WhatsApp, email and custom limits on Mac and iPhone, with adaptive encoding and a size check before saving.
- Trim or mute a video without re-encoding, extract its audio as M4A, or make an animated GIF with frame-rate and width choices on Mac and iPhone. These actions create separate verified copies and show what the copy omits before queueing.
- Add offline PDF **Compress** (Smaller, Balanced, High presets with searchable text preservation and live before/after savings), **OCR & Text** (Apple Vision searchable text layer + Copy Text), and **Organize Pages** (visual drag-and-drop reorder, remove/restore, reverse order, and rotate) on Mac and iPhone, plus Compress PDF and OCR PDF Shortcuts and Finder Services (`Compress PDF`, `OCR PDF`, `Organize PDF Pages`).
- Add a Merge PDFs action to Shortcuts on Mac and iPhone; the verified result can be passed to another action.
- Let people replace an original after a PDF operation has created and verified its copy, including a chosen input for merges.
- Scan paper documents into PDFs on iPhone, then save, preview or share the finished scan.
- Describe images and videos accurately in the iPhone queue widget and its VoiceOver summary.
- Describe image, video and mixed runs accurately in the iPhone Live Activity and background task status.
- Reset pending rotation on selected PDF pages without changing the other pages, on Mac and iPhone.
- Add odd- and even-page selection to PDF extraction and rotation on Mac and iPhone.
- Add Invert Selection for PDF page extraction and rotation on Mac and iPhone.
- Explain in the iPhone queue when iOS has stopped a background run and returned interrupted items to the queue.
- Add an offline PDF tool to lock, unlock, merge, extract and rotate PDF pages on Mac and iPhone: a sidebar group on Mac and an overview list on iPhone, page thumbnails to pick pages to extract or rotate, drag and drop, Quick Look, Share, and a one-time note about what a PDF copy keeps.
- Add the PDF actions to Finder's Services menu on Mac (right-click PDFs, Services): Lock PDF, Unlock PDF, Merge PDFs, Extract PDF Pages and Rotate PDF Pages open the app on that action with the files already chosen.

## [0.1.3] - 2026-11-29

Test release for the in-app updater. No changes to the app since 0.1.2.

## [0.1.2] - 2026-11-29

First build that can update itself from inside the app.

## [0.1.1] - 2026-11-29

No changes to the app since 0.1.0. This release is built by the new, smaller release workflow.

## [0.1.0] - 2026-11-29

First public release: the Mac app, as an unsigned (ad-hoc) DMG. The iPhone app will follow.

### Added

- **Mac dark app icon and window title:** The app icon now uses the dark sail background, and the Mac window title always shows `Aarik` across all pages.
- **Instant Photos browsing (Mac & iPhone):** The Photos list shows at once, file sizes fill in behind it (and are
  remembered for the next launch), and thumbnails appear blurry first and then sharp, with images prepared ahead of
  the tiles that scroll in.
- **Image & Live Photo conversion in Convert (Mac & iPhone):** Browse `All` / `Videos` / `Images` in Photos and
  Local Files, filter images by megapixels or traits (`Live Photo`, `Portrait`, `RAW`, `Animated`, `Transparent`),
  choose pixel/megapixel (`24 MP`, `12 MP`, `5 MP`, `2 MP`, `75%`, `50%`, `25%`, `Keep Original`, custom `W × H`) or
  target file-size limits with live dimension and savings estimates, convert across `HEIC`/`HEICS`, `JPEG`, `PNG`,
  `AVIF`, `TIFF`, and `GIF` (including decoding `WebP` and `RAW`/`ProRAW`), carry forward EXIF/TIFF/MakerNote/GPS/IPTC/XMP/ICC/HDR
  Gain Map/Depth metadata, preserve Live Photos end to end in Photos, compare converted images before and after, and
  hand off images via Share Sheet, Shortcuts, Dock/Menu Bar Drag & Drop, and Finder Services.
- **Mac sidebar:** Home (the savings summary), Ask and a Tools section, where Convert is a collapsible group holding Photos, Local Files, Queue, Completed, Kept as Is and Failed. The Go menu follows that order (Home ⌘1, Ask ⌘2) and the window reopens on the page you left.
- **Ask on the Mac:** with Apple Intelligence available, an Ask item in the sidebar (⌘2) holds the on-device assistant, with chat history in the inspector, File → New Chat (⌘N), Return to send, Shift-Return for a new line, Esc to stop, and Ask About This… on videos.
- **iPhone navigation:** the app opens on a Tools list, and each tool owns its interface. Convert has a floating tab
  bar (Overview, Library, Queue and Search) that folds away as you scroll, with Photos and Files inside Library and
  Completed inside Queue; a bar above the tabs shows the video converting now. The Overview leads with a savings ring
  and a headline such as "You've Freed 12.4 GB This Month", pinned cards with small charts, and trends charts that
  VoiceOver can read. Tapping a video opens its page with a zoom. Select works like Photos: tap or swipe across tiles,
  then "Add to Queue" or "Convert Now". Haptics mark selecting, a finished conversion and a pause for battery or heat.
  Previews on long press, swipe actions and sheets with detents follow the system's own apps.
- **iPhone filters, headers, and quality selection:** `4K` / `1080p` quality filters and compact filter submenus
  work across the Photos library, grid headers scroll with content instead of sticking over the title, and tapping
  **Next** on a bulk selection (or opening a video's page) shows a redesigned **Conversion Options** experience with
  a live Before → After size card, plain-English **Resolution** choices (`720p`, `1080p Recommended`, `1440p`,
  `Keep Original`), a **Picture Detail** bit rate slider with tier badges, per-resolution Mbps guides and a "How to
  choose" tip, plus collapsible frame rate, bit rate (with an option to keep the original bit rate), and format options.
- **iPhone Queue improvements:** the bottom Queue accessory hides when you open the Queue page, Queue and Completed
  rows display real Photos/Files video thumbnails and clear format labels, and tapping a waiting Queue item lets you
  edit its resolution, bit rate, format, save destination, or swap the selected video.
- **iPhone runs start when you say so:** Add to Queue only queues; Convert Now queues and starts; the Queue has a
  Start button with what the waiting videos would save. Videos handed over by the share sheet or Shortcuts wait in the
  Queue too. A relaunch continues a run you had started, and never starts a queue you hadn't.
- **iPhone Live Activity shows the real stage:** "Downloading from iCloud · 42%", then "Converting · 63%", under
  "Converting 2 Videos", and it stays until the run is over.
- **First launch:** three short screens say your videos stay on the device, ask for Photos access and explain the
  battery and heat rules. They show once and can be skipped.
- **Overview charts:** a savings ring with a one-line insight, summary cards with small charts, and trend charts
  (before and after, savings by group, space saved over time, queue throughput) with VoiceOver summaries. The numbers
  are kept between launches, so the page draws at once and refreshes in the background.
- Colourful symbols in the Mac sidebar; the Mac window keeps its size and layout when you change pages.
- **Photos videos:** a page for the videos in your Photos library, with the same grid, filters, presets and queue as
  Local Files. Browsing never downloads from iCloud; a video is downloaded (with its own progress and a way to cancel)
  only when its turn comes, and the converted copy is saved to Photos as a new video with the original's date,
  location, favorite and albums. The Overview and the README explain the permission and the iCloud timing.
- **Reasons are saved as codes:** each kept-as-is, failed, warning and note result now records a code beside its
  sentence, so Why? explains a result from the code and never from the wording. Results saved by an earlier version
  still open and read as "another detail". Errors from macOS are told by their kind, so the sentences are plain on a Mac
  set to another language.
- **More at home on the Mac:** a working Help menu (README, privacy, release notes, issues); the Dock icon shows a
  progress bar while a video converts and a badge for the videos waiting, and its menu pauses or resumes the queue,
  shows the Queue and adds videos; Edit ▸ Undo Remove from Library; View ▸ Group By and Sort By; a Go menu with
  ⌘1 to ⌘7 for the sections; Pause Queue moved to ⌥⌘P (⌘. is the system's Cancel). Quality presets are a real radio
  group; Add to Queue is a toolbar button instead of a strip in the inspector. Queue, Completed, Kept as Is and Failed
  are selectable lists with a context menu, double-click and Delete; Show in Finder is in the menu, not on every
  row. Status colour is on the symbol only, so text keeps its contrast. The "Queue finished" notification has a Show
  Queue action.
- **Stall protection:** a conversion whose encoder stops responding for a minute now fails with "The encoder stopped
  responding" instead of staying at the same percentage for ever. The partial file is removed and Retry works.
- **Free-space check:** before a conversion writes anything, the app checks that the disk has room for the converted
  video (and, for a Photos video, its download) plus 1 GB to spare. If not, the video fails with "Not enough free space
  on <disk> (needs about X, has Y)", nothing is written, and Retry works once there is room.
- **Quick runs:** shrink videos without opening the window, from a Dock drop or Open With, a menu bar item (drop videos
  on the icon or its popover, or choose them), the Shrink Videos action and Finder's Services menu. A quick run never
  replaces an original, skips videos that would lose metadata and ends with one notification. The menu bar popover
  lists overlapping runs together, and Settings has rows for the menu bar, notifications, Finder and Services. See
  "Quick runs" in the README.
- **Long batches survive sleep, heat and low battery:** the Mac stays awake while videos convert (the display may
  still sleep). A hot Mac converts one video at a time, then pauses ("Paused while your Mac cools down") and resumes
  by itself. On battery, conversion pauses at 20 % ("Paused: battery low") and resumes when you plug in or it is above
  25 %. A **Conversion Speed** setting (Quiet, Balanced, Fastest) sets how many videos convert at once, trading speed for heat and noise.
- **Quit asks first while converting:** "Stop converting and quit?" The video in progress and the rest of the queue
  continue the next time you open the app.
- **Shrink Videos action:** in Shortcuts, as a Finder Quick Action, by Siri and in Spotlight. It shrinks the videos you
  give it, or picks them by date range, resolution and source (Local Files or Photos), with the quality, format and
  destination you choose. Nothing is replaced, videos that would lose metadata are skipped, and one notification says
  how it went. Settings explains how to add it to Finder.
- **Replace in Photos:** choose Replace Original in Photos and each smaller copy is saved and checked first. When the
  queue finishes, Photos asks you once to move all the originals to Recently Deleted. If you decline, they are kept
  and a bar offers to move them later. iCloud space is freed when Recently Deleted is emptied, or after 30 days.
- **Overview:** totals for your Photos videos and local files, what converting them could free at the current preset,
  the ten biggest savings (click one to see it in its grid) and the space saved so far.
- **Where to start on Overview:** the biggest groups of videos (by quality, year and library) with Show, which opens
  the right page with filters you can remove. With Apple Intelligence turned on, Smart Picks suggests up to three
  groups, on this Mac only, and Add These to the Queue goes through the usual checks. Nothing is added by itself.
- **Apple Intelligence, on this Mac only:** Ask in Plain Words in the search field, Why? on results that were kept
  as is, have warnings or failed, and Smart Picks on Overview. They use only metadata (formats, sizes, years, reason
  codes) and, for Ask in Plain Words, the words you type, never video content or file names from your library; they work with VoiceOver and the keyboard, and are hidden when Apple
  Intelligence is off or unavailable. Turn it off in System Settings ▸ Apple Intelligence & Siri.
- **A grid that behaves like Finder and Photos:** double-click or Return opens a video (in Photos for Photos videos),
  drag a rectangle over empty space to select several, type a name to jump to it, ⇧-arrows and Home and End extend the
  selection, and the keyboard-focused tile has a ring. The selection turns grey when the window is in the background.
  Drag videos out to Finder or another app (the receiver gets a copy; the original is never moved), and Share them from
  the toolbar or a right-click. Space previews a Photos video's poster frame, and Show in Photos opens it in Photos.
- **Filters, counts and search in the toolbar:** a Filter menu replaces the bar of menus, the window subtitle shows
  how many videos (and how many of them are selected), and the savings summary scrolls with the grid under the toolbar.
  Search says "Search"; the filters Ask in Plain Words makes stay system search tokens.
- **Safe updates:** an update that finishes installing waits to relaunch the app until the queue has no running or
  waiting jobs (a paused queue doesn't hold it).
- **Convert:** shrinks 4K iPhone video to 1080p (or 1440p or 720p) in HEVC or H.264, keeping Dolby Vision HDR,
  location, capture date, camera make and model and other metadata. Anything that would be lost is shown before the
  video is queued, and you decide.
- **Local library:** a grid of the videos you add, grouped and sorted, with search, thumbnails and Quick Look. Files on
  drives that are disconnected stay listed and come back when the drive does.
- **Quality filters:** filter the library by resolution and frame rate, file size, length, codec and dynamic range
  (SDR, HDR, Dolby Vision); each option shows how many videos match and how much space they take.
- **Presets with estimates:** choose a preset and see the estimated size and space saved for the selection before
  converting. Advanced options are there when you want them.
- **Queue:** conversions run in the background (several at once on Balanced and Fastest, one on Quiet; iCloud downloads one at a time), can be paused and resumed, and pick up again after the
  app is quit. Activity shows what finished, what was skipped and how much space was saved.
- **Replace:** swap an original for its converted version. The original goes to the Trash, never straight to deletion,
  and can optionally be copied to an originals folder first.
- **Updates:** the app checks for new versions with Sparkle; updates are signed, and automatic checks can be turned
  off in Settings.

### Changed

- **Cross-app UI, chart, layout, and accessibility polish:** fixed `MediaTile` corner clipping and opposing badge/size-label overlap at Dynamic Type sizes; capped `@ScaledMetric` grid spacing so Accessibility text sizes stay usable; restored Photos thumbnails in Mac Queue and Completed lists; fixed Mac/iOS Overview charts (`SavingsHero` empty slice, `MiniBars` dimming, `BeforeAfterChart`/`GroupSavingsChart` axis/padding/heights, `ThroughputChart` integer ticks); kept Mac `SettingsView` fixed-size across tabs; fixed unresolvable folder bookmark recovery across Mac and iOS; hid the iOS bottom queue bar while multi-selecting; kept `IOSVideoDetailView` fallback lookup so Search navigation doesn't flash empty; separated interactive controls from button labels on queued iOS rows; fixed iOS `IOSInsightCards` two-column adaptive width; and added launch-settlement synchronization in `BackgroundTaskTests`.

- **Photos and Files grids scroll smoothly on large libraries:** posters that scroll out of view are no longer fetched, posters decode off the main thread and come back from memory, a library change that touches no video no longer rebuilds the list, and the swipe-to-select gesture no longer sits on the grid while you browse.

- **Convert naming and Mac polish:** the first tool is named **Convert**; controls, menus, alerts and Settings follow
  Title Case and ellipsis conventions across the Mac app; disabled "Soon" placeholder rows and the single-item Tools
  sidebar section are removed; pressing Delete on a running conversion in the Queue asks first; the menu bar popover
  shows every running conversion; and clicking or dragging a section header no longer clears the grid selection.
