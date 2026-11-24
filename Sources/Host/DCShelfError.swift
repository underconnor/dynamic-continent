import Foundation
import IslandCore

func DCShelfError(_ error: Error) -> String {
    if let fileError = error as? FileVaultError, fileError == .tooManyFiles {
        return DCText("목록에는 파일을 최대 %d개까지 추가할 수 있습니다.", FileVault.maximumFiles)
    }
    return DCText(error.localizedDescription)
}
