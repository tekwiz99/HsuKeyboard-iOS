import Foundation

/// 許氏鍵盤 code -> candidates lookup, generated from libchewing data.
final class HsuEngine {
    private var table: [String: [String]] = [:]
    private var prefixes: Set<String> = []
    private var followingCharacters: [String: Set<Character>] = [:]
    private var phraseEntries: [(code: String, candidates: [String])] = []

    init() {
        guard let url = Bundle.module.url(forResource: "hsu-dict", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data),
              let json = object as? [String: [String]] else {
            return
        }
        table = json
        phraseEntries = json.compactMap { code, candidates in
            guard candidates.contains(where: { $0.count > 1 }) else { return nil }
            return (code, candidates)
        }.sorted {
            $0.code.count == $1.code.count
                ? $0.code < $1.code
                : $0.code.count < $1.code.count
        }
        for code in table.keys {
            var prefix = ""
            for character in code {
                if !prefix.isEmpty {
                    followingCharacters[prefix, default: []].insert(character)
                }
                prefix.append(character)
                prefixes.insert(prefix)
            }
        }
    }

    func candidates(for code: String) -> [String] {
        table[canonicalCode(for: code)] ?? []
    }

    func hasPrefix(for code: String) -> Bool {
        prefixes.contains(canonicalCode(for: code))
    }

    func nextCharacters(for code: String) -> Set<Character> {
        followingCharacters[canonicalCode(for: code)] ?? []
    }

    /// Suggest multi-character words whose stored Hsu code begins with a
    /// completed first syllable.  This makes a single sound useful as a
    /// mobile-friendly phrase shortcut.
    func phraseCandidates(startingWith code: String, limit: Int = 240) -> [String] {
        let canonical = canonicalCode(for: code)
        var results: [String] = []
        var seen: Set<String> = []
        for entry in phraseEntries where entry.code.count > canonical.count && entry.code.hasPrefix(canonical) {
            for candidate in entry.candidates where candidate.count > 1 && seen.insert(candidate).inserted {
                results.append(candidate)
                if results.count == limit { return results }
            }
        }
        return results
    }

    /// The generated source table contains the ㄇㄜ series under `my`, while
    /// the Hsu layout uses `mg` (`g` becomes ㄜ after an initial).  Normalize
    /// that legacy table spelling at the lookup boundary so typing remains
    /// faithful to the physical layout.
    private func canonicalCode(for code: String) -> String {
        guard code.hasPrefix("mg") else { return code }
        return "my" + String(code.dropFirst(2))
    }
}
