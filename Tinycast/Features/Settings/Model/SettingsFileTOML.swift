import Foundation

enum SettingsFileTOML {
    static func parse(_ data: Data) throws(SettingsFileIssue) -> SettingsFileJSON {
        guard let source = String(data: data, encoding: .utf8) else { throw .invalidTOML(1) }
        var parser = Parser(source)
        return try parser.parse()
    }

    private final class Table {
        enum Field {
            case value(SettingsFileJSON)
            case table(Table)
            case tableArray([Table])

            var json: SettingsFileJSON {
                switch self {
                case .value(let value): value
                case .table(let table): table.json
                case .tableArray(let tables): .array(tables.map(\.json))
                }
            }
        }

        var fields: [String: Field] = [:]
        var declared = false

        var json: SettingsFileJSON {
            .object(fields.keys.sorted().compactMap { key in
                fields[key].map { .init(key: key, value: $0.json) }
            })
        }

        func child(_ key: String, line: Int) throws(SettingsFileIssue) -> Table {
            switch fields[key] {
            case .table(let table):
                return table
            case .tableArray(let tables):
                guard let table = tables.last else { throw .invalidTOML(line) }
                return table
            case nil:
                let table = Table()
                fields[key] = .table(table)
                return table
            case .value:
                throw .invalidTOML(line)
            }
        }
    }

    private struct Parser {
        private let input: [Unicode.Scalar]
        private var position = 0
        private var line = 1

        init(_ text: String) {
            input = Array(text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars)
        }

        private var next: Unicode.Scalar? { position < input.count ? input[position] : nil }
        private var error: SettingsFileIssue { .invalidTOML(line) }

        mutating func parse() throws(SettingsFileIssue) -> SettingsFileJSON {
            let root = Table()
            var current = root
            skipLayout()
            while next != nil {
                if take("[") {
                    let isArray = take("[")
                    let path = try keyPath()
                    try expect("]")
                    if isArray { try expect("]") }
                    current = try header(path, under: root, isArray: isArray)
                } else {
                    try assignment(in: current, depth: 0)
                }
                skipSpace()
                skipComment()
                if next != nil { try expect("\n") }
                skipLayout()
            }
            return root.json
        }

        private func header(
            _ path: [String], under root: Table, isArray: Bool
        ) throws(SettingsFileIssue) -> Table {
            let (parent, key) = try destination(path, under: root)
            if isArray {
                let table = Table()
                switch parent.fields[key] {
                case .tableArray(let tables): parent.fields[key] = .tableArray(tables + [table])
                case nil: parent.fields[key] = .tableArray([table])
                default: throw error
                }
                return table
            }
            if case .tableArray? = parent.fields[key] { throw error }
            let table = try parent.child(key, line: line)
            guard !table.declared else { throw error }
            table.declared = true
            return table
        }

        private func destination(
            _ path: [String], under root: Table
        ) throws(SettingsFileIssue) -> (Table, String) {
            guard let key = path.last else { throw error }
            var parent = root
            for component in path.dropLast() { parent = try parent.child(component, line: line) }
            return (parent, key)
        }

        private mutating func assignment(in table: Table, depth: Int) throws(SettingsFileIssue) {
            let path = try keyPath()
            try expect("=")
            skipSpace()
            let (parent, key) = try destination(path, under: table)
            guard parent.fields[key] == nil else { throw error }
            parent.fields[key] = .value(try value(depth: depth))
        }

        private mutating func keyPath() throws(SettingsFileIssue) -> [String] {
            var keys: [String] = []
            repeat {
                skipSpace()
                if let quote = next, quote == "\"" || quote == "'" {
                    keys.append(try string(quote))
                } else {
                    let key = token { scalar in
                        switch scalar.value {
                        case 45, 48...57, 65...90, 95, 97...122: true
                        default: false
                        }
                    }
                    guard !key.isEmpty else { throw error }
                    keys.append(key)
                }
                skipSpace()
                guard keys.count <= 32 else { throw error }
            } while take(".")
            return keys
        }

        private mutating func value(depth: Int) throws(SettingsFileIssue) -> SettingsFileJSON {
            guard depth < 32, let next else { throw error }
            switch next {
            case "\"", "'":
                return .string(try string(next))
            case "[":
                return .array(try array(depth: depth + 1))
            case "{":
                return try inlineValue(depth: depth + 1)
            default:
                let literal = token { !" \t\n#,]}".unicodeScalars.contains($0) }
                if literal == "true" { return .bool(true) }
                if literal == "false" { return .bool(false) }
                guard let number = Self.number(literal) else { throw error }
                return .number(number)
            }
        }

        private static func number(_ literal: String) -> Double? {
            let decimal = #/[+-]?(0|[1-9](_?[0-9])*)(\.[0-9](_?[0-9])*)?([eE][+-]?[0-9](_?[0-9])*)?/#
            guard literal.wholeMatch(of: decimal) != nil else { return nil }
            let number = Double(literal.replacingOccurrences(of: "_", with: ""))
            return number.flatMap { $0.isFinite ? $0 : nil }
        }

        private mutating func array(depth: Int) throws(SettingsFileIssue) -> [SettingsFileJSON] {
            try expect("[")
            skipLayout()
            var items: [SettingsFileJSON] = []
            while !take("]") {
                items.append(try value(depth: depth))
                skipLayout()
                if take("]") { break }
                try expect(",")
                skipLayout()
            }
            return items
        }

        private mutating func inlineValue(depth: Int) throws(SettingsFileIssue) -> SettingsFileJSON {
            try expect("{")
            skipSpace()
            let table = Table()
            if take("}") { return table.json }
            let startLine = line
            repeat {
                try assignment(in: table, depth: depth)
                skipSpace()
            } while take(",")
            guard line == startLine else { throw error }
            try expect("}")
            if table.fields.count == 1, case .value(.bool(true))? = table.fields["unset"] { return .null }
            return table.json
        }

        private mutating func string(_ quote: Unicode.Scalar) throws(SettingsFileIssue) -> String {
            try expect(quote)
            var result = String.UnicodeScalarView()
            while let scalar = next, scalar != quote {
                guard scalar == "\t" || (scalar.value >= 32 && scalar.value != 127) else { throw error }
                position += 1
                result.append(scalar == "\\" && quote == "\"" ? try escape() : scalar)
            }
            try expect(quote)
            return String(result)
        }

        private mutating func escape() throws(SettingsFileIssue) -> Unicode.Scalar {
            guard let next else { throw error }
            position += 1
            switch next {
            case "\"", "\\": return next
            case "b": return "\u{08}"
            case "t": return "\t"
            case "n": return "\n"
            case "f": return "\u{0c}"
            case "r": return "\r"
            case "u": return try unicodeEscape(length: 4)
            case "U": return try unicodeEscape(length: 8)
            default: throw error
            }
        }

        private mutating func unicodeEscape(length: Int) throws(SettingsFileIssue) -> Unicode.Scalar {
            guard position + length <= input.count else { throw error }
            let end = position + length
            let digits = String(String.UnicodeScalarView(input[position..<end]))
            guard digits.utf8.allSatisfy({
                (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
            }), let value = UInt32(digits, radix: 16), let scalar = Unicode.Scalar(value) else {
                throw error
            }
            position = end
            return scalar
        }

        private mutating func token(where matches: (Unicode.Scalar) -> Bool) -> String {
            let start = position
            while let next, matches(next) { position += 1 }
            return String(String.UnicodeScalarView(input[start..<position]))
        }

        private mutating func skipSpace() {
            while next == " " || next == "\t" { position += 1 }
        }

        private mutating func skipComment() {
            if take("#") {
                while let next, next != "\n" { position += 1 }
            }
        }

        private mutating func skipLayout() {
            repeat {
                skipSpace()
                skipComment()
            } while take("\n")
        }

        private mutating func take(_ scalar: Unicode.Scalar) -> Bool {
            guard next == scalar else { return false }
            position += 1
            if scalar == "\n" { line += 1 }
            return true
        }

        private mutating func expect(_ scalar: Unicode.Scalar) throws(SettingsFileIssue) {
            guard take(scalar) else { throw error }
        }
    }
}
