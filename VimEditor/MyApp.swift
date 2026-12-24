import SwiftUI

@main struct MyApp: App {
    @FocusedValue(\.editorActions) private var editorActions

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Open…") { editorActions?.open(false) }
                    .keyboardShortcut("o", modifiers: .command)
                    .disabled(editorActions == nil)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { _ = editorActions?.save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(editorActions == nil)
                Button("Save As…") { _ = editorActions?.saveAs(nil) }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(editorActions == nil)
            }
            CommandGroup(after: .textEditing) {
                Button("Find and Replace…") { editorActions?.toggleFind() }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(editorActions == nil)
            }
        }
    }
}
