import AppKit
import Foundation

protocol ScreenshotClipboardWriting: AnyObject {
    @discardableResult
    func copyImageToClipboardAndHistory(_ pngData: Data) -> Bool
    @discardableResult
    func copyTextToClipboardAndHistory(_ text: String) -> Bool
}

final class SystemScreenshotClipboardBridge: ScreenshotClipboardWriting {
    private let pasteboard: PasteboardProviding
    private let onDidWriteToPasteboard: (() -> Void)?

    init(
        pasteboard: PasteboardProviding = NSPasteboard.general,
        onDidWriteToPasteboard: (() -> Void)? = nil
    ) {
        self.pasteboard = pasteboard
        self.onDidWriteToPasteboard = onDidWriteToPasteboard
    }

    @discardableResult
    func copyImageToClipboardAndHistory(_ pngData: Data) -> Bool {
        guard pngData.isEmpty == false else {
            return false
        }
        _ = pasteboard.clearContents()
        let didWrite = pasteboard.setData(pngData, forType: .png)
        if didWrite {
            onDidWriteToPasteboard?()
        }
        return didWrite
    }

    @discardableResult
    func copyTextToClipboardAndHistory(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            return false
        }
        _ = pasteboard.clearContents()
        let didWrite = pasteboard.setString(text, forType: .string)
        if didWrite {
            onDidWriteToPasteboard?()
        }
        return didWrite
    }
}
