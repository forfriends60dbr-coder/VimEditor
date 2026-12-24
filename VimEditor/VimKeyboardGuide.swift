import SwiftUI

/// In-app reference for every Vim control the editor supports.
struct VimKeyboardGuide: View {
    private struct Entry: Identifiable {
        let keys: String
        let action: String
        var id: String { keys }
    }

    private struct GuideSection: Identifiable {
        let title: String
        let entries: [Entry]
        var id: String { title }
    }

    private let sections: [GuideSection] = [
        GuideSection(title:"Modes", entries: [
            Entry(keys: "i", action: "Insert before the cursor"),
            Entry(keys: "a", action: "Insert after the cursor"),
            Entry(keys: "I", action: "Insert at the first non-blank character"),
            Entry(keys: "A", action: "Insert at the end of the line"),
            Entry(keys: "o", action: "Open a new line below and insert"),
            Entry(keys: "O", action: "Open a new line above and insert"),
            Entry(keys: "Esc", action: "Return to Normal mode (from Insert mode)"),
        ]),
        GuideSection(title:"Movement (Normal mode)", entries: [
            Entry(keys: "h  j  k  l", action: "Left, down, up, right (arrow keys also work)"),
            Entry(keys: "w", action: "Start of the next word"),
            Entry(keys: "b", action: "Start of the previous word"),
            Entry(keys: "e", action: "End of the next word"),
            Entry(keys: "0", action: "Start of the line"),
            Entry(keys: "$", action: "End of the line"),
            Entry(keys: "gg", action: "First line of the document"),
            Entry(keys: "G", action: "Last line (or 5G for line 5)"),
        ]),
        GuideSection(title:"Editing (Normal mode)", entries: [
            Entry(keys: "x", action: "Delete the character under the cursor"),
            Entry(keys: "D", action: "Delete to the end of the line"),
            Entry(keys: "dd", action: "Delete the current line"),
            Entry(keys: "dw", action: "Delete to the start of the next word"),
            Entry(keys: "d$  d0  db", action: "Delete to end of line, start of line, or previous word"),
            Entry(keys: "yy", action: "Yank (copy) the current line"),
            Entry(keys: "yw  y$  y0  yb", action: "Yank to the same motions as delete"),
            Entry(keys: "p", action: "Paste after the cursor or below the line"),
            Entry(keys: "P", action: "Paste before the cursor or above the line"),
            Entry(keys: "u", action: "Undo"),
            Entry(keys: "Ctrl-R", action: "Redo"),
        ]),
        GuideSection(title:"Counts and Cancel", entries: [
            Entry(keys: "3j  5x  2dd", action: "Repeat a command with a number in front"),
            Entry(keys: "d3w", action: "Count can go before or after an operator"),
            Entry(keys: "Esc", action: "Cancel a pending count or operator"),
        ]),
        GuideSection(title:"Editor", entries: [
            Entry(keys: "Vim Mode button", action: "Toggle Vim controls on or off (off = standard editing)"),
            Entry(keys: "Cmd-A  Cmd-C", action: "Select all and copy work in both modes"),
            Entry(keys: "Cmd-V", action: "Paste works in Insert mode and in standard editing"),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Vim Controls")
                .font(.title2.bold())
                .padding([.top, .horizontal])
                .padding(.bottom, 8)

            List {
                ForEach(sections) { section in
                    Section(section.title) {
                        ForEach(section.entries) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 16) {
                                Text(entry.keys)
                                    .font(.system(.body, design: .monospaced).bold())
                                    .frame(width: 190, alignment: .leading)
                                Text(entry.action)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: 620, height: 560)
    }
}

#Preview {
    VimKeyboardGuide()
}
