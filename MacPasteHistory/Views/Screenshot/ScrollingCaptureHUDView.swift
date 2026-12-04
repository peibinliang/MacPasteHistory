import AppKit
import SwiftUI

enum ScrollingCaptureStatusState: Equatable {
    case waitingForScroll
    case stitching(frames: Int, pixelHeight: Int)
    case overlapWarning
    case reachedMaxLimit(pixelHeight: Int)
}

@MainActor
final class ScrollingCaptureSessionModel: ObservableObject {
    @Published var status: ScrollingCaptureStatusState = .waitingForScroll
    @Published var previewImage: NSImage?

    var statusText: String {
        switch status {
        case .waitingForScroll:
            return L10n.string("screenshot.scroll.status.waiting")
        case let .stitching(frames, pixelHeight):
            return String(
                format: L10n.string("screenshot.scroll.status.stitching"),
                Int64(frames),
                Int64(pixelHeight)
            )
        case .overlapWarning:
            return L10n.string("screenshot.scroll.status.too-fast")
        case let .reachedMaxLimit(pixelHeight):
            return String(
                format: L10n.string("screenshot.scroll.status.max-height"),
                Int64(pixelHeight)
            )
        }
    }

    var isWarning: Bool {
        if case .overlapWarning = status {
            return true
        }
        return false
    }
}

struct ScrollingViewportBorderView: View {
    let insetPadding: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.black.opacity(0.45), lineWidth: 3)
                .padding(insetPadding)

            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    Color.accentColor,
                    style: StrokeStyle(lineWidth: 2, dash: [8, 5])
                )
                .padding(insetPadding)
        }
        .background(Color.clear)
        .allowsHitTesting(false)
    }
}

struct ScrollingCaptureControlHUDView: View {
    @ObservedObject var model: ScrollingCaptureSessionModel
    let onFinish: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(model.isWarning ? Color.orange : Color.green)
                    .frame(width: 8, height: 8)
                Text(L10n.string("screenshot.scroll.hud.title"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }

            Text(model.statusText)
                .font(.caption)
                .foregroundStyle(model.isWarning ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .underPageBackgroundColor).opacity(0.75))
                if let previewImage = model.previewImage {
                    ScrollView(.vertical, showsIndicators: true) {
                        Image(nsImage: previewImage)
                            .resizable()
                            .interpolation(.medium)
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .padding(4)
                    }
                }
            }
            .frame(width: 176, height: 220)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
            )

            HStack(spacing: 8) {
                Button(L10n.string("Cancel"), action: onCancel)
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                Spacer()

                Button(action: onFinish) {
                    Label(L10n.string("screenshot.scroll.action.finish"), systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 200)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }
}
