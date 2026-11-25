import AppKit
import SwiftUI

struct ShelfAdvancedSettings: View {
    @Binding var openingHaptics: Bool
    @AppStorage(ShelfHoverSensitivity.defaultsKey) private var sensitivity = ShelfHoverSensitivity.defaultValue
    @AppStorage(ShelfCloseDelay.defaultsKey) private var closeDelay = ShelfCloseDelay.defaultValue
    @AppStorage(ShelfHapticFeedback.opening.defaultsKey) private var openingFeedback = true
    @AppStorage(ShelfHapticFeedback.dragTarget.defaultsKey) private var dragFeedback = true

    var body: some View {
        Section {
            Picker(DCText("포인터를 올린 뒤 열기"), selection: $sensitivity) {
                ForEach(ShelfHoverSensitivity.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker(DCText("포인터가 벗어난 뒤 닫기"), selection: $closeDelay) {
                ForEach(ShelfCloseDelay.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } header: {
            Text(DCText("선반 동작"))
        } footer: {
            Text(DCText("‘짧게’는 선반에서 멀면 %d밀리초, 가까우면 %d밀리초 뒤에 닫힙니다. ‘기본’은 각각 %d밀리초와 %d밀리초입니다.",
                        ShelfCloseDelay.brief.milliseconds(nearShelf: false), ShelfCloseDelay.brief.milliseconds(nearShelf: true),
                        ShelfCloseDelay.standard.milliseconds(nearShelf: false), ShelfCloseDelay.standard.milliseconds(nearShelf: true)))
        }
        Section {
            Toggle(DCText("햅틱 사용"), isOn: $openingHaptics)
            Group {
                Toggle(DCText("선반을 열 때"), isOn: $openingFeedback)
                Toggle(DCText("파일을 아일랜드로 끌 때"), isOn: $dragFeedback)
            }
            .disabled(!openingHaptics)
            ShelfHapticPreviewControls(enabled: openingHaptics)
        } header: {
            Text(DCText("트랙패드 햅틱"))
        } footer: {
            Text(DCText("테스트할 때 지원되는 Force Touch 트랙패드에 손가락을 올려 두세요."))
        }
        if sensitivity != .defaultValue || closeDelay != .defaultValue {
            Section {
                Button(DCText("선반 동작 기본값 복원")) {
                    ShelfAdvancedPreferences.reset()
                }
            }
        }
    }
}

struct ShelfHapticPreviewControls: View {
    let enabled: Bool
    @AppStorage(ShelfHapticFeedback.opening.defaultsKey) private var openingFeedback = true
    @AppStorage(ShelfHapticFeedback.dragTarget.defaultsKey) private var dragFeedback = true
    @State private var previewPending = false
    @State private var requestSent = false

    private var canPreview: Bool { enabled && (openingFeedback || dragFeedback) }

    var body: some View {
        Button(action: preview) {
            ZStack {
                Text(DCText("햅틱 테스트")).opacity(requestSent ? 0 : 1)
                Label(DCText("요청됨"), systemImage: "checkmark").opacity(requestSent ? 1 : 0)
            }
        }
        .accessibilityLabel(DCText("햅틱 테스트"))
        .accessibilityValue(requestSent ? DCText("햅틱 요청됨") : "")
        .disabled(!canPreview)
        .help(DCText("테스트할 때 지원되는 Force Touch 트랙패드에 손가락을 올려 두세요."))
        .task(id: previewPending) {
            guard previewPending else { return }
            // Separate the preview from the physical click used to start it.
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            ShelfHapticFeedback.playPreview { requestSent = true }
            if !Task.isCancelled { previewPending = false }
        }
        .task(id: requestSent) {
            guard requestSent else { return }
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            requestSent = false
        }
        .onChange(of: canPreview) { if !canPreview { cancelPreview() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in cancelPreview() }
        .onDisappear { cancelPreview() }
    }

    private func preview() {
        guard !previewPending else { return }
        requestSent = false
        previewPending = true
    }

    private func cancelPreview() {
        previewPending = false
        requestSent = false
    }
}
