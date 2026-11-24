import AppKit
import SwiftUI

struct ShelfChecklist: View {
    var resize: (CGFloat) -> Void = { _ in }
    private struct Item: Codable, Identifiable {
        let id: UUID
        let title: String
        var done: Bool
    }

    private struct RemovedItem {
        let item: Item
        let position: Int
    }

    private static let storageKey = "shelfChecklist"
    @AppStorage(Self.storageKey) private var saved = Data()
    @State private var draft = ""
    @State private var removed: [RemovedItem] = []
    @FocusState private var entering: Bool

    private var items: [Item] { Self.decodeItems(saved) }

    static func initialContentHeight(in defaults: UserDefaults = .standard) -> CGFloat {
        contentHeight(for: decodeItems(defaults.data(forKey: storageKey) ?? Data()).count)
    }

    private static func decodeItems(_ data: Data) -> [Item] {
        (try? JSONDecoder().decode([Item].self, from: data)) ?? []
    }

    private static func contentHeight(for count: Int) -> CGFloat {
        36 + CGFloat(max(1, min(5, count))) * 32
    }

    private var displayedItems: [Item] {
        var displayed = items
        for entry in removed.sorted(by: { $0.position < $1.position }) {
            displayed.insert(entry.item, at: min(entry.position, displayed.count))
        }
        return displayed
    }

    var body: some View {
        let checklist = displayedItems
        VStack(alignment: .leading, spacing: 8) {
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
                ScrollView { checklistRows(checklist) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: checklist.count, initial: true) { _, count in
            resize(Self.contentHeight(for: count))
        }
        .onAppear { entering = true }
        .onDisappear { removed.removeAll() }
    }

    private func checklistRows(_ items: [Item]) -> some View {
        VStack(spacing: 8) {
            ForEach(items) { item in
                HStack {
                    if removed.contains(where: { $0.item.id == item.id }) {
                        Text(item.title).strikethrough().foregroundStyle(.secondary).lineLimit(3)
                            .accessibilityLabel(DCText("%@ 삭제됨", item.title))
                        Text(DCText("삭제됨")).font(.caption).foregroundStyle(.secondary)
                            .fixedSize().accessibilityHidden(true)
                        Spacer()
                        Button(DCText("실행 취소")) { undoRemoval(item) }
                            .buttonStyle(.borderless).accessibilityLabel(DCText("%@ 삭제 실행 취소", item.title))
                    } else {
                        Toggle(isOn: Binding(get: { item.done }, set: { flag in
                            edit { rows in
                                if let i = rows.firstIndex(where: { $0.id == item.id }) { rows[i].done = flag }
                            }
                        })) { Text(item.title).strikethrough(item.done).lineLimit(3) }
                            .toggleStyle(.checkbox)
                        Spacer()
                        Button(role: .destructive) { remove(item) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).accessibilityLabel(Text(DCText("%@ 삭제", item.title)))
                    }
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

    private func remove(_ item: Item) {
        guard let current = items.first(where: { $0.id == item.id }),
              let position = displayedItems.firstIndex(where: { $0.id == item.id }),
              edit({ $0.removeAll { $0.id == item.id } }) else { return }
        removed.append(RemovedItem(item: current, position: position))
    }

    private func undoRemoval(_ item: Item) {
        let displayed = displayedItems
        guard let position = displayed.firstIndex(where: { $0.id == item.id }) else { return }
        let active = Set(items.map(\.id))
        let insertion = displayed.prefix(position).count(where: { active.contains($0.id) })
        guard !active.contains(item.id), edit({ $0.insert(item, at: insertion) }) else { return }
        removed.removeAll { $0.item.id == item.id }
    }

    @discardableResult
    private func edit(_ change: (inout [Item]) -> Void) -> Bool {
        var rows = items
        change(&rows)
        guard let data = try? JSONEncoder().encode(rows) else { return false }
        saved = data
        return true
    }
}

struct ShelfPrompter: View {
    var readingChanged: (Bool) -> Void = { _ in }
    @AppStorage("shelfPrompterScript") private var script = ""
    @AppStorage("shelfPrompterSpeed") private var speed = 32.0
    @State private var reading = false
    @State private var playing = false
    @State private var restart = 0
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if reading {
                ScrollingScript(text: script, speed: speed, playing: playing, restart: restart) { playing = false }
                    .frame(maxHeight: .infinity)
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
                    Button(DCText("대본 편집")) {
                        playing = false
                        reading = false
                        readingChanged(false)
                        editing = true
                    }
                }
            } else {
                TextEditor(text: $script).font(.body).focused($editing)
                    .accessibilityLabel(DCText("프롬프터 대본"))
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .background(.primary.opacity(0.055), in: .rect(cornerRadius: 8, style: .continuous))
                    .frame(maxHeight: .infinity)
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
