import AppKit
import QuartzCore
import SwiftUI

// Run with QA/check-writing-tools.sh. All actions target offscreen views in this
// process, and each run gets a new defaults suite shared only by its two phases.
@MainActor
private final class OffscreenWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@main
@MainActor
private enum WritingToolChecks {
    private static let bundleID = "kr.flyjung.DynamicContinent.QA.WritingTools"
    private static let firstTask = "합성 항목 하나"
    private static let secondTask = "합성 항목 둘"
    private static let newTask = "나중에 추가한 항목"
    private static let script = (1...24).map { "합성 대본 \($0)번 줄입니다." }.joined(separator: "\n")

    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard Bundle.main.bundleIdentifier == bundleID, arguments.count == 2,
              let run = UUID(uuidString: arguments[1]),
              let defaults = UserDefaults(suiteName: bundleID + "." + run.uuidString) else {
            fatalError("Run the isolated WritingTools QA bundle with write/verify and the same run UUID.")
        }
        let suite = bundleID + "." + run.uuidString
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            switch arguments[0] {
            case "write":
                await checkChecklist(defaults)
                await checkNoteTransfer(defaults)
                await checkPrompter(defaults)
                precondition(defaults.synchronize())
            case "verify":
                await verifyReopened(defaults)
                defaults.removePersistentDomain(forName: suite)
            default: fatalError("Unknown QA phase")
            }
            exit(EXIT_SUCCESS)
        }
        app.run()
    }

    private static func show<Content: View>(_ view: Content, using defaults: UserDefaults) -> OffscreenWindow {
        let x = (NSScreen.screens.map { $0.frame.maxX }.max() ?? 0) + 1000
        let window = OffscreenWindow(contentRect: NSRect(x: x, y: 120, width: 370, height: 300),
                                     styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.defaultAppStorage(defaults).environment(\.accessibilityEnabled, true))
        window.orderBack(nil)
        precondition(NSScreen.screens.allSatisfy { !window.frame.intersects($0.frame) })
        return window
    }

    private static func checkChecklist(_ defaults: UserDefaults) async {
        defaults.set("Existing note", forKey: "shelfQuickNote")
        let window = show(ShelfChecklist(), using: defaults)
        let view = window.contentView!
        defer { window.close() }
        await wait("checklist initially empty") { node("등록한 할 일이 없습니다.", in: view) != nil }
        for title in [firstTask, secondTask] { await addChecklistItem(title, in: view, using: defaults) }
        await wait("checklist exposes checkbox") { node(firstTask, role: .checkBox, in: view) != nil }
        await press(firstTask, role: .checkBox, in: view)
        await wait("checklist persists completion") { rows(defaults).first?.done == true }
        await press(firstTask, role: .checkBox, in: view)
        await wait("unchecking preserves the task and reverses completion") { rows(defaults).first?.done == false }
        await press(firstTask, role: .checkBox, in: view)
        await wait("completion can be toggled again") { rows(defaults).first?.done == true }

        await press(secondTask + " 삭제", in: view)
        await wait("trash immediately removes the requested item from storage and exposes its deleted state") {
            rows(defaults).map(\.title) == [firstTask] && isDeleted(secondTask, in: view)
        }
        await press(firstTask + " 삭제", in: view)
        await wait("consecutive deletes keep each original row readable while clearing stored tasks") {
            rows(defaults).isEmpty && [firstTask, secondTask].allSatisfy { isDeleted($0, in: view) } &&
                node("등록한 할 일이 없습니다.", in: view) == nil
        }
        await addChecklistItem(newTask, in: view, using: defaults)
        await wait("a newly added checkbox appears alongside the deleted rows") {
            rows(defaults).map(\.title) == [newTask] && node(newTask, role: .checkBox, in: view) != nil &&
                [firstTask, secondTask].allSatisfy { isDeleted($0, in: view) }
        }

        await press(firstTask + " 삭제 실행 취소", in: view)
        await wait("undo restores the original checked state before new additions") {
            rows(defaults).map(\.title) == [firstTask, newTask] && rows(defaults).first?.done == true &&
                node(firstTask, role: .checkBox, in: view) != nil
        }
        await press(secondTask + " 삭제 실행 취소", in: view)
        await wait("undo in reverse deletion order restores the original sequence before the new item") {
            rows(defaults).map(\.title) == [firstTask, secondTask, newTask] && node(secondTask, role: .checkBox, in: view) != nil
        }
        await press(secondTask + " 삭제", in: view)
        await wait("a repeatedly deleted item is removed from storage") {
            rows(defaults).map(\.title) == [firstTask, newTask] && isDeleted(secondTask, in: view)
        }
        precondition(defaults.string(forKey: "shelfQuickNote") == "Existing note")
        window.contentView = nil
        let reopened = show(ShelfChecklist(), using: defaults)
        defer { reopened.close() }
        await wait("reopening clears deleted rows and Undo while preserving the surviving tasks") {
            let current = reopened.contentView!
            return node(firstTask, role: .checkBox, in: current) != nil && node(newTask, role: .checkBox, in: current) != nil &&
                node(secondTask + " 삭제됨", in: current) == nil && node(secondTask + " 삭제 실행 취소", in: current) == nil
        }
    }

    private static func addChecklistItem(_ title: String, in view: NSView, using defaults: UserDefaults) async {
        try? await Task.sleep(for: .milliseconds(100))
        guard let field = node(role: .textField, in: view) else { preconditionFailure("No checklist field") }
        setValue(" \(title) ", on: field)
        await press("할 일 추가", in: view)
        await wait("checklist adds trimmed item \(title)") { rows(defaults).contains { $0.title == title } }
    }

    private static func isDeleted(_ title: String, in view: NSView) -> Bool {
        node(title + " 삭제됨", in: view) != nil && node(title, role: .checkBox, in: view) == nil &&
            node(title + " 삭제", role: .button, in: view) == nil && node(title + " 삭제 실행 취소", role: .button, in: view) != nil
    }

    private static func checkNoteTransfer(_ defaults: UserDefaults) async {
        defaults.set("QA note", forKey: "shelfQuickNote")
        var openCount = 0
        let window = show(ShelfQuickNote(openPrompter: { openCount += 1 }), using: defaults)
        defer { window.close(); defaults.removeObject(forKey: "shelfPrompterScript") }
        let view = window.contentView!
        await press("프롬프터로 열기", in: view)
        await wait("an empty prompter opens with the original note") {
            openCount == 1 && defaults.string(forKey: "shelfPrompterScript") == "QA note"
        }
        defaults.set("Existing script", forKey: "shelfPrompterScript")
        try? await Task.sleep(for: .milliseconds(100))
        await press("프롬프터로 열기", in: view)
        try? await Task.sleep(for: .milliseconds(100))
        precondition(defaults.string(forKey: "shelfPrompterScript") == "Existing script" && openCount == 1)
        print("PASS different saved script is preserved until explicit replacement")
    }

    private static func checkPrompter(_ defaults: UserDefaults) async {
        let window = show(ShelfPrompter(), using: defaults)
        let view = window.contentView!
        await wait("prompter editor is available") { editor(in: view) != nil }
        let input = editor(in: view)!
        input.insertText(script, replacementRange: NSRange(location: 0, length: 0))
        await wait("prompter edits persist") { defaults.string(forKey: "shelfPrompterScript") == script }
        await press("읽기 시작", in: view)
        await wait("read mode starts playback and installs a display link") {
            scroller(in: view).flatMap(displayLink) != nil && node("일시 정지", in: view) != nil
        }
        let scroll = scroller(in: view)!
        precondition(scroll.documentView?.frame.height ?? 0 > scroll.contentSize.height + 100,
                     "Long scripts must scroll across multiple screens of text")
        await tickOffscreen(scroll)
        precondition(scroll.contentView.bounds.minY > 0, "Playback must scroll forward")
        print("PASS playback advances a laid-out script")

        await press("일시 정지", in: view)
        await wait("pause invalidates the display link") { displayLink(scroll) == nil && node("재생", in: view) != nil }
        let pausedAt = scroll.contentView.bounds.minY
        try? await Task.sleep(for: .milliseconds(60))
        precondition(scroll.contentView.bounds.minY == pausedAt)
        await press("처음으로", in: view)
        await wait("restart returns a paused script to the first line") { scroll.contentView.bounds.minY == 0 }

        guard let slider = node("스크롤 속도", role: .slider, in: view) else { preconditionFailure("No accessible speed slider") }
        setValue(NSNumber(value: 76), on: slider)
        await wait("speed change persists and updates the label") {
            defaults.double(forKey: "shelfPrompterSpeed") == 76 && node("76 pt/s", in: view) != nil
        }
        await press("재생", in: view)
        await wait("play resumes with a new display link at the selected speed") {
            let speed = Mirror(reflecting: scroll).children.first { $0.label == "speed" }?.value as? Double
            return displayLink(scroll) != nil && speed == 76
        }
        let bottom = max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentSize.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom))
        await tickOffscreen(scroll)
        await wait("reaching the end pauses and releases the display link") {
            displayLink(scroll) == nil && node("재생", in: view) != nil
        }

        await press("재생", in: view)
        await wait("playing again from the end restarts playback") {
            displayLink(scroll) != nil && scroll.contentView.bounds.minY < bottom
        }
        await press("대본 편집", in: view)
        await wait("returning to the editor invalidates the display link") { displayLink(scroll) == nil && editor(in: view) != nil }
        await press("읽기 시작", in: view)
        await wait("re-entering read mode installs a display link") { scroller(in: view).flatMap(displayLink) != nil }
        let closingScroll = scroller(in: view)!
        window.contentView = nil
        window.orderOut(nil)
        await wait("closing the mounted tool invalidates the active display link") { displayLink(closingScroll) == nil }
        window.close()
    }

    private static func verifyReopened(_ defaults: UserDefaults) async {
        precondition(rows(defaults).map(\.title) == [firstTask, newTask] && rows(defaults).first?.done == true)
        let checklist = show(ShelfChecklist(), using: defaults)
        await wait("fresh process restores checked item, with deleted item absent") {
            let view = checklist.contentView!
            guard let checkbox = node(firstTask, role: .checkBox, in: view) else { return false }
            let checked = attribute(#selector(NSAccessibilityProtocol.accessibilityValue), of: checkbox) as? NSNumber
            return checked?.intValue == 1 && node(newTask, role: .checkBox, in: view) != nil &&
                node(secondTask, role: .checkBox, in: view) == nil && node(secondTask + " 삭제됨", in: view) == nil
        }
        checklist.close()

        let prompter = show(ShelfPrompter(), using: defaults)
        await wait("fresh process restores edited script and speed") {
            editor(in: prompter.contentView!)?.string == script && defaults.double(forKey: "shelfPrompterSpeed") == 76
        }
        prompter.close()
    }

    private struct SavedItem: Decodable {
        let title: String
        let done: Bool
    }

    private static func rows(_ defaults: UserDefaults) -> [SavedItem] {
        guard let data = defaults.data(forKey: "shelfChecklist") else { return [] }
        return (try? JSONDecoder().decode([SavedItem].self, from: data)) ?? []
    }

    private static func tickOffscreen(_ scroll: NSScrollView) async {
        // An offscreen window has no display. Exercise the registered AppKit
        // callback locally while testing the real display link's start/stop.
        if scroll.window?.screen == nil, displayLink(scroll) != nil {
            try? await Task.sleep(for: .milliseconds(45))
            _ = scroll.perform(NSSelectorFromString("advance"))
        }
    }

    private static func displayLink(_ view: NSScrollView) -> CADisplayLink? {
        Mirror(reflecting: view).children.first { $0.label == "link" }?.value as? CADisplayLink
    }

    private static func scroller(in view: NSView) -> NSScrollView? {
        elements(in: view).compactMap { $0 as? NSScrollView }.first { scroll in
            (scroll.documentView as? NSTextView)?.isEditable == false
        }
    }

    private static func editor(in view: NSView) -> NSTextView? {
        elements(in: view).compactMap { $0 as? NSTextView }.first(where: \.isEditable)
    }

    private static func press(_ title: String, role: NSAccessibility.Role = .button, in root: NSView) async {
        await wait("accessible control is enabled: \(title)") {
            guard let control = node(title, role: role, in: root) else { return false }
            let target: AnyObject = control
            return target.isAccessibilityEnabled?() == true
        }
        guard let element = node(title, role: role, in: root) else { preconditionFailure("No accessible control \(title)") }
        let target: AnyObject = element
        precondition(target.accessibilityPerformPress?() == true, "Accessible press failed for \(title)")
    }

    private static func setValue(_ value: Any, on element: NSObject) {
        let setter = #selector(NSAccessibilityProtocol.setAccessibilityValue(_:))
        precondition(element.responds(to: setter))
        _ = element.perform(setter, with: value)
    }

    private static func node(_ title: String? = nil, role: NSAccessibility.Role? = nil, in root: NSView) -> NSObject? {
        elements(in: root).first { element in
            if let role, attribute(#selector(NSAccessibilityProtocol.accessibilityRole), of: element) as? String != role.rawValue {
                return false
            }
            guard let title else { return true }
            return [#selector(NSAccessibilityProtocol.accessibilityLabel), #selector(NSAccessibilityProtocol.accessibilityTitle),
                    #selector(NSAccessibilityProtocol.accessibilityValue)].contains { attribute($0, of: element) as? String == title }
        }
    }

    private static func elements(in root: NSObject) -> [NSObject] {
        var visited: Set<ObjectIdentifier> = []
        func collect(_ element: NSObject, depth: Int) -> [NSObject] {
            guard depth < 18, visited.insert(ObjectIdentifier(element)).inserted else { return [] }
            let accessible = attribute(#selector(NSAccessibilityProtocol.accessibilityChildren), of: element) as? [NSObject] ?? []
            let native = (element as? NSView)?.subviews ?? []
            return [element] + (accessible + native).flatMap { collect($0, depth: depth + 1) }
        }
        return collect(root, depth: 0)
    }

    private static func attribute(_ selector: Selector, of element: NSObject) -> Any? {
        guard element.responds(to: selector) else { return nil }
        return element.perform(selector)?.takeUnretainedValue()
    }

    private static func wait(_ description: String, until condition: () -> Bool) async {
        for _ in 0..<100 {
            if condition() {
                print("PASS \(description)")
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        preconditionFailure("Timed out: \(description)")
    }
}
