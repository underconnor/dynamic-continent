import AppKit
import SwiftUI

struct ShelfQuickNote: View {
    @AppStorage("shelfQuickNote") private var note = ""
    @FocusState private var editing: Bool
    @State private var copied = false
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("빠른 메모", systemImage: "square.and.pencil")
                    .font(.headline)
                Spacer()
                Button(action: close) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("메모 닫기")
                    .keyboardShortcut(.cancelAction)
            }
            TextEditor(text: $note)
                .font(.body)
                .focused($editing)
                .accessibilityLabel("메모 내용")
                .frame(height: 100)
            HStack {
                Text("이 Mac에 자동 저장")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(copied ? "복사됨" : "복사") {
                    let board = NSPasteboard.general
                    board.clearContents()
                    copied = board.setString(note, forType: .string)
                }
                .disabled(note.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 310)
        .onAppear { editing = true }
        .onChange(of: note) { copied = false }
    }
}
