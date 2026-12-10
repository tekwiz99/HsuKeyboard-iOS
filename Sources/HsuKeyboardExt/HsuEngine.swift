import Foundation

/// 許氏鍵盤 code -> candidates lookup, generated from libchewing data.
final class HsuEngine {
    private let phraseLanguageModel = HsuPhraseLanguageModel()
    private var table: [String: [String]] = [:]
    private var prefixes: Set<String> = []
    private var followingCharacters: [String: Set<Character>] = [:]
    private var phraseEntries: [(code: String, candidates: [String])] = []
    private var phraseCandidatesByPrefix: [String: [String]] = [:]
    private var toneFreeTable: [String: [String]] = [:]
    private var toneFreePrefixes: Set<String> = []
    private var toneFreeFollowingCharacters: [String: Set<Character>] = [:]
    private var toneFreePhraseEntries: [(code: String, candidates: [String])] = []
    private var toneFreeSyllableCandidates: [String: [String]] = [:]
    private var toneFreeSyllablePrefixes: Set<String> = []
    private var toneFreeSyllableSurfaceCandidates: [String: [String]] = [:]
    private var toneFreeSyllableSurfacePrefixes: Set<String> = []
    private var toneFreeCandidateOccurrences: [String: [String: Int]] = [:]
    private var hasBuiltToneFreeIndex = false
    /// Small, explicit additions for phrases that are useful on a Taiwanese
    /// phone but absent from the source dictionary. They are suggestions only
    /// and never replace a precise Hsu lookup.
    private let mobilePhraseAdditions: [String: [String]] = [
        "台灣": ["台灣大道"],
        "臺灣": ["臺灣大道"],
    ]
    /// Supplemental phrases indexed by the mobile no-tone surface. This lets
    /// a user type a complete stream without first committing its prefix.
    private let mobileToneFreePhraseAdditions: [String: [String]] = [
        "tidxmdydw": ["台灣大道"],
        "jenjen": ["斤斤"],
    ]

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
        for entry in phraseEntries {
            for candidate in entry.candidates where candidate.count > 1 {
                let characters = Array(candidate)
                for end in 1..<characters.count {
                    let prefix = String(characters[..<end])
                    phraseCandidatesByPrefix[prefix, default: []].append(candidate)
                }
            }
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

    /// Building every no-tone collision bucket at cold start is expensive in
    /// an input extension.  The regular Hsu keyboard must be ready first;
    /// this secondary index is built only after the user actually types in
    /// 免調 mode.
    private func buildToneFreeIndexIfNeeded() {
        guard !hasBuiltToneFreeIndex else { return }
        hasBuiltToneFreeIndex = true

        toneFreePhraseEntries = phraseEntries.map { entry in
            (toneFreeCode(for: entry.code), entry.candidates)
        }.sorted {
            $0.code.count == $1.code.count
                ? $0.code < $1.code
                : $0.code.count < $1.code.count
        }
        var candidateSets: [String: Set<String>] = [:]
        var syllableCandidateSets: [String: Set<String>] = [:]
        var surfaceCandidateSets: [String: Set<String>] = [:]

        // JSON dictionaries do not promise iteration order. A stable order is
        // important here because the first candidates are the ones visible on
        // a phone and passed to the small reranker.
        for code in table.keys.sorted() {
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
                if candidateSets[toneFree, default: []].insert(candidate).inserted {
                    toneFreeTable[toneFree, default: []].append(candidate)
                }
            }

            if isSingleSyllableCode(code) {
                for candidate in table[code] ?? [] where candidate.count == 1 {
                    if syllableCandidateSets[toneFree, default: []].insert(candidate).inserted {
                        toneFreeSyllableCandidates[toneFree, default: []].append(candidate)
                    }
                }
                var syllablePrefix = ""
                for character in toneFree {
                    syllablePrefix.append(character)
                    toneFreeSyllablePrefixes.insert(syllablePrefix)
                }

                // A sound may arrive without its final tone, or with the
                // familiar legacy tone still present. Both surfaces map to
                // the same syllable candidates, which lets the decoder choose
                // boundaries instead of guessing per key.
                for surface in Set([toneFree, canonicalCode(for: code)]) {
                    for candidate in table[code] ?? [] where candidate.count == 1 {
                        if surfaceCandidateSets[surface, default: []].insert(candidate).inserted {
                            toneFreeSyllableSurfaceCandidates[surface, default: []].append(candidate)
                        }
                    }
                    var surfacePrefix = ""
                    for character in surface {
                        surfacePrefix.append(character)
                        toneFreeSyllableSurfacePrefixes.insert(surfacePrefix)
                    }
                }
            }
        }

        // Favour a character that occurs in more than one tone bucket, while
        // keeping every one-character candidate ahead of phrases. Thus `jew`
        // keeps 較 near 教 without filling the first page with unlikely words.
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
            toneFreeTable[code] = characters + phrases
        }
    }

    /// Build the optional mobile index while the keyboard is becoming visible,
    /// rather than making the first 免調 keystroke pay the whole cost.
    func prepareToneFreeIndex() {
        buildToneFreeIndexIfNeeded()
    }

    func prepareToneFreePhraseLanguageModel() {
        phraseLanguageModel.prepare()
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
        buildToneFreeIndexIfNeeded()
        var results: [String] = []
        for surface in toneFreeSurfaces(for: code) {
            for candidate in table[canonicalCode(for: surface)] ?? [] where !results.contains(candidate) {
                results.append(candidate)
            }
            for candidate in toneFreeTable[surface] ?? [] where !results.contains(candidate) {
                results.append(candidate)
            }
        }
        return results
    }

    func hasToneFreePrefix(for code: String) -> Bool {
        buildToneFreeIndexIfNeeded()
        return toneFreeSurfaces(for: code).contains { surface in
            toneFreePrefixes.contains(surface) || canSegmentToneFreeSurfacePrefix(surface)
        }
    }

    func nextToneFreeCharacters(for code: String) -> Set<Character> {
        guard !code.isEmpty else { return [] }
        buildToneFreeIndexIfNeeded()
        var next: Set<Character> = []
        for surface in toneFreeSurfaces(for: code) {
            next.formUnion(toneFreeFollowingCharacters[surface] ?? [])
            for character in "abcdefghijklmnopqrstuvwxyz" where hasToneFreePrefix(for: surface + String(character)) {
                next.insert(character)
            }
        }
        return next
    }

    func toneFreePhraseCandidates(startingWith code: String, limit: Int = 240) -> [String] {
        buildToneFreeIndexIfNeeded()
        var results: [String] = []
        var seen: Set<String> = []
        for surface in toneFreeSurfaces(for: code) {
            for entry in toneFreePhraseEntries where entry.code.count > surface.count && entry.code.hasPrefix(surface) {
                for candidate in entry.candidates where candidate.count > 1 && seen.insert(candidate).inserted {
                    results.append(candidate)
                    if results.count == limit { return results }
                }
            }
        }
        return results
    }

    /// Builds small phrase candidates from all valid tone-free syllable
    /// segmentations. This covers natural mobile input such as `ewli` → 要來
    /// even when the full phrase is absent from the static dictionary.
    func toneFreeComposedCandidates(for code: String, limit: Int = 60) -> [String] {
        buildToneFreeIndexIfNeeded()
        var results: [String] = []
        var seen: Set<String> = []
        for surface in toneFreeSurfaces(for: code) {
            for candidate in toneFreeComposedCandidates(forSurface: surface, limit: limit)
                where seen.insert(candidate).inserted {
                results.append(candidate)
                if results.count == limit { return results }
            }
        }
        return results
    }

    private func toneFreeComposedCandidates(forSurface surface: String, limit: Int) -> [String] {
        let characters = Array(surface)
        guard !characters.isEmpty else { return [] }

        var paths = Array(repeating: [String](), count: characters.count + 1)
        paths[0] = [""]
        for start in characters.indices where !paths[start].isEmpty {
            for end in (start + 1)...characters.count {
                let syllable = String(characters[start..<end])
                guard let choices = toneFreeSyllableSurfaceCandidates[syllable] else { continue }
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

    /// Returns real phrases that begin with the text already recognised from
    /// the current Hsu code. Longer anchors take priority, so a recognised
    /// 「台灣」 yields Taiwan phrases rather than unrelated 台/灣 homophones.
    func meaningfulPhraseCandidates(startingWith candidates: [String], limit: Int = 80) -> [String] {
        let anchors = candidates
            .filter { !$0.isEmpty }
            .sorted {
                $0.count == $1.count ? $0 < $1 : $0.count > $1.count
            }
        var results: [String] = []
        var seen: Set<String> = []
        for anchor in anchors {
            for phrase in mobilePhraseAdditions[anchor] ?? [] where seen.insert(phrase).inserted {
                results.append(phrase)
                if results.count == limit { return results }
            }
            for phrase in phraseCandidatesByPrefix[anchor] ?? [] where seen.insert(phrase).inserted {
                results.append(phrase)
                if results.count == limit { return results }
            }
        }
        return results
    }

    /// Curated mobile phrases matching a complete or still-growing 免調 code.
    /// Unlike character-composition fallback, these are explicit words with
    /// an assigned Hsu mobile surface and therefore cannot become gibberish.
    func mobileToneFreePhraseCandidates(startingWith code: String, limit: Int = 40) -> [String] {
        var results: [String] = []
        var seen: Set<String> = []
        for surface in toneFreeSurfaces(for: code) {
            for (phraseCode, phrases) in mobileToneFreePhraseAdditions where phraseCode.hasPrefix(surface) {
                for phrase in phrases where seen.insert(phrase).inserted {
                    results.append(phrase)
                    if results.count == limit { return results }
                }
            }
        }
        return results
    }

    func pretrainedToneFreePhraseCandidates(for code: String, limit: Int = 30) -> [String] {
        phraseLanguageModel.candidates(for: code, limit: limit)
    }

    /// Next-word ("下文") suggestions after a confirmed candidate. Both the
    /// committed code and text are needed so a phrase such as `jenjenjejew`
    /// can offer `計較` after the user confirms `斤斤`.
    func followingWords(after code: String, text: String, limit: Int = 6) -> [String] {
        phraseLanguageModel.followingTexts(
            for: toneFreeCode(for: code), after: text, limit: limit
        )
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

    /// In mobile 免調 mode a stream may either omit every tone or retain a
    /// familiar Hsu tone while omitting later ones.  `j`/`s`/`d`/`f` are also
    /// valid initials, so stripping them unconditionally would break genuine
    /// no-tone input.  Look up both interpretations and preserve their order.
    private func toneFreeSurfaces(for code: String) -> [String] {
        let raw = canonicalToneFreeCode(for: code)
        let withLegacyTonesRemoved = toneFreeCode(for: raw)
        return raw == withLegacyTonesRemoved ? [raw] : [raw, withLegacyTonesRemoved]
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

    private func canSegmentToneFreeSurfacePrefix(_ code: String) -> Bool {
        let characters = Array(code)
        guard !characters.isEmpty else { return false }
        var reachable = Array(repeating: false, count: characters.count + 1)
        reachable[0] = true
        for start in characters.indices where reachable[start] {
            for end in (start + 1)...characters.count {
                let syllable = String(characters[start..<end])
                if toneFreeSyllableSurfaceCandidates[syllable] != nil {
                    reachable[end] = true
                }
            }
        }
        if reachable[characters.count] { return true }
        for start in characters.indices where reachable[start] {
            let partial = String(characters[start...])
            if toneFreeSyllableSurfacePrefixes.contains(partial) { return true }
        }
        return false
    }
}
