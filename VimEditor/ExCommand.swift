import Foundation

/// A line address in an Ex command, resolved against the document when the command runs.
struct ExAddress: Equatable {
    enum Base: Equatable {
        case line(Int)
        case current
        case last
    }

    var base: Base
    var offset = 0
}

/// A range of lines such as `5`, `2,8`, `%` or `.,$`.
struct ExRange: Equatable {
    var start: ExAddress
    var end: ExAddress
}

/// A parsed command-line (`:`) command.
enum ExCommand: Equatable {
    case write(path: String?, quit: Bool, all: Bool)
    case quit(force: Bool, all: Bool)
    case edit(force: Bool)
    case gotoLine(ExAddress)
    case substitute(range: ExRange?, pattern: String, replacement: String, global: Bool, ignoreCase: Bool?)
    case delete(range: ExRange?)
    case yank(range: ExRange?)
    case set(String)
    case help
    case noop
    case error(String)
}

/// Parses the text typed after `:`, for example `%s/old/new/g` or `wq`.
func parseExCommand(_ input: String) -> ExCommand {
    var scanner = Substring(input)
    scanner = scanner.drop(while: { $0 == ":" || $0 == " " || $0 == "\t" })
    if scanner.isEmpty { return .noop }

    let range = parseRange(&scanner)
    scanner = scanner.drop(while: { $0 == " " || $0 == "\t" })

    // A bare address such as ":12" or ":$" jumps to that line.
    if scanner.isEmpty {
        guard let range else { return .noop }
        return .gotoLine(range.end)
    }

    let name = String(scanner.prefix(while: { $0.isLetter }))
    guard !name.isEmpty else {
        return .error("E492: Not an editor command: \(scanner)")
    }
    scanner = scanner.dropFirst(name.count)

    // For :s the character after the name is the pattern delimiter (it may be "!"), not a force flag.
    if name == "s" || name == "substitute" {
        return parseSubstitute(range: range, argument: String(scanner))
    }

    var force = false
    if scanner.first == "!" {
        force = true
        scanner = scanner.dropFirst()
    }
    let argument = scanner.trimmingCharacters(in: .whitespaces)

    switch name {
    case "w", "write", "up", "update":
        return .write(path: argument.isEmpty ? nil : argument, quit: false, all: false)
    case "wa", "wall":
        return .write(path: nil, quit: false, all: true)
    case "wq", "x", "xit", "exit":
        return .write(path: argument.isEmpty ? nil : argument, quit: true, all: false)
    case "wqa", "wqall", "xa", "xall":
        return .write(path: nil, quit: true, all: true)
    case "q", "quit", "clo", "close":
        return .quit(force: force, all: false)
    case "qa", "qall", "quita", "quitall":
        return .quit(force: force, all: true)
    case "e", "edit", "o", "open":
        return .edit(force: force)
    case "d", "delete":
        return .delete(range: range)
    case "y", "yank":
        return .yank(range: range)
    case "set", "se":
        return .set(argument)
    case "h", "help":
        return .help
    case "noh", "nohl", "nohlsearch":
        return .noop
    default:
        return .error("E492: Not an editor command: \(name)")
    }
}

// MARK: - Ranges

private func parseRange(_ scanner: inout Substring) -> ExRange? {
    if scanner.first == "%" {
        scanner = scanner.dropFirst()
        return ExRange(start: ExAddress(base: .line(1)), end: ExAddress(base: .last))
    }
    guard let first = parseAddress(&scanner) else { return nil }
    var second = first
    if scanner.first == "," || scanner.first == ";" {
        scanner = scanner.dropFirst()
        second = parseAddress(&scanner) ?? ExAddress(base: .current)
    }
    return ExRange(start: first, end: second)
}

/// Parses `12`, `.`, `$`, optionally followed by offsets like `+3` or `-`.
private func parseAddress(_ scanner: inout Substring) -> ExAddress? {
    var base: ExAddress.Base?
    if let c = scanner.first {
        if c.isASCII && c.isNumber {
            let digits = scanner.prefix(while: { $0.isASCII && $0.isNumber })
            base = .line(Int(digits) ?? Int.max)
            scanner = scanner.dropFirst(digits.count)
        } else if c == "." {
            base = .current
            scanner = scanner.dropFirst()
        } else if c == "$" {
            base = .last
            scanner = scanner.dropFirst()
        }
    }

    var offset = 0
    var sawOffset = false
    while let sign = scanner.first, sign == "+" || sign == "-" {
        scanner = scanner.dropFirst()
        let digits = scanner.prefix(while: { $0.isASCII && $0.isNumber })
        scanner = scanner.dropFirst(digits.count)
        let amount = digits.isEmpty ? 1 : (Int(digits) ?? 0)
        offset += sign == "+" ? amount : -amount
        sawOffset = true
    }

    if base == nil && !sawOffset { return nil }
    return ExAddress(base: base ?? .current, offset: offset)
}

// MARK: - Substitute

/// Parses the part after `:s`, e.g. `/old/new/gi`. Any non-alphanumeric character can be the delimiter.
private func parseSubstitute(range: ExRange?, argument: String) -> ExCommand {
    let usage = "Usage: :s/pattern/replacement/[flags]"
    guard let delimiter = argument.first,
          !delimiter.isLetter, !delimiter.isNumber,
          delimiter != " ", delimiter != "\\", delimiter != "\"", delimiter != "|" else {
        return .error(usage)
    }

    let chars = Array(argument.dropFirst())
    var parts: [String] = []
    var current = ""
    var i = 0
    while i < chars.count && parts.count < 2 {
        let c = chars[i]
        if c == "\\", i + 1 < chars.count {
            // "\/" is a literal delimiter; other escapes (\1, \., ...) are kept for later.
            let next = chars[i + 1]
            if next == delimiter {
                current.append(next)
            } else {
                current.append(c)
                current.append(next)
            }
            i += 2
        } else if c == delimiter {
            parts.append(current)
            current = ""
            i += 1
        } else {
            current.append(c)
            i += 1
        }
    }
    if parts.count < 2 { parts.append(current) }
    while parts.count < 2 { parts.append("") }

    let flags = i < chars.count ? String(chars[i...]) : ""
    var ignoreCase: Bool?
    if flags.contains("i") { ignoreCase = true }
    if flags.contains("I") { ignoreCase = false }

    return .substitute(range: range, pattern: parts[0], replacement: parts[1],
                       global: flags.contains("g"), ignoreCase: ignoreCase)
}

/// Converts a Vim replacement string (`&`, `\1`, `\n`, ...) to an NSRegularExpression template.
func regexTemplate(fromVimReplacement replacement: String) -> String {
    var result = ""
    var iterator = replacement.makeIterator()
    while let c = iterator.next() {
        switch c {
        case "\\":
            guard let next = iterator.next() else {
                result += "\\\\"
                break
            }
            if next.isASCII, let digit = next.wholeNumberValue {
                result += "$\(digit)"
            } else if next == "n" || next == "r" {
                result += "\n"
            } else if next == "t" {
                result += "\t"
            } else {
                result += NSRegularExpression.escapedTemplate(for: String(next))
            }
        case "&":
            result += "$0"
        default:
            result += NSRegularExpression.escapedTemplate(for: String(c))
        }
    }
    return result
}

// MARK: - Searching

/// Compiles a search pattern. An invalid regular expression is searched for as plain text instead.
func makeSearchRegex(_ pattern: String, ignoreCase: Bool) -> NSRegularExpression? {
    var options: NSRegularExpression.Options = [.anchorsMatchLines]
    if ignoreCase { options.insert(.caseInsensitive) }
    if let regex = try? NSRegularExpression(pattern: pattern, options: options) {
        return regex
    }
    return try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: pattern), options: options)
}
