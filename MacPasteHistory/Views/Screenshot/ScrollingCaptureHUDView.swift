import AppKit
import SwiftUI

enum ScrollingCaptureStatusState: Equatable {
    case waitingForScroll
    case stitching(frames: Int, pixelHeight: Int)
    case autoScrolling(frames: Int, pixelHeight: Int)
    case reachedBottom(pixelHeight: Int)
    case autoScrollPermissionNeeded
    case overlapWarning
    case reachedMaxLimit(pixelHeight: Int)
}

@MainActor
final class ScrollingCaptureSessionModel: ObservableObject {
    @Published var status: ScrollingCaptureStatusState = .waitingForScroll
    @Published var previewImage: NSImage?
    @Published var isAutoScrolling: Bool = false
    @Published var isFinishing: Bool = false
    @Published var previewScrollRevision: Int = 0
    var lastKnownFrameCount: Int = 1
    var lastKnownPixelHeight: Int = 0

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
        case let .autoScrolling(frames, pixelHeight):
            return String(
                format: L10n.string("screenshot.scroll.status.auto-scrolling"),
                Int64(frames),
                Int64(pixelHeight)
            )
        case let .reachedBottom(pixelHeight):
            return String(
                format: L10n.string("screenshot.scroll.status.reached-bottom"),
                Int64(pixelHeight)
            )
        case .autoScrollPermissionNeeded:
            return L10n.string("screenshot.scroll.status.auto-accessibility-needed")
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
        switch status {
        case .overlapWarning, .autoScrollPermissionNeeded:
            return true
        default:
            return false
        }
    }

    var indicatorColor: Color {
        if isWarning {
            return .orange
        }
        if isAutoScrolling {
            return .accentColor
        }
        return .green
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
    private static let bottomAnchorID = "scrolling-preview-bottom-anchor"

    @ObservedObject var model: ScrollingCaptureSessionModel
    let onToggleAutoScroll: () -> Void
    let onFinish: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Circle()
                    .fill(model.indicatorColor)
                    .frame(width: 8, height: 8)
                Text(L10n.string("screenshot.scroll.hud.title"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }

            Text(model.statusText)
                .font(.caption)
                .foregroundStyle(model.isWarning ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(3)

            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .underPageBackgroundColor).opacity(0.75))
                if let previewImage = model.previewImage {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: true) {
                            VStack(spacing: 0) {
                                Image(nsImage: previewImage)
                                    .resizable()
                                    .interpolation(.medium)
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity)
                                    .padding(4)
                                Color.clear
                                    .frame(height: 1)
                                    .id(Self.bottomAnchorID)
                            }
                        }
                        .onChange(of: model.previewScrollRevision) { _, _ in
                            proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
                        }
                    }
                }
            }
            .frame(width: 184, height: 214)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
            )

            Button(action: onToggleAutoScroll) {
                Label(
                    model.isAutoScrolling
                        ? L10n.string("screenshot.scroll.action.pause-auto")
                        : L10n.string("screenshot.scroll.action.auto-scroll"),
                    systemImage: model.isAutoScrolling ? "pause.fill" : "chevron.down.circle"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isFinishing)

            HStack(spacing: 8) {
                Button(L10n.string("Cancel"), action: onCancel)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isFinishing)

                Spacer()

                Button(action: onFinish) {
                    Label(L10n.string("screenshot.scroll.action.finish"), systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.isFinishing)
            }
        }
        .padding(12)
        .frame(width: 208)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }
}
