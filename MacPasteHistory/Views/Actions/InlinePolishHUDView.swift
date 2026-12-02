import SwiftUI

enum InlinePolishHUDDisplayState: Equatable {
    case hidden
    case polishing(message: String, cancelTitle: String)
    case succeeded(message: String)
    case warning(message: String, actionTitle: String?)
    case failed(message: String)
}

@MainActor
final class InlinePolishHUDModel: ObservableObject {
    @Published var state: InlinePolishHUDDisplayState = .hidden
    var onCancel: (() -> Void)?
    var onAction: (() -> Void)?
}

struct InlinePolishHUDView: View {
    @ObservedObject var model: InlinePolishHUDModel

    var body: some View {
        Group {
            switch model.state {
            case .hidden:
                EmptyView()
            case let .polishing(message, cancelTitle):
                capsuleContent(
                    leading: {
                        ProgressView()
                            .controlSize(.small)
                    },
                    message: message,
                    buttonTitle: cancelTitle,
                    action: { model.onCancel?() }
                )
            case let .succeeded(message):
                capsuleContent(
                    leading: {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    },
                    message: message,
                    buttonTitle: nil,
                    action: nil
                )
            case let .warning(message, actionTitle):
                capsuleContent(
                    leading: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    },
                    message: message,
                    buttonTitle: actionTitle,
                    action: { model.onAction?() }
                )
            case let .failed(message):
                capsuleContent(
                    leading: {
                        Image(systemName: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    },
                    message: message,
                    buttonTitle: nil,
                    action: nil
                )
            }
        }
    }

    private func capsuleContent<Leading: View>(
        @ViewBuilder leading: () -> Leading,
        message: String,
        buttonTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        HStack(spacing: 10) {
            leading()
            Text(message)
                .font(.callout.weight(.medium))
                .lineLimit(2)
            if let buttonTitle, let action {
                Button(buttonTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial)
        .clipShape(Capsule())
        .overlay {
            Capsule()
                .stroke(Color.primary.opacity(0.1), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        .padding(14)
    }
}
