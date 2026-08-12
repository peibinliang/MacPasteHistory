import SwiftUI

enum MainPanelKeyboardFocus: Equatable {
    case historyList
    case searchField
    case textEditor
}

struct MainPanelKeyboardModifiers: OptionSet, Equatable {
    let rawValue: Int

    static let command = Self(rawValue: 1 << 0)
    static let option = Self(rawValue: 1 << 1)
    static let control = Self(rawValue: 1 << 2)
    static let shift = Self(rawValue: 1 << 3)
}

enum MainPanelKeyboardEvent: Equatable {
    case character(String, modifiers: MainPanelKeyboardModifiers)
    case upArrow
    case downArrow
    case escape
}

enum MainPanelKeyboardAction: Equatable {
    case reusePinnedSlot(PinnedSlotNumber)
    case moveSelectionUp
    case moveSelectionDown
    case openAllActions
    case escape
}

enum MainPanelKeyboardPolicy {
    static func action(
        for event: MainPanelKeyboardEvent,
        focus: MainPanelKeyboardFocus
    ) -> MainPanelKeyboardAction? {
        guard focus == .historyList else { return nil }
        switch event {
        case .upArrow:
            return .moveSelectionUp
        case .downArrow:
            return .moveSelectionDown
        case .escape:
            return .escape
        case .character("k", let modifiers) where modifiers == [.command]:
            return .openAllActions
        case .character(let value, let modifiers) where modifiers.isEmpty:
            guard let rawValue = Int(value), let number = PinnedSlotNumber(rawValue: rawValue) else {
                return nil
            }
            return .reusePinnedSlot(number)
        default:
            return nil
        }
    }
}
