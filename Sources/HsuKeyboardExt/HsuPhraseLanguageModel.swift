import Foundation

/// Pretrained, local phrase scorer for tone-free Hsu input.
///
/// The bundled resource contains only real Traditional-Chinese phrases and
/// occurrence counts. It ranks generated candidates; it never creates text or
/// commits a choice by itself.
final class HsuPhraseLanguageModel: @unchecked Sendable {
    private struct Phrase: Decodable, Sendable {
        let text: String
        let score: Int
    }

    private struct Resource: Decodable, Sendable {
        let codes: [String: [Phrase]]
    }

    private struct CodeEntry: Sendable {
        let code: String
        let phrases: [Phrase]
    }

    /// Entries sorted by code. Keeping only this array (rather than the
    /// decoded dictionary as well) avoids duplicating the 35k-key table in
    /// the keyboard extension's tight memory budget.
    private var entries: [CodeEntry]?
    private let lock = NSLock()
    private var isLoading = false

    private static func loadTable() -> [CodeEntry]? {
        guard let url = Bundle.module.url(forResource: "hsu-phrase-lm", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        // Hint lookups only need the codes that start with the typed code.
        // Keeping one array sorted by code lets a lookup binary-search the
        // start of that range instead of scanning all 35k phrase codes on
        // every keystroke.
        let sorted: [CodeEntry]
        do {
            guard let resource = try? JSONDecoder().decode(Resource.self, from: data) else {
                return nil
            }
            sorted = resource.codes
                .map { CodeEntry(code: $0.key, phrases: $0.value) }
                .sorted { $0.code < $1.code }
        }
        return sorted
    }

    /// Synchronous fallback. Usually the table was already loaded in the
    /// background by `prepareAsync()` while the keyboard was appearing.
    func prepare() {
        lock.lock()
        if entries != nil || isLoading {
            lock.unlock()
            return
        }
        isLoading = true
        lock.unlock()

        let loaded = Self.loadTable()
        lock.lock()
        if let loaded {
            entries = loaded
        }
        isLoading = false
        lock.unlock()
    }

    /// Decode the 1.7 MB phrase table away from the main thread. The keyboard
    /// can appear and accept keys while this runs; lookups simply return no
    /// phrase suggestions until it finishes.
    func prepareAsync() {
        lock.lock()
        if entries != nil || isLoading {
            lock.unlock()
            return
        }
        isLoading = true
        lock.unlock()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = Self.loadTable()
            guard let self else { return }
            self.lock.lock()
            if let loaded {
                self.entries = loaded
            }
            self.isLoading = false
            self.lock.unlock()
        }
    }

    private func allEntries() -> [CodeEntry]? {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    private func hasEntries() -> Bool {
        allEntries() != nil
    }

    private func entry(for code: String) -> CodeEntry? {
        guard let entries = allEntries() else { return nil }
        var low = 0
        var high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if entries[middle].code < code {
                low = middle + 1
            } else {
                high = middle
            }
        }
        guard low < entries.count, entries[low].code == code else { return nil }
        return entries[low]
    }

    /// Phrase codes that start with `code`, in code order. The entries are
    /// sorted by code, so this is a binary search plus the matching run —
    /// exactly the set the old full scan kept, without touching the rest of
    /// the table on every keystroke.
    private func entries(startingWith code: String) -> ArraySlice<CodeEntry> {
        guard let entries = allEntries() else { return [][...] }
        var low = 0
        var high = entries.count
        while low < high {
            let middle = (low + high) / 2
            if entries[middle].code < code {
                low = middle + 1
            } else {
                high = middle
            }
        }
        var end = low
        while end < entries.count, entries[end].code.hasPrefix(code) {
            end += 1
        }
        return entries[low..<end]
    }

    func candidates(for code: String, limit: Int = 30) -> [String] {
        prepare()
        guard hasEntries() else { return [] }
        var scores: [String: Int] = [:]
        for lookupCode in lookupCodes(for: code) {
            guard let entry = entry(for: lookupCode) else { continue }
            for phrase in entry.phrases {
                scores[phrase.text] = max(scores[phrase.text] ?? 0, phrase.score)
            }
        }
        return scores.sorted { lhs, rhs in
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
        }.prefix(limit).map(\.key)
    }

    /// Finds the first candidate (in the supplied order) that has a real
    /// phrase continuation. The phrase table is scanned once per call instead
    /// of once per candidate: hint generation used to do the latter and could
    /// scan all 35k phrase codes for every visible candidate on every key.
    func firstFollowingText(
        for code: String,
        candidates: [String]
    ) -> (candidate: String, next: String)? {
        prepare()
        guard hasEntries(), !code.isEmpty else { return nil }
        let candidates = candidates.filter { $0.count > 1 }
        guard !candidates.isEmpty else { return nil }

        var bestNext: [String: (next: String, score: Int)] = [:]
        for entry in entries(startingWith: code) {
            guard entry.code.count > code.count else { continue }
            for phrase in entry.phrases {
                for candidate in candidates
                    where phrase.text.count > candidate.count
                        && phrase.text.hasPrefix(candidate) {
                    let next = String(phrase.text.dropFirst(candidate.count))
                    guard !next.isEmpty else { continue }
                    if let existing = bestNext[candidate], existing.score >= phrase.score {
                        continue
                    }
                    bestNext[candidate] = (next, phrase.score)
                }
            }
        }
        for candidate in candidates {
            if let hit = bestNext[candidate] {
                return (candidate, hit.next)
            }
        }
        return nil
    }

    /// Words that commonly follow `text` after its Hsu code `code`.
    /// Only suffixes of real dictionary phrases are returned; nothing is
    /// generated. For `jenjen` + `斤斤`, `jenjenjejew` yields `計較`.
    func followingTexts(for code: String, after text: String, limit: Int = 6) -> [String] {
        prepare()
        guard hasEntries(), !code.isEmpty, !text.isEmpty else { return [] }
        var scores: [String: Int] = [:]
        for entry in entries(startingWith: code) {
            guard entry.code.count > code.count else { continue }
            for phrase in entry.phrases where phrase.text.count > text.count && phrase.text.hasPrefix(text) {
                let suffix = String(phrase.text.dropFirst(text.count))
                scores[suffix] = max(scores[suffix] ?? 0, phrase.score)
            }
        }
        return scores.sorted { lhs, rhs in
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
        }.prefix(limit).map(\.key)
    }

    private func lookupCodes(for code: String) -> [String] {
        let optionalToneCharacters: Set<Character> = ["_", "s", "d", "f", "j"]
        var variants: Set<String> = [""]
        for (index, character) in code.enumerated() {
            let current = variants
            variants = Set(current.map { $0 + String(character) })
            // Tones and initials share four keys in Hsu. Keep both readings
            // so a stream with any mix of present/omitted tones can match a
            // pretrained tone-free phrase without corrupting a real initial.
            if index > 0, optionalToneCharacters.contains(character), variants.count < 64 {
                variants.formUnion(current)
            }
        }
        return Array(variants)
    }
}
