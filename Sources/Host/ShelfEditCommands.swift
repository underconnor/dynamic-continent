import AppKit

@MainActor
enum ShelfEditCommands {
    static func makeMenu() -> NSMenu {
        let menu = NSMenu(title: DCText("편집"))
        menu.addItem(withTitle: DCText("실행 취소"), action: Selector(("undo:")), keyEquivalent: "z")
        menu.addItem(withTitle: DCText("다시 실행"), action: Selector(("redo:")), keyEquivalent: "Z")
        menu.addItem(.separator())
        menu.addItem(withTitle: DCText("잘라내기"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: DCText("복사"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: DCText("붙여넣기"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: DCText("모두 선택"), action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        return menu
    }
}
