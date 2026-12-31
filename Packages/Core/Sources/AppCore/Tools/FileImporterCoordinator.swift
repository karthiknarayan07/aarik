import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Coordinates file importer presentations through a single root `.fileImporter` host on iOS.
///
/// SwiftUI on iOS silently overwrites earlier sibling `.fileImporter(...)` modifiers attached to the same view.
/// Hosting one coordinator at the root view and routing per-screen pickers through `studioFileImporter(...)`
/// keeps multiple file and folder pickers on the same screen working reliably.
@MainActor
@Observable
public final class FileImporterCoordinator {
    /// A single pending file-import presentation request.
    public struct Request: Identifiable {
        public let id: UUID
        public let allowedContentTypes: [UTType]
        public let allowsMultipleSelection: Bool
        public let onCompletion: @MainActor (Result<[URL], any Error>) -> Void
        public let onDismiss: @MainActor () -> Void

        public init(
            id: UUID = UUID(),
            allowedContentTypes: [UTType],
            allowsMultipleSelection: Bool = false,
            onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void,
            onDismiss: @escaping @MainActor () -> Void = {}
        ) {
            self.id = id
            self.allowedContentTypes = allowedContentTypes
            self.allowsMultipleSelection = allowsMultipleSelection
            self.onCompletion = onCompletion
            self.onDismiss = onDismiss
        }
    }

    public var activeRequest: Request?

    @ObservationIgnored
    private var pendingCompletionRequest: Request?

    public init() {}

    public var isPresented: Bool {
        get { activeRequest != nil }
        set {
            guard !newValue, let dismissed = activeRequest else { return }
            activeRequest = nil
            pendingCompletionRequest = dismissed
            dismissed.onDismiss()
        }
    }

    public func present(
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool = false,
        onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void,
        onDismiss: @escaping @MainActor () -> Void = {}
    ) {
        pendingCompletionRequest = nil
        if let previous = activeRequest {
            activeRequest = nil
            previous.onDismiss()
        }
        activeRequest = Request(
            allowedContentTypes: allowedContentTypes,
            allowsMultipleSelection: allowsMultipleSelection,
            onCompletion: onCompletion,
            onDismiss: onDismiss
        )
    }

    public func handleCompletion(_ result: Result<[URL], any Error>) {
        let wasActive = activeRequest != nil
        guard let request = activeRequest ?? pendingCompletionRequest else { return }
        activeRequest = nil
        pendingCompletionRequest = nil
        if wasActive {
            request.onDismiss()
        }
        request.onCompletion(result)
    }

    public func handleCancellation() {
        pendingCompletionRequest = nil
        guard let request = activeRequest else { return }
        activeRequest = nil
        request.onDismiss()
    }
}

extension EnvironmentValues {
    @Entry public var fileImporterCoordinator: FileImporterCoordinator? = nil
}

extension View {
    /// Injects a shared file-importer coordinator and, on iOS, attaches the single root `.fileImporter` host.
    @MainActor
    public func studioFileImporterHost(_ coordinator: FileImporterCoordinator) -> some View {
        modifier(StudioFileImporterHostModifier(coordinator: coordinator))
    }

    /// Presents a file importer using the shared root coordinator on iOS, or native `.fileImporter` on macOS.
    @MainActor
    public func studioFileImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        allowsMultipleSelection: Bool,
        onCompletion: @escaping @MainActor (Result<[URL], any Error>) -> Void
    ) -> some View {
        #if os(iOS)
            modifier(
                StudioFileImporterModifier(
                    isPresented: isPresented,
                    allowedContentTypes: allowedContentTypes,
                    allowsMultipleSelection: allowsMultipleSelection,
                    onCompletion: onCompletion
                )
            )
        #else
            fileImporter(
                isPresented: isPresented,
                allowedContentTypes: allowedContentTypes,
                allowsMultipleSelection: allowsMultipleSelection
            ) { result in
                onCompletion(result)
            }
        #endif
    }

    /// Presents a single-item file importer using the shared root coordinator on iOS, or native `.fileImporter`
    /// on macOS.
    @MainActor
    public func studioFileImporter(
        isPresented: Binding<Bool>,
        allowedContentTypes: [UTType],
        onCompletion: @escaping @MainActor (Result<URL, any Error>) -> Void
    ) -> some View {
        #if os(iOS)
            studioFileImporter(
                isPresented: isPresented,
                allowedContentTypes: allowedContentTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let first = urls.first {
                        onCompletion(.success(first))
                    } else {
                        onCompletion(.failure(CocoaError(.userCancelled)))
                    }
                case .failure(let error):
                    onCompletion(.failure(error))
                }
            }
        #else
            fileImporter(
                isPresented: isPresented,
                allowedContentTypes: allowedContentTypes
            ) { result in
                onCompletion(result)
            }
        #endif
    }
}

private struct StudioFileImporterHostModifier: ViewModifier {
    let coordinator: FileImporterCoordinator

    func body(content: Content) -> some View {
        #if os(iOS)
            content
                .environment(\.fileImporterCoordinator, coordinator)
                .fileImporter(
                    isPresented: Binding(
                        get: { coordinator.isPresented },
                        set: { coordinator.isPresented = $0 }
                    ),
                    allowedContentTypes: coordinator.activeRequest?.allowedContentTypes ?? [.item],
                    allowsMultipleSelection: coordinator.activeRequest?.allowsMultipleSelection ?? false,
                    onCompletion: { result in
                        coordinator.handleCompletion(result)
                    },
                    onCancellation: {
                        coordinator.handleCancellation()
                    }
                )
        #else
            content
                .environment(\.fileImporterCoordinator, coordinator)
        #endif
    }
}

#if os(iOS)
    private struct StudioFileImporterModifier: ViewModifier {
        @Environment(\.fileImporterCoordinator) private var coordinator
        @Binding var isPresented: Bool
        let allowedContentTypes: [UTType]
        let allowsMultipleSelection: Bool
        let onCompletion: @MainActor (Result<[URL], any Error>) -> Void
        @State private var presentedRequestID: UUID?

        func body(content: Content) -> some View {
            if let coordinator {
                content
                    .onChange(of: isPresented, initial: true) { _, presented in
                        if presented {
                            coordinator.present(
                                allowedContentTypes: allowedContentTypes,
                                allowsMultipleSelection: allowsMultipleSelection,
                                onCompletion: { result in
                                    presentedRequestID = nil
                                    isPresented = false
                                    onCompletion(result)
                                },
                                onDismiss: {
                                    presentedRequestID = nil
                                    isPresented = false
                                }
                            )
                            presentedRequestID = coordinator.activeRequest?.id
                        } else if let requestID = presentedRequestID,
                            coordinator.activeRequest?.id == requestID
                        {
                            presentedRequestID = nil
                            coordinator.isPresented = false
                        }
                    }
            } else {
                content
                    .fileImporter(
                        isPresented: $isPresented,
                        allowedContentTypes: allowedContentTypes,
                        allowsMultipleSelection: allowsMultipleSelection
                    ) { result in
                        onCompletion(result)
                    }
            }
        }
    }
#endif
