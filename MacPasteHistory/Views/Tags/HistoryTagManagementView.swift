import SwiftUI

struct HistoryTagManagementView: View {
    private enum FocusedControl: Hashable {
        case createTag
        case renameTag(Int64)
        case reusableTag(Int64)
    }

    @StateObject private var viewModel: HistoryTagManagementViewModel
    @State private var newTagName = ""
    @State private var renamingTag: HistoryTag?
    @State private var renamedValue = ""
    @State private var focusBeforeDelete: FocusedControl?
    @FocusState private var focusedControl: FocusedControl?
    @Environment(\.dismiss) private var dismiss

    init(viewModel: HistoryTagManagementViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            attachedTags
            Divider()
            createTag
            reusableTags
            feedback
        }
        .padding(20)
        .frame(minWidth: 300, maxWidth: .infinity, minHeight: 360)
        .task {
            await viewModel.load()
            focusedControl = .createTag
        }
        .alert(
            L10n.string("Delete Tag?"),
            isPresented: Binding(
                get: { viewModel.pendingDeletion != nil },
                set: { if $0 == false { cancelPendingDelete() } }
            )
        ) {
            Button(L10n.string("Delete Tag"), role: .destructive) {
                confirmPendingDelete()
            }
            Button(L10n.string("Cancel"), role: .cancel) {
                cancelPendingDelete()
            }
        } message: {
            Text(L10n.string(
                "Deleting this tag removes it from every history item but does not delete clipboard history or its payloads."
            ))
        }
    }

    private var header: some View {
        HStack {
            Text(L10n.string("Manage Tags")).font(.headline)
            Spacer()
            Button(L10n.string("Done")) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
    }

    private var attachedTags: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.string("Attached tags"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if viewModel.historyItem.tags.isEmpty {
                Text(L10n.string("No tags assigned."))
                    .foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(viewModel.historyItem.tags) { tag in
                        tagChip(tag)
                    }
                }
                .accessibilityLabel(L10n.string("Tag list"))
            }
        }
    }

    private var createTag: some View {
        HStack {
            createTagNameField
                .layoutPriority(1)
            createTagButton
        }
    }

    private var createTagNameField: some View {
        TextField(L10n.string("Enter a tag name"), text: $newTagName)
            .accessibilityLabel(L10n.string("Tag Name"))
            .focused($focusedControl, equals: .createTag)
            .onSubmit(createAndAttachTag)
    }

    private var createTagButton: some View {
        Button(L10n.string("Create and Attach Tag"), action: createAndAttachTag)
            .buttonStyle(.borderedProminent)
            .disabled(trimmedNewTagName.isEmpty)
    }

    private var reusableTags: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.string("Add or remove tags"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if viewModel.availableTags.isEmpty {
                Text(L10n.string("No reusable tags yet."))
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(viewModel.availableTags) { tag in
                            reusableTagRow(tag)
                        }
                    }
                }
                .frame(maxHeight: 160)
            }
        }
    }

    private func reusableTagRow(_ tag: HistoryTag) -> some View {
        let isAttached = viewModel.historyItem.tags.contains { $0.id == tag.id }
        return HStack {
            if renamingTag?.id == tag.id {
                TextField(L10n.string("Tag Name"), text: $renamedValue)
                    .focused($focusedControl, equals: .renameTag(tag.id))
                    .onSubmit { commitRename(tag) }
                Button(L10n.string("Save")) {
                    commitRename(tag)
                }
            } else {
                Text(tag.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                Button(isAttached ? L10n.string("Remove Tag from History") : L10n.string("Assign Tag")) {
                    toggleAttachment(for: tag, isAttached: isAttached)
                }
                Menu {
                    Button(L10n.string("Rename Tag")) {
                        beginRenaming(tag)
                    }
                    Button(L10n.string("Delete Tag"), role: .destructive) {
                        requestDelete(tag)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel(L10n.string("Manage Tags"))
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tag.name)
        .accessibilityValue(L10n.string(isAttached ? "Attached" : "Not attached"))
        .focusable()
        .focused($focusedControl, equals: .reusableTag(tag.id))
    }

    private func tagChip(_ tag: HistoryTag) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "tag.fill")
            Text(tag.name)
            Button {
                Task { await viewModel.detach(tag) }
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.string("Remove Tag from History"))
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.accentColor.opacity(0.1))
        .clipShape(Capsule())
    }

    @ViewBuilder private var feedback: some View {
        if let feedback = viewModel.feedback {
            Text(L10n.string(feedback.localizationKey))
                .font(.caption)
                .foregroundStyle(feedback.isFailure ? Color.red : Color.secondary)
                .accessibilityLabel(L10n.string(feedback.localizationKey))
        }
    }

    private var trimmedNewTagName: String {
        newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func createAndAttachTag() {
        guard trimmedNewTagName.isEmpty == false else { return }
        let value = newTagName
        newTagName = ""
        Task {
            await viewModel.createOrReuseAndAttach(named: value)
            focusedControl = .createTag
        }
    }

    private func toggleAttachment(for tag: HistoryTag, isAttached: Bool) {
        Task {
            if isAttached {
                await viewModel.detach(tag)
            } else {
                await viewModel.createOrReuseAndAttach(named: tag.name)
            }
            focusedControl = .reusableTag(tag.id)
        }
    }

    private func beginRenaming(_ tag: HistoryTag) {
        renamingTag = tag
        renamedValue = tag.name
        Task { @MainActor in
            await Task.yield()
            focusedControl = .renameTag(tag.id)
        }
    }

    private func commitRename(_ tag: HistoryTag) {
        let value = renamedValue
        renamingTag = nil
        Task {
            await viewModel.rename(tag, to: value)
            focusedControl = .reusableTag(tag.id)
        }
    }

    private func requestDelete(_ tag: HistoryTag) {
        focusBeforeDelete = .reusableTag(tag.id)
        focusedControl = nil
        viewModel.requestDelete(tag)
    }

    private func cancelPendingDelete() {
        guard viewModel.pendingDeletion != nil else { return }
        viewModel.cancelPendingDelete()
        restoreFocusAfterDeleteDialog()
    }

    private func confirmPendingDelete() {
        let deletedTagID = viewModel.pendingDeletion?.tag.id
        Task {
            await viewModel.confirmPendingDelete()
            if viewModel.pendingDeletion == nil {
                focusBeforeDelete = viewModel.availableTags
                    .first { $0.id != deletedTagID }
                    .map { .reusableTag($0.id) } ?? .createTag
                restoreFocusAfterDeleteDialog()
            }
        }
    }

    private func restoreFocusAfterDeleteDialog() {
        let restorationTarget = focusBeforeDelete ?? .createTag
        focusBeforeDelete = nil
        Task { @MainActor in
            await Task.yield()
            focusedControl = restorationTarget
        }
    }
}

private extension HistoryTagManagementFeedback {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

private struct FlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        layout(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let result = layout(proposal: ProposedViewSize(width: bounds.width, height: bounds.height), subviews: subviews)
        for (index, point) in result.points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func layout(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        let maximumWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var points: [CGPoint] = []
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maximumWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return (CGSize(width: min(maximumWidth, max(0, x - spacing)), height: y + lineHeight), points)
    }
}
