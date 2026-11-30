# PDF tool redesign

The first PDF tool was one long settings form: an action picker, file names as text, page steppers, a consent toggle and red error text. It looked and worked like a debug panel. This redesign makes the tool document-first and visual, and as native as Apple's own Mac and iPhone apps (system controls, SF Symbols, semantic colours, standard spacing, Liquid Glass defaults, drag and drop, Quick Look, Share, VoiceOver). It should not look plain: use colourful SF Symbols in navigation, as Apple Health and Fitness do.

Safety rules from `2026-11-29-pdf-tool-design.md` still apply: originals are never changed, every copy is verified, passwords are never persisted, and unsupported PDFs are refused with the reason.

## Actions

The five actions are also the navigation. Each one has a title, a colourful symbol, a tint and a one-line description:

| Action | Symbol | Tint | Description |
|---|---|---|---|
| Lock | `lock.fill` | blue | Add a password to open the PDF |
| Unlock | `lock.open.fill` | green | Remove a password you know |
| Merge | `doc.on.doc.fill` | orange | Combine PDFs in the order you choose |
| Extract Pages | `doc.badge.plus` | purple | Make a new PDF from selected pages |
| Rotate Pages | `rotate.right.fill` | pink | Turn pages that are sideways or upside down |

## Navigation

- **Mac:** the sidebar's PDF row becomes a disclosure group, like Convert's group. It lists the five actions as rows with their tinted symbols. Selecting PDF itself, or nothing yet, shows a short overview: the five actions as a native grouped list with descriptions, not a launcher grid. Each action keeps its own files and options while you switch between them.
- **iPhone:** Browse → PDF opens an overview list (inset grouped, large tinted icons, title and description) that pushes each action's screen.

## Action screen layout (both platforms)

1. **Empty state:** a `ContentUnavailableView`-style prompt with the action's symbol, "Choose a PDF" (Merge: "Choose PDFs") and a prominent Choose… button. On Mac the whole area also accepts dropped PDFs (with a highlighted drop target), and ⌘O opens the picker.
2. **Document header:** once a file is chosen, a header shows its first-page thumbnail, name, page count and file size, with a Replace… button. Locked or unsupported files show an inline banner with a symbol and a plain reason, never bare red text.
3. **Content, per action:**
   - **Lock:** "New password" and "Confirm", with a live match check (checkmark or warning symbol) and the 1–32 printable ASCII rule as a footnote.
   - **Unlock:** one password field. The tool reports whether the password unlocked the file.
   - **Merge:** a reorderable list of documents (thumbnail, name, page count). On Mac, drag rows to reorder and drop more files in. On iPhone, the list is always in edit mode for dragging, with swipe to remove. An Add… button adds more files.
   - **Extract Pages:** a grid of page thumbnails. Click or tap to select; on Mac, ⌘-click and ⇧-click work, and Select All works. Selected pages show a tinted ring and a checkmark badge. The footer reads, for example, "4 of 12 pages selected". Pages need not be next to each other; the copy keeps them in document order.
   - **Rotate Pages:** the same grid. Select pages, then Rotate Left or Rotate Right (toolbar buttons on Mac, buttons above the grid on iPhone). Thumbnails rotate live with a short animation, and rotated pages show a badge. Only pages with a non-zero turn are rotated in the copy.
4. **Primary action:** a single prominent button named for the action ("Lock PDF", "Unlock PDF", "Merge 3 PDFs", "Extract 4 Pages", "Rotate 2 Pages"). On Mac it sits in a bottom bar and responds to ⌘Return. On iPhone it sits in a glass bottom inset. It is disabled until the input is valid.
5. **Working:** a determinate progress bar ("Page 3 of 12") with Cancel. The rest of the screen is disabled but stays visible.
6. **Result:** a result card replaces the primary button. It shows the copy's thumbnail, name, page count and size, with **Save…** (prominent), **Share**, **Quick Look** (`quickLookPreview`) and **Start Over**. A success symbol and one sentence say what was made ("Locked copy ready. The original is unchanged.").

## Consent

Replace the always-visible consent toggle with a one-time "About PDF copies" sheet. It appears before the first copy and explains: originals are never changed; the creation date may be reset; PDFs with forms, signatures, comments, links, bookmarks, attachments or scripts are refused so nothing is lost silently. It has a Continue button, and the acknowledgement is remembered in `UserDefaults`. Each action screen keeps a small info footnote linking to the same text.

## Model and engine changes

- `PDFOperation.extract` and `.rotate` take page sets: `extract(pages: [Int])`, and `rotate([Int: Int])` mapping page index to degrees. Keep the verification and exclusive-commit rules, and test that order, bounds, duplicates and non-contiguous sets behave.
- Progress: the processor reports completed and total units through a `Sendable` callback, and the model shows it.
- Thumbnails come from an actor-backed cache that renders `PDFPage.thumbnail` off the main actor. It reads with security-scoped access and file coordination, and drops images when the action's input changes.
- One `PDFToolModel` per action, owned by the shell for the app's lifetime, or one model with per-action state. Leaving a screen never cancels work or loses a result.

## Accessibility and polish

- Every thumbnail has a label ("Page 3, selected, rotated 90° clockwise"). Selection works with VoiceOver and the keyboard.
- Support Dynamic Type on iPhone, Dark Mode, and Reduce Motion (no rotate animation).
- Wording follows Apple's HIG: title case for buttons, sentence case for descriptions, the ellipsis character for buttons that open a dialog.
