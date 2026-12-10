import AppKit
import SwiftUI

struct ScreenshotAnnotationCanvasView: View {
    let displayImage: NSImage?
    let imageAspectRatio: CGFloat
    let activeTool: ScreenshotAnnotationTool?
    let selectedColor: ScreenshotAnnotationColor
    let selectedStrokeSize: ScreenshotStrokeSize
    let onCommitAnnotation: (ScreenshotAnnotationKind) -> Void

    @State private var dragStart: NormalizedImagePoint?
    @State private var dragCurrent: NormalizedImagePoint?
    @State private var mosaicDraftPoints: [NormalizedImagePoint] = []
    @State private var pendingTextAnchor: NormalizedImagePoint?
    @State private var pendingTextValue: String = ""
    @FocusState private var isTextEditorFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            let containerRect = CGRect(origin: .zero, size: proxy.size).insetBy(dx: 8, dy: 8)
            let isTallBrowsingMode = activeTool == nil
                && pendingTextAnchor == nil
                && imageAspectRatio > 0
                && imageAspectRatio < 0.65
                && containerRect.width > 40

            if isTallBrowsingMode, let displayImage {
                let readableWidth = min(
                    containerRect.width,
                    max(min(containerRect.width, 320), displayImage.size.width)
                )
                let naturalHeight = max(containerRect.height, readableWidth / max(0.01, imageAspectRatio))
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .underPageBackgroundColor).opacity(0.65))
                    ScrollView(.vertical, showsIndicators: true) {
                        Image(nsImage: displayImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: readableWidth, height: naturalHeight)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
            } else {
                let fittedRect = Self.aspectFitRect(
                    aspectRatio: imageAspectRatio,
                    in: containerRect
                )
                ZStack(alignment: .topLeading) {
                    CanvasWindowDragBlocker()

                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .underPageBackgroundColor).opacity(0.65))

                    if let displayImage {
                        Image(nsImage: displayImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: fittedRect.width, height: fittedRect.height)
                            .position(x: fittedRect.midX, y: fittedRect.midY)
                    }

                    inProgressOverlay(in: fittedRect)

                    if activeTool != nil {
                        interactionLayer(in: fittedRect)
                    }

                    if let anchor = pendingTextAnchor {
                        inlineTextComposer(anchor: anchor, fittedRect: fittedRect)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(
                            activeTool == nil ? Color.primary.opacity(0.08) : Color.accentColor.opacity(0.45),
                            lineWidth: activeTool == nil ? 1 : 1.5
                        )
                )
            }
        }
        .onChange(of: activeTool) { _, newTool in
            if newTool != .text {
                cancelPendingText()
            }
        }
    }

    @ViewBuilder
    private func interactionLayer(in fittedRect: CGRect) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard fittedRect.width > 1, fittedRect.height > 1 else { return }
                        handleGestureChanged(value: value, fittedRect: fittedRect)
                    }
                    .onEnded { value in
                        guard fittedRect.width > 1, fittedRect.height > 1 else { return }
                        handleGestureEnded(value: value, fittedRect: fittedRect)
                    }
            )
    }

    @ViewBuilder
    private func inProgressOverlay(in fittedRect: CGRect) -> some View {
        Canvas { graphicsContext, _ in
            guard let tool = activeTool else { return }
            let strokeColor = Color(nsColor: selectedColor.nsColor)

            switch tool {
            case .rectangle:
                guard let start = dragStart, let current = dragCurrent else { return }
                let rect = NormalizedImageRect(from: start, to: current).viewRect(in: fittedRect)
                guard rect.width >= 1, rect.height >= 1 else { return }
                graphicsContext.stroke(
                    Path(rect),
                    with: .color(strokeColor),
                    style: StrokeStyle(lineWidth: selectedStrokeSize.vectorLineWidthPoints, lineJoin: .round)
                )

            case .arrow:
                guard let start = dragStart, let current = dragCurrent else { return }
                let p0 = start.viewPoint(in: fittedRect)
                let p1 = current.viewPoint(in: fittedRect)
                let length = hypot(p1.x - p0.x, p1.y - p0.y)
                guard length >= 3 else { return }
                let lineWidth = selectedStrokeSize.vectorLineWidthPoints
                let headLength = min(max(lineWidth * 4.0, 12), length * 0.65)
                let headAngle: CGFloat = .pi / 6.2
                let angle = atan2(p1.y - p0.y, p1.x - p0.x)

                var shaft = Path()
                shaft.move(to: p0)
                shaft.addLine(
                    to: CGPoint(
                        x: p1.x - cos(angle) * (headLength * 0.65),
                        y: p1.y - sin(angle) * (headLength * 0.65)
                    )
                )
                graphicsContext.stroke(
                    shaft,
                    with: .color(strokeColor),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )

                var head = Path()
                head.move(to: p1)
                head.addLine(
                    to: CGPoint(
                        x: p1.x - headLength * cos(angle - headAngle),
                        y: p1.y - headLength * sin(angle - headAngle)
                    )
                )
                head.addLine(
                    to: CGPoint(
                        x: p1.x - headLength * cos(angle + headAngle),
                        y: p1.y - headLength * sin(angle + headAngle)
                    )
                )
                head.closeSubpath()
                graphicsContext.fill(head, with: .color(strokeColor))

            case .mosaic:
                guard mosaicDraftPoints.isEmpty == false else { return }
                var path = Path()
                let first = mosaicDraftPoints[0].viewPoint(in: fittedRect)
                path.move(to: first)
                for pt in mosaicDraftPoints.dropFirst() {
                    path.addLine(to: pt.viewPoint(in: fittedRect))
                }
                graphicsContext.stroke(
                    path,
                    with: .color(.white.opacity(0.65)),
                    style: StrokeStyle(
                        lineWidth: selectedStrokeSize.mosaicBrushWidthPoints * 0.75,
                        lineCap: .round,
                        lineJoin: .round,
                        dash: [5, 4]
                    )
                )

            case .text:
                break
            }
        }
        .allowsHitTesting(false)
    }

    private func inlineTextComposer(anchor: NormalizedImagePoint, fittedRect: CGRect) -> some View {
        let anchorViewPoint = anchor.viewPoint(in: fittedRect)
        let clampedX = min(max(anchorViewPoint.x, fittedRect.minX + 12), max(fittedRect.minX + 12, fittedRect.maxX - 210))
        let clampedY = min(max(anchorViewPoint.y, fittedRect.minY + 12), max(fittedRect.minY + 12, fittedRect.maxY - 38))

        return HStack(spacing: 6) {
            TextField(L10n.string("screenshot.annotate.text-placeholder"), text: $pendingTextValue)
                .textFieldStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 145)
                .focused($isTextEditorFocused)
                .onSubmit {
                    commitPendingText()
                }

            Button {
                commitPendingText()
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            .buttonStyle(.plain)

            Button {
                cancelPendingText()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.ultraThickMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.accentColor, lineWidth: 1)
        )
        .shadow(radius: 4)
        .offset(x: clampedX, y: clampedY)
        .onAppear {
            isTextEditorFocused = true
        }
    }

    private func handleGestureChanged(value: DragGesture.Value, fittedRect: CGRect) {
        guard let tool = activeTool else { return }
        switch tool {
        case .rectangle, .arrow:
            if dragStart == nil {
                guard fittedRect.contains(value.startLocation) else { return }
                dragStart = Self.normalizedPoint(for: value.startLocation, in: fittedRect)
            }
            dragCurrent = Self.normalizedPoint(for: value.location, in: fittedRect)

        case .mosaic:
            if mosaicDraftPoints.isEmpty {
                guard fittedRect.contains(value.startLocation) else { return }
                mosaicDraftPoints = [Self.normalizedPoint(for: value.startLocation, in: fittedRect)]
            }
            let nextPoint = Self.normalizedPoint(for: value.location, in: fittedRect)
            if let last = mosaicDraftPoints.last {
                let distance = hypot(nextPoint.x - last.x, nextPoint.y - last.y)
                if distance >= 0.004 {
                    mosaicDraftPoints.append(nextPoint)
                }
            }

        case .text:
            break
        }
    }

    private func handleGestureEnded(value: DragGesture.Value, fittedRect: CGRect) {
        guard let tool = activeTool else { return }
        switch tool {
        case .rectangle:
            defer {
                dragStart = nil
                dragCurrent = nil
            }
            guard let start = dragStart else { return }
            let end = Self.normalizedPoint(for: value.location, in: fittedRect)
            let rect = NormalizedImageRect(from: start, to: end)
            guard rect.width >= 0.01, rect.height >= 0.01 else { return }
            onCommitAnnotation(.rectangle(rect: rect, color: selectedColor, strokeSize: selectedStrokeSize))

        case .arrow:
            defer {
                dragStart = nil
                dragCurrent = nil
            }
            guard let start = dragStart else { return }
            let end = Self.normalizedPoint(for: value.location, in: fittedRect)
            guard hypot(end.x - start.x, end.y - start.y) >= 0.015 else { return }
            onCommitAnnotation(.arrow(start: start, end: end, color: selectedColor, strokeSize: selectedStrokeSize))

        case .mosaic:
            defer {
                mosaicDraftPoints.removeAll()
            }
            guard mosaicDraftPoints.isEmpty == false else { return }
            let finalPoint = Self.normalizedPoint(for: value.location, in: fittedRect)
            var points = mosaicDraftPoints
            if points.last != finalPoint {
                points.append(finalPoint)
            }
            onCommitAnnotation(.mosaic(points: points, strokeSize: selectedStrokeSize))

        case .text:
            guard fittedRect.contains(value.location) else { return }
            if pendingTextAnchor != nil,
               pendingTextValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                commitPendingText()
            }
            pendingTextAnchor = Self.normalizedPoint(for: value.location, in: fittedRect)
            pendingTextValue = ""
            isTextEditorFocused = true
        }
    }

    private func commitPendingText() {
        guard let anchor = pendingTextAnchor else { return }
        let trimmed = pendingTextValue.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingTextAnchor = nil
        pendingTextValue = ""
        guard trimmed.isEmpty == false else { return }
        onCommitAnnotation(
            .text(anchor: anchor, content: trimmed, color: selectedColor, strokeSize: selectedStrokeSize)
        )
    }

    private func cancelPendingText() {
        pendingTextAnchor = nil
        pendingTextValue = ""
    }

    static func aspectFitRect(aspectRatio: CGFloat, in container: CGRect) -> CGRect {
        guard container.width > 0, container.height > 0, aspectRatio > 0 else {
            return container
        }
        let containerRatio = container.width / container.height
        let fittedSize: CGSize
        if aspectRatio > containerRatio {
            let width = container.width
            fittedSize = CGSize(width: width, height: width / aspectRatio)
        } else {
            let height = container.height
            fittedSize = CGSize(width: height * aspectRatio, height: height)
        }
        return CGRect(
            x: container.midX - fittedSize.width / 2,
            y: container.midY - fittedSize.height / 2,
            width: fittedSize.width,
            height: fittedSize.height
        )
    }

    private static func normalizedPoint(for location: CGPoint, in rect: CGRect) -> NormalizedImagePoint {
        let nx = (location.x - rect.minX) / max(1, rect.width)
        let ny = (location.y - rect.minY) / max(1, rect.height)
        return NormalizedImagePoint(x: nx, y: ny)
    }
}

struct ScreenshotAnnotationToolbarView: View {
    let activeTool: ScreenshotAnnotationTool?
    let selectedColor: ScreenshotAnnotationColor
    let selectedStrokeSize: ScreenshotStrokeSize
    let canUndo: Bool
    let canRedo: Bool
    let hasAnnotations: Bool
    let onSelectTool: (ScreenshotAnnotationTool) -> Void
    let onSelectColor: (ScreenshotAnnotationColor) -> Void
    let onSelectStrokeSize: (ScreenshotStrokeSize) -> Void
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ScreenshotAnnotationTool.allCases) { tool in
                let isSelected = activeTool == tool
                Button {
                    onSelectTool(tool)
                } label: {
                    Label(L10n.string(tool.titleKey), systemImage: tool.systemImage)
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .tint(isSelected ? .accentColor : nil)
                .controlSize(.small)
            }

            Divider()
                .frame(height: 16)

            if activeTool != .mosaic {
                HStack(spacing: 5) {
                    ForEach(ScreenshotAnnotationColor.allCases) { colorOption in
                        Button {
                            onSelectColor(colorOption)
                        } label: {
                            Circle()
                                .fill(Color(nsColor: colorOption.nsColor))
                                .frame(width: 14, height: 14)
                                .overlay(
                                    Circle()
                                        .stroke(
                                            selectedColor == colorOption ? Color.primary : Color.primary.opacity(0.25),
                                            lineWidth: selectedColor == colorOption ? 2 : 0.8
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider()
                    .frame(height: 16)
            }

            HStack(spacing: 3) {
                ForEach(ScreenshotStrokeSize.allCases) { size in
                    Button(size.label) {
                        onSelectStrokeSize(size)
                    }
                    .buttonStyle(.bordered)
                    .tint(selectedStrokeSize == size ? .accentColor : nil)
                    .controlSize(.mini)
                }
            }

            Spacer()

            Button(action: onUndo) {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(.borderless)
            .disabled(canUndo == false)
            .help(L10n.string("screenshot.annotate.undo"))
            .keyboardShortcut("z", modifiers: .command)

            Button(action: onRedo) {
                Image(systemName: "arrow.uturn.forward")
            }
            .buttonStyle(.borderless)
            .disabled(canRedo == false)
            .help(L10n.string("screenshot.annotate.redo"))
            .keyboardShortcut("z", modifiers: [.command, .shift])

            Button(L10n.string("screenshot.annotate.clear"), action: onClear)
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(hasAnnotations == false)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Prevents `isMovableByWindowBackground` on the parent `NSPanel` from intercepting mouse drags inside the canvas.
private struct CanvasWindowDragBlocker: NSViewRepresentable {
    func makeNSView(context: Context) -> NonDraggableNSView {
        NonDraggableNSView()
    }

    func updateNSView(_ nsView: NonDraggableNSView, context: Context) {}
}

private final class NonDraggableNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
}
