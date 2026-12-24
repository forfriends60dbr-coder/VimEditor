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
            Entry(keys: "Delete", action: "Back one character (wraps to the previous line)"),
            Entry(keys: "Return", action: "Start of the next line"),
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
            Entry(keys: "D", action: "Delete to the end of the line (same as d$)"),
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
            Entry(keys: "3ix⎋  2ofoo⎋", action: "Repeat the text you type (3 x's, 2 new lines)"),
            Entry(keys: "3D  2d$  3$", action: "Reach the end of the line 2 lines below"),
            Entry(keys: "3u  2 Ctrl-R", action: "Undo or redo several steps"),
            Entry(keys: "3 Delete  3 Return", action: "Back 3 characters, or down 3 lines"),
            Entry(keys: "Esc", action: "Cancel a pending count or operator"),
        ]),
        GuideSection(title: "Search (Normal mode)", entries: [
            Entry(keys: "/text ⏎", action: "Search forward (regular expressions)"),
            Entry(keys: "?text ⏎", action: "Search backward"),
            Entry(keys: "n", action: "Next match (3n for the 3rd next)"),
            Entry(keys: "N", action: "Previous match"),
            Entry(keys: "Esc", action: "Cancel while typing a search or command"),
        ]),
        GuideSection(title: "Command line (type : in Normal mode)", entries: [
            Entry(keys: ":w", action: "Save"),
            Entry(keys: ":w name", action: "Save As… suggesting that file name"),
            Entry(keys: ":q", action: "Close the window (refuses if unsaved)"),
            Entry(keys: ":q!", action: "Close and discard changes"),
            Entry(keys: ":wq  :x", action: "Save and close"),
            Entry(keys: ":qa  :wqa", action: "Quit the app (optionally saving first)"),
            Entry(keys: ":e  :e!", action: "Open a file (:e! discards unsaved changes)"),
            Entry(keys: ":12  :$", action: "Go to line 12, or the last line"),
            Entry(keys: ":s/old/new/", action: "Replace the first match on this line"),
            Entry(keys: ":s/old/new/g", action: "Replace every match on this line"),
            Entry(keys: ":%s/old/new/g", action: "Replace in the whole file"),
            Entry(keys: ":5,9s/old/new/g", action: "Replace on lines 5 to 9"),
            Entry(keys: "s flags: g i I", action: "g = all on a line, i = ignore case, I = match case"),
            Entry(keys: "\\1  &", action: "In the replacement: a captured group, the whole match"),
            Entry(keys: ":d  :5,9d", action: "Delete this line, or lines 5 to 9"),
            Entry(keys: ":y  :%y", action: "Yank this line, or every line"),
            Entry(keys: ":set ic  :set noic", action: "Ignore case in searches, or not"),
            Entry(keys: ":help", action: "Show this guide"),
            Entry(keys: "Ctrl-U", action: "Clear what you've typed on the command line"),
        ]),
        GuideSection(title:"Editor", entries: [
            Entry(keys: "Vim Mode button", action: "Toggle Vim controls on or off (off = standard editing)"),
            Entry(keys: "Open button  Cmd-O", action: "Open a file"),
            Entry(keys: "Find button  Cmd-F", action: "Find and replace bar under the toolbar"),
            Entry(keys: "Cmd-S", action: "Save (asks for a file the first time)"),
            Entry(keys: "Shift-Cmd-S", action: "Save As… to a new file"),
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
