#if os(macOS)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif
import AppCore
import Foundation
import Observation
import SwiftUI

public enum DevTextUtilityMode: String, CaseIterable, Identifiable, Sendable {
    case json
    case base64
    case url
    case jwt
    case timestamp
    case uuid

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .json: "JSON"
        case .base64: "Base64"
        case .url: "URL"
        case .jwt: "JWT"
        case .timestamp: "Timestamp"
        case .uuid: "UUID"
        }
    }

    public var systemImage: String {
        switch self {
        case .json: "curlybraces"
        case .base64: "textformat.abc"
        case .url: "link"
        case .jwt: "key.viewfinder"
        case .timestamp: "clock"
        case .uuid: "number"
        }
    }

    var inputPlaceholder: String {
        switch self {
        case .json: "Paste JSON object or array…"
        case .base64: "Enter UTF-8 text or Base64 string…"
        case .url: "Enter text or percent-encoded URL…"
        case .jwt: "Paste a JWT (header.payload.signature)…"
        case .timestamp: "Unix seconds (e.g. 1700000000) or ISO-8601 date…"
        case .uuid: ""
        }
    }
}

@MainActor
@Observable
public final class DevUtilsModel {
    private enum TransformOutcome: Sendable {
        case text(String)
        case jwt(header: String, payload: String)
        case timestamp(iso8601UTC: String, localFormatted: String, unixSeconds: Int64)
    }

    public var mode: DevTextUtilityMode = .json
    public var inputText = ""
    public private(set) var outputText = ""
    public private(set) var jwtHeaderText = ""
    public private(set) var jwtPayloadText = ""
    public private(set) var timestampUTC = ""
    public private(set) var timestampLocal = ""
    public private(set) var timestampUnix = ""
    public var urlSafeBase64 = false
    public var lowercaseUUID = false
    public var uuidCount = 1
    public var error: String?
    public private(set) var isWorking = false

    @ObservationIgnored private var currentTask: Task<Void, Never>?

    public init() {}

    var hasOutput: Bool {
        !outputText.isEmpty || !jwtHeaderText.isEmpty || !jwtPayloadText.isEmpty || !timestampUTC.isEmpty
    }

    public func selectMode(_ newMode: DevTextUtilityMode) {
        guard newMode != mode else { return }
        currentTask?.cancel()
        currentTask = nil
        mode = newMode
        isWorking = false
        clearOutputs()
        if newMode == .uuid {
            generateUUIDs()
        }
    }

    public func paste(_ text: String) {
        inputText = text
        error = nil
        switch mode {
        case .json:
            formatJSON(pretty: true)
        case .jwt:
            decodeJWT()
        case .timestamp:
            convertTimestampAuto()
        case .base64, .url, .uuid:
            break
        }
    }

    public func clear() {
        currentTask?.cancel()
        currentTask = nil
        isWorking = false
        inputText = ""
        clearOutputs()
    }

    public func cancelWork() {
        currentTask?.cancel()
        currentTask = nil
        isWorking = false
    }

    public func formatJSON(pretty: Bool) {
        let source = inputText
        runTransform {
            .text(try DevTextUtilities.formatJSON(source, pretty: pretty))
        }
    }

    public func encodeBase64() {
        let source = inputText
        let urlSafe = urlSafeBase64
        runTransform {
            guard !source.isEmpty else { throw DevTextUtilityError.emptyInput }
            return .text(DevTextUtilities.encodeBase64(source, urlSafe: urlSafe))
        }
    }

    public func decodeBase64() {
        let source = inputText
        runTransform {
            .text(try DevTextUtilities.decodeBase64(source))
        }
    }

    public func encodeURL() {
        let source = inputText
        runTransform {
            guard !source.isEmpty else { throw DevTextUtilityError.emptyInput }
            return .text(DevTextUtilities.encodeURL(source))
        }
    }

    public func decodeURL() {
        let source = inputText
        runTransform {
            .text(try DevTextUtilities.decodeURL(source))
        }
    }

    public func decodeJWT() {
        let source = inputText
        runTransform {
            let decoded = try DevTextUtilities.decodeJWTPayload(source)
            return .jwt(header: decoded.headerJSON, payload: decoded.payloadJSON)
        }
    }

    public func timestampNow() {
        let now = Int64(Date.now.timeIntervalSince1970)
        inputText = "\(now)"
        let formatted = DevTextUtilities.formatTimestamp(Double(now))
        apply(
            .timestamp(
                iso8601UTC: formatted.iso8601UTC,
                localFormatted: formatted.localFormatted,
                unixSeconds: now
            )
        )
    }

    public func convertFromUnix() {
        let source = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        runTransform {
            guard !source.isEmpty else { throw DevTextUtilityError.emptyInput }
            guard let seconds = Double(source), seconds.isFinite else {
                throw DevTextUtilityError.invalidTimestamp("Expected a numeric Unix timestamp in seconds.")
            }
            let formatted = DevTextUtilities.formatTimestamp(seconds)
            return .timestamp(
                iso8601UTC: formatted.iso8601UTC,
                localFormatted: formatted.localFormatted,
                unixSeconds: Int64(seconds)
            )
        }
    }

    public func convertFromISO8601() {
        let source = inputText
        runTransform {
            let unix = try DevTextUtilities.parseISO8601(source)
            let formatted = DevTextUtilities.formatTimestamp(Double(unix))
            return .timestamp(
                iso8601UTC: formatted.iso8601UTC,
                localFormatted: formatted.localFormatted,
                unixSeconds: unix
            )
        }
    }

    public func convertTimestampAuto() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let seconds = Double(trimmed), seconds.isFinite {
            convertFromUnix()
        } else {
            convertFromISO8601()
        }
    }

    public func generateUUIDs() {
        let count = max(1, min(uuidCount, 20))
        let lowercase = lowercaseUUID
        let generated = (0..<count).map { _ in DevTextUtilities.generateUUID(lowercase: lowercase) }
        apply(.text(generated.joined(separator: "\n")))
    }

    public func cancelAndWait() async {
        currentTask?.cancel()
        await currentTask?.value
        currentTask = nil
        isWorking = false
    }

    func waitForCurrentTask() async {
        await currentTask?.value
    }

    private func clearOutputs() {
        outputText = ""
        jwtHeaderText = ""
        jwtPayloadText = ""
        timestampUTC = ""
        timestampLocal = ""
        timestampUnix = ""
        error = nil
    }

    private func apply(_ outcome: TransformOutcome) {
        clearOutputs()
        switch outcome {
        case .text(let value):
            outputText = value
        case .jwt(let header, let payload):
            jwtHeaderText = header
            jwtPayloadText = payload
        case .timestamp(let iso8601UTC, let localFormatted, let unixSeconds):
            timestampUTC = iso8601UTC
            timestampLocal = localFormatted
            timestampUnix = "\(unixSeconds)"
        }
    }

    private func runTransform(_ work: @escaping @Sendable () throws -> TransformOutcome) {
        currentTask?.cancel()
        error = nil
        isWorking = true
        currentTask = Task { [weak self] in
            do {
                let outcome = try await Task.detached(priority: .userInitiated) {
                    try work()
                }.value
                guard !Task.isCancelled else { return }
                self?.apply(outcome)
                self?.isWorking = false
            } catch is CancellationError {
                self?.isWorking = false
            } catch {
                self?.clearOutputs()
                self?.error = error.localizedDescription
                self?.isWorking = false
            }
        }
    }
}

public struct DevUtilsActionView: View {
    @Bindable private var model: DevUtilsModel
    @Environment(\.studioDensity) private var density
    @Environment(\.studioToast) private var studioToast
    @State private var copiedKey: String?
    @FocusState private var isInputFocused: Bool

    public init(model: DevUtilsModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            modeSection
            inputSection
            if let error = model.error {
                Section {
                    errorBanner(error)
                }
            }
            outputSection
        }
        .formStyle(.grouped)
        .tint(FileLabAction.devUtils.color)
        #if os(iOS)
            .navigationTitle(FileLabAction.devUtils.title)
        #endif
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)

            Button("Dismiss") {
                model.error = nil
            }
            .buttonStyle(.borderless)
            .font(.caption.weight(.semibold))
            #if os(macOS)
                .help("Dismiss error")
            #endif
        }
    }

    private var modeSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DevTextUtilityMode.allCases) { item in
                        modePill(item)
                    }
                }
                .padding(.horizontal, density.rowVerticalPadding)
                .padding(.vertical, density.rowVerticalPadding)
            }
            .studioGlassSurface(cornerRadius: density.cardCornerRadius, tint: FileLabAction.devUtils.color)
        } header: {
            Text("Mode")
        } footer: {
            if model.mode == .jwt {
                Label(DevTextUtilities.jwtOfflineDisclaimer, systemImage: "lock.shield")
                    .font(.caption)
            }
        }
    }

    private func modePill(_ item: DevTextUtilityMode) -> some View {
        let selected = model.mode == item
        return Button {
            StudioHaptics.selection()
            model.selectMode(item)
        } label: {
            Label(item.title, systemImage: item.systemImage)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(
                    selected ? FileLabAction.devUtils.color : Color.secondary.opacity(0.14),
                    in: .capsule
                )
        }
        .buttonStyle(.plain)
        .help("Switch to \(item.title) utility")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("filelab.devutils.mode.\(item.rawValue)")
    }

    @ViewBuilder private var inputSection: some View {
        if model.mode == .uuid {
            Section("UUID Generator") {
                Toggle("Lowercase", isOn: $model.lowercaseUUID)
                Stepper(value: $model.uuidCount, in: 1...20) {
                    Text("Count: \(model.uuidCount)")
                        .monospacedDigit()
                }
                HStack(spacing: 8) {
                    Button("Generate", systemImage: "sparkles") {
                        StudioHaptics.lightImpact()
                        model.generateUUIDs()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Generate fresh UUIDs (⌘↩)")
                    .accessibilityLabel("Generate UUIDs")
                    if model.hasOutput {
                        Spacer()
                        Button("Clear", systemImage: "xmark.circle", role: .destructive) {
                            StudioHaptics.selection()
                            model.clear()
                        }
                        .buttonStyle(.bordered)
                        .keyboardShortcut(.escape, modifiers: [])
                        .help("Clear generated UUIDs (Esc)")
                        .accessibilityLabel("Clear generated UUIDs")
                    }
                }
            }
        } else {
            Section("Input") {
                if model.mode == .timestamp {
                    TextField(model.mode.inputPlaceholder, text: $model.inputText)
                        .font(.callout.monospaced())
                        .focused($isInputFocused)
                        .onSubmit {
                            model.convertTimestampAuto()
                        }
                        .onKeyPress(.escape) {
                            guard !model.inputText.isEmpty || isInputFocused else { return .ignored }
                            if !model.inputText.isEmpty {
                                StudioHaptics.selection()
                                model.inputText = ""
                            } else {
                                isInputFocused = false
                            }
                            return .handled
                        }
                } else {
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $model.inputText)
                            .font(.callout.monospaced())
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 110, maxHeight: 200)
                            .focused($isInputFocused)
                            .onKeyPress(.escape) {
                                guard isInputFocused else { return .ignored }
                                isInputFocused = false
                                return .handled
                            }
                        if model.inputText.isEmpty {
                            Text(model.mode.inputPlaceholder)
                                .font(.callout.monospaced())
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(6)
                    .background(Color.secondary.opacity(0.06), in: .rect(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.secondary.opacity(0.2))
                    )
                }

                if model.mode == .base64 {
                    Toggle("URL-safe Base64 (no padding)", isOn: $model.urlSafeBase64)
                }

                HStack(spacing: 8) {
                    if model.isWorking {
                        ProgressView().controlSize(.small)
                        Text("Processing…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancel", role: .cancel) {
                            model.cancelWork()
                        }
                        .buttonStyle(.bordered)
                        .keyboardShortcut(.cancelAction)
                    } else {
                        actionButtons
                        Spacer()
                    }
                }

                HStack(spacing: 8) {
                    Button("Paste from Clipboard", systemImage: "doc.on.clipboard") {
                        if let text = pasteFromClipboard(), !text.isEmpty {
                            StudioHaptics.selection()
                            model.paste(text)
                            studioToast?.show(
                                "Pasted from clipboard",
                                systemImage: "doc.on.clipboard",
                                tint: FileLabAction.devUtils.color
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Paste text from clipboard into input")
                    .accessibilityLabel("Paste from clipboard")
                    Spacer()
                    if !model.isWorking && (!model.inputText.isEmpty || model.hasOutput) {
                        Button("Clear", systemImage: "xmark.circle", role: .destructive) {
                            StudioHaptics.selection()
                            model.clear()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .keyboardShortcut(.escape, modifiers: [])
                        .help("Clear input and output (Esc)")
                        .accessibilityLabel("Clear input and output")
                    }
                }
                #if os(macOS)
                    .background {
                        Button("") {
                            isInputFocused = true
                        }
                        .keyboardShortcut("f", modifiers: .command)
                        .hidden()
                    }
                #endif
            }
        }
    }

    @ViewBuilder private var actionButtons: some View {
        switch model.mode {
        case .json:
            Button("Pretty Print") { model.formatJSON(pretty: true) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                #if os(macOS)
                    .help("Pretty print JSON (⌘↩)")
                #endif
                .disabled(model.isWorking)
            Button("Minify") { model.formatJSON(pretty: false) }
                .buttonStyle(.bordered)
                .disabled(model.isWorking)
        case .base64:
            Button("Encode") { model.encodeBase64() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                #if os(macOS)
                    .help("Encode text to Base64 (⌘↩)")
                #endif
                .disabled(model.isWorking)
            Button("Decode") { model.decodeBase64() }
                .buttonStyle(.bordered)
                .disabled(model.isWorking)
        case .url:
            Button("Encode") { model.encodeURL() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                #if os(macOS)
                    .help("Percent-encode URL (⌘↩)")
                #endif
                .disabled(model.isWorking)
            Button("Decode") { model.decodeURL() }
                .buttonStyle(.bordered)
                .disabled(model.isWorking)
        case .jwt:
            Button("Decode") { model.decodeJWT() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                #if os(macOS)
                    .help("Decode JWT header and payload (⌘↩)")
                #endif
                .disabled(model.isWorking)
        case .timestamp:
            Button("Now") { model.timestampNow() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                #if os(macOS)
                    .help("Insert current timestamp (⌘↩)")
                #endif
            Button("From Unix") { model.convertFromUnix() }
                .buttonStyle(.bordered)
                .disabled(model.isWorking)
            Button("From ISO-8601") { model.convertFromISO8601() }
                .buttonStyle(.bordered)
                .disabled(model.isWorking)
        case .uuid:
            EmptyView()
        }
    }

    @ViewBuilder private var outputSection: some View {
        switch model.mode {
        case .jwt:
            if !model.jwtHeaderText.isEmpty || !model.jwtPayloadText.isEmpty {
                Section {
                    codeOutputBox(title: "Header", value: model.jwtHeaderText, copyKey: "jwt-header")
                    codeOutputBox(title: "Payload", value: model.jwtPayloadText, copyKey: "jwt-payload")
                } header: {
                    Text("Decoded Token")
                } footer: {
                    Text(DevTextUtilities.jwtOfflineDisclaimer)
                }
            }
        case .timestamp:
            if !model.timestampUTC.isEmpty {
                Section("Converted Timestamp") {
                    copyableRow(label: "ISO-8601 (UTC)", value: model.timestampUTC, key: "ts-utc")
                    copyableRow(label: "Local Time", value: model.timestampLocal, key: "ts-local")
                    copyableRow(label: "Unix Seconds", value: model.timestampUnix, key: "ts-unix")
                }
            }
        case .json, .base64, .url, .uuid:
            if !model.outputText.isEmpty {
                Section("Output") {
                    codeOutputBox(title: nil, value: model.outputText, copyKey: "output")
                }
            }
        }
    }

    private func codeOutputBox(title: String?, value: String, copyKey: String) -> some View {
        let copyTitle: String =
            if copiedKey == copyKey {
                "Copied"
            } else if model.mode == .uuid {
                model.uuidCount == 1 ? "Copy UUID" : "Copy UUIDs"
            } else {
                "Copy Output"
            }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let title {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(
                    copyTitle,
                    systemImage: copiedKey == copyKey ? "checkmark" : "doc.on.clipboard"
                ) {
                    copyText(value)
                    markCopied(copyKey)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Copy output to clipboard")
                .accessibilityLabel(title.map { "Copy \($0)" } ?? copyTitle)
            }
            ScrollView([.vertical, .horizontal]) {
                Text(value)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(minHeight: 52, maxHeight: 260)
            .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
        }
        .padding(.vertical, 2)
    }

    private func copyableRow(label: String, value: String, key: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.callout.monospaced()).textSelection(.enabled)
            }
            Spacer()
            Button(
                copiedKey == key ? "Copied" : "Copy",
                systemImage: copiedKey == key ? "checkmark" : "doc.on.clipboard"
            ) {
                copyText(value)
                markCopied(key)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Copy \(label) to clipboard")
            .accessibilityLabel("Copy \(label)")
        }
    }

    private func markCopied(_ key: String) {
        copiedKey = key
        StudioHaptics.selection()
        studioToast?.show("Copied output")
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copiedKey == key { copiedKey = nil }
        }
    }

    private func copyText(_ text: String) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #elseif canImport(UIKit)
            UIPasteboard.general.string = text
        #endif
    }

    private func pasteFromClipboard() -> String? {
        #if os(macOS)
            return NSPasteboard.general.string(forType: .string)
        #elseif canImport(UIKit)
            return UIPasteboard.general.string
        #else
            return nil
        #endif
    }
}
