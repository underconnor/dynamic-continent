import AppKit
import SwiftUI

struct ShelfQuickNote: View {
    @AppStorage("shelfQuickNote") private var note = ""
    @FocusState private var editing: Bool
    @State private var copied = false
    @State private var confirmingReplacement = false
    @AppStorage("shelfPrompterScript") private var script = ""
    let openPrompter: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $note)
                .font(.body)
                .focused($editing)
                .accessibilityLabel(DCText("메모 내용"))
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(.primary.opacity(0.055), in: .rect(cornerRadius: 8, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Button(DCText("프롬프터로 열기")) {
                    if script.isEmpty || script == note { useNote() }
                    else { confirmingReplacement = true }
                }
                .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .confirmationDialog(DCText("기존 대본을 이 메모로 바꿀까요?"),
                                    isPresented: $confirmingReplacement, titleVisibility: .visible) {
                    Button(DCText("대본 바꾸기"), role: .destructive) { useNote() }
                    Button(DCText("취소"), role: .cancel) {}
                }
                Spacer()
                Button(copied ? DCText("복사됨") : DCText("복사")) {
                    let board = NSPasteboard.general
                    board.clearContents()
                    copied = board.setString(note, forType: .string)
                }
                .disabled(note.isEmpty)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { editing = true }
        .onChange(of: note) { copied = false }
    }

    private func useNote() {
        script = note
        openPrompter()
    }
}
