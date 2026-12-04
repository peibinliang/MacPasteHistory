import AppKit
import SwiftUI

@MainActor
final class PinnedScreenshotItemModel: ObservableObject {
    let id: UUID
    let pngData: Data
    let image: NSImage
    let basePointSize: CGSize

    @Published var zoomScale: CGFloat = 1.0
    @Published var windowOpacity: Double = 1.0
    @Published var isHovered = false

    init(id: UUID, pngData: Data, image: NSImage, basePointSize: CGSize) {
        self.id = id
        self.pngData = pngData
        self.image = image
        self.basePointSize = basePointSize
    }

    var zoomPercentageLabel: String {
        "\(Int((zoomScale * 100).rounded()))%"
    }
}

struct PinnedScreenshotView: View {
    @ObservedObject var model: PinnedScreenshotItemModel
    let totalPinnedCount: () -> Int
    let onCopyImage: () -> Void
    let onSaveImage: () -> Void
    let onResetZoom: () -> Void
    let onSetOpacity: (Double) -> Void
    let onClose: () -> Void
    let onCloseAll: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(nsImage: model.image)
                .resizable()
                .interpolation(.high)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.white.opacity(0.35), lineWidth: 1)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.black.opacity(0.28), lineWidth: 0.5)
                )

            if model.isHovered {
                hoverControlBar
                    .padding(6)
                    .transition(.opacity)
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                model.isHovered = hovering
            }
        }
        .onTapGesture(count: 2) {
            onClose()
        }
        .contextMenu {
            Button(L10n.string("screenshot.action.copy-image"), action: onCopyImage)
            Button(L10n.string("screenshot.action.save-image"), action: onSaveImage)
            Divider()
            Button(L10n.string("screenshot.pin.actual-size"), action: onResetZoom)
            Menu(L10n.string("screenshot.pin.opacity")) {
                Button("100%") { onSetOpacity(1.0) }
                Button("70%") { onSetOpacity(0.70) }
                Button("45%") { onSetOpacity(0.45) }
            }
            Divider()
            Button(L10n.string("screenshot.pin.close"), action: onClose)
            if totalPinnedCount() > 1 {
                Button(L10n.string("screenshot.pin.close-all"), action: onCloseAll)
            }
        }
    }

    private var hoverControlBar: some View {
        HStack(spacing: 6) {
            Button(action: onResetZoom) {
                Text(model.zoomPercentageLabel)
                    .font(.caption2.monospacedDigit().weight(.semibold))
            }
            .buttonStyle(.plain)
            .help(L10n.string("screenshot.pin.actual-size"))

            Button {
                let nextOpacity: Double
                if model.windowOpacity > 0.85 {
                    nextOpacity = 0.70
                } else if model.windowOpacity > 0.55 {
                    nextOpacity = 0.45
                } else {
                    nextOpacity = 1.0
                }
                onSetOpacity(nextOpacity)
            } label: {
                Image(systemName: "circle.lefthalf.filled")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .help(L10n.string("screenshot.pin.opacity"))

            Button(action: onCopyImage) {
                Image(systemName: "doc.on.doc")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .help(L10n.string("screenshot.action.copy-image"))

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
            }
            .buttonStyle(.plain)
            .help(L10n.string("screenshot.pin.close"))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.68))
        .clipShape(Capsule())
    }
}
