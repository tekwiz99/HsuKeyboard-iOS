import Foundation

/// 許氏鍵盤 code -> candidates lookup, generated from libchewing data.
///
/// The 650 KB dictionary and its derived prefix indices take several hundred
/// milliseconds to build on an older phone. Building them in `init` froze the
/// keyboard extension while it appeared, which felt like a delayed keyboard.
/// They are now parsed on a background queue and installed on the main queue;
/// lookups simply return nothing until then.
final class HsuEngine: @unchecked Sendable {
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
    private var toneFreeCandidatesCache: [String: [String]] = [:]
    private var nextToneFreeCharactersCache: [String: Set<Character>] = [:]
    private var phraseCandidatesCache: [String: [String]] = [:]
    private var hasBuiltToneFreeIndex = false
    private(set) var isLoaded = false
    private var hasStartedLoading = false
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

    private struct BaseData: Sendable {
        var table: [String: [String]]
        var phraseEntries: [(code: String, candidates: [String])]
        var phraseCandidatesByPrefix: [String: [String]]
        var followingCharacters: [String: Set<Character>]
        var prefixes: Set<String>
        var toneFree: ToneFreeIndex
    }

    /// Every structure the 免調 (tone-free) decoder needs. Built in the
    /// background so the first 免調 keystroke never pays for it.
    private struct ToneFreeIndex: Sendable {
        var table: [String: [String]] = [:]
        var prefixes: Set<String> = []
        var followingCharacters: [String: Set<Character>] = [:]
        var phraseEntries: [(code: String, candidates: [String])] = []
        var syllableCandidates: [String: [String]] = [:]
        var syllablePrefixes: Set<String> = []
        var syllableSurfaceCandidates: [String: [String]] = [:]
        var syllableSurfacePrefixes: Set<String> = []
    }

    /// Parses and indexes the dictionary. Runs off the main thread.
    private static func buildBaseData() -> BaseData? {
        guard let url = Bundle.module.url(forResource: "hsu-dict", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data),
              let json = object as? [String: [String]] else {
            return nil
        }
        var base = BaseData(
            table: json,
            phraseEntries: [],
            phraseCandidatesByPrefix: [:],
            followingCharacters: [:],
            prefixes: [],
            toneFree: ToneFreeIndex()
        )
        base.phraseEntries = json.compactMap { code, candidates in
            guard candidates.contains(where: { $0.count > 1 }) else { return nil }
            return (code, candidates)
        }.sorted {
            $0.code.count == $1.code.count
                ? $0.code < $1.code
                : $0.code.count < $1.code.count
        }
        for entry in base.phraseEntries {
            for candidate in entry.candidates where candidate.count > 1 {
                let characters = Array(candidate)
                for end in 1..<characters.count {
                    let prefix = String(characters[..<end])
                    base.phraseCandidatesByPrefix[prefix, default: []].append(candidate)
                }
            }
        }
        for code in base.table.keys {
            var prefix = ""
            for character in code {
                if !prefix.isEmpty {
                    base.followingCharacters[prefix, default: []].insert(character)
                }
                prefix.append(character)
                base.prefixes.insert(prefix)
            }
        }
        base.toneFree = buildToneFreeIndex(table: base.table, phraseEntries: base.phraseEntries)
        return base
    }

    /// Starts the background load once. `onLoaded` runs on the main actor
    /// after the tables are installed.
    @MainActor
    func load(onLoaded: @escaping @MainActor @Sendable () -> Void) {
        guard !hasStartedLoading, !isLoaded else {
            if isLoaded { onLoaded() }
            return
        }
        hasStartedLoading = true
        Task { [weak self] in
            let base = await Task.detached(priority: .userInitiated) {
                HsuEngine.buildBaseData()
            }.value
            guard let self else { return }
            if let base {
                self.table = base.table
                self.phraseEntries = base.phraseEntries
                self.phraseCandidatesByPrefix = base.phraseCandidatesByPrefix
                self.followingCharacters = base.followingCharacters
                self.prefixes = base.prefixes
                self.installToneFreeIndex(base.toneFree)
            }
            // Even a failed load must stop trapping keys in `composing`.
            self.isLoaded = true
            self.hasStartedLoading = false
            onLoaded()
        }
    }

    /// Building every no-tone collision bucket is expensive, so it happens in
    /// the background together with the dictionary and is installed before the
    /// keyboard accepts keys. This fallback covers a lookup that arrives
    /// before the background install.
    private func buildToneFreeIndexIfNeeded() {
        guard !hasBuiltToneFreeIndex else { return }
        installToneFreeIndex(Self.buildToneFreeIndex(table: table, phraseEntries: phraseEntries))
    }

    private func installToneFreeIndex(_ index: ToneFreeIndex) {
        toneFreeTable = index.table
        toneFreePrefixes = index.prefixes
        toneFreeFollowingCharacters = index.followingCharacters
        toneFreePhraseEntries = index.phraseEntries
        toneFreeSyllableCandidates = index.syllableCandidates
        toneFreeSyllablePrefixes = index.syllablePrefixes
        toneFreeSyllableSurfaceCandidates = index.syllableSurfaceCandidates
        toneFreeSyllableSurfacePrefixes = index.syllableSurfacePrefixes
        hasBuiltToneFreeIndex = true
    }

    private static func buildToneFreeIndex(
        table: [String: [String]],
        phraseEntries: [(code: String, candidates: [String])]
    ) -> ToneFreeIndex {
        var index = ToneFreeIndex()
        index.phraseEntries = phraseEntries.map { entry in
            (toneFreeCode(entry.code), entry.candidates)
        }.sorted {
            $0.code.count == $1.code.count
                ? $0.code < $1.code
                : $0.code.count < $1.code.count
        }
        var candidateSets: [String: Set<String>] = [:]
        var syllableCandidateSets: [String: Set<String>] = [:]
        var surfaceCandidateSets: [String: Set<String>] = [:]
        var occurrences: [String: [String: Int]] = [:]

        // JSON dictionaries do not promise iteration order. A stable order is
        // important here because the first candidates are the ones visible on
        // a phone and passed to the small reranker.
        for code in table.keys.sorted() {
            let toneFree = toneFreeCode(code)
            var toneFreePrefix = ""
            for character in toneFree {
                if !toneFreePrefix.isEmpty {
                    index.followingCharacters[toneFreePrefix, default: []].insert(character)
                }
                toneFreePrefix.append(character)
                index.prefixes.insert(toneFreePrefix)
            }

            for candidate in table[code] ?? [] {
                occurrences[toneFree, default: [:]][candidate, default: 0] += 1
                if candidateSets[toneFree, default: []].insert(candidate).inserted {
                    index.table[toneFree, default: []].append(candidate)
                }
            }

            if isSingleSyllableCode(code) {
                for candidate in table[code] ?? [] where candidate.count == 1 {
                    if syllableCandidateSets[toneFree, default: []].insert(candidate).inserted {
                        index.syllableCandidates[toneFree, default: []].append(candidate)
                    }
                }
                var syllablePrefix = ""
                for character in toneFree {
                    syllablePrefix.append(character)
                    index.syllablePrefixes.insert(syllablePrefix)
                }

                // A sound may arrive without its final tone, or with the
                // familiar legacy tone still present. Both surfaces map to
                // the same syllable candidates, which lets the decoder choose
                // boundaries instead of guessing per key.
                for surface in Set([toneFree, canonicalCode(code)]) {
                    for candidate in table[code] ?? [] where candidate.count == 1 {
                        if surfaceCandidateSets[surface, default: []].insert(candidate).inserted {
                            index.syllableSurfaceCandidates[surface, default: []].append(candidate)
                        }
                    }
                    var surfacePrefix = ""
                    for character in surface {
                        surfacePrefix.append(character)
                        index.syllableSurfacePrefixes.insert(surfacePrefix)
                    }
                }
            }
        }

        // Favour a character that occurs in more than one tone bucket, while
        // keeping every one-character candidate ahead of phrases. Thus `jew`
        // keeps 較 near 教 without filling the first page with unlikely words.
        for code in index.table.keys {
            let original = index.table[code] ?? []
            let positions = Dictionary(uniqueKeysWithValues: original.enumerated().map { ($0.element, $0.offset) })
            let codeOccurrences = occurrences[code] ?? [:]
            let sorted = original.sorted { lhs, rhs in
                let leftIsCharacter = lhs.count == 1
                let rightIsCharacter = rhs.count == 1
                if leftIsCharacter != rightIsCharacter { return leftIsCharacter }
                let leftCount = codeOccurrences[lhs, default: 0]
                let rightCount = codeOccurrences[rhs, default: 0]
                if leftCount != rightCount { return leftCount > rightCount }
                return positions[lhs, default: .max] < positions[rhs, default: .max]
            }
            let characters = sorted.filter { $0.count == 1 }
            let phrases = sorted.filter { $0.count > 1 }
            index.table[code] = characters + phrases
        }
        return index
    }

    /// Build the optional mobile index while the keyboard is becoming visible,
    /// rather than making the first 免調 keystroke pay the whole cost.
    func prepareToneFreeIndex() {
        buildToneFreeIndexIfNeeded()
    }

    func prepareToneFreePhraseLanguageModel() {
        phraseLanguageModel.prepareAsync()
    }

    func candidates(for code: String) -> [String] {
        table[Self.canonicalCode(code)] ?? []
    }

    func hasPrefix(for code: String) -> Bool {
        prefixes.contains(Self.canonicalCode(code))
    }

    func nextCharacters(for code: String) -> Set<Character> {
        followingCharacters[Self.canonicalCode(code)] ?? []
    }

    /// Candidates for a Hsu key stream with its tone keys omitted.  The
    /// original code remains the source of truth; this is only an additional
    /// index for mobile continuous typing.
    func toneFreeCandidates(for code: String) -> [String] {
        buildToneFreeIndexIfNeeded()
        if let cached = toneFreeCandidatesCache[code] { return cached }
        var results: [String] = []
        for surface in Self.toneFreeSurfaces(code) {
            for candidate in table[Self.canonicalCode(surface)] ?? [] where !results.contains(candidate) {
                results.append(candidate)
            }
            for candidate in toneFreeTable[surface] ?? [] where !results.contains(candidate) {
                results.append(candidate)
            }
        }
        // The cache mainly avoids rebuilding the same result while the user
        // pages through candidates or deletes/retypes a key.
        if toneFreeCandidatesCache.count >= 64 {
            toneFreeCandidatesCache.removeAll(keepingCapacity: true)
        }
        toneFreeCandidatesCache[code] = results
        return results
    }

    func hasToneFreePrefix(for code: String) -> Bool {
        buildToneFreeIndexIfNeeded()
        return Self.toneFreeSurfaces(code).contains { surface in
            toneFreePrefixes.contains(surface) || canSegmentToneFreeSurfacePrefix(surface)
        }
    }

    func nextToneFreeCharacters(for code: String) -> Set<Character> {
        guard !code.isEmpty else { return [] }
        buildToneFreeIndexIfNeeded()
        if let cached = nextToneFreeCharactersCache[code] { return cached }
        var next: Set<Character> = []
        for surface in Self.toneFreeSurfaces(code) {
            next.formUnion(toneFreeFollowingCharacters[surface] ?? [])
            for character in "abcdefghijklmnopqrstuvwxyz" where hasToneFreePrefix(for: surface + String(character)) {
                next.insert(character)
            }
        }
        if nextToneFreeCharactersCache.count >= 64 {
            nextToneFreeCharactersCache.removeAll(keepingCapacity: true)
        }
        nextToneFreeCharactersCache[code] = next
        return next
    }

    func toneFreePhraseCandidates(startingWith code: String, limit: Int = 240) -> [String] {
        buildToneFreeIndexIfNeeded()
        var results: [String] = []
        var seen: Set<String> = []
        for surface in Self.toneFreeSurfaces(code) {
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
        for surface in Self.toneFreeSurfaces(code) {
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
        let canonical = Self.canonicalCode(code)
        if let cached = phraseCandidatesCache[canonical] { return cached }
        var results: [String] = []
        var seen: Set<String> = []
        for entry in phraseEntries where entry.code.count > canonical.count && entry.code.hasPrefix(canonical) {
            for candidate in entry.candidates where candidate.count > 1 && seen.insert(candidate).inserted {
                results.append(candidate)
                if results.count == limit { break }
            }
            if results.count == limit { break }
        }
        if phraseCandidatesCache.count >= 64 {
            phraseCandidatesCache.removeAll(keepingCapacity: true)
        }
        phraseCandidatesCache[canonical] = results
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
        for surface in Self.toneFreeSurfaces(code) {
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
            for: Self.toneFreeCode(code), after: text, limit: limit
        )
    }

    /// The pre-confirmation hint only needs the first useful continuation.
    /// Scanning once for all visible candidates avoids a full phrase-table
    /// scan per candidate on every keystroke.
    func firstFollowingHint(
        after code: String,
        candidates: [String]
    ) -> (candidate: String, next: String)? {
        phraseLanguageModel.firstFollowingText(
            for: Self.toneFreeCode(code), candidates: candidates
        )
    }

    /// The generated source table contains the ㄇㄜ series under `my`, while
    /// the Hsu layout uses `mg` (`g` becomes ㄜ after an initial).  Normalize
    /// that legacy table spelling at the lookup boundary so typing remains
    /// faithful to the physical layout.
    private static func canonicalCode(_ code: String) -> String {
        guard code.hasPrefix("mg") else { return code }
        return "my" + String(code.dropFirst(2))
    }

    private static func canonicalToneFreeCode(_ code: String) -> String {
        guard code.hasPrefix("mg") else { return code }
        return "my" + String(code.dropFirst(2))
    }

    /// In mobile 免調 mode a stream may either omit every tone or retain a
    /// familiar Hsu tone while omitting later ones.  `j`/`s`/`d`/`f` are also
    /// valid initials, so stripping them unconditionally would break genuine
    /// no-tone input.  Look up both interpretations and preserve their order.
    private static func toneFreeSurfaces(_ code: String) -> [String] {
        let raw = Self.canonicalToneFreeCode(code)
        let withLegacyTonesRemoved = Self.toneFreeCode(raw)
        return raw == withLegacyTonesRemoved ? [raw] : [raw, withLegacyTonesRemoved]
    }

    /// `s`, `d`, `f`, and `j` are consonant initials at the beginning of a
    /// syllable, but tone markers after at least one sound-shape key. The
    /// dictionary already encodes those boundaries, so stripping only the
    /// latter gives a deterministic tone-free index without guessing at input.
    private static func toneFreeCode(_ code: String) -> String {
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

    private static func isSingleSyllableCode(_ code: String) -> Bool {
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
