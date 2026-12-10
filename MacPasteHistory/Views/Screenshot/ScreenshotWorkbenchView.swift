import AppKit
import SwiftUI

struct ScreenshotWorkbenchView: View {
    @ObservedObject var viewModel: ScreenshotWorkbenchViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerToolbar
            ScreenshotAnnotationCanvasView(
                displayImage: viewModel.renderedPreviewImage,
                imageAspectRatio: viewModel.imageAspectRatio,
                activeTool: viewModel.activeAnnotationTool,
                selectedColor: viewModel.selectedAnnotationColor,
                selectedStrokeSize: viewModel.selectedStrokeSize,
                onCommitAnnotation: { kind in
                    viewModel.addAnnotation(kind)
                }
            )
            .frame(
                maxWidth: .infinity,
                minHeight: 160,
                maxHeight: viewModel.isTextSectionExpanded
                    ? 240
                    : (viewModel.imageAspectRatio < 0.65 ? 460 : 340)
            )
            ScreenshotAnnotationToolbarView(
                activeTool: viewModel.activeAnnotationTool,
                selectedColor: viewModel.selectedAnnotationColor,
                selectedStrokeSize: viewModel.selectedStrokeSize,
                canUndo: viewModel.annotationDocument.canUndo,
                canRedo: viewModel.annotationDocument.canRedo,
                hasAnnotations: viewModel.annotationDocument.hasAnnotations,
                onSelectTool: { viewModel.toggleAnnotationTool($0) },
                onSelectColor: { viewModel.selectAnnotationColor($0) },
                onSelectStrokeSize: { viewModel.selectStrokeSize($0) },
                onUndo: { viewModel.undoAnnotation() },
                onRedo: { viewModel.redoAnnotation() },
                onClear: { viewModel.clearAnnotations() }
            )
            if viewModel.detectedBarcodes.isEmpty == false {
                barcodeSection
            }
            if let bannerMessage = viewModel.statusBannerMessage {
                statusBanner(bannerMessage)
            }
            if viewModel.isTextSectionExpanded {
                Divider()
                textExtractionAndTranslationSection
            }
        }
        .padding(16)
        .frame(
            minWidth: 680,
            idealWidth: 760,
            maxWidth: 920
        )
        .background(.regularMaterial)
        .onAppear {
            viewModel.startInitialTasksIfNeeded()
        }
        .onExitCommand {
            viewModel.closeWorkbench()
        }
    }

    private var headerToolbar: some View {
        HStack(spacing: 8) {
            Label(L10n.string("screenshot.workbench.title"), systemImage: "viewfinder")
                .font(.headline)

            Text(viewModel.dimensionsLabel)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.secondary.opacity(0.12))
                .clipShape(Capsule())

            Spacer()

            Button {
                _ = viewModel.copyImage()
            } label: {
                Label(L10n.string("screenshot.action.copy-image"), systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                _ = viewModel.saveImage()
            } label: {
                Label(L10n.string("screenshot.action.save-image"), systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut("s", modifiers: .command)

            if viewModel.canStartScrollingCapture {
                Button {
                    viewModel.startScrollingCapture()
                } label: {
                    Label(L10n.string("screenshot.action.scroll-capture"), systemImage: "arrow.up.and.down.viewfinder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("l", modifiers: .command)
            }

            Button {
                _ = viewModel.pinImage()
            } label: {
                Label(L10n.string("screenshot.action.pin"), systemImage: "pin")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut("p", modifiers: .command)

            Button {
                viewModel.triggerExtractText(autoCopyIfConfigured: false)
            } label: {
                Label(L10n.string("screenshot.action.extract-text"), systemImage: "text.viewfinder")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.ocrPhase.isRunning)

            Button {
                viewModel.triggerTranslate(autoCopyIfConfigured: false)
            } label: {
                Label(L10n.string("screenshot.action.translate"), systemImage: "character.bubble")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.translationPhase.isRunning)

            Button {
                viewModel.closeWorkbench()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
            .help(L10n.string("Close"))
            .keyboardShortcut(.cancelAction)
        }
    }

    private var barcodeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(viewModel.detectedBarcodes) { barcode in
                HStack(spacing: 8) {
                    Image(systemName: "qrcode.viewfinder")
                        .foregroundStyle(.tint)
                    Text(L10n.string("screenshot.barcode.detected"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(barcode.payload)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(L10n.string("Copy")) {
                        _ = viewModel.copyBarcodePayload(barcode)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    if barcode.openableWebURL != nil {
                        Button(L10n.string("screenshot.barcode.open-url")) {
                            viewModel.openBarcodeURL(barcode)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.green.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var textExtractionAndTranslationSection: some View {
        HStack(alignment: .top, spacing: 12) {
            ocrColumn
            translationColumn
        }
        .frame(minHeight: 190, maxHeight: 240)
    }

    private var ocrColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.string("screenshot.ocr.section-title"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if viewModel.ocrPhase.isRunning {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if case .failed(let message) = viewModel.ocrPhase {
                errorBox(message: message, showSettingsButton: false)
            } else {
                TextEditor(text: $viewModel.recognizedText)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
                    )
            }

            HStack(spacing: 8) {
                Button(L10n.string("screenshot.action.copy-source")) {
                    _ = viewModel.copyRecognizedText()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(hasTrimmedText(viewModel.recognizedText) == false)

                Button(L10n.string("screenshot.action.copy-and-paste")) {
                    let source = viewModel.recognizedText
                    Task {
                        _ = await viewModel.copyAndPasteToOrigin(source)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(hasTrimmedText(viewModel.recognizedText) == false)

                Spacer()
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var translationColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(L10n.string("screenshot.translate.section-title"))
                    .font(.subheadline.weight(.semibold))

                Picker(
                    "",
                    selection: Binding(
                        get: { viewModel.translationTarget },
                        set: { viewModel.selectTranslationTarget($0) }
                    )
                ) {
                    ForEach(AITranslationTarget.allCases) { target in
                        Text(L10n.string(target.titleKey)).tag(target)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 145)

                Spacer()

                if viewModel.translationPhase.isRunning {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button {
                        viewModel.triggerTranslate(autoCopyIfConfigured: false)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.string("screenshot.action.retranslate"))
                    .disabled(
                        hasTrimmedText(viewModel.recognizedText) == false && viewModel.ocrPhase.isRunning
                    )
                }
            }

            if case .failed(let message) = viewModel.translationPhase {
                errorBox(message: message, showSettingsButton: viewModel.isMissingAPIKeyError)
            } else {
                TextEditor(text: $viewModel.translatedText)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
                    )
            }

            HStack(spacing: 8) {
                Button(L10n.string("screenshot.action.copy-translation")) {
                    _ = viewModel.copyTranslatedText()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(hasTrimmedText(viewModel.translatedText) == false)

                Button(L10n.string("screenshot.action.copy-and-paste")) {
                    let translated = viewModel.translatedText
                    Task {
                        _ = await viewModel.copyAndPasteToOrigin(translated)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(hasTrimmedText(viewModel.translatedText) == false)

                Spacer()
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func errorBox(message: String, showSettingsButton: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            if showSettingsButton {
                Button(L10n.string("Open Settings")) {
                    viewModel.openSettingsForAPIKey()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func hasTrimmedText(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }
}
