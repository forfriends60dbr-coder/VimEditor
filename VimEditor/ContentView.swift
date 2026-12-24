import SwiftUI
import Playgrounds

struct ContentView: View {
    @State private var text = """
    Welcome to the Vim editor. Vim controls are on by default and you start in NORMAL mode.

    Press i to insert text, then Esc to return to NORMAL mode.
    Press the ? button in the toolbar for the full list of controls.
    Use the keyboard button to switch to standard editing.
    """
    @State private var status = EditorStatus()
    @State private var vimEnabled = true
    @State private var showingGuide = false

    var body: some View {
        VStack(spacing: 0) {
            VimTextEditor(text: $text, vimEnabled: vimEnabled, status: status)
            statusBar
        }
        .toolbar {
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
        .frame(minWidth: 480, minHeight: 320)
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            Text(status.modeLabel)
                .fontWeight(.bold)
            Text(status.pending)
                .foregroundStyle(.secondary)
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
