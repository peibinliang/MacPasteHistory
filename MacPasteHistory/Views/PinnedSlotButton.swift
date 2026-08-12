import SwiftUI

struct PinnedSlotButton: View {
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
        .accessibilityLabel(String(format: L10n.string("Slot %lld"), slot.number.rawValue))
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
}
