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

    private struct RecordRef: Sendable {
        let entry: Int32
        let phrase: Int32
    }

    /// Entries sorted by code. Keeping only this array (rather than the
    /// decoded dictionary as well) avoids duplicating the 35k-key table in
    /// the keyboard extension's tight memory budget.
    private var entries: [CodeEntry]?
    /// Every phrase, ordered by its text, so a hint lookup can binary-search
    /// the phrases that start with a candidate instead of scanning the whole
    /// code range for each keystroke. Two 32-bit indices per phrase keep this
    /// to a few hundred KB.
    private var textOrder: [RecordRef]?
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

    private static func buildTextOrder(_ entries: [CodeEntry]) -> [RecordRef] {
        var refs: [RecordRef] = []
        refs.reserveCapacity(entries.reduce(0) { $0 + $1.phrases.count })
        for (entryIndex, entry) in entries.enumerated() {
            for phraseIndex in entry.phrases.indices {
                refs.append(RecordRef(entry: Int32(entryIndex), phrase: Int32(phraseIndex)))
            }
        }
        refs.sort { lhs, rhs in
            entries[Int(lhs.entry)].phrases[Int(lhs.phrase)].text
                < entries[Int(rhs.entry)].phrases[Int(rhs.phrase)].text
        }
        return refs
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
            let order = loaded.map(Self.buildTextOrder)
            guard let self else { return }
            self.lock.lock()
            if let loaded {
                self.entries = loaded
                self.textOrder = order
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

    private func allTextOrder() -> [RecordRef]? {
        lock.lock()
        defer { lock.unlock() }
        return textOrder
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
        // Never block the keyboard on the decode: start it if needed and
        // use whatever is ready.
        prepareAsync()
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
    /// phrase continuation.
    ///
    /// The phrases are indexed by text, so each candidate costs one binary
    /// search plus the few phrases that share its prefix. The previous version
    /// scanned every phrase of the typed code's range for every candidate,
    /// which took milliseconds per keystroke for short codes and made fast
    /// typing feel like it needed a deliberate pause.
    func firstFollowingText(
        for code: String,
        candidates: [String]
    ) -> (candidate: String, next: String)? {
        // Never block the keyboard on the decode: start it if needed and
        // use whatever is ready.
        prepareAsync()
        guard let entries = allEntries(), let order = allTextOrder(), !code.isEmpty else {
            return nil
        }
        var ordered: [String] = []
        var seen: Set<String> = []
        for candidate in candidates where candidate.count > 1 && seen.insert(candidate).inserted {
            ordered.append(candidate)
        }
        guard !ordered.isEmpty else { return nil }
        let codeCount = code.count

        func text(at index: Int) -> String {
            let ref = order[index]
            return entries[Int(ref.entry)].phrases[Int(ref.phrase)].text
        }

        for candidate in ordered {
            var low = 0
            var high = order.count
            while low < high {
                let middle = (low + high) / 2
                if text(at: middle) < candidate {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            var best: (next: String, score: Int)?
            var index = low
            while index < order.count {
                let ref = order[index]
                let phrase = entries[Int(ref.entry)].phrases[Int(ref.phrase)]
                guard phrase.text.hasPrefix(candidate) else { break }
                let entryCode = entries[Int(ref.entry)].code
                if entryCode.count > codeCount, entryCode.hasPrefix(code),
                   phrase.text.count > candidate.count,
                   best == nil || phrase.score > best!.score {
                    best = (String(phrase.text.dropFirst(candidate.count)), phrase.score)
                }
                index += 1
            }
            if let best, !best.next.isEmpty { return (candidate, best.next) }
        }
        return nil
    }

    /// Words that commonly follow `text` after its Hsu code `code`.
    /// Only suffixes of real dictionary phrases are returned; nothing is
    /// generated. For `jenjen` + `斤斤`, `jenjenjejew` yields `計較`.
    func followingTexts(for code: String, after text: String, limit: Int = 6) -> [String] {
        // Never block the keyboard on the decode: start it if needed and
        // use whatever is ready.
        prepareAsync()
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
