import Foundation

/// Minimal ~/.ssh/config reader. ssh already applies a `Host` block whose name
/// matches what we connect to, but not one that only matches through its
/// `HostName` (e.g. `Host m2` / `HostName m2max-mbp`). This finds the `User`
/// from such blocks so tailnet machines pick up the right login.
enum SSHConfig {
    struct Match: Equatable {
        let user: String
        let alias: String
    }

    private struct Block {
        var patterns: [String]
        var hostName: String?
        var user: String?
    }

    /// Returns the configured user for a machine known by any of `names`
    /// (short name, MagicDNS name, Tailscale IPs). First match wins, as in ssh.
    static func user(for names: [String], configPath: String = NSString(string: "~/.ssh/config").expandingTildeInPath) -> Match? {
        guard let text = try? String(contentsOfFile: configPath, encoding: .utf8) else { return nil }
        let wanted = Set(names.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) })
        for block in parse(text) {
            guard let user = block.user else { continue }
            let exact = block.patterns.filter { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") }
            let aliasMatch = exact.contains { wanted.contains($0.lowercased()) }
            let hostNameMatch = block.hostName.map { wanted.contains($0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))) } ?? false
            if aliasMatch || hostNameMatch {
                return Match(user: user, alias: exact.first ?? block.patterns.first ?? "")
            }
        }
        return nil
    }

    private static func parse(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var current: Block?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            // "Key value", "Key=value" or "Key = value"
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            let value = unquote(parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " \t=")))
            switch key {
            case "host":
                if let c = current { blocks.append(c) }
                current = Block(patterns: value.split(separator: " ").map { unquote(String($0)) })
            case "match":
                if let c = current { blocks.append(c) }
                current = Block(patterns: [])  // conditions aren't evaluated; never matches
            case "hostname":
                if current?.hostName == nil { current?.hostName = value }
            case "user":
                if current?.user == nil { current?.user = value }
            default:
                break
            }
        }
        if let c = current { blocks.append(c) }
        return blocks
    }

    private static func unquote(_ s: String) -> String {
        s.count >= 2 && s.hasPrefix("\"") && s.hasSuffix("\"") ? String(s.dropFirst().dropLast()) : s
    }
}
