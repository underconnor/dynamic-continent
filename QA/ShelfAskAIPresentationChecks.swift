import AppKit
import SwiftUI

@main @MainActor
private enum ShelfAskAIPresentationChecks {
    @MainActor private final class Fixture {
        let pasteboard = NSPasteboard.withUniqueName()
        let panel: NotchPanel
        let shell: NotchInlineDetailView
        let shortAnswer: String
        let longAnswer: String
        let shortQuestion: String
        let longQuestion: String
        let authQuestion: String
        var questions: [String] = []
        var cancelled = false
        var settingsOpenCount = 0
        var visibilityChanges: [Bool] = []
        var keepsWorkVisible: Bool { visibilityChanges.last == true }
        var host: NSView!

        init(language: DCLanguage) {
            let korean = language == .korean
            shortQuestion = korean ? "짧은 질문" : "Short question"
            longQuestion = korean ? "긴 답변을 보여주세요" : "Show a long fixture answer"
            authQuestion = korean ? "인증 오류" : "Authorization error"
            shortAnswer = korean ? "이것은 짧은 합성 답변입니다." : "This is the short fixture answer."
            let paragraph = korean ? "이것은 합성 스크롤을 검증하기 위한 문장입니다." :
                "This sentence checks scrolling in a synthetic answer."
            longAnswer = Array(repeating: paragraph, count: 35).joined(separator: "\n\n") + "\n\nEND"
            let close = ManualClose()
            shell = NotchInlineDetailView(onBack: { _ = close.call() })
            shell.applyTheme(.island)
            panel = NotchPanel(content: shell, level: .normal, acceptsKeyboard: true, onEscape: close.call)
            resize(ShelfAskAIContent.compactHeight)
            host = NSHostingView(rootView: ShelfAskAIView(openConnections: { [weak self] in
                self?.settingsOpenCount += 1
            }, resize: { [weak self] height in
                self?.resize(height)
            }, keepVisible: { [weak self] visible in
                self?.visibilityChanges.append(visible)
            }, resultVisibilityGrace: .seconds(1.2), answerQuestion: { [weak self] prompt, connection in
                guard let self else { throw CancellationError() }
                return try await answer(prompt, using: connection)
            }, pasteboard: pasteboard)
            .environment(\.locale, language.locale)
            .environment(\.accessibilityEnabled, true))
            close.action = { [weak self] in self?.shell.detachDetail() }
            shell.display(host, title: DCText("AI에게 묻기"), symbol: "questionmark.bubble")
            panel.orderBack(nil)
            precondition(NSScreen.screens.allSatisfy { !panel.frame.intersects($0.frame) })
        }

        func resize(_ contentHeight: CGFloat) {
            let size = CGSize(width: 228, height: contentHeight + 54)
            shell.setDestinationSize(size)
            panel.setFrame(NSRect(origin: CGPoint(x: -10000, y: -10000), size: size), display: false)
            shell.layoutSubtreeIfNeeded()
        }

        private func answer(_ prompt: ShelfAskAIService.Prompt, using connection: ShelfAskAIConnection) async throws -> String {
            guard case .server(let server) = connection, server.provider == .openai else {
                preconditionFailure("Fixture loaded an unexpected provider")
            }
            questions.append(prompt.question)
            if prompt.question == shortQuestion { return shortAnswer }
            if prompt.question == authQuestion {
                try await Task.sleep(for: .milliseconds(450))
                throw ShelfAskAIProblem.unauthorized
            }
            if prompt.question == longQuestion {
                if questions.filter({ $0 == longQuestion }).count == 1 {
                    try await Task.sleep(for: .milliseconds(450))
                    throw ShelfAskAIProblem.serverUnavailable
                }
                return longAnswer
            }
            do {
                try await Task.sleep(for: .seconds(10))
            } catch is CancellationError {
                cancelled = true
                throw CancellationError()
            }
            return ""
        }
    }

    @MainActor private final class ManualClose {
        var action: (() -> Void)?
        func call() -> Bool {
            guard let action else { return false }
            action()
            return true
        }
    }

    static func main() {
        precondition(Bundle.main.bundleIdentifier == "kr.flyjung.DynamicContinent.QA.AskAIPresentation")
        guard CommandLine.arguments.count == 2, let language = DCLanguage(rawValue: CommandLine.arguments[1]) else {
            preconditionFailure("Run QA/check-ask-ai-presentation.sh")
        }
        UserDefaults.standard.setVolatileDomain([DCLanguage.defaultsKey: language.rawValue,
                                                 "shelfAskAIProvider": "openai", "shelfTheme": "island"],
                                                forName: UserDefaults.argumentDomain)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            await check(language)
            exit(EXIT_SUCCESS)
        }
        app.run()
    }

    private static func check(_ language: DCLanguage) async {
        let fixture = Fixture(language: language)
        defer {
            fixture.panel.orderOut(nil)
            fixture.shell.detachDetail()
            fixture.pasteboard.releaseGlobally()
        }
        let host = fixture.host!
        if language == .english {
            precondition(DCText("보내기") == "Send" && DCText("새 질문") == "New Question")
        }
        await wait("initial Send button") { button(DCText("보내기"), in: host) != nil }
        let emptyButton: AnyObject? = button(DCText("보내기"), in: host)
        precondition(emptyButton?.isAccessibilityEnabled?() == false, "Empty question should disable Send")
        let compactHeight = fixture.panel.frame.height
        await wait("native text editor mounted") {
            views(in: host).contains { ($0 as? NSTextView)?.isEditable == true }
        }
        fixture.shell.focusDetail(prefersInput: true)
        guard let editor = fixture.panel.firstResponder as? NSTextView, editor.isEditable else {
            let responder = fixture.panel.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
            let descendants = views(in: host).map { String(describing: type(of: $0)) }.joined(separator: ", ")
            preconditionFailure("The input did not receive focus: \(responder), descendants \(descendants)")
        }
        await press(DCText("AI 설정"), in: host)
        precondition(fixture.settingsOpenCount == 1, "AI Settings did not open its route")
        precondition(!fixture.keepsWorkVisible, "Empty composer should not retain the island")
        replaceEditor(editor, with: String(repeating: "x", count: ShelfAskAIService.questionLimit + 1))
        let limit = DCText("질문은 최대 %d자입니다.", ShelfAskAIService.questionLimit)
        await wait("unsubmitted validation is visible") { elements(in: host).contains { labels(for: $0).contains(limit) } }
        precondition(!fixture.keepsWorkVisible && fixture.questions.isEmpty, "Unsubmitted validation retained the island")
        replaceEditor(editor, with: fixture.shortQuestion)
        let insertionPoint = NSRange(location: (editor.string as NSString).length, length: 0)
        editor.setMarkedText("가", selectedRange: NSRange(location: 1, length: 0), replacementRange: insertionPoint)
        precondition(editor.hasMarkedText(), "Fixture did not start composing Korean text")
        shortcut("\r", keyCode: 36, modifiers: .command, in: fixture.panel)
        try? await Task.sleep(for: .milliseconds(100))
        precondition(fixture.questions.isEmpty, "Command-Return submitted marked input")
        editor.unmarkText()
        replaceEditor(editor, with: fixture.shortQuestion)
        shortcut("\r", keyCode: 36, modifiers: .command, in: fixture.panel)
        await wait("short answer after Command-Return") { button(DCText("새 질문"), in: host) != nil }
        let shortHeight = fixture.panel.frame.height
        precondition(shortHeight > compactHeight)
        precondition(button(DCText("보내기"), in: host) == nil, "Duplicate Send action after completion")
        await wait("unread result retains the island") { fixture.keepsWorkVisible }
        await press(DCText("답변 복사"), in: host)
        await wait("answer moved to the private pasteboard and retention released") {
            fixture.pasteboard.string(forType: .string) == fixture.shortAnswer && !fixture.keepsWorkVisible
        }
        replaceEditor(editor, with: String(repeating: "x", count: ShelfAskAIService.questionLimit + 1))
        await wait("validation appears while the previous answer is visible") {
            elements(in: host).contains { labels(for: $0).contains(limit) }
        }
        let invalidButton: AnyObject? = button(DCText("보내기"), in: host)
        precondition(invalidButton?.isAccessibilityEnabled?() == false)
        replaceEditor(editor, with: fixture.shortQuestion)
        await press(DCText("새 질문"), in: host)
        await wait("new question clears the old answer") { editor.string.isEmpty && button(DCText("답변 복사"), in: host) == nil }

        replaceEditor(editor, with: fixture.longQuestion)
        await press(DCText("보내기"), in: host)
        let temporaryErrorTransition = await simulateSwitchWhilePending(fixture)
        await wait("late temporary failure retains Retry") {
            fixture.keepsWorkVisible && button(DCText("다시 시도"), in: host) != nil
        }
        precondition(!fixture.visibilityChanges.dropFirst(temporaryErrorTransition).contains(false),
                     "App switch dropped visibility between the request and Retry")
        await wait("temporary failure stays visible until its grace expires") { !fixture.keepsWorkVisible }
        await press(DCText("다시 시도"), in: host)
        await wait("long answer uses available height") {
            button(DCText("새 질문"), in: host) != nil && fixture.panel.frame.height > shortHeight + 50
        }
        guard let reader = views(in: host).compactMap({ $0 as? NSScrollView })
            .first(where: { $0 !== editor.enclosingScrollView && ($0.documentView?.frame.height ?? 0) > $0.bounds.height }) else {
            preconditionFailure("Long response is not in a scrollable native reader")
        }
        let clip = reader.contentView
        let bottom = clip.constrainBoundsRect(NSRect(x: 0, y: 50_000, width: clip.bounds.width, height: clip.bounds.height)).minY
        clip.scroll(to: CGPoint(x: 0, y: bottom))
        reader.reflectScrolledClipView(clip)
        await wait("bottom of the long answer can be reached") { bottom > 0 && abs(clip.bounds.minY - bottom) < 1 }
        await wait("unread answer grace expires") { !fixture.keepsWorkVisible }
        precondition(button(DCText("새 질문"), in: host) != nil, "Grace expiration erased the answer")
        await press(DCText("새 질문"), in: host)

        replaceEditor(editor, with: language == .korean ? "오래 걸리는 질문" : "Slow question")
        await press(DCText("보내기"), in: host)
        await wait("pending answer is retained") {
            fixture.questions.count == 4 && fixture.keepsWorkVisible && button(DCText("취소"), in: host) != nil
        }
        replaceEditor(editor, with: language == .korean ? "작성 중인 다음 질문" : "Draft follow-up question")
        precondition(fixture.keepsWorkVisible, "Editing while a request ran released the active answer")
        shortcut(".", keyCode: 47, modifiers: .command, in: fixture.panel)
        await wait("Command-Period cancellation stops the pending task and returns focus to editing") {
            fixture.cancelled && !fixture.keepsWorkVisible && fixture.panel.firstResponder === editor &&
                button(DCText("보내기"), in: host) != nil
        }
        precondition(!editor.string.isEmpty, "Cancellation discarded the draft")
        precondition(button(DCText("답변 복사"), in: host) == nil, "Cancellation published a result")
        replaceEditor(editor, with: fixture.authQuestion)
        try? await Task.sleep(for: .milliseconds(100))
        await press(DCText("보내기"), in: host)
        let authenticationErrorTransition = await simulateSwitchWhilePending(fixture)
        await wait("late authentication failure retains recovery settings instead of sending again") {
            fixture.questions.last == fixture.authQuestion && fixture.keepsWorkVisible &&
                button(DCText("AI 설정"), in: host) != nil && button(DCText("보내기"), in: host) == nil &&
                button(DCText("다시 시도"), in: host) == nil && button(DCText("취소"), in: host) == nil
        }
        precondition(!fixture.visibilityChanges.dropFirst(authenticationErrorTransition).contains(false),
                     "App switch dropped visibility between the request and AI Settings")
        await press(DCText("AI 설정"), in: host)
        precondition(fixture.settingsOpenCount == 2 && !fixture.keepsWorkVisible,
                     "Authentication recovery did not open AI Settings and release visibility")
        await checkManualClose(language)
        print("PASS \(language.languageCode): native narrow island, focus, Korean IME, keyboard shortcuts, length limit, retry, scroll, private copy, cancel, new question, delayed errors after app switch, and manual close")
    }

    private static func simulateSwitchWhilePending(_ fixture: Fixture) async -> Int {
        await wait("outgoing request is retained") {
            fixture.keepsWorkVisible && button(DCText("취소"), in: fixture.host) != nil
        }
        let transition = fixture.visibilityChanges.count
        // The fixture stays offscreen and does not activate or switch the user's real apps.
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        return transition
    }

    private static func checkManualClose(_ language: DCLanguage) async {
        let fixture = Fixture(language: language)
        defer {
            fixture.panel.orderOut(nil)
            fixture.shell.detachDetail()
            fixture.pasteboard.releaseGlobally()
        }
        var editor: NSTextView?
        await wait("manual close fixture editor") {
            editor = views(in: fixture.host).compactMap { $0 as? NSTextView }.first(where: \.isEditable)
            return editor != nil
        }
        fixture.shell.focusDetail(prefersInput: true)
        replaceEditor(editor!, with: fixture.authQuestion)
        await press(DCText("보내기"), in: fixture.host)
        _ = await simulateSwitchWhilePending(fixture)
        await wait("error visible before manual close") {
            fixture.keepsWorkVisible && button(DCText("취소"), in: fixture.host) == nil
        }
        shortcut("\u{1B}", keyCode: 53, modifiers: [], in: fixture.panel)
        await wait("manual Escape dismisses the retained detail") {
            fixture.shell.detail == nil && !fixture.keepsWorkVisible
        }
    }

    private static func shortcut(_ text: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags, in panel: NotchPanel) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                          context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: keyCode)
        else { preconditionFailure("Could not construct the fixture keyboard event") }
        if !panel.performKeyEquivalent(with: event) { panel.sendEvent(event) }
    }

    private static func replaceEditor(_ editor: NSTextView, with text: String) {
        editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
    }

    private static func wait(_ context: String, until check: () -> Bool) async {
        for _ in 0 ..< 120 {
            if check() { return }
            try? await Task.sleep(for: .milliseconds(25))
        }
        preconditionFailure(context)
    }

    private static func press(_ label: String, in root: NSView) async {
        await wait("enabled control \(label)") {
            let element: AnyObject? = button(label, in: root)
            return element?.isAccessibilityEnabled?() == true
        }
        let element: AnyObject? = button(label, in: root)
        precondition(element?.accessibilityPerformPress?() == true, "Could not press \(label)")
    }

    private static func button(_ name: String, in root: NSView) -> NSObject? {
        elements(in: root).first { item in
            attribute(#selector(NSAccessibilityProtocol.accessibilityRole), of: item) as? String == NSAccessibility.Role.button.rawValue
                && labels(for: item).contains(name)
        }
    }

    private static func labels(for item: NSObject) -> [String] {
        [#selector(NSAccessibilityProtocol.accessibilityLabel), #selector(NSAccessibilityProtocol.accessibilityTitle),
         #selector(NSAccessibilityProtocol.accessibilityValue)].compactMap { attribute($0, of: item) as? String }
    }

    private static func attribute(_ key: Selector, of item: NSObject) -> Any? {
        item.responds(to: key) ? item.perform(key)?.takeUnretainedValue() : nil
    }

    private static func elements(in root: NSObject) -> [NSObject] {
        var visited = Set<ObjectIdentifier>()
        func collect(_ item: NSObject, depth: Int) -> [NSObject] {
            guard depth < 24, visited.insert(ObjectIdentifier(item)).inserted else { return [] }
            var children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildren), of: item) as? [NSObject] ?? []
            if children.isEmpty {
                children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildrenInNavigationOrder), of: item) as? [NSObject] ?? []
            }
            if let view = item as? NSView { children += view.subviews }
            if let scroll = item as? NSScrollView, let document = scroll.documentView { children += [document] }
            return [item] + children.flatMap { collect($0, depth: depth + 1) }
        }
        return collect(root, depth: 0)
    }

    private static func views(in root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap { views(in: $0) }
    }
}
