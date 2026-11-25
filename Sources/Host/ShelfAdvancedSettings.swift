import AppKit
import SwiftUI

struct ShelfAdvancedSettings: View {
    @Binding var openingHaptics: Bool
    @AppStorage(ShelfHoverSensitivity.defaultsKey) private var sensitivity = ShelfHoverSensitivity.defaultValue
    @AppStorage(ShelfCloseDelay.defaultsKey) private var closeDelay = ShelfCloseDelay.defaultValue
    @AppStorage(ShelfHapticResponse.defaultsKey) private var hapticResponse = ShelfHapticResponse.defaultValue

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
            Toggle(DCText("선반 및 파일 드래그 햅틱"), isOn: $openingHaptics)
            Picker(DCText("진동 횟수"), selection: $hapticResponse) {
                ForEach(ShelfHapticResponse.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(!openingHaptics)
            .onChange(of: hapticResponse) { ShelfHapticFeedback.cancelPendingRepeat() }
            ShelfHapticPreviewControls(enabled: openingHaptics, includesDrag: true)
        } header: {
            Text(DCText("트랙패드 햅틱"))
        } footer: {
            Text(DCText("진동의 세기는 macOS가 결정합니다. 미리보기 중에는 Force Touch 트랙패드에 손가락을 올려 두세요."))
        }
        if sensitivity != .defaultValue || closeDelay != .defaultValue || hapticResponse != .defaultValue {
            Section {
                Button(DCText("고급 설정 기본값 복원")) {
                    ShelfHapticFeedback.cancelPendingRepeat()
                    ShelfAdvancedPreferences.reset()
                }
            }
        }
    }
}

struct ShelfHapticPreviewControls: View {
    let enabled: Bool
    var includesDrag = false
    @State private var event: ShelfHapticFeedback?
    @State private var requestSent = false

    var body: some View {
        Group {
            if includesDrag {
                LabeledContent {
                    HStack {
                        Button(DCText("선반을 열 때")) { preview(.opening) }
                        Button(DCText("파일을 끌 때")) { preview(.dragTarget) }
                    }
                } label: {
                    previewStatus(DCText("미리보기"))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(DCText("미리보기"))
                        .accessibilityValue(requestSent ? DCText("햅틱 요청됨") : "")
                }
            } else {
                Button { preview(.opening) } label: {
                    previewStatus(DCText("햅틱 테스트"))
                }
                .accessibilityLabel(DCText("햅틱 테스트"))
                .accessibilityValue(requestSent ? DCText("햅틱 요청됨") : "")
            }
        }
        .disabled(!enabled)
        .help(DCText("테스트할 때 Force Touch 트랙패드에 손가락을 올려 두세요. 시스템 설정에서 ‘세게 클릭 및 햅틱 피드백’을 켜세요."))
        .task(id: event) {
            guard let event else { return }
            // Separate the preview from the physical click used to start it.
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            await event.playPreview { requestSent = true }
            if !Task.isCancelled { self.event = nil }
        }
        .task(id: requestSent) {
            guard requestSent else { return }
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            requestSent = false
        }
        .onChange(of: enabled) { if !enabled { cancelPreview() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in cancelPreview() }
        .onDisappear { cancelPreview() }
    }

    private func previewStatus(_ title: String) -> some View {
        ZStack(alignment: includesDrag ? .leading : .center) {
            Text(title).opacity(requestSent ? 0 : 1)
            Label(DCText("요청됨"), systemImage: "checkmark")
                .opacity(requestSent ? 1 : 0)
        }
    }

    private func preview(_ feedback: ShelfHapticFeedback) {
        guard event == nil else { return }
        requestSent = false
        event = feedback
    }

    private func cancelPreview() {
        event = nil
        requestSent = false
    }
}
