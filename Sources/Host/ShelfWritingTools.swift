import AppKit
import SwiftUI

struct ShelfChecklist: View {
    private struct Item: Codable, Identifiable {
        let id: UUID
        let title: String
        var done: Bool
    }

    @AppStorage("shelfChecklist") private var saved = Data()
    @State private var draft = ""
    @FocusState private var entering: Bool

    private var items: [Item] { (try? JSONDecoder().decode([Item].self, from: saved)) ?? [] }

    var body: some View {
        let checklist = items
        VStack(alignment: .leading, spacing: 12) {
            Label(DCText("체크리스트"), systemImage: "checklist").font(.headline)
            HStack {
                TextField(DCText("할 일 추가"), text: $draft).focused($entering).onSubmit(add)
                Button(action: add) { Image(systemName: "plus") }
                    .accessibilityLabel(DCText("할 일 추가")).disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if checklist.isEmpty {
                Text(DCText("등록한 할 일이 없습니다.")).foregroundStyle(.secondary)
            } else if checklist.count <= 3 {
                checklistRows(checklist)
            } else {
                ScrollView { checklistRows(checklist) }.frame(height: 176)
            }
        }
        .padding(16).frame(width: 330, alignment: .leading)
        .onAppear { entering = true }
    }

    private func checklistRows(_ items: [Item]) -> some View {
        VStack(spacing: 8) {
            ForEach(items) { item in
                HStack {
                    Toggle(isOn: Binding(get: { item.done }, set: { flag in
                        edit { rows in
                            if let i = rows.firstIndex(where: { $0.id == item.id }) { rows[i].done = flag }
                        }
                    })) { Text(item.title).strikethrough(item.done).lineLimit(3) }
                        .toggleStyle(.checkbox)
                    Spacer()
                    Button(role: .destructive) { edit { $0.removeAll { $0.id == item.id } } } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless).accessibilityLabel(Text(DCText("%@ 삭제", item.title)))
                }
            }
        }
    }

    private func add() {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        edit { $0.append(Item(id: UUID(), title: title, done: false)) }
        draft = ""
        entering = true
    }

    private func edit(_ change: (inout [Item]) -> Void) {
        var rows = items
        change(&rows)
        if let data = try? JSONEncoder().encode(rows) { saved = data }
    }
}

struct ShelfPrompter: View {
    var readingChanged: (Bool) -> Void = { _ in }
    var close: () -> Void = {}
    @AppStorage("shelfPrompterScript") private var script = ""
    @AppStorage("shelfPrompterSpeed") private var speed = 32.0
    @State private var reading = false
    @State private var playing = false
    @State private var restart = 0
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(DCText("프롬프터"), systemImage: "text.line.first.and.arrowtriangle.forward").font(.headline)
                Spacer()
                if reading {
                    Button(DCText("대본 편집")) {
                        playing = false
                        reading = false
                        readingChanged(false)
                        editing = true
                    }
                }
                Button(action: close) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel(DCText("프롬프터 닫기")).keyboardShortcut(.cancelAction)
            }
            if reading {
                ScrollingScript(text: script, speed: speed, playing: playing, restart: restart) { playing = false }
                    .frame(height: 164)
                HStack {
                    Button {
                        playing.toggle()
                    } label: { Image(systemName: playing ? "pause.fill" : "play.fill") }
                        .accessibilityLabel(playing ? DCText("일시 정지") : DCText("재생"))
                    Button { restart += 1 } label: { Image(systemName: "backward.end.fill") }
                        .accessibilityLabel(DCText("처음으로"))
                    Slider(value: $speed, in: 12...84, step: 2) { Text(DCText("스크롤 속도")) }
                        .accessibilityLabel(DCText("스크롤 속도"))
                    Text("\(Int(speed)) pt/s").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            } else {
                TextEditor(text: $script).font(.body).focused($editing)
                    .accessibilityLabel(DCText("프롬프터 대본")).frame(height: 140)
                HStack {
                    Spacer()
                    Button(DCText("읽기 시작")) {
                        reading = true
                        playing = true
                        readingChanged(true)
                    }
                        .disabled(script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(16).frame(width: 354)
        .onAppear { editing = script.isEmpty }
        .onDisappear { playing = false }
    }
}

private struct ScrollingScript: NSViewRepresentable {
    let text: String
    let speed: Double
    let playing: Bool
    let restart: Int
    let reachedEnd: () -> Void

    func makeNSView(context: Context) -> ScriptScroller { ScriptScroller() }

    func updateNSView(_ view: ScriptScroller, context: Context) {
        view.configure(text: text, speed: speed, playing: playing, restart: restart, onEnd: reachedEnd)
    }

    static func dismantleNSView(_ view: ScriptScroller, coordinator: ()) { view.stop() }
}

@MainActor
private final class ScriptScroller: NSScrollView {
    private let script = NSTextView()
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval = 0
    private var offset: CGFloat = 0
    private var speed = 32.0
    private var revision = 0
    private var onEnd: (() -> Void)?

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        script.isEditable = false
        script.isSelectable = true
        script.drawsBackground = false
        script.font = .systemFont(ofSize: 22, weight: .medium)
        script.textContainerInset = NSSize(width: 4, height: 8)
        script.textContainer?.widthTracksTextView = true
        script.setAccessibilityLabel(DCText("프롬프터 대본"))
        documentView = script
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() }
    }

    override func layout() {
        super.layout()
        let width = max(1, contentSize.width)
        script.setFrameSize(NSSize(width: width, height: script.frame.height))
        if let container = script.textContainer, let manager = script.layoutManager {
            manager.ensureLayout(for: container)
            let height = ceil(manager.usedRect(for: container).height + script.textContainerInset.height * 2)
            script.setFrameSize(NSSize(width: width, height: max(contentSize.height, height)))
        }
    }

    func configure(text: String, speed: Double, playing: Bool, restart: Int, onEnd: @escaping () -> Void) {
        self.speed = speed
        self.onEnd = onEnd
        if script.string != text { script.string = text; needsLayout = true }
        if revision != restart { revision = restart; scroll(to: 0) }
        if playing, link == nil {
            layoutSubtreeIfNeeded()
            let maxOffset = script.frame.height - contentSize.height
            if contentView.bounds.minY >= maxOffset - 1 { scroll(to: 0) }
            lastTime = CACurrentMediaTime()
            offset = contentView.bounds.minY
            let link = displayLink(target: self, selector: #selector(advance))
            self.link = link
            link.add(to: .main, forMode: .common)
        } else if !playing { stop() }
    }

    @objc private func advance() {
        guard window?.isVisible == true else { return }
        let now = CACurrentMediaTime()
        let limit = max(0, script.frame.height - contentSize.height)
        // Respect manual scrolling without losing subpixel progress on slower settings.
        if abs(contentView.bounds.minY - offset) > 1 { offset = contentView.bounds.minY }
        let next = min(limit, offset + speed * min(0.1, now - lastTime))
        lastTime = now
        scroll(to: next)
        if next >= limit {
            stop()
            onEnd?()
        }
    }

    private func scroll(to position: CGFloat) {
        offset = position
        contentView.scroll(to: CGPoint(x: 0, y: position))
        reflectScrolledClipView(contentView)
    }

    func stop() { link?.invalidate(); link = nil }
}
