import AppKit
import ObjectiveC
import SwiftUI

@MainActor
private final class PanelWithoutEditFallback: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@main
@MainActor
private enum InlineEditingChecks {
    static func main() {
        precondition(Bundle.main.bundleIdentifier == "kr.flyjung.DynamicContinent.QA.InlineEditing")
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            await checkAppKitCommands()
            checkCaptureModes()
            exit(EXIT_SUCCESS)
        }
        app.run()
    }

    private static func checkAppKitCommands() async {
        let general = NSPasteboard.general
        let generalChangeCount = general.changeCount
        let board = NSPasteboard.withUniqueName()
        // Native NSText actions use the general board. Override its accessor
        // in this process so AppKit reads and writes a unique test board.
        let accessor = class_getClassMethod(NSPasteboard.self, #selector(getter: NSPasteboard.general))!
        let provider: @convention(block) (AnyObject) -> NSPasteboard = { _ in board }
        let implementation = imp_implementationWithBlock(provider)
        let original = method_setImplementation(accessor, implementation)
        defer {
            method_setImplementation(accessor, original)
            imp_removeBlock(implementation)
            board.releaseGlobally()
        }
        let suite = "kr.flyjung.DynamicContinent.QA.InlineEditing." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let script = "QA 프롬프터\nCafé 🌱"
        defaults.set(script, forKey: "shelfPrompterScript")
        let root = NSMenu()
        root.addItem(withTitle: "Fixture", action: nil, keyEquivalent: "").submenu = NSMenu(title: "Fixture")
        NSApp.mainMenu = root
        let right = NSScreen.screens.map { $0.frame.maxX }.max() ?? 0
        let frame = NSRect(x: right + 1024, y: 20, width: 500, height: 300)
        await checkPreviousPanel(frame: frame, board: board)

        let surface = NotchInlineDetailView(onBack: {})
        let panel = NotchPanel(content: surface, level: .floating, acceptsKeyboard: true)
        panel.setFrame(frame, display: false)
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        precondition(NSScreen.screens.allSatisfy { !panel.frame.intersects($0.frame) })

        let prompter = NSHostingView(rootView: ShelfPrompter().defaultAppStorage(defaults))
        surface.display(prompter, title: "Fixture Prompter", symbol: "text.alignleft")
        await wait("real SwiftUI editor") { editableTextView(in: prompter)?.string == script }
        let text = editableTextView(in: prompter)!
        panel.makeKey()
        precondition(NSApp.keyWindow === panel && panel.makeFirstResponder(text))
        text.setSelectedRange(NSRange(location: 0, length: 0))

        let edit = ShelfEditCommands.makeMenu()
        root.addItem(withTitle: edit.title, action: nil, keyEquivalent: "").submenu = edit
        await send("a", code: 0, to: panel, focused: text)
        precondition(text.selectedRange() == NSRange(location: 0, length: script.utf16.count))
        await send("c", code: 8, to: panel, focused: text)
        precondition(board.string(forType: .string) == script && text.string == script)
        await send("x", code: 7, to: panel, focused: text)
        precondition(board.string(forType: .string) == script && text.string.isEmpty)
        await wait("Cut updates the SwiftUI binding") { defaults.string(forKey: "shelfPrompterScript") == "" }
        board.clearContents()
        precondition(board.setString("QA paste ⭐\n두 번째 줄", forType: .string))
        await send("v", code: 9, to: panel, focused: text)
        await wait("Paste updates the SwiftUI binding") { defaults.string(forKey: "shelfPrompterScript") == "QA paste ⭐\n두 번째 줄" }
        await send("z", code: 6, to: panel, focused: text)
        await wait("Undo updates the SwiftUI binding") { defaults.string(forKey: "shelfPrompterScript") == "" }
        await send("Z", code: 6, shift: true, to: panel, focused: text)
        await wait("Redo updates the SwiftUI binding") { defaults.string(forKey: "shelfPrompterScript") == "QA paste ⭐\n두 번째 줄" }
        print("PASS Select All, Copy, Cut, Paste, Undo and Redo on actual Prompter with Unicode and multiline text")

        let previousValue = text.string
        await send("a", code: 0, to: panel, focused: text, directlyToWindow: true)
        precondition(text.selectedRange().length == previousValue.utf16.count)
        await send("c", code: 8, to: panel, focused: text, directlyToWindow: true)
        precondition(board.string(forType: .string) == previousValue)
        await send("x", code: 7, to: panel, focused: text, directlyToWindow: true)
        await wait("panel-dispatched Cut updates the stored script") { defaults.string(forKey: "shelfPrompterScript") == "" }
        await send("v", code: 9, to: panel, focused: text, directlyToWindow: true)
        await wait("panel-dispatched Paste updates the stored script") { defaults.string(forKey: "shelfPrompterScript") == previousValue }
        print("PASS physical-style Command events work through the key panel when the application menu is bypassed")

        let field = NSTextField(string: "inline field")
        surface.display(field, title: "Fixture field", symbol: "textformat")
        surface.focusDetail(prefersInput: true)
        guard let fieldEditor = field.currentEditor() as? NSTextView, fieldEditor.isFieldEditor else {
            preconditionFailure("AppKit did not focus the inline field editor")
        }
        await send("a", code: 0, to: panel, focused: field, directlyToWindow: true)
        await send("c", code: 8, to: panel, focused: field, directlyToWindow: true)
        precondition(board.string(forType: .string) == "inline field")
        await send("x", code: 7, to: panel, focused: field, directlyToWindow: true)
        precondition(fieldEditor.string.isEmpty)
        await send("v", code: 9, to: panel, focused: field, directlyToWindow: true)
        precondition(fieldEditor.string == "inline field")

        surface.focusDetail(prefersInput: false)
        let changes = board.changeCount
        await send("a", code: 0, to: panel, directlyToWindow: true)
        await send("c", code: 8, to: panel, directlyToWindow: true)
        await send("x", code: 7, to: panel, directlyToWindow: true)
        await send("v", code: 9, to: panel, directlyToWindow: true)
        precondition(board.changeCount == changes && field.stringValue == "inline field")
        panel.resignKey()
        precondition(!panel.isKeyWindow)
        await send("c", code: 8, to: panel, directlyToWindow: true)
        precondition(board.changeCount == changes && general.changeCount == generalChangeCount)
        precondition(NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier)
        print("PASS inline field editor, unfocused control, and resigned panel; user pasteboard unchanged")
    }

    private static func checkPreviousPanel(frame: NSRect, board: NSPasteboard) async {
        let panel = PanelWithoutEditFallback(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                             backing: .buffered, defer: false)
        let text = NSTextView()
        text.string = "Previous panel fixture"
        panel.contentView = text
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        panel.makeKey()
        precondition(panel.makeFirstResponder(text))
        text.setSelectedRange(NSRange(location: 0, length: 0))
        await send("a", code: 0, to: panel, focused: text, directlyToWindow: true)
        await send("c", code: 8, to: panel, focused: text, directlyToWindow: true)
        precondition(text.selectedRange().length == 0 && board.string(forType: .string) == nil)
        print("PASS reproduced missing Select All and Copy with the previous panel and menu")
    }

    private static func editableTextView(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView, text.isEditable { return text }
        return view.subviews.lazy.compactMap { editableTextView(in: $0) }.first
    }

    private static func send(_ letter: String, code: UInt16, shift: Bool = false, to window: NSWindow,
                             focused: NSView? = nil, directlyToWindow: Bool = false) async {
        if let focused {
            // The nonactivating fixture can lose its local key window if another
            // app launches between commands. Re-establish focus without activating.
            if NSApp.keyWindow !== window { window.makeKey() }
            precondition(NSApp.keyWindow === window, "The offscreen fixture did not become key")
            if window.firstResponder !== focused && (focused as? NSTextField)?.currentEditor() !== window.firstResponder {
                precondition(window.makeFirstResponder(focused), "The intended test editor did not get focus")
            }
        }
        if directlyToWindow {
            let key = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: true)!
            key.flags = shift ? [.maskCommand, .maskShift] : .maskCommand
            window.sendEvent(NSEvent(cgEvent: key)!)
        } else {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.command, .shift] : .command,
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, characters: letter, charactersIgnoringModifiers: letter,
                                         isARepeat: false, keyCode: code)!
            // Post to this application's queue so SwiftUI and AppKit process the normal event cycle.
            NSApp.postEvent(event, atStart: false)
        }
        try? await Task.sleep(for: .milliseconds(40))
    }

    private static func wait(_ description: String, until condition: () -> Bool) async {
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(20))
            if condition() { return }
        }
        preconditionFailure("Timed out: \(description)")
    }

    private static func checkCaptureModes() {
        precondition(ShelfScreenCapture.screenshot.usesSelectionShortcut(hasScreenAccess: true))
        precondition(!ShelfScreenCapture.screenshot.usesSelectionShortcut(hasScreenAccess: false))
        precondition(!ShelfScreenCapture.recording.usesSelectionShortcut(hasScreenAccess: true))
        let image = ShelfScreenCapture.screenshotProcess()
        precondition(NotchShelfTool.screenshot.action == .startScreenshot)
        precondition(NotchShelfTool.screenRecording.action == .startScreenRecording)
        precondition(image.executableURL?.path == "/usr/sbin/screencapture")
        precondition(image.arguments == ["-i", "-p", "-J", "selection"])
        precondition(ShelfScreenCapture.screenshotApp.lastPathComponent == "Screenshot.app")
        print("PASS capture actions use the native toolbar without capture permission and never ask for a save location")
    }
}
