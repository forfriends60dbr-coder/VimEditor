import SwiftUI

/// Actions the File and Edit menus, and the editor's `:` commands, can invoke on an editor window.
struct EditorActions {
    /// Saves to the current file, asking for one if needed. Returns true if the file was written.
    let save: () -> Bool
    /// Asks where to save, suggesting the given file name. Returns true if the file was written.
    let saveAs: (String?) -> Bool
    /// Shows the open panel. The flag skips the unsaved-changes prompt (`:e!`).
    let open: (Bool) -> Void
    let toggleFind: () -> Void
    let isEdited: () -> Bool
    let showGuide: () -> Void
}

/// Lets SwiftUI views (such as the find bar) reach the AppKit text view.
final class EditorController {
    weak var textView: VimTextView?

    func focusEditor() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }
}

private struct EditorActionsKey: FocusedValueKey {
    typealias Value = EditorActions
}

extension FocusedValues {
    var editorActions: EditorActions? {
        get { self[EditorActionsKey.self] }
        set { self[EditorActionsKey.self] = newValue }
    }
}
