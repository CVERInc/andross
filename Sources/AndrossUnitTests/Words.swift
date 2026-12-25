import Foundation

/// One name per thing (docs/SPEC-apps-first.md). Words that belong to how
/// andross is built must not reach the people using it.
///
/// Every string in the app that reads like a sentence is checked, not a list of
/// known call sites: a list only ever covers the strings somebody remembered.
enum Words {
    static let banned = [
        "avd", "avds", "adb", "api level", "sdk", "jre", "sdkmanager", "avdmanager",
        "emulator", "emulators", "virtual device", "virtual devices",
        "system image", "system images", "device", "devices", "engine",
        "identity", "identities", "sandbox", "sandboxes", "owner",
        "purge", "purging", "aosp", "headless", "homebrew", "brew", "java",
    ]

    /// Sentences that may keep a banned word, each with its reason. This list
    /// is meant to get shorter.
    static let allowed: [String: String] = [
        // Until andross installs Android by itself, these are things on the
        // person's Mac that it put there, and removing them has to name them.
        "Remove Android (installed with Homebrew)": "names what is removed",
        "Remove Java (installed with Homebrew)": "names what is removed",
        "Removing Java…": "names what is removed",
        "Installing Java…": "names what is installed",
        "Homebrew is needed to install the missing components — see brew.sh.": "the only way forward today",
        "Java": "names what is missing",
        "Homebrew": "names what is missing",
    ]

    /// Every string literal on a line, including those inside another one's
    /// `\(…)`: a default such as `\(name ?? "Owner")` is shown to people too.
    static func literals(in line: String) -> [String] {
        scan(line).map(\.text)
    }

    /// `inside` marks a literal found within another's `\(…)`. Such a one is
    /// part of a sentence wherever the line breaks fall.
    static func scan(_ line: String) -> [(text: String, inside: Bool)] {
        var found: [(text: String, inside: Bool)] = []
        let characters = Array(line)
        var index = 0

        /// Reads a literal whose opening quote is at `index - 1`.
        func literal(inside: Bool) {
            // #"…"# takes everything as written: `\(` in it is not a value.
            if index >= 2, characters[index - 2] == "#" {
                var text = ""
                while index < characters.count {
                    if characters[index] == "\"", index + 1 < characters.count, characters[index + 1] == "#" {
                        index += 2
                        break
                    }
                    text.append(characters[index])
                    index += 1
                }
                found.append((text.replacingOccurrences(of: "\\(", with: "\\ ("), inside))
                return
            }
            var text = ""
            while index < characters.count {
                let character = characters[index]
                if character == "\\", index + 1 < characters.count {
                    if characters[index + 1] == "(" {
                        text += "\\("
                        index += 2
                        var depth = 1
                        while index < characters.count, depth > 0 {
                            let inner = characters[index]
                            index += 1
                            if inner == "\"" { literal(inside: true); text += "…"; continue }
                            if inner == "(" { depth += 1 }
                            if inner == ")" { depth -= 1 }
                            text.append(inner)
                        }
                        continue
                    }
                    text.append(character)
                    text.append(characters[index + 1])
                    index += 2
                    continue
                }
                index += 1
                if character == "\"" { break }
                text.append(character)
            }
            found.append((text, inside))
        }

        while index < characters.count {
            let character = characters[index]
            index += 1
            if character == "\"" { literal(inside: false) }
        }
        return found
    }

    /// What a person would read: interpolations dropped, escapes unescaped.
    static func spoken(_ literal: String) -> String {
        var text = literal
        while let open = text.range(of: #"\("#) {
            var depth = 1
            var end = open.upperBound
            while end < text.endIndex, depth > 0 {
                if text[end] == "(" { depth += 1 }
                if text[end] == ")" { depth -= 1 }
                end = text.index(after: end)
            }
            text.replaceSubrange(open.lowerBound..<end, with: "…")
        }
        return text.replacingOccurrences(of: #"\n"#, with: " ").replacingOccurrences(of: #"\""#, with: "\"")
    }

    /// A line that puts its text on screen, whatever its length: a two-word
    /// label is not a sentence, and is still read.
    static func showsText(_ line: String) -> Bool {
        line.range(of: #"\b(Text|Label|Button|Toggle|Picker|TextField|SettingsCard|Island|Section)\(|\.help\(|\.accessibilityLabel\(|\b(title|name|caption|withTitle|action|reason): "|(messageText|informativeText|progressMessage) = "#,
                   options: .regularExpression) != nil
    }

    /// A sentence, as opposed to a command, a path or a key.
    static func isProse(_ text: String) -> Bool {
        let words = text.split(separator: " ").filter { $0.contains(where: \.isLetter) }
        guard words.count >= 3 else { return false }
        if text.range(of: #"[|;$=<>{}\[\]]|--|^\s*[a-z_.\-/]+ -"#, options: .regularExpression) != nil { return false }
        return true
    }

    static func bannedWords(in text: String) -> [String] {
        banned.filter { word in
            text.range(of: #"(?<![A-Za-z])"# + NSRegularExpression.escapedPattern(for: word) + #"(?![A-Za-z])"#,
                       options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// `file:line: [words] sentence` for every sentence that breaks the rule.
    static func violations(under root: URL) -> [String] {
        var found: [String] = []
        for folder in ["AndrossApp", "AndrossCore"] {
            let directory = root.appendingPathComponent(folder)
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
                .filter { $0.hasSuffix(".swift") }.sorted()
            for file in files {
                guard let source = try? String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8) else { continue }
                for (index, line) in source.components(separatedBy: "\n").enumerated() {
                    if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
                    for (literal, inside) in scan(line) {
                        let text = spoken(literal)
                        guard isProse(text) || showsText(line) || inside, allowed[literal] == nil else { continue }
                        let words = bannedWords(in: text)
                        if !words.isEmpty {
                            found.append("\(file):\(index + 1): [\(words.joined(separator: ", "))] \(text)")
                        }
                    }
                }
            }
        }
        return found
    }

    /// Sources/, found from this file's own place in it.
    static var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }
}
