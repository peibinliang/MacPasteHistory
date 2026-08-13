import AppKit
import SwiftUI

struct PinnedSlotButton: View {
    private static let maximumAccessibilityPreviewCharacterCount = 60

    let slot: PinnedSlot
    let copy: () -> Void
    let paste: () -> Void
    let edit: () -> Void
    let clear: () -> Void

    var body: some View {
        Menu {
            Button(L10n.string("Copy Slot"), action: copy)
                .disabled(slot.snapshot == nil)
            Button(L10n.string("Paste Slot"), action: paste)
                .disabled(slot.snapshot == nil)
            Button(L10n.string("Edit Custom Text"), action: edit)
            if slot.snapshot != nil {
                Button(L10n.string("Clear Slot"), role: .destructive, action: clear)
            }
        } label: {
            VStack(spacing: 3) {
                Text("\(slot.number.rawValue)")
                    .font(.caption.weight(.bold))
                Image(systemName: iconName)
                    .font(.system(size: 14))
                Text(preview)
                    .font(.caption2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .background(
            PinnedSlotAccessibilityMetadata(label: accessibilityLabel)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
        )
    }

    private var iconName: String {
        switch slot.snapshot {
        case .image: "photo"
        case .text, .customText: "doc.text"
        case nil: "plus"
        }
    }

    private var preview: String {
        switch slot.snapshot {
        case .text(let text, _), .customText(let text): text
        case .image: L10n.string("Image")
        case nil: L10n.string("Empty")
        }
    }

    private var accessibilityLabel: String {
        switch slot.snapshot {
        case .text(let text, _), .customText(let text):
            return String(
                format: L10n.string("pinned.accessibility.text"),
                slot.number.rawValue,
                boundedAccessibilityPreview(for: text)
            )
        case .image:
            return String(
                format: L10n.string("pinned.accessibility.image"),
                slot.number.rawValue
            )
        case nil:
            return String(
                format: L10n.string("pinned.accessibility.empty"),
                slot.number.rawValue
            )
        }
    }

    private func boundedAccessibilityPreview(for text: String) -> String {
        let normalizedWhitespace = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { $0.isEmpty == false }
            .joined(separator: " ")
        let safePreview = String(
            normalizedWhitespace.unicodeScalars.filter {
                CharacterSet.controlCharacters.contains($0) == false
            }
        )
        guard safePreview.count > Self.maximumAccessibilityPreviewCharacterCount else {
            return safePreview
        }
        return String(safePreview.prefix(Self.maximumAccessibilityPreviewCharacterCount)) + "…"
    }
}

private struct PinnedSlotAccessibilityMetadata: NSViewRepresentable {
    let label: String

    func makeNSView(context: Context) -> PinnedSlotAccessibilityView {
        let view = PinnedSlotAccessibilityView(frame: .zero)
        configure(view)
        return view
    }

    func updateNSView(_ view: PinnedSlotAccessibilityView, context: Context) {
        configure(view)
    }

    private func configure(_ view: PinnedSlotAccessibilityView) {
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.stateLabel = label
    }
}

private final class PinnedSlotAccessibilityView: NSView {
    var stateLabel = ""

    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        if attribute == .description {
            return stateLabel
        }
        return super.accessibilityAttributeValue(attribute)
    }
}
