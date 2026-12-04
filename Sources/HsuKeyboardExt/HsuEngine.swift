import Foundation

/// 許氏鍵盤 code -> candidates lookup, generated from libchewing data.
final class HsuEngine {
    private var table: [String: [String]] = [:]
    private var prefixes: Set<String> = []
    private var followingCharacters: [String: Set<Character>] = [:]
    private var phraseEntries: [(code: String, candidates: [String])] = []
    private var toneFreeTable: [String: [String]] = [:]
    private var toneFreePrefixes: Set<String> = []
    private var toneFreeFollowingCharacters: [String: Set<Character>] = [:]
    private var toneFreePhraseEntries: [(code: String, candidates: [String])] = []
    private var toneFreeSyllableCandidates: [String: [String]] = [:]
    private var toneFreeSyllablePrefixes: Set<String> = []
    private var toneFreeCandidateOccurrences: [String: [String: Int]] = [:]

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
        toneFreePhraseEntries = phraseEntries.map { entry in
            (toneFreeCode(for: entry.code), entry.candidates)
        }.sorted {
            $0.code.count == $1.code.count
                ? $0.code < $1.code
                : $0.code.count < $1.code.count
        }
        // JSON dictionaries do not promise iteration order. A stable order is
        // important here because the first candidates are the ones visible on
        // a phone and passed to the small reranker.
        for code in table.keys.sorted() {
            var prefix = ""
            for character in code {
                if !prefix.isEmpty {
                    followingCharacters[prefix, default: []].insert(character)
                }
                prefix.append(character)
                prefixes.insert(prefix)
            }

            let toneFree = toneFreeCode(for: code)
            var toneFreePrefix = ""
            for character in toneFree {
                if !toneFreePrefix.isEmpty {
                    toneFreeFollowingCharacters[toneFreePrefix, default: []].insert(character)
                }
                toneFreePrefix.append(character)
                toneFreePrefixes.insert(toneFreePrefix)
            }
            for candidate in table[code] ?? [] {
                toneFreeCandidateOccurrences[toneFree, default: [:]][candidate, default: 0] += 1
                if !(toneFreeTable[toneFree] ?? []).contains(candidate) {
                    toneFreeTable[toneFree, default: []].append(candidate)
                }
            }

            if isSingleSyllableCode(code) {
                for candidate in table[code] ?? [] where candidate.count == 1
                    && !(toneFreeSyllableCandidates[toneFree] ?? []).contains(candidate) {
                    toneFreeSyllableCandidates[toneFree, default: []].append(candidate)
                }
                var syllablePrefix = ""
                for character in toneFree {
                    syllablePrefix.append(character)
                    toneFreeSyllablePrefixes.insert(syllablePrefix)
                }
            }

        // Favour a character that occurs in more than one tone bucket, while
        // reserving a few first-page places for exact multi-syllable words.
        // Thus `jew` exposes both 較 and 祇要 instead of making the user page
        // through every homophone or every phrase first.
        for code in toneFreeTable.keys {
            let original = toneFreeTable[code] ?? []
            let positions = Dictionary(uniqueKeysWithValues: original.enumerated().map { ($0.element, $0.offset) })
            let occurrences = toneFreeCandidateOccurrences[code] ?? [:]
            let sorted = original.sorted { lhs, rhs in
                let leftIsCharacter = lhs.count == 1
                let rightIsCharacter = rhs.count == 1
                if leftIsCharacter != rightIsCharacter { return leftIsCharacter }
                let leftCount = occurrences[lhs, default: 0]
                let rightCount = occurrences[rhs, default: 0]
                if leftCount != rightCount { return leftCount > rightCount }
                return positions[lhs, default: .max] < positions[rhs, default: .max]
            }
            let characters = sorted.filter { $0.count == 1 }
            let phrases = sorted.filter { $0.count > 1 }
            let featuredCharacterCount = 6
            let featuredPhraseCount = 3
            toneFreeTable[code] = Array(characters.prefix(featuredCharacterCount))
                + Array(phrases.prefix(featuredPhraseCount))
                + Array(characters.dropFirst(featuredCharacterCount))
                + Array(phrases.dropFirst(featuredPhraseCount))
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

    /// Candidates for a Hsu key stream with its tone keys omitted.  The
    /// original code remains the source of truth; this is only an additional
    /// index for mobile continuous typing.
    func toneFreeCandidates(for code: String) -> [String] {
        toneFreeTable[canonicalToneFreeCode(for: code)] ?? []
    }

    func hasToneFreePrefix(for code: String) -> Bool {
        let canonical = canonicalToneFreeCode(for: code)
        return toneFreePrefixes.contains(canonical) || canSegmentToneFreePrefix(canonical)
    }

    func nextToneFreeCharacters(for code: String) -> Set<Character> {
        let canonical = canonicalToneFreeCode(for: code)
        var next = toneFreeFollowingCharacters[canonical] ?? []
        for character in "abcdefghijklmnopqrstuvwxyz" where hasToneFreePrefix(for: canonical + String(character)) {
            next.insert(character)
        }
        return next
    }

    func toneFreePhraseCandidates(startingWith code: String, limit: Int = 240) -> [String] {
        let canonical = canonicalToneFreeCode(for: code)
        var results: [String] = []
        var seen: Set<String> = []
        for entry in toneFreePhraseEntries where entry.code.count > canonical.count && entry.code.hasPrefix(canonical) {
            for candidate in entry.candidates where candidate.count > 1 && seen.insert(candidate).inserted {
                results.append(candidate)
                if results.count == limit { return results }
            }
        }
        return results
    }

    /// Builds small phrase candidates from all valid tone-free syllable
    /// segmentations. This covers natural mobile input such as `ewli` → 要來
    /// even when the full phrase is absent from the static dictionary.
    func toneFreeComposedCandidates(for code: String, limit: Int = 60) -> [String] {
        let canonical = canonicalToneFreeCode(for: code)
        let characters = Array(canonical)
        guard !characters.isEmpty else { return [] }

        var paths = Array(repeating: [String](), count: characters.count + 1)
        paths[0] = [""]
        for start in characters.indices where !paths[start].isEmpty {
            for end in (start + 1)...characters.count {
                let syllable = String(characters[start..<end])
                guard let choices = toneFreeSyllableCandidates[syllable] else { continue }
                var seen = Set(paths[end])
                for prefix in paths[start].prefix(24) {
                    for choice in choices.prefix(12) {
                        let phrase = prefix + choice
                        if seen.insert(phrase).inserted {
                            paths[end].append(phrase)
                            if paths[end].count == limit { break }
                        }
                    }
                    if paths[end].count == limit { break }
                }
            }
        }
        return paths[characters.count]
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

    private func canonicalToneFreeCode(for code: String) -> String {
        guard code.hasPrefix("mg") else { return code }
        return "my" + String(code.dropFirst(2))
    }

    /// `s`, `d`, `f`, and `j` are consonant initials at the beginning of a
    /// syllable, but tone markers after at least one sound-shape key. The
    /// dictionary already encodes those boundaries, so stripping only the
    /// latter gives a deterministic tone-free index without guessing at input.
    private func toneFreeCode(for code: String) -> String {
        let toneKeys: Set<Character> = ["s", "d", "f", "j"]
        var atSyllableStart = true
        var result = ""
        for character in code {
            if character == "_" {
                atSyllableStart = true
            } else if !atSyllableStart && toneKeys.contains(character) {
                atSyllableStart = true
            } else {
                result.append(character)
                atSyllableStart = false
            }
        }
        return result
    }

    private func isSingleSyllableCode(_ code: String) -> Bool {
        let toneKeys: Set<Character> = ["s", "d", "f", "j"]
        var atSyllableStart = true
        var finished = false
        for character in code {
            if character == "_" || (!atSyllableStart && toneKeys.contains(character)) {
                guard !finished else { return false }
                finished = true
                atSyllableStart = true
            } else {
                guard !finished else { return false }
                atSyllableStart = false
            }
        }
        return finished && atSyllableStart
    }

    private func canSegmentToneFreePrefix(_ code: String) -> Bool {
        let characters = Array(code)
        guard !characters.isEmpty else { return false }
        var reachable = Array(repeating: false, count: characters.count + 1)
        reachable[0] = true
        for start in characters.indices where reachable[start] {
            for end in (start + 1)...characters.count {
                let syllable = String(characters[start..<end])
                if toneFreeSyllableCandidates[syllable] != nil {
                    reachable[end] = true
                }
            }
        }
        if reachable[characters.count] { return true }
        for start in characters.indices where reachable[start] {
            let partial = String(characters[start...])
            if toneFreeSyllablePrefixes.contains(partial) { return true }
        }
        return false
    }
}
