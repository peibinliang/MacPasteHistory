import AppKit
import Foundation

struct PasteboardSnapshot: Equatable, Sendable {
    struct Representation: Equatable, Sendable {
        let typeRawValue: String
        let data: Data
    }

    struct Item: Equatable, Sendable {
        let representations: [Representation]
    }

    let items: [Item]

    static let empty = PasteboardSnapshot(items: [])
}

@MainActor
protocol PasteboardSnapshotting: AnyObject {
    var changeCount: Int { get }
    func captureSnapshot() -> PasteboardSnapshot
    func restore(_ snapshot: PasteboardSnapshot)
    func currentString() -> String?
    func writePlainText(_ text: String) -> Bool
}

@MainActor
final class PasteboardSnapshotter: PasteboardSnapshotting {
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    var changeCount: Int {
        pasteboard.changeCount
    }

    func captureSnapshot() -> PasteboardSnapshot {
        let rawItems = pasteboard.pasteboardItems ?? []
        let snapshotItems: [PasteboardSnapshot.Item] = rawItems.compactMap { item in
            let representations: [PasteboardSnapshot.Representation] = item.types.compactMap { type in
                guard let data = item.data(forType: type) else {
                    return nil
                }
                return PasteboardSnapshot.Representation(
                    typeRawValue: type.rawValue,
                    data: data
                )
            }
            guard representations.isEmpty == false else {
                return nil
            }
            return PasteboardSnapshot.Item(representations: representations)
        }
        return PasteboardSnapshot(items: snapshotItems)
    }

    func restore(_ snapshot: PasteboardSnapshot) {
        _ = pasteboard.clearContents()
        guard snapshot.items.isEmpty == false else {
            return
        }
        let restoredItems: [NSPasteboardItem] = snapshot.items.compactMap { item in
            let pasteboardItem = NSPasteboardItem()
            var wroteAnyType = false
            for representation in item.representations {
                let pasteboardType = NSPasteboard.PasteboardType(representation.typeRawValue)
                if pasteboardItem.setData(representation.data, forType: pasteboardType) {
                    wroteAnyType = true
                }
            }
            return wroteAnyType ? pasteboardItem : nil
        }
        if restoredItems.isEmpty == false {
            _ = pasteboard.writeObjects(restoredItems)
        }
    }

    func currentString() -> String? {
        pasteboard.string(forType: .string)
    }

    func writePlainText(_ text: String) -> Bool {
        _ = pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}
