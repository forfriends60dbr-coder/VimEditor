import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Playgrounds

struct ContentView: View {
    @State private var text = """
    Welcome to the Vim editor. Vim controls are on by default and you start in NORMAL mode.

    Press i to insert text, then Esc to return to NORMAL mode.
    Press the ? button in the toolbar for the full list of controls.
    Use the keyboard button to switch to standard editing.
    """
    @State private var status = EditorStatus()
    @State private var controller = EditorController()
    @State private var vimEnabled = true
    @State private var showingGuide = false
    @State private var showingFind = false

    /// File the text was last saved to or opened from; nil for a new document.
    @State private var fileURL: URL?
    /// Text as of the last save or open (or the initial text), used to show the Edited marker.
    @State private var savedText = ""
    @State private var fileErrorMessage: String?

    private var isEdited: Bool { text != savedText }

    private var windowTitle: String {
        let name = fileURL?.lastPathComponent ?? "Untitled"
        return isEdited ? "\(name) — Edited" : name
    }

    /// What menu commands and `:` commands can ask this window to do.
    private var actions: EditorActions {
        EditorActions(
            save: { save() },
            saveAs: { saveAs(suggestedName: $0) },
            open: { open(discardingChanges: $0) },
            toggleFind: { showingFind.toggle() },
            isEdited: { isEdited },
            showGuide: { showingGuide = true }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            if showingFind {
                FindReplaceBar(controller: controller, text: text, isPresented: $showingFind)
                Divider()
            }
            VimTextEditor(text: $text, vimEnabled: vimEnabled, status: status, controller: controller, actions: actions)
            statusBar
        }
        .toolbar {
            ToolbarItem {
                Button {
                    open(discardingChanges: false)
                } label: {
                    Label("Open", systemImage: "folder")
                }
                .help("Open a file (Cmd-O)")
            }
            ToolbarItem {
                Button {
                    showingFind.toggle()
                } label: {
                    Label("Find and Replace", systemImage: "magnifyingglass")
                }
                .help("Find and replace (Cmd-F)")
            }
            ToolbarItem {
                // Vim controls are on by default; the toggle switches to standard editing.
                HStack(spacing: 6) {
                    Text("Vim Mode")
                    Toggle("Vim Mode", isOn: $vimEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                .help("Vim controls (on by default); turn off for standard editing")
            }
            ToolbarItem {
                Button {
                    showingGuide.toggle()
                } label: {
                    Label("Vim Controls", systemImage: "questionmark.circle")
                }
                .help("Show every Vim control")
                .popover(isPresented: $showingGuide, arrowEdge: .bottom) {
                    VimKeyboardGuide()
                }
            }
        }
        .frame(minWidth: 760, minHeight: 320)
        .navigationTitle(windowTitle)
        .focusedSceneValue(\.editorActions, actions)
        .onAppear { savedText = text }
        .alert("File Error", isPresented: Binding(
            get: { fileErrorMessage != nil },
            set: { if !$0 { fileErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(fileErrorMessage ?? "")
        }
    }

    // MARK: - Saving

    /// Saves to the current file, or asks where to save if there isn't one yet.
    /// Returns true if the file was written.
    @discardableResult
    private func save() -> Bool {
        if let fileURL {
            return write(to: fileURL)
        }
        return saveAs(suggestedName: nil)
    }

    @discardableResult
    private func saveAs(suggestedName: String?) -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName ?? fileURL?.lastPathComponent ?? "Untitled.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return write(to: url)
    }

    private func write(to url: URL) -> Bool {
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            fileURL = url
            savedText = text
            return true
        } catch {
            fileErrorMessage = "Couldn't save “\(url.lastPathComponent)”: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Opening

    /// Shows the open panel and loads the chosen file. Unless `discardingChanges` is true,
    /// asks what to do with unsaved changes first.
    private func open(discardingChanges: Bool) {
        guard discardingChanges || confirmDiscardIfNeeded() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.text]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url)
    }

    private func load(_ url: URL) {
        do {
            var encoding = String.Encoding.utf8
            let contents = try String(contentsOf: url, usedEncoding: &encoding)
            text = contents
            savedText = contents
            fileURL = url
        } catch {
            fileErrorMessage = "Couldn't open “\(url.lastPathComponent)”: \(error.localizedDescription)"
        }
    }

    /// Returns true if it is fine to replace the current document.
    private func confirmDiscardIfNeeded() -> Bool {
        guard isEdited else { return true }
        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes to “\(fileURL?.lastPathComponent ?? "Untitled")”?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    // MARK: - Status bar

    private var statusBar: some View {
        HStack(spacing: 12) {
            if let commandLine = status.commandLine {
                // The command being typed after ":", "/" or "?".
                Text(commandLine + "▌")
            } else if !status.message.isEmpty {
                Text(status.message)
                    .foregroundStyle(status.messageIsError ? Color.red : Color.primary)
            } else {
                Text(status.modeLabel)
                    .fontWeight(.bold)
                Text(status.pending)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("Ln \(status.line), Col \(status.column)")
            Text(vimEnabled ? "Vim" : "Standard")
        }
        .font(.system(.caption, design: .monospaced))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.bar)
    }
}

#Preview {
    ContentView()
}

#Playground {
    _ = 1 + 2
}
