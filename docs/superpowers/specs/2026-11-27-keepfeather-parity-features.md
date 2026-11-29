# KeepFeather Feature Parity & Gap Specification

**Date:** 2026-11-27
**Status:** Draft specification for review
**Reference Analyzed:** KeepFeather `3.0` (build `13`, `/Applications/KeepFeather.app`, bundle `com.vidfeather.VidFeather`, plus reference screenshots in `docs/references/KeepFeather/`)
**Target Repositories:** Aarik (`Apps/macOS`, `Apps/iOS`, `Packages/Core`, `Packages/Tools/Convert`)

---

## 1. Purpose & Architectural Boundaries

This document catalogs every user-facing and under-the-hood feature observed in KeepFeather and maps each item to Aarik's current implementation (`Have`, `Partial`, `Missing`, or `Out of Scope / Native Alternative`). It defines what Aarik must build to reach full functional parity with KeepFeather on macOS—and where appropriate on iOS—without violating Aarik's repository constraints (`AGENTS.md`, `STABILITY.md`, `PERFORMANCE.md`).

### Non-Negotiable Aarik Constraints

| KeepFeather Pattern | Aarik Constraint (`AGENTS.md`) | Required Design Adaptation |
| :--- | :--- | :--- |
| Bundles GPL/external binaries: `ffmpeg` (`libx265`), `ffprobe`, `MP4Box` (`GPAC`), `exiftool` | **No third-party dependencies except Sparkle.** Completely offline, sandboxed, self-contained Swift 6 binary | Replicate all inspection, scaling, Dolby Vision/HDR, Live Photo, ImageIO, and metadata verification using native Apple frameworks (`AVFoundation`, `VideoToolbox`, `CoreImage`, `ImageIO`, `CoreMedia`, `ISO/BMFF` box parser, `PhotoKit`, `OSAScript`/Apple Events on macOS) |
| Paid Pro tier (`LicenseManager`, `FreeQuota`, 60-day license check-in, Ed25519 token) | Free & offline-first with no paywall or network telemetry | **Out of scope** — omit `LicenseSettings`, `FreeLimitView`, and network license validation |
| Single-purpose macOS-only app (`LSMinimumSystemVersion` 14.0) | Modular multi-platform host (`Apps -> Tools -> Core`), supporting macOS 26 & iOS/iPadOS 26, Share Extension, Widgets, Live Activities, and on-device Apple Intelligence | Keep Aarik's modular shell, iOS companion, Shortcuts/QuickRun, and on-device `Ask` / `SmartPicks` capabilities as differentiators while closing every workflow, browsing, estimation, comparison, PhotoKit, and Originals-archiving gap |

---

## 2. Executive Feature Parity Matrix

| Area | KeepFeather Capability | Aarik Status | Gap Summary |
| :--- | :--- | :--- | :--- |
| **F1. Shell & Sidebar** | Welcome 3-promise onboarding; Library (`Overview`, `Photos`, `Videos`, `Local Files`); `Media Types` (8 types); `Activity` (`Queue`, `Completed`, `Kept As Is`, `Failed`); `Insights` (`Statistics`); expandable `Albums` list | **Partial** | `VideoPage` combines Photos into `.photosVideos`, only exposes `MediaBadge` filters for Local Files (not Photos media types), lacks `Albums` tree in sidebar, lacks dedicated `Statistics` view, lacks Photos 3-bullet onboarding screen |
| **F2. Overview Dashboard** | Library savings hero gauge + `Worth compressing now -> After`; grouped **Videos** (`4K and higher`, `1080p and lower`) & **Photos** (`JPEG`, `Large HEIC`, `Live Photos`, `RAW`, `PNG/Screenshots`) action rows with `Show` & `Add All to Queue…`; inline `Originals` toggle | **Partial** | Aarik `OverviewView` has Swift Charts + `SmartPicks` + `SourcesGroup`, but lacks interactive multi-tier preset switcher on Overview, Photo-vs-Video per-category `Show` / `Add All to Queue…` breakdown, and inline `Originals` backup toggle |
| **F3. Browser, Grouping, Sort & Filter** | `Years \| Months \| All` grouping; Grid & List views; thumbnail zoom `-`/`+`; Rich Filter menu with item counts + GB (`Can Be Compressed`, `JPEG`, `PNG/Screenshots`, `Large HEIC`, `TIFF`, `RAW`, `RAW + JPEG`, `RAW Only`, `Live Photos`, `HDR`, `Portrait`, `Panoramas`, `Kept as Is`, `Year`, `Hide Finished`); Sort (`Newest`, `Oldest`, `Largest`, `Biggest Savings`); `RAWScopeBar`; interactive top preset slider track | **Partial** | Aarik has `Quality`, `Size`, `Length`, `Codec`, `Range`, `Image Resolution`, `Image Features` menus and `MediaKindPicker` (`All \| Videos \| Images`), but lacks List/table view, thumbnail zoom `-`/`+`, `Years \| Months \| All` grouping control on Photos/Files, `Hide Finished` toggle, `RAWScopeBar`, per-tier top savings slider bar, `Select Safe Videos` / `Select Compressible Photos`, and `Biggest Savings First` / `Oldest First` sort parity |
| **F4. Estimation & Calibration** | Persistent `ScanCache` & `EstimateStore`; background photo size + color profile scan; **Measure Exactly** (in-memory HEIC trial compression on selected/sample local photos calibrating library ratios); **Quick Estimate / Quick Estimate All** (3×5s or 10×5s sample video encodes) | **Missing** | Aarik uses heuristic estimates (`Estimator`, `ImageLossCheck`). No in-memory photo trial calibration (`Measure Exactly`) and no multi-segment sample clip encoding (`Quick Estimate`) |
| **F5. Inspector, Loupe & Comparison** | Inspector per-tier `[1..4]` exact/estimated MB & `%`, `Kept as is` inline reason + `Settings` button, `Details` (`Photo + Video`), live `Original Archive` path preview, Live Photo video playback; **100% Zoom (`Z`)** up to 800%; **4-Up Split Loupe (`L`)** (hold `1`–`4`); **6-Variant Playable Sample Comparison Window** with frame stepping | **Partial** | Aarik has `CompareSheet` (static 2-way middle-frame slider post-conversion), `ConvertInspector`, and `ImageInspectorSection`. Lacks pre-conversion multi-variant playable sample comparison, 100%/800% zoom, 4-up cursor loupe, keyboard `[1..4]` tier selection, Live Photo motion preview, and `Original Archive` live path preview |
| **F6. Video Engine & Native Verification** | HEVC 8-bit & 10-bit HDR, Dolby Vision Profile 8.4 preservation + per-frame RPU verification, Slo-mo range/fps verification, Cinematic depth tracks, perceptual quality check (VMAF/structural frame checks), audio passthrough / PCM->AAC / custom bitrate, FPS limiters (`Original`, `60`–`23.976`), selectable scaler | **Partial** | Aarik has `VideoDownscaler`, `WorkSlots`, `MetadataDiff`, HDR/10-bit checks, and loss verification. Needs Dolby Vision 8.4 RPU verification + skip/allow toggle for non-8.4 DV, Slo-mo range verification, audio mode (`Copy when compatible` vs `AAC` + bitrate), explicit FPS cap list, and distributed frame SSIM/PSNR quality-band check |
| **F7. Photos, Live Photos, RAW & Edits** | Opt-in `Convert RAW to HEIC` (handling `RAW + JPEG` pairs & `RAW Only`); opt-in `Include screenshots and PNG`; still GIF->HEIC & animated GIF preserved; HDR ISO gain map & Portrait depth/mattes carried over; Live Photo **video-only** HEVC compression + pairing check; **`Keep edits editable`** (`PHAdjustmentData` transfer) vs baked edits | **Partial** | Aarik converts still images (`ImageConvertRunner`), preserves depth/HDR/EXIF, and shrinks Live Photo paired video. Gaps: `RAW` / `RAW + JPEG` pair card + opt-in toggle, `Include screenshots and PNG` gate, animated vs still GIF distinction, **`Keep edits editable`** toggle (`PHAdjustmentData` preservation), Loop/Bounce Live Photo guard, and full Live Photo post-import verification |
| **F8. Queue, Disk & Thermal Safety** | Pre-flight space across Temp/Output/Originals; sequential single-item iCloud download + immediate purge; duplicate guard via `journal.jsonl`; quiet fan RPM cap (`QuietRegulator`); pause/resume/cancel/reorder | **Have / Partial** | Aarik has `JobQueue`, `DiskSpace`, `DownloadGate`, `PressureCoordinator`, `SpeedSetting` (`quiet`, `balanced`, `fastest`), quit confirmation, and stall watchdog. Missing persistent dedupe `journal.jsonl` warning & per-machine SMC fan RPM ceiling toggle |
| **F9. Originals Layout, Scripting & Cleanup** | Drag-and-drop **`OriginalsLayoutEditor`** (nested folder & filename tokens + hash/collision safety + live tree preview); **AppleScript Titles, Captions & Keywords** sync + retry; **Keywords for copies**; optional **Staging Originals Album**; optional auto-prompt deletion on queue finish; re-verify original unchanged & copy exists before deleting | **Partial** | Aarik has flat `OriginalsBackup` (`<name> 2.<ext>`), `PendingDeletions` batch delete with confirmation, PhotoKit `PhotoSaver` (date, location, favorite, hidden, regular albums, OS-gated `caption` on macOS/iOS 27). Missing token-based `OriginalsLayoutEditor`, macOS Apple Events title/caption/keyword copier + `Copy Titles and Captions Again`, custom copy keywords, staging album for processed originals, and `journal.jsonl` + CSV report |
| **F10. Activity Lists & Statistics** | `Completed`, `Kept As Is` (`Retry All`, reason tags, settings links), `Failed` (`Retry All`), `Clear List` confirmations; dedicated **`Statistics`** breakdown (total saved, by year, by media type, by quality tier) | **Partial** | Aarik has `Completed`, `Kept as Is`, and `Failed` lists with 7-day bar summary & `OutcomeExplainer`, plus Overview charts. Missing `Retry All` on `Kept As Is`, dedicated deep `Statistics` view broken down by Year / Media Type / Quality Tier, and Settings deep links on skip reasons |
| **F11. Settings Tabs** | 4 non-license tabs: `General`, `Photos`, `Storage`, `Advanced` | **Partial** | Aarik Mac `SettingsView` has `General` and `Output`. Needs dedicated `Photos`, `Storage`, and `Advanced` sections/tabs cleanly structured with deep-link support (`Open Settings -> Photos`) |
| **F12. Keyboard & Automation** | `Space` (preview), `Z` (100%), `L` (Loupe), `1`–`4` (quality / loupe), arrows (frame step / nav), `⌘1..9` (`Go`), Finder/Drag drop, Sparkle updates | **Partial** | Aarik has `Space` CompareSheet, `⌘⏎` queue, `⌥⌘P` pause/resume, `⌘1..9` Go, Menu Bar drop board, Shortcuts/QuickRun. Needs `Z`, `L`, `1`–`4` viewer/inspector shortcuts, and frame-step arrow keys |

---

## 3. Detailed Feature Specifications

### F1. App Shell, Welcome Experience & Sidebar Navigation

1. **First-Launch Onboarding (`WelcomeView`)**
   - When Photos access is `.notDetermined` and no local files exist, present a 3-promise onboarding screen rather than an abrupt empty grid:
     1. *Read-only promise:* "Your library is only read until you add something to the queue."
     2. *Metadata fidelity promise:* "Copies go back into Photos with the same date, place, and albums."
     3. *Safety-first deletion promise:* "Originals stay until you move them to Recently Deleted."
   - Primary CTA: `Allow Access to Photos…`; Secondary CTA: `Use Local Files Instead`.
   - When access is `.denied`, show actionable deep link to `System Settings -> Privacy & Security -> Photos`.

2. **Sidebar Information Architecture (`VideoSidebar` / `MacSidebarView` / `IOSPage`)**
   - **Library section:**
     - `Overview` (top-level library savings + breakdown dashboard)
     - `Photos` (photo-focused Photos library view + badge showing item count)
     - `Videos` (video-focused Photos library view + badge showing item count) *(or unified `Photos Library` with quick Photos/Videos sub-destinations, while preserving KeepFeather's separate counts & instant switching)*
     - `Local Files` (drag-and-drop folders/files + count)
   - **Media Types section (spanning Photos + Local Files, dynamically badged):**
     - `Live Photos`
     - `Portrait` (depth-map photos)
     - `RAW` (`RAW` and `RAW + JPEG` pairs)
     - `Screenshots`
     - `Panoramas`
     - `Slo-mo`
     - `Cinematic`
     - `Time-lapse`
     - *(Keep Aarik's `HDR`, `Dolby Vision`, `Spatial` filter visibility via badge/filter menus as well.)*
   - **Activity section:**
     - `Queue` (count + live circular progress ring)
     - `Completed` (count + saved badge / navigation to results)
     - `Kept As Is` (count)
     - `Failed` (count)
   - **Insights section:**
     - `Statistics` (dedicated analytics view)
   - **Albums section (Expandable, Photos library synced):**
     - `Favorites` (smart entry with heart glyph & count)
     - User regular albums (e.g., `Screenshots`, app albums like `Lightroom`, `Instagram`, `WhatsApp`, and any `Processed Originals` / `Compressed` album) with item counts.
     - Clicking an album filters the Photos browser cleanly to that album's assets with all sort/filter/estimate bars active.

---

### F2. Overview & Library Savings Dashboard

1. **Hero Savings Gauge (`OverviewView`)**
   - Headline showing dynamic total reclaimable space at the active preset: e.g., *"Your library can be about 55.2 GB smaller — 85 GB worth compressing now, about 29.8 GB after."*
   - Indicate when estimates include calibrated/measured figures vs. rough heuristics (clickable `ⓘ` popover explaining rough guesses vs. measured sampling).

2. **Grouped Actionable Breakdown Cards**
   - **Videos card:**
     - `4K and higher`: item count, total GB, estimated post-compression GB, `Show` button (jumps directly to filtered Videos list), `Add All to Queue…` button (opens confirmation sheet with iCloud/disk warning).
     - `1080p and lower`: item count, total GB, estimated post-compression GB, `Show` button, `Add All to Queue…` button.
   - **Photos card:**
     - `JPEG`: count, current -> after size, `Show`, `Add All to Queue…`.
     - `Large HEIC`: count, current -> after size, `Show`, `Add All to Queue…`.
     - `Live Photos`: count, current -> after size (reflecting video-only shrink), `Show`, `Add All to Queue…`.
     - `RAW`: count + total GB; when `Convert RAW to HEIC` is Off, show inline status *"Kept as is"* + `Photos Settings…` deep link and `Show` button; when On, show `Add All to Queue…`.
     - `PNG and Screenshots`: same pattern — *"Kept as is"* + `Photos Settings…` when `Include screenshots and PNG` is Off, actionable when On.

3. **Inline Originals Safety Banner**
   - Segmented quick switch right on Overview: `Originals: Keep in a folder | Don't keep` + `Storage Settings…` link, dynamically updating explanation copy (pointing to configured external/internal originals path vs. warning about 30-day permanent removal in Recently Deleted).

4. **Preserve Aarik Differentiators on Overview**
   - Keep `SmartPicksGroup` (on-device Apple Intelligence prioritized cleanup suggestions) and `OverviewInsights` / `SourcesGroup` accessible without cluttering the actionable breakdown.

---

### F3. Library Browser: Grouping, View Modes, Filters & Interactive Preset Bar

1. **Top Browser Toolbar**
   - **Grouping control:** Segmented `Years | Months | All` (`All Photos` / `All Items`). Sticky section headers (`2025`, `November 2025`) show group counts and reclaimable GB.
   - **View switcher:** `Grid | List` toggle (`BrowserLayout`).
     - **Grid:** Zoom `-` / `+` buttons + keyboard shortcuts, variable tile sizing, virtualized scrolling capable of smooth 1500–150,000 pt/s scrubbing on 10,000+ Photos assets (`NSCollectionView` on macOS / `UICollectionView` or tuned LazyVGrid where needed — see `PERFORMANCE.md`).
     - **List (`MediaListView`):** Sortable multi-column table displaying Thumbnail, Name, Type badge (`Live Photo`, `RAW + JPEG`, `4K`, `HDR`, etc.), Resolution/Dimensions, Duration, Original Size, Estimated Output Size, Savings (`%` & `MB/GB`), Camera, and Status (`Kept as is`, `In Queue`, `Done`).
   - **Sort menu:**
     - `Newest First`
     - `Oldest First`
     - `Largest First`
     - `Biggest Savings First`
   - **Search:** Live filename / camera / metadata search bar.

2. **Rich Filter Menu (`PhotoShowFilter` & `VideoTypeFilter`)**
   - Every option shows matching **item count + total size** in the menu row:
     - *Compressibility:* `Can Be Compressed`, `Kept as Is`, `All`
     - *Photo formats & traits:* `JPEG`, `PNG and Screenshots`, `Large HEIC`, `TIFF`, `RAW`, `RAW + JPEG`, `RAW Only`, `Live Photos`, `HDR`, `Portrait`, `Panoramas`
     - *Video traits & resolution:* `4K and higher`, `1080p and lower`, `Slo-mo`, `Time-lapse`, `Cinematic`, `HDR / Dolby Vision`, `HEVC`, `H.264 / ProRes`
     - *Timeframe & status:* `Year: All >` submenu (per-year count & GB), `Hide Finished` toggle (hides `Completed` / already processed items).

3. **Contextual Scope & Batch Selection**
   - **`RAWScopeBar`** when viewing RAW items: segmented `All | RAW + JPEG | RAW Only` with keyboard shortcuts `1`, `2`, `3`.
   - **`Select` dropdown menu:**
     - `Select Safe Videos` (selects all visible videos that lose zero metadata/HDR/DV/fidelity)
     - `Select Compressible Photos` (selects all visible photos eligible under current settings)
     - `Select All` / `Deselect All`.

4. **Persistent Interactive Savings & Quality Header Bar (`BrowserSummaryBar` + `SavingsTrack`)**
   - Shows background scan/measurement status inline without blocking interaction: e.g., `Reading photo sizes · 2,000 of 13,838` or `Measuring · 12 of 84 · Stop`.
   - Headline: `Could free about 1.6–3 GB · 1,723 of 13,181 estimated ⓘ`.
   - Interactive draggable/clickable preset track (`High | Balanced | Smaller` — corresponding to Aarik presets `High`, `Balanced`, `Compact`) displaying **real-time total GB saved under each notch** as you click or slide.
   - Bottom full-width / sticky footer actions in inspector: `+ Add to Queue` (primary prominent button showing item count) + `Measure Exactly` / `Quick Estimate` button.

---

### F4. Measurement, Sampling & Exact Size Estimation

1. **Progressive Non-Destructive Background Scan (`ScanCache` / `EstimateStore`)**
   - Strictly read-only on local assets (`ScanCache` stores file sizes, pixel dimensions, UTI/format, HDR/Dolby Vision flags, color profile, camera model, album membership, keyed by asset identifier + `modificationDate`).
   - **Zero automatic iCloud downloads** during scanning or estimation. Items stored only in iCloud display an explicit badge (`Only in iCloud`) and use calibrated heuristic estimates until queued or explicitly downloaded.

2. **"Measure Exactly" for Photos (`PhotoEstimator` / `PhotoEstimateStore`)**
   - Compresses selected local photos (or a representative calibration batch of ~12 local photos per bucket: `JPEG`, `Large HEIC`, `RAW`, `PNG`) in memory using `CGImageDestination` (`kCGImageDestinationLossyCompressionQuality`) across all presets (`High`, `Balanced`, `Smaller`).
   - Updates `PhotoGroupStat` / `GroupRatio` so library-wide estimates converge from rough `~` guesses to **calibrated estimates**, while directly measured photos carry an `Exact` indicator and show true byte counts per tier.
   - Provides a `Stop` button during active batch measurement.

3. **"Quick Estimate" & "Quick Estimate All" for Videos (`CompressionEstimator`)**
   - Context menu & toolbar action (`Quick Estimate` / `Quick Estimate All`) for local or cached Photos videos:
     - **Quick mode:** Encodes three 5-second sample slices distributed across the video (start, middle, end) via VideoToolbox at target preset parameters.
     - **Detailed single-clip mode:** Encodes ten 5-second sample slices for tight bitrate/size prediction.
   - Records measured target Mbps and predicted byte size per quality tier (`EstimateStore`) and caches against `(assetID, modificationDate, encodingProfile)`.
   - iCloud-only videos offer `Download & Estimate` on demand or remain marked as rough guesses.

---

### F5. Inspector, 100% / 4-Up Loupe & Multi-Variant Visual Comparison

1. **Enhanced Inspector (`PhotoInspector` / `MediaInspector`)**
   - **Contextual Rule / Warning Banner:** If an item is `Kept as is` (e.g., RAW with `Convert RAW to HEIC` off, PNG/Screenshot with setting off, animated GIF, already-compact HEIC, edited Live Photo with Loop/Bounce), explain *why* in plain language and provide a one-click **`Open Photos Settings…`** button.
   - **Thumbnail & Mode Strip:**
     - `Original` vs `[Preset]` badge bar (`High · Only in iCloud · Original shown [2]`), plus `Preview` expand icon on thumbnail hover.
     - For Live Photos: explicit note *"Same photo · only the video is compressed"* + inline `▶ Play Video` toggle to preview the motion clip inside the inspector.
   - **Per-Tier Interactive Quality List (`PreviewQualityList`):**
     - Lists `Original` `[1]`, `High` `[2]`, `Balanced` `[3]`, `Smaller` `[4]` with exact (`1.6 MB`) or estimated (`~890 KB · -44%`) readouts.
     - Clicking or pressing `1`–`4` updates the live preview & sets the quality queued for that selection.
   - **Collapsible `Details` section:**
     - Live Photo splits `Photo + video` (`5.6 MB`), `Photo` (`1.6 MB`), `Video` (`4 MB`), `Camera`, `Lens`, format, codec, color primaries/HDR/Dolby Vision, dimensions, frame rate, edits status (`FullSizeRender`).
   - **Collapsible `Original Archive` preview card:**
     - Shows whether archiving is active (`On -> folder` or `Archiving is turned off in Settings`), renders live **`Example path`** for the currently selected item using the active template (e.g. `Originals/IMG_1829__05cb1cfa.DNG`), plus `Edit Folders and Names…` button.

2. **Preview Stage: 100% Zoom (`Z`) & 4-Up Split Loupe (`L`)**
   - Opening preview (`Space` or double-click) supports:
     - **100% Actual Size (`Z`):** Pixel-for-pixel view; smooth pinch-to-zoom or stepped zoom up to `800%` (rendered without smoothing at high magnification so compression artifacts are inspectable); drag/scroll panning; automatically renders all compressed tiers in memory for local photos so switching `1`–`4` is instantaneous.
     - **4-Up Loupe (`L`):** Displays four synchronized magnified quadrants under the pointer simultaneously (`Original`, `High`, `Balanced`, `Smaller`). Hold `1`–`4` to temporarily fill the whole loupe with that single tier for A/B flicker comparison; click to pin the loupe position; right-click or press `L` to exit.
     - Safeguards: Disabled for iCloud-only stills (*"Nothing is downloaded for the preview"*) and notifies on Live Photos that only the video part changes so 100%/Video playback should be used.

3. **Pre-Conversion Playable Multi-Variant Comparison Window (`ComparisonView`)**
   - Extending Aarik's post-conversion `CompareSheet` (which only slides a single static frame after conversion):
   - Launchable **before queueing** on any video (`Compare with Original`):
     - Lets user select a short sample timestamp/range (e.g., 5s sample window, `Change Sample`), download if iCloud (`Download & Encode`), and encode up to **6 candidate variants side-by-side** with different quality tiers / codecs / resolutions / FPS caps.
     - Synchronized video playback + **Previous Frame (`←`) / Next Frame (`→`)** stepping + split/flick (`Tab`, `1`–`6`) inspection + exact bitrate/file-size readout.
     - Direct **`Queue Full Video`** action that adds the full video to the queue locked to the chosen winning variant's settings.

---

### F6. Video Conversion & Native Quality Verification Engine

All behavior below must be implemented using Apple-native APIs (`AVFoundation`, `VideoToolbox`, `CoreImage`, `CoreMedia`) without FFmpeg/MP4Box/ExifTool:

1. **Encoding Controls & Options**
   - **Video Presets:** `High` (source resolution by default), `Balanced` / `Medium` (caps `>1080p` down to `1080p` under `Automatic` resolution, otherwise respects explicit resolution), `Smaller` / `Low` (stronger compression + `1080p` cap under `Automatic`).
   - **Resolution (`OutputResolution`):** `Automatic` (1080p on Balanced/Smaller, Original on High), `4K (2160p)`, `1440p`, `1080p`, `720p`, `Original` — never upscales, always preserves aspect ratio.
   - **Frame Rate Limiter (`FrameRateLimit`):** `Original`, `60`, `59.94`, `50`, `30`, `29.97`, `25`, `24`, `23.976` fps.
   - **Audio Handling (`AudioMode`):**
     - `Copy when compatible`: passes through AAC/AC3/E-AC3 tracks losslessly; automatically transcodes uncompressed PCM audio tracks to AAC (default `256 kbps`) rather than bloating output.
     - `Re-encode to AAC`: configurable `AACBitrate` (e.g., `128`, `192`, `256`, `320 kbps`), preserving track count/channels.
   - **HDR & Dolby Vision 8.4 Handling:**
     - Preserve 10-bit HLG/PQ (`yuv420p10le` / `kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange`) transfer characteristics, color primaries, and `amve` (ambient viewing environment) boxes.
     - **Dolby Vision Profile 8.4 (iPhone HLG + RPU):** Preserve Dolby Vision configuration (`dvcC`/`dvvC`) & per-frame RPU metadata; run post-encode structural verification checking Dolby Vision profile, compatibility ID, RPU presence per frame, and presentation timestamps against the original.
     - Non-8.4 Dolby Vision (e.g., Profile 5 without backward-compatible base layer): skip by default with warning unless user enables **`Process Dolby Vision that cannot be kept`** (which strips the unkeepable DV layer while keeping base HDR when possible, warning explicitly about Profile 5 color shifts).
   - **Special Video Subtypes:**
     - **Slo-mo:** Preserve high frame rate and Photos slow-motion time-range metadata; verify post-import asset in Photos is still recognized as `.slomo`.
     - **Time-lapse:** Preserve baked speed-up frames seamlessly.
     - **Cinematic:** Handle depth/disparity/focus tracks cleanly via multi-track `AVAssetWriter` passthrough/association; skip cleanly (`Kept as is`) if OS APIs cannot relink auxiliary tracks safely rather than silently stripping Cinematic editing.
   - **Native Perceptual Quality & Size Gate:**
     - Sample distributed frames across the encoded video and measure structural/luma fidelity (CoreImage PSNR/SSIM via `MPSImageHistogram` / `CILuma` block comparison against decoded source frames) so Aarik verifies visual quality natively without `libvmaf`.
     - **Never larger + minimum savings gate:** If encoded output exceeds original size or saves less than the minimum meaningful threshold (e.g. `<5%` unless format/compatibility requires), automatically retry tighter or mark `Kept as is` without wasting user storage.
   - **Deep Metadata & Date/Time Verification:**
     - Verify container `Keys:CreationDate`, `QuickTime CreateDate`/`ModifyDate`, `EXIF DateTimeOriginal`, `OffsetTimeOriginal`, GPS coordinates, camera make/model/lens, rotation/transform, and duration within configurable tolerance.

---

### F7. Photo, Live Photo, RAW & Edit-Preservation Rules

1. **Format Rules & Opt-In Safety Toggles**
   - **`JPEG`:** Compressed to HEIC at chosen quality (`High` / `Balanced` / `Smaller`), carrying EXIF/IPTC/GPS/date/timezone/XMP/color profile.
   - **`Large HEIC`:** Recompressed to smaller HEIC only when predicted & verified savings exceed the minimum threshold.
   - **`PNG and Screenshots` (`Include screenshots and PNG`):** Off by default (`Kept as is` with inline warning: *"PNG shrinks the most, but small text in screenshots can lose sharpness"*). When On, converts PNG/screenshots to HEIC (unless excluded) with visual SSIM check.
   - **`TIFF`:** Supported for HEIC conversion (or format choice), carrying metadata.
   - **`GIF`:** Still 1-frame GIF converts to HEIC; **animated GIF (`frameCount > 1`) is automatically `Kept as is`** with note *"so that Photos keeps playing it"*.
   - **`HDR` stills:** Carry over ISO HDR Gain Map (`kCGImageAuxiliaryDataTypeHDRGainMap` / ISO HDR gain map) cleanly so copy stays HDR; detect older multi-exposure merged HDR photos cleanly (no gain map needed).
   - **`Portrait` stills:** Carry over depth / disparity map and portrait effects mattes (`kCGImageAuxiliaryDataTypeDisparity`, matte auxiliary data) and validate presence post-encode.
   - **Optical / Visual Similarity Gate (`PhotoValidator`):** Decode both original (upright rendered orientation) and HEIC output, compute perceptual similarity score (`similarity >= threshold`) and check ICC/color profile integrity before accepting.

2. **`RAW` and `RAW + JPEG` Pair Rules**
   - **`Convert RAW to HEIC` toggle (Off by default):**
     - Off: Both `RAW Only` (`.DNG`, `.NEF`, `.CR3`, `.ARW`, etc.) and `RAW + JPEG` stay `Kept as is` with clear warning (*"the copy loses what RAW is for"* / white balance & shadow detail fixed).
     - On: Renders the photo as Photos displays it into a single HEIC copy (`RAW + JPEG` collapses into one HEIC in Photos).
     - **Critical Backup Rule:** When `Originals from Photos` archiving is On, export and preserve **both** the `.RAW` file and paired `.JPEG` (with collision-safe matching or distinct extensions, respecting Live-style stem rules) inside the Originals archive before deletion is ever permitted.

3. **Live Photo Video-Only Compression (`LivePhotoPipeline`)**
   - *Rule:* **Never re-encode the still photo if only shrinking the motion video, OR shrink the paired `.MOV` while keeping the still image byte-identical when configured; verify both parts pair cleanly in Photos.** (KeepFeather explicitly tells users: *"Live Photo: only the video is compressed; the still picture stays as it is"* — Aarik should offer/default to video-only when still is already compact HEIC, or compress both when beneficial, always reporting photo vs. video savings breakdown separately.)
   - **Pre-checks & Validation:**
     - Detect **Loop / Bounce / Long Exposure** (`PHAssetPlaybackStyle` / loop variations) and **Live turned off** flag.
     - Preserve Apple Live Photo MakerNote Content Identifier (`17` / `kFigAppleMakerNote_AssetIdentifier`) identically between still image and paired `.MOV` video metadata tracks, preserve `amve`, sound track count, key-photo still-image-time (`com.apple.quicktime.still-image-time`) within tolerance, and exact duration parity.
     - Post-import check: confirm PhotoKit reports the imported asset as `.photoLive`, stored the compressed paired video resource (and not an unexpected full-size re-render), and honors Live On/Off playback state.

4. **Editable Photos & Videos (`Keep edits editable`)**
   - **When On:** Fetch `PHAdjustmentData` + original asset resources alongside the rendered copy; apply compression to the base / rendered resources while attaching adjustment payload so the user can still adjust or **Revert to Original** inside Apple Photos. Validate post-import that the copy reports edits and adjustment data (`hasAdjustments`). If edits were made by a third-party external editor (`.adjustmentFormatIdentifier`), note clearly in job notes that Revert to Original works while the third-party app may not resume editing, or skip if `Photos keeps extra files for this edit that cannot be copied`.
   - **When Off (or if Original is RAW):** Bake current visible edits into a flat compressed HEIC/HEVC copy (higher space savings; clearly warn edits can no longer be reverted in Photos). Also guard edited Live Photos where Live is turned off or where Photos hasn't rendered `FullSizeRender` locally yet.

---

### F8. Queue, Disk Space Preflight, iCloud Streaming & Governance

1. **Pre-Flight Checks & Warnings (`PhotoRunCheck`)**
   - Before adding items to Queue or starting execution, compute exact byte budget across up to 3 target volumes (Temp working folder, Output / Compressed folder, Originals backup folder) plus expected iCloud download footprint.
   - Surface clear actionable errors if disk space is insufficient: *"Not enough free space — needs about X GB. Free up space, add fewer photos, or turn off keeping originals or compressed copies in Settings."*
   - Sequential iCloud handling: Download iCloud-only assets **one at a time**, complete encode + Photos import verification, and immediately remove the downloaded temp cache so peak disk usage stays bounded.

2. **Queue Persistence, Deduplication & Quit Guard**
   - Append every processed job record to an append-only **`journal.jsonl`** in the working data folder (`id`, source hash/Photos ID, timestamps, bytes before/after, status, output/original archive paths).
   - Detect re-queueing an item already processed by Aarik (`"Already processed earlier (see journal.jsonl)"` or copy created by Aarik earlier) — skip automatically in bulk selections unless user explicitly chooses `Retry` / adds a fresh version.
   - Persist queue across restarts; show active-work quit confirmation (*"If you quit now, [item] will start over the next time you open..."*).

3. **Thermal & Quiet Mode Governance (`QuietRegulator`)**
   - Keep Aarik's battery, thermal-state, and `SpeedSetting` (`Quiet`, `Balanced`, `Fastest`) pause/throttle engine.
   - **macOS Enhancement:** Optionally detect Apple SMC fan RPM sensors; if readable on that Mac, expose a Settings toggle **`Keep the fan below a limit`** (slider in RPM, slowing encoding dynamically to stay below target RPM; gracefully shows *"This Mac does not report fan speed, so quiet mode is not available"* on fanless Apple Silicon Airs / iOS).

---

### F9. Originals Archive Layout Editor, Photos Scripting & Safe Deletion

1. **Custom Originals Archive Folder & Filename Builder (`OriginalsLayoutEditor`)**
   - Accessible from `Settings -> Storage` and inline from the Inspector's `Original Archive` card (`Edit Folders and Names…`).
   - **Token Palette (`NameToken`):** Drag-and-drop or click tokens into multi-level folder rows (`Folder level 1`, `2`, ...) and the `File name` row, plus editable literal text chips:
     - *Date tokens:* `{year}`, `{month}`, `{monthName}`, `{day}`, `{weekday}`
     - *Camera & Library tokens:* `{camera}`, `{album}`, `{favorite}`, `{rating}`
     - *File tokens:* `{name}` (original filename stem), `{photosID}` (short hash/asset suffix e.g. `__05cb1cfa`), `{format}`, `{resolution}`, `{orientation}`, `{number}` (sequence collision counter).
   - **Ready-made Presets:**
     - *Folders:* `One Folder`, `Year / Month`, `Year / Month / Day`, `Camera / Year`.
     - *Names:* `Original Name` (with auto hash/counter on conflict), `Date and Original Name`, `Original Name and Photos ID`.
   - **Live Tree Preview (`OriginalsTreePreview`):** Samples recent items from the user's real Photos library / Local Files and renders the exact nested folder tree + filenames live (`Originals/2025/iPhone 16 Pro/IMG_1829__05cb1cfa.DNG`).
   - **Safety Invariants:**
     - Original file extension is always preserved (`.HEIC`, `.MOV`, `.DNG`, `.NEF`).
     - A Live Photo's still `.HEIC` and paired `.MOV` always share the same filename stem.
     - **Never overwrite an existing file** in Originals (`_2` or hash collision suffix).
     - Archive copy occurs **only after** compressed output passes full verification, and before Photos deletion can occur.

2. **Photos Metadata Copy Beyond PhotoKit (`PhotosScripting` & Copy Settings)**
   - **PhotoKit import (`PhotoSaver`):** Preserve Creation Date + explicit **Time Zone** (so travel photos keep exact local wall-clock time), GPS Location, Favorite flag, Hidden state, and regular Album memberships.
   - **Unsynchronizable Album Notes:** Automatically detect `smart` and `shared` albums containing the original and log non-fatal job notes (*"Not copied: smart album... Photos fills it on its own"* / *"Not copied: shared album..."*) instead of failing silently.
   - **Apple Events / AppleScript Title, Caption & Keyword Sync (macOS, toggle `Copy titles, captions and keywords`):**
     - On macOS where PhotoKit lacks writable `title`/`name`, `description` (pre-macOS 27), or `keywords` APIs, compile/execute scoped Apple Events (`tell application "Photos"`) to read `name`, `description`, and `keywords` from the original `media item id` and write them to the newly imported copy, then read back to verify persistence.
     - Store `NSAppleEventsUsageDescription` cleanly; if automation permission was denied/timed out/Photos was closed, mark job notes clearly and expose **`Copy Titles and Captions Again`** retry action in Completed (per row and batch).
   - **Custom Tagging (`Keywords for copies`):** User-configurable comma-separated keywords automatically written onto compressed copies (e.g., `Compressed, Aarik`) so users can build a Smart Album in Apple Photos finding all converted copies.

3. **Staging Album & Post-Run Deletion Workflow**
   - **`Add originals to an album` toggle:** Optionally places processed originals (whose copies passed validation) into a dedicated Photos album (e.g. `Processed Originals`) for manual user review in Photos.
   - **`Move originals to Recently Deleted when the queue finishes` toggle (Opt-in, Off by default):** When enabled and queued jobs finish cleanly, prompt PhotoKit's single system confirmation dialog at queue completion.
   - **Pre-Deletion Multi-Point Safety Re-Check (`PhotoValidator` / `PendingDeletions`):**
     - Re-verify the verified compressed copy is still present in the Photos library (*"The copy is no longer in Photos"* -> protect original, refuse deletion).
     - Re-verify the original's `modificationDate` hasn't changed since the job started (*"The original changed since this job started. Review it again before deleting it"*).
     - If `Originals from Photos` archiving is On, re-verify the archived copy exists on disk with expected byte size (and for `RAW + JPEG` or edited items, verify **both** original and edited/companion files exist on disk).
     - Note `Move Only N With a Copy` if a subset of selected rows lost their compressed copies.

4. **Compressed Copies Retention (`StorageSettings`)**
   - After importing into Photos and verifying, offer 2 clear options for intermediate local encoded files:
     - **Remove from Compressed folder after verified import** (default — saves disk space automatically; local files input always stays in output folder).
     - **Keep in Compressed folder after import** (dual copy for paranoid archival).
   - Quick **`Show Output Folder`** / **`Show Result in Finder`** / **`Show Source in Finder`** actions on every job.

---

### F10. Activity Lists, Diagnostics & Dedicated Statistics

1. **`Completed` View Enhancements**
   - Group chronologically or filterable with header totals; each row shows `Saved X% · Y MB`, encoder/settings summary, destination status (`In Photos`, `Original in Photos`, `Original in Recently Deleted since <date>`, `Title/caption/keywords`), and clickable notes disclosure badge (`1 note — select row to read`).
   - Row actions: `Space` compare, `Show in Photos` (spotlight asset in Photos on macOS via AppleScript `showItem` / deep link), `Copy Titles and Captions Again`, `Move Original to Recently Deleted`, `Show Result in Finder`, `Show Source in Finder`, `Re-compress with Another Quality`, `Remove from List`, `Clear Completed` (confirmation warning if un-deleted originals remain in Photos).

2. **`Kept As Is` View Enhancements**
   - Explains exact skip reason per item (e.g., *"RAW without a JPEG"*, *"Copy is only 3% smaller (at least 10% needed)"*, *"Animated GIF kept as is"*, *"Already compact HEIC"*) with direct **`Open Photos Settings…`** / **`Retry All`** actions when a user flips a toggle like `Convert RAW to HEIC` or `Include screenshots and PNG`.

3. **`Failed` View Enhancements**
   - Clear diagnostic explanation (missing iCloud resource, unreadable edit data, disk space, interrupted permission), `Retry` / `Retry All` actions, and `Clear Failed`.

4. **Dedicated `Statistics` View (`Insights -> Statistics`)**
   - Explicit analytics screen (accessible from sidebar badge and clicking header saved-so-far pill):
     - **Headline totals:** Total bytes freed, overall compression ratio (`%`), total original vs. compressed volume, total items processed (Videos vs. Photos vs. Live Photos).
     - **Breakdowns:** By **Year** (`PhotoYearStat`), by **Media Category** (`4K Videos`, `1080p Videos`, `JPEG`, `Large HEIC`, `Live Photos`, `RAW`), and by **Quality Tier** (`High`, `Balanced`, `Smaller`).
     - **History Export:** Export processing `CSV` summary (`filename,status,source_bytes,saved_bytes,detail`) alongside `journal.jsonl`.

---

### F11. Settings Architecture

Reorganize macOS `SettingsView` (and matching iOS Settings sections) into four logical, deep-linkable tabs (`SettingsTab`):

1. **`General`:**
   - Default Video & Photo Quality (`High`, `Balanced`, `Smaller`)
   - Default Image format / resolution / Live Photo handling
   - `Start Queue Automatically` toggle
   - `Hide finished clips` toggle (synced with Library Filter menu)
   - Performance / Speed (`Quiet`, `Balanced`, `Fastest`) + optional macOS fan RPM cap toggle (`Keep the fan below <N> rpm`)
   - Sparkle Automatic Updates + `Check for Updates…`
   - Finder Quick Actions / Menu Bar / Services configuration (existing Aarik strengths).

2. **`Photos`:**
   - **Photo Compression rules:**
     - `Include screenshots and PNG` (with sharpness caveat)
     - `Convert RAW to HEIC` (with non-redevelopable caveat & link to Storage archiving)
     - `Keep edits editable` (adjustment-data preservation vs. baked space savings)
   - **Import & Metadata:**
     - `Import into Photos` (vs. export to disk folder only)
     - `Copy albums and Favorites` (noting smart/shared album limits)
     - `Copy titles, captions and keywords` (with macOS Photos Automation note)
     - `Keywords for copies` text field (comma-separated tags)
   - **Originals Cleanup:**
     - `Add originals to an album` (naming/selecting staging album)
     - `Move originals to Recently Deleted when the queue finishes` (opt-in auto-prompt).

3. **`Storage`:**
   - **Originals Backup (`Originals from Photos` & `Copy local originals to Originals`):**
     - `Keep in the folder` vs. `Don't keep`
     - Folder picker (external drive safe — never silently recreates missing external mount point)
     - **`Edit Folders and Names…`** button opening `OriginalsLayoutEditor`
   - **Compressed Copies Folder:**
     - Output folder picker + retention toggle (`Remove after verified import into Photos` vs. `Keep in Compressed folder`)
   - **Default Folder Root & Reset (`Back to ~/Movies/<App>`)** + **`Clear cached data…`** (scan cache, estimates, thumbnails — never touches queue or media).

4. **`Advanced`:**
   - Video encoding defaults (`OutputResolution`: Automatic / 4K / 1440p / 1080p / 720p / Original; `FrameRateLimit`; `AudioMode`: Copy vs. AAC bitrate)
   - Dolby Vision policy (`Process Dolby Vision that cannot be kept` toggle + Profile 8.4 info)
   - Validation & Scanning tolerances:
     - `Detect HDR and Dolby Vision while scanning` (local clips only toggle)
     - `Duration tolerance` (`maxDurationDifference` threshold for validation)
     - Minimum required savings `%` threshold (when to mark `Kept as is`).

---

### F12. Keyboard Shortcuts & Aarik Strengths to Preserve

1. **Keyboard & Navigation Parity**
   - `Space`: Open full preview / comparison on selected item (browser or Completed row); press again or `Esc` to close.
   - `Z`: Toggle `100%` actual pixel size vs. Fit in preview.
   - `L`: Toggle 4-up synchronized Loupe in preview (`1`–`4` holds single tier inside loupe).
   - `1`–`4`: Switch active quality tier (`Original`, `High`, `Balanced`, `Smaller`) in Photo Preview/Inspector or swap variants (`1`–`6`) in Sample Comparison.
   - `←` / `→`: Frame step in Video Sample Comparison or Previous/Next item in browser preview.
   - `1` / `2` / `3` in RAW view: Switch `RAWScopeBar` (`All | RAW + JPEG | RAW Only`).
   - Keep existing `⌘1..9` (`Go`), `⌘⏎` (`Add to Queue`), `⌥⌘P` (`Pause/Resume`), `⌘O`, `⌫` (`Remove from Local Library`).

2. **Aarik Features Beyond KeepFeather (Keep & Integrate)**
   - **iOS & iPadOS App + Share Extension + Home/Lock Widgets + Live Activities:** KeepFeather has no mobile app; every core model (`OriginalsLayout`, `PhotoEstimator`, `EditTransfer`, `Statistics`, `RAW` rules) should live in `Packages/Core` & `Packages/Tools/Convert` (`Convert`) cleanly so iOS benefits from the same planner, stats, and PhotoKit pipelines (except macOS-only APIs like Apple Events scripting or SMC fan sensors).
   - **On-Device Apple Intelligence (`Ask`, `SmartPicks`, `OutcomeExplainer`, `QueryTranslator`):** Integrate natural-language search with the expanded Photos/Video facets (Live Photos, RAW+JPEG, Albums, Screenshots) and keep `SmartPicks` complementary to Overview's category rows.
   - **Menu Bar Drop Target, Finder Quick Actions, macOS Services & Shortcuts (`QuickRunService`).**

---

## 4. Prioritized Implementation Roadmap

Implementing full parity works best in four verified milestones so safety guarantees (`STABILITY.md`) remain rock-solid throughout:

| Phase | Scope | Key Deliverables |
| :--- | :--- | :--- |
| **Phase 1: PhotoKit, Safety & Metadata Fidelity** | Core engine & runner parity (non-UI first, full unit test coverage with `FakePhotoStore`) | `Convert RAW to HEIC` + `RAW + JPEG` dual-original archival; `Include screenshots and PNG`; animated vs. still GIF check; Live Photo video-only mode + strict Live Photo pairing/asset-ID/key-frame verification; `Keep edits editable` (`PHAdjustmentData` round-trip); Dolby Vision 8.4 detection + RPU check & skip-non-8.4 policy; native audio copy vs. AAC bitrate & FPS cap options; `journal.jsonl` + CSV report + pre-delete original change/copy check; macOS `PhotosScripting` (`Copy titles, captions and keywords` + `Keywords for copies` + `Copy Titles and Captions Again`) + optional Originals staging album |
| **Phase 2: Originals Layout Builder & Calibration Engine** | Storage organization & accurate pre-run numbers | Token-based `OriginalsLayout` engine & collision-safe path planner + `OriginalsLayoutEditor` with live library tree preview; in-memory Photo **Measure Exactly** calibration (`PhotoEstimateStore`); Video **Quick Estimate** / **Quick Estimate All** (3×/10× sample encodes) + persistent `ScanCache`; native video frame SSIM/PSNR quality check |
| **Phase 3: Browser, Filters, Inspector, Loupe & Sample Comparison** | Mac & iOS UI depth for large libraries | Welcome 3-promise onboarding; sidebar `Photos` vs. `Videos`, `Media Types` across Photos, & expandable `Albums` (`Favorites` + user albums); `Years \| Months \| All` grouping; Grid zoom `-`/`+` & multi-column `List` view; rich Filter menu (counts + GB, `Hide Finished`); `RAWScopeBar`; interactive top `High \| Balanced \| Smaller` GB savings slider track; Inspector `1`–`4` tier switching, inline `Original Archive` path preview & settings links; **100% / 800% Zoom (`Z`)**, **4-Up Loupe (`L`)**, & **6-Variant Playable Sample Comparison** window |
| **Phase 4: Overview Category Rows, Statistics & Settings Polish** | Analytics, Settings alignment, & final UX polish | Overview grouped **Videos** (`4K+`, `1080p-`) and **Photos** (`JPEG`, `Large HEIC`, `Live Photos`, `RAW`, `PNG/Screenshots`) rows with `Show` & `Add All to Queue…` + inline Originals toggle; dedicated `Statistics` screen (by Year, Media Type, Quality Tier); `Kept As Is` `Retry All` & deep settings links; 4-tab `SettingsView` (`General`, `Photos`, `Storage`, `Advanced`); optional macOS SMC fan-RPM limit under Quiet mode |
