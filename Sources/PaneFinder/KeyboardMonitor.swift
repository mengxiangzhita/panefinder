import AppKit
import Foundation

@MainActor
final class KeyboardMonitor {
    private var monitor: Any?

    func start(appState: AppState) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak appState] event in
            guard let appState else { return event }
            return Self.handle(event: event, appState: appState)
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private static func isEditingText() -> Bool {
        guard let window = NSApp.keyWindow else { return false }
        if window.attachedSheet != nil { return true }
        if window.firstResponder is NSTextView { return true }
        return false
    }

    private static func handle(event: NSEvent, appState: AppState) -> NSEvent? {
        if isEditingText() {
            return event
        }

        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if flags == .command {
            switch chars {
            case "c":
                appState.copySelected()
                return nil
            case "x":
                appState.cutSelected()
                return nil
            case "v":
                appState.pasteInto()
                return nil
            case "a":
                appState.activeTab.selectAll()
                return nil
            case "l":
                appState.activePane.focusAddressTrigger += 1
                return nil
            case "p":
                appState.showQuickJump.toggle()
                return nil
            case "f":
                appState.activePane.focusSearchTrigger += 1
                return nil
            case "k":
                appState.showQuickJump.toggle()
                return nil
            case "z":
                appState.undoLastAction()
                return nil
            case "b":
                appState.showStashShelf.toggle()
                return nil
            case "i":
                appState.togglePreviewPanel()
                return nil
            case "r":
                appState.activeTab.loadDirectory()
                appState.showStatus("已刷新")
                return nil
            case "t":
                appState.activePane.addTab()
                return nil
            case "w":
                if appState.activePane.tabs.count > 1 {
                    appState.activePane.closeTab(id: appState.activeTab.id)
                    return nil
                }
                return event
            case "[":
                appState.activeTab.goBack()
                appState.persistState()
                return nil
            case "]":
                appState.activeTab.goForward()
                appState.persistState()
                return nil
            case "1":
                appState.layout = .single
                appState.activePaneIndex = 0
                return nil
            case "2":
                appState.layout = .dualHorizontal
                return nil
            case "3":
                appState.layout = .dualVertical
                return nil
            case "4":
                appState.layout = .quad
                return nil
            default:
                break
            }
            if keyCode == 51 { // Cmd + Backspace -> Trash
                appState.trashSelected()
                return nil
            }
        }

        if flags == [.command, .shift] {
            switch chars {
            case ".":
                appState.activeTab.toggleHidden()
                appState.showStatus(appState.activeTab.showHidden ? "已显示隐藏文件" : "已隐藏隐藏文件")
                return nil
            case "p":
                appState.showQuickJump.toggle()
                return nil
            case "f":
                appState.activeTab.searchScope = .recursiveName
                appState.activePane.focusSearchTrigger += 1
                return nil
            case "r":
                appState.beginBatchRename()
                return nil
            case "s":
                appState.activeTab.calculateFolderSizes(sortBySizeDescending: true)
                return nil
            default:
                break
            }
        }

        if flags.isEmpty {
            switch keyCode {
            case 36, 76: // Return / Enter -> Open selected item
                appState.openSelected()
                return nil
            case 120: // F2 -> Inline Rename
                appState.beginRename()
                return nil
            case 96: // F5 -> Refresh
                appState.activeTab.loadDirectory()
                appState.showStatus("已刷新")
                return nil
            case 51: // Backspace -> Parent directory
                appState.activeTab.goUp()
                appState.persistState()
                return nil
            case 117: // Forward Delete -> Trash
                appState.trashSelected()
                return nil
            case 49: // Space -> QuickLook
                appState.previewSelected()
                return nil
            case 48: // Tab -> Cycle active pane
                appState.cycleActivePane()
                return nil
            case 126: // Up arrow
                appState.activeTab.moveSelection(offset: -1)
                return nil
            case 125: // Down arrow
                appState.activeTab.moveSelection(offset: 1)
                return nil
            default:
                break
            }
        }

        return event
    }
}
