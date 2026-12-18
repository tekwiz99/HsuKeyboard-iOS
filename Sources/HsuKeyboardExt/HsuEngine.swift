import Foundation

/// Prefix lookup for "which keys can follow this code" and "is this code a
/// valid prefix". Storing one bitmask per prefix instead of a `Set<Character>`
/// per prefix keeps the index to a few megabytes; the keyboard extension has a
/// strict memory limit and a large Set index was getting it killed.
private struct PrefixMap: Sendable {
    private var masks: [String: UInt32] = [:]

    private static func bit(for character: Character) -> UInt32? {
        if character == "_" { return 1 << 26 }
        guard let ascii = character.asciiValue, ascii >= 97, ascii <= 122 else {
            return nil
        }
        return 1 << UInt32(ascii - 97)
    }

    /// Records every proper prefix of `code` and the character that follows it.
    mutating func insert(_ code: String) {
        var prefix = ""
        for character in code {
            if !prefix.isEmpty, let bit = Self.bit(for: character) {
                masks[prefix, default: 0] |= bit
            }
            prefix.append(character)
        }
    }

    /// True when `prefix` is a proper prefix of some stored code.
    func contains(_ prefix: String) -> Bool {
        masks[prefix] != nil
    }

    func nextCharacters(for prefix: String) -> Set<Character> {
        guard let mask = masks[prefix] else { return [] }
        var result: Set<Character> = []
        for index in 0..<26 where mask & (1 << UInt32(index)) != 0 {
            if let scalar = UnicodeScalar(97 + index) {
                result.insert(Character(scalar))
            }
        }
        if mask & (1 << 26) != 0 { result.insert("_") }
        return result
    }
}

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
    private var prefixMap = PrefixMap()
    private var phraseEntries: [(code: String, candidates: [String])] = []
    private var phraseCandidatesByPrefix: [String: [String]] = [:]
    /// Tone-free surface -> candidates. Built with the base table because
    /// normal-mode hints consult it on every keystroke.
    private var toneFreeTable: [String: [String]] = [:]
    /// The rest of the 免調 index is only needed once 免調 is enabled, so it
    /// is built on demand and kept out of the extension's startup footprint.
    private var toneFreePrefixMap = PrefixMap()
    private var toneFreeSyllableSurfaceCandidates: [String: [String]] = [:]
    private var toneFreeSyllableSurfacePrefixes: Set<String> = []
    private var toneFreeCandidatesCache: [String: [String]] = [:]
    private var nextToneFreeCharactersCache: [String: Set<Character>] = [:]
    private var phraseCandidatesCache: [String: [String]] = [:]
    private(set) var isToneFreeAuxiliaryReady = false
    private var isBuildingToneFreeAuxiliary = false
    private var toneFreeAuxiliaryCallbacks: [@MainActor @Sendable () -> Void] = []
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
        var prefixMap: PrefixMap
        var toneFreeTable: [String: [String]]
    }

    /// Structures used only by the 免調 decoder while a tone-free code is
    /// being typed or its candidate keys are highlighted.
    private struct ToneFreeAuxiliary: Sendable {
        var prefixMap: PrefixMap
        var syllableSurfaceCandidates: [String: [String]]
        var syllableSurfacePrefixes: Set<String>
    }

    /// Parses and indexes the dictionary. Runs off the main thread.
    private static func buildBaseData() -> BaseData? {
        guard let url = Bundle.module.url(forResource: "hsu-dict", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        // Keep the Foundation object in its own scope so it is released before
        // the derived indices are built on top of the bridged Swift table.
        let json: [String: [String]]
        do {
            guard let object = try? JSONSerialization.jsonObject(with: data),
                  let bridged = object as? [String: [String]] else {
                return nil
            }
            json = bridged
        }
        var base = BaseData(
            table: json,
            phraseEntries: [],
            phraseCandidatesByPrefix: [:],
            prefixMap: PrefixMap(),
            toneFreeTable: [:]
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
            base.prefixMap.insert(code)
        }
        base.toneFreeTable = buildToneFreeTable(table: base.table)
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
                self.prefixMap = base.prefixMap
                self.toneFreeTable = base.toneFreeTable
            }
            // Even a failed load must stop trapping keys in `composing`.
            self.isLoaded = true
            self.hasStartedLoading = false
            onLoaded()
        }
    }

    /// Builds the 免調-only indices off the main thread, once the base table
    /// is available. Calling it repeatedly is safe; all callbacks run when the
    /// build finishes.
    @MainActor
    func prepareToneFreeAuxiliary(onReady: @escaping @MainActor @Sendable () -> Void) {
        if isToneFreeAuxiliaryReady {
            onReady()
            return
        }
        guard isLoaded else { return }
        toneFreeAuxiliaryCallbacks.append(onReady)
        guard !isBuildingToneFreeAuxiliary else { return }
        isBuildingToneFreeAuxiliary = true
        let table = self.table
        let toneFreeTable = self.toneFreeTable
        Task { [weak self] in
            let auxiliary = await Task.detached(priority: .userInitiated) {
                HsuEngine.buildToneFreeAuxiliary(table: table, toneFreeTable: toneFreeTable)
            }.value
            guard let self else { return }
            self.toneFreePrefixMap = auxiliary.prefixMap
            self.toneFreeSyllableSurfaceCandidates = auxiliary.syllableSurfaceCandidates
            self.toneFreeSyllableSurfacePrefixes = auxiliary.syllableSurfacePrefixes
            self.isToneFreeAuxiliaryReady = true
            self.isBuildingToneFreeAuxiliary = false
            let callbacks = self.toneFreeAuxiliaryCallbacks
            self.toneFreeAuxiliaryCallbacks.removeAll()
            for callback in callbacks { callback() }
        }
    }

    /// Releases memory that can be rebuilt later. Called on memory warnings
    /// when 免調 is not active.
    func clearTransientCaches() {
        toneFreeCandidatesCache.removeAll(keepingCapacity: false)
        nextToneFreeCharactersCache.removeAll(keepingCapacity: false)
        phraseCandidatesCache.removeAll(keepingCapacity: false)
    }

    func releaseToneFreeAuxiliary() {
        guard !isBuildingToneFreeAuxiliary, isToneFreeAuxiliaryReady else { return }
        toneFreePrefixMap = PrefixMap()
        toneFreeSyllableSurfaceCandidates = [:]
        toneFreeSyllableSurfacePrefixes = []
        nextToneFreeCharactersCache.removeAll(keepingCapacity: false)
        isToneFreeAuxiliaryReady = false
    }

    private static func buildToneFreeTable(table: [String: [String]]) -> [String: [String]] {
        var merged: [String: [String]] = [:]
        var candidateSets: [String: Set<String>] = [:]
        var occurrences: [String: [String: Int]] = [:]

        // JSON dictionaries do not promise iteration order. A stable order is
        // important here because the first candidates are the ones visible on
        // a phone and passed to the small reranker.
        for code in table.keys.sorted() {
            let toneFree = toneFreeCode(code)
            for candidate in table[code] ?? [] {
                occurrences[toneFree, default: [:]][candidate, default: 0] += 1
                if candidateSets[toneFree, default: []].insert(candidate).inserted {
                    merged[toneFree, default: []].append(candidate)
                }
            }
        }

        // Favour a character that occurs in more than one tone bucket, while
        // keeping every one-character candidate ahead of phrases. Thus `jew`
        // keeps 較 near 教 without filling the first page with unlikely words.
        // Iterating a snapshot avoids copy-on-write duplicating the table
        // while it is being mutated.
        for code in Array(merged.keys) {
            let original = merged[code] ?? []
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
            merged[code] = characters + phrases
        }
        return merged
    }

    private static func buildToneFreeAuxiliary(
        table: [String: [String]],
        toneFreeTable: [String: [String]]
    ) -> ToneFreeAuxiliary {
        var prefixMap = PrefixMap()
        for code in toneFreeTable.keys {
            prefixMap.insert(code)
        }
        var surfaceCandidateSets: [String: Set<String>] = [:]
        var surfaceCandidates: [String: [String]] = [:]
        var surfacePrefixes: Set<String> = []

        for code in table.keys.sorted() where isSingleSyllableCode(code) {
            let toneFree = toneFreeCode(code)
            // A sound may arrive without its final tone, or with the
            // familiar legacy tone still present. Both surfaces map to
            // the same syllable candidates, which lets the decoder choose
            // boundaries instead of guessing per key.
            for surface in Set([toneFree, canonicalCode(code)]) {
                for candidate in table[code] ?? [] where candidate.count == 1 {
                    if surfaceCandidateSets[surface, default: []].insert(candidate).inserted {
                        surfaceCandidates[surface, default: []].append(candidate)
                    }
                }
                var surfacePrefix = ""
                for character in surface {
                    surfacePrefix.append(character)
                    surfacePrefixes.insert(surfacePrefix)
                }
            }
        }
        return ToneFreeAuxiliary(
            prefixMap: prefixMap,
            syllableSurfaceCandidates: surfaceCandidates,
            syllableSurfacePrefixes: surfacePrefixes
        )
    }

    func prepareToneFreePhraseLanguageModel() {
        phraseLanguageModel.prepareAsync()
    }

    func candidates(for code: String) -> [String] {
        table[Self.canonicalCode(code)] ?? []
    }

    func hasPrefix(for code: String) -> Bool {
        let canonical = Self.canonicalCode(code)
        return prefixMap.contains(canonical) || table[canonical] != nil
    }

    func nextCharacters(for code: String) -> Set<Character> {
        prefixMap.nextCharacters(for: Self.canonicalCode(code))
    }

    /// Candidates for a Hsu key stream with its tone keys omitted.  The
    /// original code remains the source of truth; this is only an additional
    /// index for mobile continuous typing.
    func toneFreeCandidates(for code: String) -> [String] {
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
        guard isToneFreeAuxiliaryReady else { return false }
        return Self.toneFreeSurfaces(code).contains { surface in
            toneFreePrefixMap.contains(surface)
                || toneFreeTable[surface] != nil
                || canSegmentToneFreeSurfacePrefix(surface)
        }
    }

    func nextToneFreeCharacters(for code: String) -> Set<Character> {
        guard !code.isEmpty, isToneFreeAuxiliaryReady else { return [] }
        if let cached = nextToneFreeCharactersCache[code] { return cached }
        var next: Set<Character> = []
        for surface in Self.toneFreeSurfaces(code) {
            next.formUnion(toneFreePrefixMap.nextCharacters(for: surface))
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
