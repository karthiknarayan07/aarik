# PDF tool design

## Intent and scope

Add a PDF tool to the Mac and iPhone catalogs for offline, local document work. The first release provides password protection, removal of an existing password with valid authorization, merging PDFs in a chosen order, extracting a selected page range into a new PDF, and rotating selected pages. Originals are always retained. The user chooses the operation, creates a temporary verified copy, then saves or shares it through the system share sheet.

## Approaches

- **Separate PDF tool using Apple's PDFKit (chosen):** native and offline on both platforms, follows the Tools → Core dependency boundary, and adds no dependency. PDFKit's preservation of complex PDF features must be verified; unsupported cases must be refused or explicitly disclosed before writing.
- **Add PDF actions inside Convert:** less initial shell work but couples a document workflow to a media-specific tool and obscures the catalog boundary.
- **Third-party PDF engine:** potentially broader compatibility but conflicts with the repository's no-dependencies rule and increases distribution and security maintenance.

## User experience

The PDF tool appears beside the existing tool on both platforms. It uses the platform file picker, shows the selected files and operation, and offers relevant controls: a confirmed new password for protection; an existing password for locked input; ordered files for merge; page ranges for extraction and rotation; and rotation direction. Passwords remain ephemeral and are never saved to the queue, preferences, logs, or analytics. Avoid promising recovery of an unknown password. Show useful errors for invalid passwords, unreadable files, invalid page ranges, insufficient access, and write or verification failures.

A single extraction produces one PDF from the selected pages; separate files per page and visual page rearrangement can follow later. Compression, OCR, signing, editing, and password recovery are outside this release. For encrypted documents, accept a valid open password only where the document permissions allow the requested operation. Removing encryption or changing a restricted document requires owner authorization; if PDFKit cannot establish the needed authorization or permission, refuse the operation and explain why. Never bypass document restrictions.

## Architecture and safety

Create a PDF tool package with a testable processing layer and platform UI scenes. Register its tool and iOS scene with the existing registry and update the Mac shell to host more than one tool without disturbing Convert's existing navigation, commands, or entry points. Keep processing off the main actor; keep UI state on it. Use security-scoped access and file coordination for externally selected files for the duration of processing, including on iOS. Materialize provider inputs locally when necessary. Inputs are staged into app-owned temporary storage after a coordinated read. The verified copy remains there until the user saves or shares it; the system share destination is managed by its provider, so no local rename semantics are assumed for it.

For every operation, write a unique partial output in the app-owned temporary directory, reopen it and validate the result, then commit exclusively without overwriting an existing file. Remove partials on failure or cancellation. Never overwrite or delete an input. Protect must require the new password to reopen the output; unlock must produce an unencrypted output and reject incorrect passwords. Verify page counts, order, and rotation as applicable. Verify supported metadata, page text, dimensions and rotation; test visible page content with generated fixtures. PDFKit may reset the PDF creation date, so the interface states this and requires acknowledgement before writing. Do not silently claim preservation where PDFKit cannot establish it: refuse unsafe transformations or explain material loss and require informed user action consistent with repository safety rules. Digitally signed PDFs require special handling because rewriting can invalidate signatures; do not silently save them as if signatures remained valid.

Do not serialize passwords into persistent jobs. If the shared queue cannot safely resume a password-dependent operation after relaunch, run these operations as foreground tasks with clear cancellation and interruption behavior rather than persisting credentials or silently restarting. Long-running work must not block UI, and interruption must leave originals intact and clean partials.

## Validation

Use generated PDFs and temporary directories in tests; never use personal documents. Cover correct and incorrect passwords, output encryption and page content, merging order, extraction bounds, rotation, malformed and restricted inputs, pre-existing destinations, write failures, cancellation, and preservation or explicit refusal of complex features. Test catalog registration and platform navigation. Run the repository's applicable package, formatting, and Mac/iOS build gates, and update the changelog for the user-visible addition.
