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
