import AppKit

/// Modes available while Vim controls are enabled.
enum VimMode {
    case normal
    case insert
    /// Typing a `:` command or a `/` `?` search.
    case command
}

/// Observable status shown in the status bar. Updated by `VimTextView`.
@Observable
final class EditorStatus {
    var modeLabel = ""
    var pending = ""
    var line = 1
    var column = 1
    /// The command line being typed (":w", "/text"), or nil when not in command-line mode.
    var commandLine: String?
    /// Feedback from the last command, such as "3 substitutions on 2 lines".
    var message = ""
    var messageIsError = false
}

/// An NSTextView that implements a small subset of Vim's modal editing.
/// When `vimEnabled` is false it behaves like a standard text view.
final class VimTextView: NSTextView {

    /// Location and extent of a line. `contentEnd` excludes the trailing newline.
    private struct LineInfo {
        let start: Int
        let contentEnd: Int
        let next: Int
    }

    private enum CharClass {
        case space, word, punctuation
    }

    // MARK: - State

    private(set) var vimEnabled = false
    private(set) var mode: VimMode = .normal
    weak var status: EditorStatus?

    /// Digits typed before a command, e.g. the "3" in "3j".
    private var count: Int?
    /// Operator waiting for its motion, e.g. the "d" in "dw".
    private var pendingOperator: Character?
    /// Count typed before the pending operator, e.g. the "2" in "2dw".
    private var operatorCount: Int?

    /// Unnamed register used by yank, delete, and paste.
    private var register = ""
    private var registerIsLinewise = false

    /// Insert-session bookkeeping used to repeat typed text for counts like "3ix".
    private var insertCount = 1
    private var insertIsLinewise = false
    private var insertStart = 0

    /// Hooks into the app for commands that need it (:w, :q, :e, :help).
    var actions: EditorActions?

    /// Command-line state: the leading character (":", "/" or "?") and what has been typed.
    private var commandPrefix: Character = ":"
    private var commandBuffer = ""
    private var message = ""
    private var messageIsError = false

    private var lastSearchPattern: String?
    private var lastSearchForward = true
    private var ignoreCase = false

    private let newline: unichar = 10 // "\n"
    private let space: unichar = 32   // " "
    private let tab: unichar = 9      // "\t"

    private var cursor: Int { selectedRange().location }

    /// Normal mode and command-line mode both keep the cursor on a character as a block.
    private var isNormalLike: Bool { vimEnabled && (mode == .normal || mode == .command) }

    // MARK: - Public API

    /// Turns Vim emulation on or off. Turning it on starts in Normal mode.
    func setVimEnabled(_ enabled: Bool) {
        guard enabled != vimEnabled else { return }
        vimEnabled = enabled
        resetPending()
        if enabled {
            mode = .normal
            isEditable = false
            setCursor(cursor)
        } else {
            isEditable = true
        }
        publishStatus()
    }

    // MARK: - Focus

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    // MARK: - Key handling

    override func keyDown(with event: NSEvent) {
        guard vimEnabled else {
            super.keyDown(with: event)
            return
        }
        switch mode {
        case .insert:
            if event.keyCode == 53 { // Escape
                exitInsertMode()
            } else {
                super.keyDown(with: event)
            }
        case .normal:
            handleNormalModeKey(event)
        case .command:
            handleCommandLineKey(event)
        }
    }

    override func didChangeText() {
        super.didChangeText()
        publishStatus()
    }

    /// Normal mode is non-editable, so the system draws no caret. On an empty line there is
    /// also no character to highlight, so draw the block cursor ourselves.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isNormalLike, selectedRange().length == 0, let window else { return }
        let screenRect = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
        var rect = convert(window.convertFromScreen(screenRect), from: nil)
        let blockFont = font ?? NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        rect.size.width = (" " as NSString).size(withAttributes: [.font: blockFont]).width
        NSColor.selectedTextBackgroundColor.setFill()
        rect.fill()
    }

    /// Every selection change passes through here. In Normal mode the cursor is
    /// kept on a character and shown as a one-character block.
    override func setSelectedRange(_ charRange: NSRange, affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        var range = charRange
        if isNormalLike && !stillSelectingFlag {
            let location = clampedNormalLocation(charRange.location)
            let info = lineInfo(at: location)
            range = NSRange(location: location, length: location < info.contentEnd ? 1 : 0)
        }
        super.setSelectedRange(range, affinity: affinity, stillSelecting: stillSelectingFlag)
        needsDisplay = true // redraw so the empty-line block cursor follows the cursor
        if vimEnabled && !stillSelectingFlag {
            scrollRangeToVisible(range)
        }
        publishStatus()
    }

    private func handleNormalModeKey(_ event: NSEvent) {
        // Let menu shortcuts (Cmd+Q, Cmd+A, ...) pass through.
        if event.modifierFlags.contains(.command) {
            super.keyDown(with: event)
            return
        }
        // Feedback from the previous command disappears on the next key press.
        if !message.isEmpty {
            message = ""
            messageIsError = false
            publishStatus()
        }
        // Delete (51) steps back one character; Return (36, keypad 76) jumps to the start of the next line.
        if event.keyCode == 51 || event.keyCode == 36 || event.keyCode == 76 {
            let n = count ?? 1
            resetPending()
            if event.keyCode == 51 {
                setCursor(max(0, cursor - n))
            } else {
                moveToStartOfNextLine(count: n)
            }
            publishStatus()
            return
        }
        // Arrow keys behave like h/j/k/l.
        if let special = event.specialKey {
            switch special {
            case .leftArrow: handleNormalModeCommand("h")
            case .rightArrow: handleNormalModeCommand("l")
            case .upArrow: handleNormalModeCommand("k")
            case .downArrow: handleNormalModeCommand("j")
            default: break
            }
            return
        }
        if event.modifierFlags.contains(.control) {
            if event.charactersIgnoringModifiers == "r" {
                let n = count ?? 1
                resetPending()
                redo(count: n)
                publishStatus()
            }
            return
        }
        if event.keyCode == 53 { // Escape cancels any pending count or operator
            resetPending()
            publishStatus()
            return
        }
        if let key = event.charactersIgnoringModifiers?.first {
            handleNormalModeCommand(key)
        }
    }

    private func handleNormalModeCommand(_ key: Character) {
        // Digits build a count, e.g. "10j". A bare "0" is the line-start motion.
        if let digit = key.wholeNumberValue, key.isASCII, digit != 0 || count != nil {
            count = min((count ?? 0) * 10 + digit, 1_000_000)
            publishStatus()
            return
        }

        // Combine the count before an operator with the count after it ("2d3w" = 6 words).
        let typed: Int? = (count == nil && operatorCount == nil) ? nil : (operatorCount ?? 1) * (count ?? 1)
        let n = typed ?? 1
        count = nil

        if let op = pendingOperator {
            pendingOperator = nil
            operatorCount = nil
            applyOperator(op, motion: key, count: n, typed: typed)
        } else if "dyg".contains(key) {
            pendingOperator = key
            operatorCount = typed
        } else {
            runCommand(key, count: n, typed: typed)
        }
        publishStatus()
    }

    private func runCommand(_ key: Character, count n: Int, typed: Int?) {
        switch key {
        case "h", "l", "0", "$", "w", "b", "e":
            if let target = motionTarget(for: key, count: n) {
                setCursor(target)
            }
        case "j": moveVertically(downward: true, count: n)
        case "k": moveVertically(downward: false, count: n)
        case "G": gotoLine(typed ?? Int.max)
        case "x":
            let info = lineInfo(at: cursor)
            deleteRange(NSRange(location: cursor, length: min(n, info.contentEnd - cursor)))
        case "D": // same as d$, so a count also takes the lines below
            applyOperator("d", motion: "$", count: n, typed: typed)
        case "p": paste(after: true, count: n)
        case "P": paste(after: false, count: n)
        case "u": undo(count: n)
        case "i": beginInsert(at: cursor, count: n)
        case "a": beginInsert(at: min(cursor + 1, lineInfo(at: cursor).contentEnd), count: n)
        case "I": beginInsert(at: firstNonBlank(in: lineInfo(at: cursor)), count: n)
        case "A": beginInsert(at: lineInfo(at: cursor).contentEnd, count: n)
        case "o": openLine(below: true, count: n)
        case "O": openLine(below: false, count: n)
        case ":", "/", "?": beginCommandLine(key)
        case "n": repeatSearch(reverse: false, count: n)
        case "N": repeatSearch(reverse: true, count: n)
        default: break
        }
    }

    /// Runs an operator (d, y, g) with the motion or doubled key that follows it.
    private func applyOperator(_ op: Character, motion key: Character, count n: Int, typed: Int?) {
        if op == "g" {
            if key == "g" { gotoLine(typed ?? 1) }
            return
        }
        if key == op { // "dd" or "yy": whole lines
            if op == "d" { deleteLines(count: n) } else { yankLines(count: n) }
            return
        }
        guard key != "e", var target = motionTarget(for: key, count: n) else { return }
        if key == "w" { target = clampWordTargetToLine(target) }
        let range = NSRange(location: min(cursor, target), length: abs(target - cursor))
        if op == "d" {
            deleteRange(range)
        } else {
            yank(range)
        }
    }

    private func resetPending() {
        count = nil
        pendingOperator = nil
        operatorCount = nil
    }

    // MARK: - Motions

    /// The location a horizontal or word motion would reach, without moving the cursor.
    private func motionTarget(for key: Character, count n: Int) -> Int? {
        let info = lineInfo(at: cursor)
        switch key {
        case "h": return max(info.start, cursor - n)
        case "l": return min(info.contentEnd, cursor + n)
        case "0": return info.start
        case "$":
            // With a count, "$" reaches the end of the line n - 1 lines below.
            let ns = string as NSString
            var end = info
            for _ in 1..<n {
                guard end.next < ns.length else { break }
                end = lineInfo(at: end.next)
            }
            return end.contentEnd
        case "w": return wordForward(n)
        case "b": return wordBackward(n)
        case "e": return wordEnd(n)
        default: return nil
        }
    }

    /// Moves `n` lines down (`downward` true) or up, keeping the column where possible.
    /// Like Vim, "dw" and "yw" stop at the end of the line when the last word moved over ends a line,
    /// instead of reaching the first word on the next line.
    private func clampWordTargetToLine(_ target: Int) -> Int {
        let ns = string as NSString
        var wordEnd = target
        while wordEnd > cursor && charClass(ns.character(at: wordEnd - 1)) == .space {
            wordEnd -= 1
        }
        guard wordEnd < target else { return target }
        let skipped = ns.substring(with: NSRange(location: wordEnd, length: target - wordEnd))
        guard skipped.contains("\n") else { return target }
        return lineInfo(at: max(wordEnd - 1, cursor)).contentEnd
    }

    private func moveVertically(downward: Bool, count n: Int) {
        let ns = string as NSString
        let column = cursor - lineInfo(at: cursor).start
        var info = lineInfo(at: cursor)
        for _ in 0..<n {
            if downward {
                guard info.next < ns.length else { break }
                info = lineInfo(at: info.next)
            } else {
                guard info.start > 0 else { break }
                info = lineInfo(at: info.start - 1)
            }
        }
        // setCursor clamps the column to the end of the line.
        setCursor(min(info.start + column, info.contentEnd))
    }

    /// Moves to column 0 of the line `n` lines down. Does nothing on the last line.
    private func moveToStartOfNextLine(count n: Int) {
        let ns = string as NSString
        var info = lineInfo(at: cursor)
        let originalStart = info.start
        for _ in 0..<n {
            guard info.next < ns.length else { break }
            info = lineInfo(at: info.next)
        }
        if info.start != originalStart {
            setCursor(info.start)
        }
    }

    /// Offset of the first character of line `number` (1-based); the last line if `number` is too big.
    private func startOfLine(_ number: Int) -> Int {
        let length = (string as NSString).length
        var index = 0
        var line = 1
        while line < number {
            let info = lineInfo(at: index)
            guard info.next < length else { break }
            index = info.next
            line += 1
        }
        return index
    }

    private func gotoLine(_ number: Int) {
        setCursor(firstNonBlank(in: lineInfo(at: startOfLine(number))))
    }

    private func wordForward(_ n: Int) -> Int {
        let ns = string as NSString
        var i = cursor
        for _ in 0..<n {
            guard i < ns.length else { break }
            let cls = charClass(ns.character(at: i))
            if cls != .space {
                while i < ns.length && charClass(ns.character(at: i)) == cls { i += 1 }
            }
            while i < ns.length && charClass(ns.character(at: i)) == .space { i += 1 }
        }
        return i
    }

    private func wordBackward(_ n: Int) -> Int {
        let ns = string as NSString
        var i = cursor
        for _ in 0..<n {
            guard i > 0 else { break }
            i -= 1
            while i > 0 && charClass(ns.character(at: i)) == .space { i -= 1 }
            let cls = charClass(ns.character(at: i))
            while i > 0 && charClass(ns.character(at: i - 1)) == cls { i -= 1 }
        }
        return i
    }

    private func wordEnd(_ n: Int) -> Int {
        let ns = string as NSString
        var i = cursor
        for _ in 0..<n {
            guard i + 1 < ns.length else { break }
            i += 1
            while i + 1 < ns.length && charClass(ns.character(at: i)) == .space { i += 1 }
            let cls = charClass(ns.character(at: i))
            while i + 1 < ns.length && charClass(ns.character(at: i + 1)) == cls { i += 1 }
        }
        return i
    }

    private func charClass(_ unit: unichar) -> CharClass {
        guard let scalar = Unicode.Scalar(unit) else { return .word }
        if CharacterSet.whitespacesAndNewlines.contains(scalar) { return .space }
        if CharacterSet.alphanumerics.contains(scalar) || scalar == "_" { return .word }
        return .punctuation
    }

    // MARK: - Edits

    private func deleteRange(_ range: NSRange) {
        guard range.length > 0 else { return }
        yank(range)
        replaceText(in: range, with: "")
        setCursor(range.location)
    }

    private func deleteLines(count n: Int) {
        deleteLines(in: wholeLinesRange(count: n))
    }

    /// Deletes whole lines (`lineRange` includes the trailing newline when there is one).
    private func deleteLines(in lineRange: NSRange) {
        let ns = string as NSString
        var range = lineRange
        let text = ns.substring(with: range)
        let endsWithNewline = text.hasSuffix("\n")
        register = endsWithNewline ? String(text.dropLast()) : text
        registerIsLinewise = true
        // Deleting the last line of the file must also remove the newline before it.
        if !endsWithNewline, range.location > 0 {
            range = NSRange(location: range.location - 1, length: range.length + 1)
        }
        replaceText(in: range, with: "")
        setCursor(firstNonBlank(in: lineInfo(at: range.location)))
    }

    private func yank(_ range: NSRange) {
        guard range.length > 0 else { return }
        register = (string as NSString).substring(with: range)
        registerIsLinewise = false
    }

    private func yankLines(count n: Int) {
        yankLines(in: wholeLinesRange(count: n))
    }

    private func yankLines(in lineRange: NSRange) {
        let text = (string as NSString).substring(with: lineRange)
        register = text.hasSuffix("\n") ? String(text.dropLast()) : text
        registerIsLinewise = true
    }

    private func paste(after: Bool, count n: Int) {
        guard !register.isEmpty else { return }
        let info = lineInfo(at: cursor)
        if registerIsLinewise {
            let body = Array(repeating: register, count: n).joined(separator: "\n")
            if after {
                replaceText(in: NSRange(location: info.contentEnd, length: 0), with: "\n" + body)
                setCursor(firstNonBlank(in: lineInfo(at: info.contentEnd + 1)))
            } else {
                replaceText(in: NSRange(location: info.start, length: 0), with: body + "\n")
                setCursor(firstNonBlank(in: lineInfo(at: info.start)))
            }
        } else {
            let body = String(repeating: register, count: n)
            let index = after ? min(cursor + 1, info.contentEnd) : cursor
            replaceText(in: NSRange(location: index, length: 0), with: body)
            setCursor(index + body.utf16.count - 1)
        }
    }

    private func openLine(below: Bool, count n: Int) {
        let info = lineInfo(at: cursor)
        if below {
            replaceText(in: NSRange(location: info.contentEnd, length: 0), with: "\n")
            beginInsert(at: info.contentEnd + 1, count: n, linewise: true)
        } else {
            replaceText(in: NSRange(location: info.start, length: 0), with: "\n")
            beginInsert(at: info.start, count: n, linewise: true)
        }
    }

    // NSTextView silently refuses to apply an undo or redo while it is non-editable (Normal mode),
    // so make it editable for the duration.
    private func undo(count n: Int) {
        let wasEditable = isEditable
        isEditable = true
        defer { isEditable = wasEditable }
        for _ in 0..<n {
            guard undoManager?.canUndo == true else { break }
            undoManager?.undo()
        }
    }

    private func redo(count n: Int) {
        let wasEditable = isEditable
        isEditable = true
        defer { isEditable = wasEditable }
        for _ in 0..<n {
            guard undoManager?.canRedo == true else { break }
            undoManager?.redo()
        }
    }

    /// Range covering `n` whole lines starting at the cursor line, including the trailing newline when present.
    private func wholeLinesRange(count n: Int) -> NSRange {
        let ns = string as NSString
        let first = lineInfo(at: cursor)
        var last = first
        for _ in 1..<n where last.next < ns.length {
            last = lineInfo(at: last.next)
        }
        return NSRange(location: first.start, length: last.next - first.start)
    }

    /// Replaces text through the text view so that the change is registered with the undo manager.
    private func replaceText(in range: NSRange, with text: String) {
        let wasEditable = isEditable
        isEditable = true
        defer { isEditable = wasEditable }
        guard shouldChangeText(in: range, replacementString: text) else { return }
        textStorage?.replaceCharacters(in: range, with: text)
        didChangeText()
    }

    // MARK: - Modes

    /// Starts Insert mode. A count repeats the typed text on Escape (e.g. "3ix" inserts "xxx");
    /// `linewise` is used by o/O so each repeat goes on its own line.
    private func beginInsert(at index: Int, count n: Int = 1, linewise: Bool = false) {
        mode = .insert
        isEditable = true
        insertCount = n
        insertIsLinewise = linewise
        insertStart = index
        setCursor(index)
    }

    /// Inserts the text typed during this Insert session `insertCount - 1` more times.
    private func repeatInsertedText() {
        defer {
            insertCount = 1
            insertIsLinewise = false
        }
        guard insertCount > 1, cursor >= insertStart else { return }
        let typedLength = cursor - insertStart
        guard typedLength > 0 || insertIsLinewise else { return }
        let typed = (string as NSString).substring(with: NSRange(location: insertStart, length: typedLength))
        let unit = insertIsLinewise ? "\n" + typed : typed
        let extra = String(repeating: unit, count: insertCount - 1)
        let end = cursor
        replaceText(in: NSRange(location: end, length: 0), with: extra)
        setCursor(end + extra.utf16.count)
    }

    private func exitInsertMode() {
        repeatInsertedText()
        mode = .normal
        isEditable = false
        // Like Vim, Escape steps the cursor back one character.
        let info = lineInfo(at: cursor)
        setCursor(max(info.start, cursor - 1))
        publishStatus()
    }

    /// Moves the cursor. The selection override applies Normal-mode rules.
    private func setCursor(_ location: Int) {
        setSelectedRange(NSRange(location: location, length: 0))
    }

    // MARK: - Line helpers

    private func lineInfo(at location: Int) -> LineInfo {
        let ns = string as NSString
        let loc = min(max(location, 0), ns.length)
        let range = ns.lineRange(for: NSRange(location: loc, length: 0))
        let next = range.location + range.length
        var contentEnd = next
        if range.length > 0, ns.character(at: next - 1) == newline {
            contentEnd -= 1
        }
        return LineInfo(start: range.location, contentEnd: contentEnd, next: next)
    }

    private func firstNonBlank(in info: LineInfo) -> Int {
        let ns = string as NSString
        var i = info.start
        while i < info.contentEnd {
            let c = ns.character(at: i)
            if c != space && c != tab { break }
            i += 1
        }
        return i
    }

    /// In Normal mode the cursor sits on a character, never on the newline (except on empty lines).
    private func clampedNormalLocation(_ location: Int) -> Int {
        let ns = string as NSString
        let info = lineInfo(at: min(max(location, 0), ns.length))
        if info.contentEnd == info.start { return info.start }
        return min(max(location, info.start), info.contentEnd - 1)
    }

    // MARK: - Status

    private func publishStatus() {
        guard let status else { return }
        let ns = string as NSString
        let loc = cursor
        let line = ns.substring(to: min(loc, ns.length)).components(separatedBy: "\n").count
        let column = loc - lineInfo(at: loc).start + 1

        var label = ""
        if vimEnabled {
            switch mode {
            case .normal: label = "-- NORMAL --"
            case .insert: label = "-- INSERT --"
            case .command: label = ""
            }
        }
        var pending = ""
        if let operatorCount { pending += String(operatorCount) }
        if let pendingOperator { pending.append(pendingOperator) }
        if let count { pending += String(count) }

        let commandLine: String? = (vimEnabled && mode == .command) ? String(commandPrefix) + commandBuffer : nil
        let message = self.message
        let messageIsError = self.messageIsError

        DispatchQueue.main.async {
            status.modeLabel = label
            status.pending = pending
            status.line = line
            status.column = column
            status.commandLine = commandLine
            status.message = message
            status.messageIsError = messageIsError
        }
    }
}

// MARK: - Command line, search, and Ex commands

extension VimTextView {

    // MARK: Command-line mode

    private func beginCommandLine(_ prefix: Character) {
        resetPending()
        commandPrefix = prefix
        commandBuffer = ""
        mode = .command
    }

    private func endCommandLine() {
        mode = .normal
        commandBuffer = ""
    }

    private func handleCommandLineKey(_ event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 53: // Escape cancels
            endCommandLine()
        case 36, 76: // Return runs the command
            let text = commandBuffer
            let prefix = commandPrefix
            endCommandLine()
            runCommandLine(text, prefix: prefix)
        case 51: // Delete; on an empty line it cancels, like Vim
            if commandBuffer.isEmpty {
                endCommandLine()
            } else {
                commandBuffer.removeLast()
            }
        default:
            if event.modifierFlags.contains(.control) {
                if event.charactersIgnoringModifiers == "u" { commandBuffer = "" } // Ctrl-U clears the line
            } else if event.specialKey == nil, let typed = event.characters,
                      typed.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }) {
                commandBuffer += typed
            }
        }
        publishStatus()
    }

    private func runCommandLine(_ text: String, prefix: Character) {
        if prefix == ":" {
            runEx(text)
            return
        }
        // "/" searches forward and "?" backward; an empty pattern repeats the last one.
        guard let pattern = text.isEmpty ? lastSearchPattern : text else {
            showError("E35: No previous regular expression")
            return
        }
        lastSearchPattern = pattern
        lastSearchForward = (prefix == "/")
        jumpToMatch(pattern: pattern, forward: lastSearchForward)
    }

    private func showMessage(_ text: String) {
        message = text
        messageIsError = false
        publishStatus()
    }

    private func showError(_ text: String) {
        message = text
        messageIsError = true
        publishStatus()
    }

    // MARK: Search

    /// Finds the match to move to. Returns whether the search wrapped around the document.
    private func findMatch(_ regex: NSRegularExpression, forward: Bool, from start: Int, includeStart: Bool = false) -> (range: NSRange?, wrapped: Bool) {
        let text = string
        let all = regex.matches(in: text, range: NSRange(location: 0, length: text.utf16.count))
        guard !all.isEmpty else { return (nil, false) }
        if forward {
            let threshold = includeStart ? start : start + 1
            if let hit = all.first(where: { $0.range.location >= threshold }) { return (hit.range, false) }
            return (all[0].range, true)
        }
        if let hit = all.last(where: { $0.range.location < start }) { return (hit.range, false) }
        return (all[all.count - 1].range, true)
    }

    /// Moves the cursor to the next match of a `/` or `?` search.
    @discardableResult
    private func jumpToMatch(pattern: String, forward: Bool) -> Bool {
        guard let regex = makeSearchRegex(pattern, ignoreCase: ignoreCase) else {
            showError("E486: Pattern not found: \(pattern)")
            return false
        }
        let result = findMatch(regex, forward: forward, from: cursor)
        guard let match = result.range else {
            showError("E486: Pattern not found: \(pattern)")
            return false
        }
        reveal(match)
        if result.wrapped {
            showMessage(forward ? "search hit BOTTOM, continuing at TOP" : "search hit TOP, continuing at BOTTOM")
        }
        return true
    }

    /// `n` repeats the last search; `N` repeats it in the opposite direction.
    private func repeatSearch(reverse: Bool, count n: Int) {
        guard let pattern = lastSearchPattern else {
            showError("E35: No previous regular expression")
            return
        }
        let forward = reverse ? !lastSearchForward : lastSearchForward
        for _ in 0..<min(n, 1000) {
            if !jumpToMatch(pattern: pattern, forward: forward) { break }
        }
    }

    /// Shows a match: a block cursor at its start in Normal mode, otherwise the whole match selected.
    private func reveal(_ match: NSRange) {
        if isNormalLike {
            setCursor(match.location)
        } else {
            setSelectedRange(match)
        }
        scrollRangeToVisible(match)
        if match.length > 0 {
            showFindIndicator(for: match)
        }
    }

    // MARK: Ex commands

    private func runEx(_ text: String) {
        switch parseExCommand(text) {
        case .noop:
            break
        case .error(let description):
            showError(description)
        case .help:
            actions?.showGuide()
        case .set(let option):
            applyOption(option)
        case .gotoLine(let address):
            gotoLine(resolve(address))
        case .delete(let range):
            let lines = resolveRange(range)
            deleteLines(in: wholeLines(from: lines.first, to: lines.last))
        case .yank(let range):
            let lines = resolveRange(range)
            yankLines(in: wholeLines(from: lines.first, to: lines.last))
            let count = lines.last - lines.first + 1
            showMessage("\(count) line\(count == 1 ? "" : "s") yanked")
        case .substitute(let range, let pattern, let replacement, let global, let flagIgnoreCase):
            substitute(range: range, pattern: pattern, replacement: replacement, global: global, ignoreCase: flagIgnoreCase)
        case .write(let path, let quit, let all):
            guard let actions else { return }
            // Save As (with a suggested name) when a file name is given; otherwise Save.
            let saved = path != nil ? actions.saveAs(path) : actions.save()
            guard saved else { return }
            if quit {
                quitEditor(all: all)
            } else {
                showMessage("Saved")
            }
        case .quit(let force, let all):
            if !force, actions?.isEdited() == true {
                showError("E37: No write since last change (add ! to override)")
                return
            }
            quitEditor(all: all)
        case .edit(let force):
            actions?.open(force)
        }
    }

    private func quitEditor(all: Bool) {
        if all {
            NSApp.terminate(nil)
        } else {
            window?.performClose(nil)
        }
    }

    private func applyOption(_ option: String) {
        switch option {
        case "ic", "ignorecase":
            ignoreCase = true
        case "noic", "noignorecase":
            ignoreCase = false
        case "":
            showMessage(ignoreCase ? "ignorecase" : "noignorecase")
        default:
            showError("E518: Unknown option: \(option)")
        }
    }

    // MARK: Line addressing

    private var lineCount: Int {
        let bytes = string.utf8
        var newlines = 0
        for byte in bytes where byte == 10 { newlines += 1 }
        // A trailing newline ends the last line rather than starting a new one.
        return max(1, bytes.last == 10 ? newlines : newlines + 1)
    }

    private func lineNumber(at location: Int) -> Int {
        let ns = string as NSString
        let head = ns.substring(to: min(max(location, 0), ns.length))
        var line = 1
        for byte in head.utf8 where byte == 10 { line += 1 }
        return line
    }

    private func resolve(_ address: ExAddress) -> Int {
        let base: Int
        switch address.base {
        case .line(let number): base = number
        case .current: base = lineNumber(at: cursor)
        case .last: base = lineCount
        }
        return min(max(base + address.offset, 1), lineCount)
    }

    /// First and last line (1-based) of an Ex range; the current line when there is no range.
    private func resolveRange(_ range: ExRange?) -> (first: Int, last: Int) {
        guard let range else {
            let line = lineNumber(at: cursor)
            return (line, line)
        }
        let a = resolve(range.start)
        let b = resolve(range.end)
        return (min(a, b), max(a, b))
    }

    /// Range covering whole lines `first...last`, including the final newline when there is one.
    private func wholeLines(from first: Int, to last: Int) -> NSRange {
        let start = startOfLine(first)
        let end = lineInfo(at: startOfLine(last)).next
        return NSRange(location: start, length: max(0, end - start))
    }

    // MARK: Substitute

    /// `:s` — replaces the first match on each line in the range, or every match with the `g` flag.
    /// The whole change is one edit, so a single undo reverts it.
    private func substitute(range: ExRange?, pattern: String, replacement: String, global: Bool, ignoreCase flagIgnoreCase: Bool?) {
        guard let source = pattern.isEmpty ? lastSearchPattern : pattern, !source.isEmpty else {
            showError("E35: No previous regular expression")
            return
        }
        guard let regex = makeSearchRegex(source, ignoreCase: flagIgnoreCase ?? ignoreCase) else {
            showError("E486: Pattern not found: \(source)")
            return
        }
        lastSearchPattern = source

        let lines = resolveRange(range)
        let template = regexTemplate(fromVimReplacement: replacement)
        let text = string
        let ns = text as NSString
        let block = wholeLines(from: lines.first, to: lines.last)
        let blockEnd = NSMaxRange(block)

        var output = ""
        var substitutions = 0
        var changedLines = 0
        var lastChangedOffset = 0 // where the last changed line starts inside `output`
        var lineStart = block.location
        repeat {
            let info = lineInfo(at: lineStart)
            let content = NSRange(location: info.start, length: info.contentEnd - info.start)
            var matches = regex.matches(in: text, range: content)
            if !global, matches.count > 1 { matches = [matches[0]] }

            if matches.isEmpty {
                output += ns.substring(with: NSRange(location: info.start, length: info.next - info.start))
            } else {
                lastChangedOffset = (output as NSString).length
                var position = info.start
                for match in matches {
                    output += ns.substring(with: NSRange(location: position, length: match.range.location - position))
                    output += regex.replacementString(for: match, in: text, offset: 0, template: template)
                    position = NSMaxRange(match.range)
                }
                output += ns.substring(with: NSRange(location: position, length: info.next - position))
                substitutions += matches.count
                changedLines += 1
            }
            if info.next <= info.start { break }
            lineStart = info.next
        } while lineStart < blockEnd

        guard substitutions > 0 else {
            showError("E486: Pattern not found: \(source)")
            return
        }
        replaceText(in: block, with: output)
        setCursor(firstNonBlank(in: lineInfo(at: block.location + lastChangedOffset)))
        showMessage("\(substitutions) substitution\(substitutions == 1 ? "" : "s") on \(changedLines) line\(changedLines == 1 ? "" : "s")")
    }

    // MARK: - Find and replace (used by the find bar in the toolbar)

    /// A plain-text (not regex) search pattern for the find bar.
    private func literalRegex(_ query: String, matchCase: Bool) -> NSRegularExpression? {
        guard !query.isEmpty else { return nil }
        return makeSearchRegex(NSRegularExpression.escapedPattern(for: query), ignoreCase: !matchCase)
    }

    /// Number of occurrences of `query` in the document.
    func matchCount(of query: String, matchCase: Bool) -> Int {
        guard let regex = literalRegex(query, matchCase: matchCase) else { return 0 }
        let text = string
        return regex.numberOfMatches(in: text, range: NSRange(location: 0, length: text.utf16.count))
    }

    /// Moves to the next or previous occurrence of `query`, wrapping around. Returns false if there is none.
    @discardableResult
    func findText(_ query: String, matchCase: Bool, forward: Bool = true, includeCurrent: Bool = false) -> Bool {
        guard let regex = literalRegex(query, matchCase: matchCase),
              let match = findMatch(regex, forward: forward, from: cursor, includeStart: includeCurrent).range else {
            return false
        }
        reveal(match)
        return true
    }

    /// Replaces the occurrence at the cursor (if there is one), then moves to the next occurrence.
    @discardableResult
    func replaceCurrentMatch(_ query: String, with replacement: String, matchCase: Bool) -> Bool {
        guard let regex = literalRegex(query, matchCase: matchCase) else { return false }
        let text = string
        let length = text.utf16.count
        let start = min(cursor, length)
        var replaced = false
        var resume = start
        if let match = regex.firstMatch(in: text, options: [.anchored], range: NSRange(location: start, length: length - start)) {
            replaceText(in: match.range, with: replacement)
            resume = match.range.location + (replacement as NSString).length
            replaced = true
        }
        if let next = findMatch(regex, forward: true, from: resume, includeStart: true).range {
            reveal(next)
        } else if replaced {
            setCursor(resume)
        }
        return replaced
    }

    /// Replaces every occurrence in one undoable edit and returns how many were replaced.
    @discardableResult
    func replaceAllMatches(_ query: String, with replacement: String, matchCase: Bool) -> Int {
        guard let regex = literalRegex(query, matchCase: matchCase) else { return 0 }
        let text = string
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard let first = matches.first, let last = matches.last else { return 0 }

        let span = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
        var output = ""
        var position = span.location
        for match in matches {
            output += ns.substring(with: NSRange(location: position, length: match.range.location - position))
            output += replacement
            position = NSMaxRange(match.range)
        }
        let savedCursor = cursor
        replaceText(in: span, with: output)
        setCursor(min(savedCursor, (string as NSString).length))
        return matches.count
    }

    /// Replaces the whole document, for example after opening a file. Starts at the top with no undo history.
    func loadText(_ newText: String) {
        string = newText
        setSelectedRange(NSRange(location: 0, length: 0))
        undoManager?.removeAllActions()
        message = ""
        messageIsError = false
        publishStatus()
    }
}
