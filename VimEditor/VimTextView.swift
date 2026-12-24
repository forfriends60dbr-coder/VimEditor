import AppKit

/// Modes available while Vim controls are enabled.
enum VimMode {
    case normal
    case insert
}

/// Observable status shown in the status bar. Updated by `VimTextView`.
@Observable
final class EditorStatus {
    var modeLabel = ""
    var pending = ""
    var line = 1
    var column = 1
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

    private let newline: unichar = 10 // "\n"
    private let space: unichar = 32   // " "
    private let tab: unichar = 9      // "\t"

    private var cursor: Int { selectedRange().location }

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
        }
    }

    override func didChangeText() {
        super.didChangeText()
        publishStatus()
    }

    /// Every selection change passes through here. In Normal mode the cursor is
    /// kept on a character and shown as a one-character block.
    override func setSelectedRange(_ charRange: NSRange, affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        var range = charRange
        if vimEnabled && mode == .normal && !stillSelectingFlag {
            let location = clampedNormalLocation(charRange.location)
            let info = lineInfo(at: location)
            range = NSRange(location: location, length: location < info.contentEnd ? 1 : 0)
        }
        super.setSelectedRange(range, affinity: affinity, stillSelecting: stillSelectingFlag)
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
                undoManager?.redo()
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
        case "D":
            let info = lineInfo(at: cursor)
            deleteRange(NSRange(location: cursor, length: info.contentEnd - cursor))
        case "p": paste(after: true, count: n)
        case "P": paste(after: false, count: n)
        case "u": undoManager?.undo()
        case "i": beginInsert(at: cursor)
        case "a": beginInsert(at: min(cursor + 1, lineInfo(at: cursor).contentEnd))
        case "I": beginInsert(at: firstNonBlank(in: lineInfo(at: cursor)))
        case "A": beginInsert(at: lineInfo(at: cursor).contentEnd)
        case "o": openLine(below: true)
        case "O": openLine(below: false)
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
        guard key != "e", let target = motionTarget(for: key, count: n) else { return }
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
        case "$": return info.contentEnd
        case "w": return wordForward(n)
        case "b": return wordBackward(n)
        case "e": return wordEnd(n)
        default: return nil
        }
    }

    /// Moves `n` lines down (`downward` true) or up, keeping the column where possible.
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

    private func gotoLine(_ number: Int) {
        let ns = string as NSString
        var index = 0
        var line = 1
        while line < number {
            let info = lineInfo(at: index)
            guard info.next < ns.length else { break }
            index = info.next
            line += 1
        }
        setCursor(firstNonBlank(in: lineInfo(at: index)))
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
        let ns = string as NSString
        var range = wholeLinesRange(count: n)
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
        let text = (string as NSString).substring(with: wholeLinesRange(count: n))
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

    private func openLine(below: Bool) {
        let info = lineInfo(at: cursor)
        if below {
            replaceText(in: NSRange(location: info.contentEnd, length: 0), with: "\n")
            beginInsert(at: info.contentEnd + 1)
        } else {
            replaceText(in: NSRange(location: info.start, length: 0), with: "\n")
            beginInsert(at: info.start)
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

    private func beginInsert(at index: Int) {
        mode = .insert
        isEditable = true
        setCursor(index)
    }

    private func exitInsertMode() {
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

        let label: String
        if !vimEnabled {
            label = ""
        } else {
            label = mode == .normal ? "-- NORMAL --" : "-- INSERT --"
        }
        let pending = (operatorCount.map(String.init) ?? "")
            + (pendingOperator.map(String.init) ?? "")
            + (count.map(String.init) ?? "")

        DispatchQueue.main.async {
            status.modeLabel = label
            status.pending = pending
            status.line = line
            status.column = column
        }
    }
}
