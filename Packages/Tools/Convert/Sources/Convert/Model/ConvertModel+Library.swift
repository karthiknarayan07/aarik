import AppServices
import AppUI
import Foundation
import LocalLibrary
import MediaEngine
import PhotosLibrary

extension ConvertModel {
    /// The media-type filter when the sidebar points at one.
    public var badgeFilter: MediaBadge? {
        if case .mediaType(let badge) = selection { return badge }
        return nil
    }

    /// Whether the Videos (Photos) page is showing. The queue, Quick Look and Remove only ever act on Local Files,
    /// so `selectedItems` is empty there.
    public var isPhotosPage: Bool { selection == .photosVideos }

    /// The inspector belongs to the library grids; the Activity lists don't show it.
    public var inspectorAvailable: Bool { selection?.showsLibrary == true || isPhotosPage }

    /// The grid's sections, built once per change of the library or the query (never per selection change).
    public var sections: [MediaSection<LibraryItem>] { Self.sections(of: browser) }

    /// The Videos page's sections.
    public var photoSections: [MediaSection<LibraryItem>] { Self.sections(of: photosBrowser) }

    /// The Videos page's thumbnails in grid order with the size each tile asks for, built once per change of the
    /// library or the query.
    private var photoThumbnailOrder: [ThumbnailTarget] {
        photosBrowser.cached("thumbnailOrder") { snapshot in
            snapshot.items.compactMap { item in
                item.photosIdentifier.map {
                    ThumbnailTarget(
                        id: $0, size: ThumbnailSource.size(for: item.pixelSize, maxPixel: ThumbnailSource.posterPixels))
                }
            }
        }
    }

    /// Lets the Videos grid keep Photos' thumbnails ready around the visible tiles, and read the file sizes of the
    /// tiles on screen first.
    func wirePhotosBrowsing() {
        let prefetcher = thumbnailSource.prefetcher
        prefetcher.order = { [weak self] in self?.photoThumbnailOrder ?? [] }
        prefetcher.onVisibleChange = { [photos] ids in photos.prioritizeDetails(ids) }
    }

    private static func sections(of browser: LibraryBrowser) -> [MediaSection<LibraryItem>] {
        let grouping = browser.grouping
        return browser.cached("sections") { snapshot in
            snapshot.groups.map { group in
                let count = group.items.count == 1 ? "1 video" : "\(group.items.count) videos"
                return MediaSection(
                    id: group.id, title: grouping == .none ? "" : group.title, subtitle: count, items: group.items)
            }
        }
    }

    /// What converting the shown, available items would free, each with its own preset (the header's unless the
    /// inspector chose another), or all with the Advanced spec. Kept As Is items count as zero. Cached until the
    /// items, the query, the presets or the spec change.
    public var couldFreeShown: Int64 {
        let key = SavingsKey(preset: preset, custom: advanced.spec, overrides: presetOverrides)
        return browser.cached(key) { snapshot in
            key.overrides.couldFreeBytes(
                for: snapshot.items.filter(\.isAvailable).map { (id: $0.id, source: $0.savingsSource) },
                default: key.preset, custom: key.custom)
        }
    }

    /// What converting the selected videos of the page showing would free, each with its own preset.
    public var couldFreeSelected: Int64 {
        let items = (isPhotosPage ? selectedPhotoItems : selectedItems).filter(\.isAvailable)
        return presetOverrides.couldFreeBytes(
            for: items.map { (id: $0.id, source: $0.savingsSource) }, default: preset, custom: advanced.spec)
    }

    /// Visible selected Local Files items, in grid order; a search or filter that hides an item also deselects it
    /// here. Empty on the Videos page, so nothing there reaches the file-based queue, Quick Look or Remove.
    public var selectedItems: [LibraryItem] { isPhotosPage ? [] : browser.selectedItems }

    /// Visible selected Photos videos, in grid order.
    public var selectedPhotoItems: [LibraryItem] { photosBrowser.selectedItems }

    /// The preset `item` converts with: its own from the inspector, else the header's.
    public func effectivePreset(for item: LibraryItem) -> Preset {
        presetOverrides.preset(for: item.id, default: preset)
    }

    /// The inspector's preset: the one every selected video converts with, nil when they differ ("Mixed").
    /// Choosing one gives it to every selected video, leaving the header's preset alone.
    public var selectionPreset: Preset? {
        get { presetOverrides.selectionPreset(for: selectedItems.map(\.id), default: preset) }
        set {
            guard let newValue else { return }
            presetOverrides.set(newValue, for: selectedItems.map(\.id), default: preset)
        }
    }

    public func inspectorSource(for item: LibraryItem) -> InspectorSource {
        let source = item.savingsSource
        return InspectorSource(
            byteSize: source.byteSize, inventory: source.inventory, isAvailable: item.isAvailable,
            preset: effectivePreset(for: item))
    }

    /// Space toggles Quick Look for the selection.
    public func toggleQuickLook() {
        quickLookURL = quickLookURL == nil ? selectedItems.first?.fileURL : nil
    }

    public var quickLookURLs: [URL] { selectedItems.compactMap(\.fileURL) }
}

private struct SavingsKey: Hashable {
    public let preset: Preset
    public let custom: DownscaleSpec?
    public let overrides: PresetOverrides<UUID>
}

extension LibraryItem {
    public var savingsSource: SavingsCalculator.Source { OverviewSummary.estimationSource(for: self) }
}

extension ConvertModel {
    /// Whether Remove from library has anything to remove: visible selected items on a library screen.
    public var canRemoveSelectionFromLibrary: Bool {
        selection?.showsLibrary == true && !selectedItems.isEmpty
    }

    /// Removes the visible selected items from the library. The files themselves are never touched.
    public func removeSelectionFromLibrary() {
        guard canRemoveSelectionFromLibrary else { return }
        removeFromLibrary(Set(selectedItems.map(\.id)))
    }

    /// From a tile's context menu: the visible selection when the tile is part of it, else just that tile.
    public func removeFromLibrary(clicked item: LibraryItem) {
        removeFromLibrary(contextTargetIDs(clicked: item))
    }

    /// The ids a tile's context menu acts on (`ContextMenuTargets`).
    private func contextTargetIDs(clicked item: LibraryItem) -> Set<UUID> {
        ContextMenuTargets.ids(clicked: item.id, selection: Set(selectedItems.map(\.id)))
    }

    /// The items a tile's context menu acts on, in grid order.
    public func contextTargets(clicked item: LibraryItem) -> [LibraryItem] {
        let ids = contextTargetIDs(clicked: item)
        return ids == [item.id] ? [item] : selectedItems.filter { ids.contains($0.id) }
    }

    /// Selects what a context menu acts on, as Finder does when the clicked item isn't part of the selection.
    private func selectContextTargets(clicked item: LibraryItem) {
        // A clicked tile that is already selected leaves the selection alone, so a hidden selection survives.
        if !selectedItems.contains(where: { $0.id == item.id }) { browser.selection = [item.id] }
    }

    /// Context menu: Add to queue, for the selection or the clicked tile.
    public func addToQueue(clicked item: LibraryItem) {
        selectContextTargets(clicked: item)
        requestAddSelectionToQueue()
    }

    /// Context menu: Compress…, for the selection or the clicked tile.
    public func compressClicked(_ item: LibraryItem) {
        selectContextTargets(clicked: item)
        presentCompress()
    }

    public func canAddToQueue(clicked item: LibraryItem) -> Bool {
        saveLocation.destination != nil && contextTargets(clicked: item).contains(where: \.isAvailable)
    }

    /// Context menu: Quick Look, for the selection or the clicked tile (Space does the same for the selection).
    public func quickLook(clicked item: LibraryItem) {
        selectContextTargets(clicked: item)
        quickLookURL = item.fileURL
    }

    /// `undoable`: Edit → Undo can put the items back (not for the removal an Undo's Redo performs itself).
    public func removeFromLibrary(_ ids: Set<UUID>, undoable: Bool = true) {
        if undoable { registerUndo(of: LibraryRemoval(items: library.items.filter { ids.contains($0.id) })) }
        library.remove(ids)
        presetOverrides.remove(ids)
        browser.selection.subtract(ids)
        if let url = quickLookURL, !library.items.contains(where: { $0.fileURL == url }) { quickLookURL = nil }
    }
}
