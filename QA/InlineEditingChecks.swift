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
            let legacyOnly = CommandLine.arguments.contains("--legacy-panel")
            await checkAppKitCommands(legacyOnly: legacyOnly)
            if !legacyOnly { checkCaptureModes() }
            exit(EXIT_SUCCESS)
        }
        app.run()
    }

    private static func checkAppKitCommands(legacyOnly: Bool) async {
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
        let root = NSMenu()
        root.addItem(withTitle: "Fixture", action: nil, keyEquivalent: "").submenu = NSMenu(title: "Fixture")
        NSApp.mainMenu = root
        let right = NSScreen.screens.map { $0.frame.maxX }.max() ?? 0
        let frame = NSRect(x: right + 1024, y: 20, width: 500, height: 300)
        if legacyOnly {
            await checkPreviousPanel(frame: frame, board: board)
            precondition(general.changeCount == generalChangeCount)
            return
        }

        let suite = "kr.flyjung.DynamicContinent.QA.InlineEditing." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let script = "QA 프롬프터\nCafé 🌱"
        let pastedScript = "QA paste ⭐\n두 번째 줄"
        defaults.set(script, forKey: "shelfPrompterScript")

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
        guard let undo = text.undoManager else { preconditionFailure("The native editor has no undo manager") }
        let groupsByEvent = undo.groupsByEvent
        // The explicit grouping gives each in-process edit its own native undo step.
        // Direct dispatch does not advance AppKit's outer event loop between these key events.
        undo.groupsByEvent = false

        let edit = ShelfEditCommands.makeMenu()
        root.addItem(withTitle: edit.title, action: nil, keyEquivalent: "").submenu = edit
        await send("a", code: 0, to: panel, focused: text)
        precondition(text.selectedRange() == NSRange(location: 0, length: script.utf16.count))
        await send("c", code: 8, to: panel, focused: text)
        precondition(board.string(forType: .string) == script && text.string == script)
        await send("x", code: 7, to: panel, focused: text, undoGroup: undo)
        precondition(board.string(forType: .string) == script && text.string.isEmpty)
        await wait("Cut updates the SwiftUI binding") { defaults.string(forKey: "shelfPrompterScript") == "" }
        board.clearContents()
        precondition(board.setString(pastedScript, forType: .string))
        await send("v", code: 9, to: panel, focused: text, undoGroup: undo)
        await wait("Paste updates the native editor and SwiftUI binding") {
            text.string == pastedScript && defaults.string(forKey: "shelfPrompterScript") == pastedScript
        }
        await send("z", code: 6, to: panel, focused: text)
        await wait("Undo updates the native editor and SwiftUI binding") {
            text.string.isEmpty && defaults.string(forKey: "shelfPrompterScript") == "" && undo.canRedo
        }
        await send("Z", code: 6, shift: true, to: panel, focused: text)
        await wait("Redo updates the native editor and SwiftUI binding") {
            text.string == pastedScript && defaults.string(forKey: "shelfPrompterScript") == pastedScript
        }
        print("PASS Select All, Copy, Cut, Paste, Undo and Redo on actual Prompter with Unicode and multiline text")

        let previousValue = text.string
        await send("a", code: 0, to: panel, focused: text, directlyToWindow: true)
        precondition(text.selectedRange().length == previousValue.utf16.count)
        await send("c", code: 8, to: panel, focused: text, directlyToWindow: true)
        precondition(board.string(forType: .string) == previousValue)
        await send("x", code: 7, to: panel, focused: text, directlyToWindow: true, undoGroup: undo)
        await wait("panel-dispatched Cut updates the stored script") { defaults.string(forKey: "shelfPrompterScript") == "" }
        await send("v", code: 9, to: panel, focused: text, directlyToWindow: true, undoGroup: undo)
        await wait("panel-dispatched Paste updates the stored script") { defaults.string(forKey: "shelfPrompterScript") == previousValue }
        await send("z", code: 6, to: panel, focused: text, directlyToWindow: true)
        await wait("panel-dispatched Undo updates the native editor and SwiftUI binding") {
            text.string.isEmpty && defaults.string(forKey: "shelfPrompterScript") == "" && undo.canRedo
        }
        await send("Z", code: 6, shift: true, to: panel, focused: text, directlyToWindow: true)
        await wait("panel-dispatched Redo updates the native editor and SwiftUI binding") {
            text.string == previousValue && defaults.string(forKey: "shelfPrompterScript") == previousValue
        }
        undo.groupsByEvent = groupsByEvent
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
                             focused: NSView? = nil, directlyToWindow: Bool = false, undoGroup: UndoManager? = nil) async {
        if let focused {
            // The nonactivating fixture can lose its local key window if another
            // app launches between commands. Re-establish focus without activating.
            if NSApp.keyWindow !== window { window.makeKey() }
            precondition(NSApp.keyWindow === window, "The offscreen fixture did not become key")
            if window.firstResponder !== focused && (focused as? NSTextField)?.currentEditor() !== window.firstResponder {
                precondition(window.makeFirstResponder(focused), "The intended test editor did not get focus")
            }
        }
        undoGroup?.beginUndoGrouping()
        if directlyToWindow {
            let key = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: code, keyDown: true)!
            key.flags = shift ? [.maskCommand, .maskShift] : .maskCommand
            let characters = Array(letter.utf16)
            key.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: characters)
            window.sendEvent(NSEvent(cgEvent: key)!)
        } else {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.command, .shift] : .command,
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, characters: letter, charactersIgnoringModifiers: letter,
                                         isARepeat: false, keyCode: code)!
            // Dispatch through the actual application responder chain while this offscreen panel is key.
            NSApp.sendEvent(event)
        }
        undoGroup?.endUndoGrouping()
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
        precondition(NotchShelfTool.screenCapture.action == .openSystemCapture)
        precondition(ShelfScreenCapture.screenshotApp.lastPathComponent == "Screenshot.app")
        precondition(NotchShelfPreferences.decodeTools("calendar,screenRecording,music,screenshot,clock") ==
                     [.calendar, .screenCapture, .music, .clock])
        precondition(NotchShelfPreferences.decodeTools("screenshot,mirror") == [.screenCapture, .mirror])
        precondition(NotchShelfPreferences.decodeTools("mirror,screenRecording") == [.mirror, .screenCapture])
        precondition(NotchShelfPreferences.decodeTools("mirror,clock") == [.mirror, .clock])
        precondition(NotchShelfPreferences.decodeTools(nil, legacy: "reminders,screenshot") == [.reminders, .screenCapture])
        precondition(NotchShelfPreferences.encodeTools([.screenCapture]) == "screenCapture")
        print("PASS unified system capture and all legacy tile positions migrate in place")
    }
}
