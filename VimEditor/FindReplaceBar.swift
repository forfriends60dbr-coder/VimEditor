import SwiftUI

/// Find and replace controls shown under the toolbar.
struct FindReplaceBar: View {
    let controller: EditorController
    /// The document text; used to keep the match count up to date as it changes.
    let text: String
    @Binding var isPresented: Bool

    @State private var query = ""
    @State private var replacement = ""
    @State private var matchCase = false
    @State private var matchCount = 0
    @FocusState private var findFieldFocused: Bool

    private var resultLabel: String {
        if query.isEmpty { return "" }
        switch matchCount {
        case 0: return "No results"
        case 1: return "1 match"
        default: return "\(matchCount) matches"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Find", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($findFieldFocused)
                .frame(minWidth: 120)
                .onSubmit { findNext() }
            Toggle("Aa", isOn: $matchCase)
                .toggleStyle(.button)
                .help("Match case")
            Button {
                findPrevious()
            } label: {
                Image(systemName: "chevron.up")
            }
            .help("Previous match")
            Button {
                findNext()
            } label: {
                Image(systemName: "chevron.down")
            }
            .help("Next match")
            Text(resultLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(minWidth: 64, alignment: .leading)

            Divider().frame(height: 16)

            TextField("Replace", text: $replacement)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 120)
                .onSubmit { replaceOne() }
            Button("Replace") { replaceOne() }
                .disabled(query.isEmpty)
            Button("Replace All") { replaceAll() }
                .disabled(query.isEmpty)

            Spacer(minLength: 0)

            Button {
                close()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Close (Esc)")
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .onAppear {
            findFieldFocused = true
            refreshCount()
        }
        .onChange(of: query) {
            refreshCount()
            // Search as you type, starting from the cursor.
            controller.textView?.findText(query, matchCase: matchCase, includeCurrent: true)
        }
        .onChange(of: matchCase) { refreshCount() }
        .onChange(of: text) { refreshCount() }
        .onKeyPress(.escape) {
            close()
            return .handled
        }
    }

    private func refreshCount() {
        matchCount = controller.textView?.matchCount(of: query, matchCase: matchCase) ?? 0
    }

    private func findNext() {
        controller.textView?.findText(query, matchCase: matchCase)
    }

    private func findPrevious() {
        controller.textView?.findText(query, matchCase: matchCase, forward: false)
    }

    private func replaceOne() {
        controller.textView?.replaceCurrentMatch(query, with: replacement, matchCase: matchCase)
    }

    private func replaceAll() {
        controller.textView?.replaceAllMatches(query, with: replacement, matchCase: matchCase)
    }

    private func close() {
        isPresented = false
        controller.focusEditor()
    }
}
