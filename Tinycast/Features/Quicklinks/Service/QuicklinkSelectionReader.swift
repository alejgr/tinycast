import AppKit
import Carbon.HIToolbox

@MainActor
final class QuicklinkSelectionReader {
    private let clipboardManager: ClipboardManager

    init(clipboardManager: ClipboardManager) {
        self.clipboardManager = clipboardManager
    }

    static var frontmostTarget: NSRunningApplication? {
        guard NSApp.keyWindow == nil else { return nil }
        return NSWorkspace.shared.frontmostApplication
    }

    func captureExpansionContext(
        target: NSRunningApplication?,
        clipboardHistory: [String]
    ) -> QuicklinkTemplate.ExpansionContext {
        QuicklinkTemplate.ExpansionContext(
            clipboardHistory: clipboardHistory,
            selection: selection(in: target),
            now: Date(),
            calendar: Calendar.current,
            locale: Locale.current,
            timeZone: .current)
    }

    func copySelection(from targetApp: NSRunningApplication?) async -> String? {
        guard canReadSelection(targetApp), let targetApp else { return nil }
        targetApp.activate()
        for _ in 0..<50 {
            if targetApp.isActive,
                NSWorkspace.shared.frontmostApplication?.processIdentifier == targetApp.processIdentifier
            {
                guard canReadSelection(targetApp), Permissions.ensureAccessibility() else { return nil }
                return await copySelection(from: targetApp, pasteboard: .general)
            }
            guard await wait(for: .milliseconds(20)) else { return nil }
        }
        return nil
    }

    private static let copyPollAttempts = 40
    private static let copyPollInterval = Duration.milliseconds(25)

    private func copySelection(
        from targetApp: NSRunningApplication?, pasteboard: NSPasteboard
    ) async -> String? {
        // A second borrow would snapshot the first's copy and read its restore as a selection.
        guard !isBorrowingCopy, let original = PasteboardSnapshot(pasteboard: pasteboard) else {
            return nil
        }
        isBorrowingCopy = true
        clipboardManager.pauseCapture()
        defer {
            restore(original, to: pasteboard)
            clipboardManager.resumeCapture()
            isBorrowingCopy = false
        }

        Paster.postCommandC(toPid: targetApp?.processIdentifier)
        for _ in 0..<Self.copyPollAttempts {
            guard await wait(for: Self.copyPollInterval) else { return nil }
            guard pasteboard.changeCount != original.changeCount else { continue }
            guard let copied = PasteboardSnapshot(pasteboard: pasteboard),
                let data = copied.firstStringData
            else { return nil }
            return String(bytes: data, encoding: .utf8)
        }
        return nil
    }

    private func restore(_ snapshot: PasteboardSnapshot, to pasteboard: NSPasteboard) {
        guard let items = snapshot.pasteboardItems() else { return }
        pasteboard.clearContents()
        guard pasteboard.writeObjects(items) else { return }
        clipboardManager.synchronizeAfterTinycastPasteboardMutation(
            changeCount: pasteboard.changeCount)
    }

    private var isBorrowingCopy = false

    private func canReadSelection(_ targetApp: NSRunningApplication?) -> Bool {
        guard let targetApp,
            !targetApp.isTerminated,
            targetApp.bundleIdentifier != Bundle.main.bundleIdentifier,
            !IsSecureEventInputEnabled()
        else { return false }
        return true
    }

    private func selection(in target: NSRunningApplication?) -> String {
        guard Permissions.isAccessibilityTrusted(), let app = target else { return "" }
        return AccessibilityText.selection(in: app) ?? ""
    }

    private func wait(for duration: Duration) async -> Bool {
        do {
            try await Task.sleep(for: duration)
            return !Task.isCancelled
        } catch {
            return false
        }
    }
}

@MainActor
private struct PasteboardSnapshot {
    struct Item {
        let values: [(type: NSPasteboard.PasteboardType, data: Data)]
    }

    let items: [Item]
    let changeCount: Int

    var firstStringData: Data? {
        items.first?.values.first { $0.type == .string }?.data
    }

    init?(pasteboard: NSPasteboard) {
        let changeCount = pasteboard.changeCount
        var items: [Item] = []
        for pasteboardItem in pasteboard.pasteboardItems ?? [] {
            var values: [(type: NSPasteboard.PasteboardType, data: Data)] = []
            for type in pasteboardItem.types {
                guard let data = pasteboardItem.data(forType: type) else { return nil }
                values.append((type: type, data: data))
            }
            items.append(Item(values: values))
        }
        guard pasteboard.changeCount == changeCount else { return nil }
        self.items = items
        self.changeCount = changeCount
    }

    func pasteboardItems() -> [NSPasteboardItem]? {
        var pasteboardItems: [NSPasteboardItem] = []
        pasteboardItems.reserveCapacity(items.count)
        for item in items {
            let pasteboardItem = NSPasteboardItem()
            for value in item.values {
                guard pasteboardItem.setData(value.data, forType: value.type) else { return nil }
            }
            pasteboardItems.append(pasteboardItem)
        }
        return pasteboardItems
    }
}
