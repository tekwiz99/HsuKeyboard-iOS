import Foundation

/// Pretrained, local phrase scorer for tone-free Hsu input.
///
/// The bundled resource contains only real Traditional-Chinese phrases and
/// occurrence counts. It ranks generated candidates; it never creates text or
/// commits a choice by itself.
final class HsuPhraseLanguageModel {
    private struct Phrase: Decodable {
        let text: String
        let score: Int
    }

    private struct Resource: Decodable {
        let codes: [String: [Phrase]]
    }

    private var phrasesByCode: [String: [Phrase]]?

    func prepare() {
        guard phrasesByCode == nil,
              let url = Bundle.module.url(forResource: "hsu-phrase-lm", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let resource = try? JSONDecoder().decode(Resource.self, from: data) else {
            return
        }
        phrasesByCode = resource.codes
    }

    func candidates(for code: String, limit: Int = 30) -> [String] {
        prepare()
        guard let phrasesByCode else { return [] }
        var scores: [String: Int] = [:]
        for lookupCode in lookupCodes(for: code) {
            for phrase in phrasesByCode[lookupCode] ?? [] {
                scores[phrase.text] = max(scores[phrase.text] ?? 0, phrase.score)
            }
        }
        return scores.sorted { lhs, rhs in
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
        }.prefix(limit).map(\.key)
    }

    /// Words that commonly follow `text` after its Hsu code `code`.
    /// Only suffixes of real dictionary phrases are returned; nothing is
    /// generated. For `jenjen` + `斤斤`, `jenjenjejew` yields `計較`.
    func followingTexts(for code: String, after text: String, limit: Int = 6) -> [String] {
        prepare()
        guard let phrasesByCode, !code.isEmpty, !text.isEmpty else { return [] }
        var scores: [String: Int] = [:]
        for (phraseCode, phrases) in phrasesByCode {
            guard phraseCode.count > code.count, phraseCode.hasPrefix(code) else { continue }
            for phrase in phrases where phrase.text.count > text.count && phrase.text.hasPrefix(text) {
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
