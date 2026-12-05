import Foundation

/// A tiny on-device adaptive n-gram model.
///
/// It learns only the candidates selected in this keyboard extension.  The
/// counts are stored in the extension's standard defaults, so no keystrokes
/// leave the device and Full Access is not required.
final class HsuLanguageModel {
    private let defaults = UserDefaults.standard
    private let codePreferenceKey = "HsuKeyboard.languageModel.codePreference"
    private let unigramKey = "HsuKeyboard.languageModel.unigram"
    private let bigramKey = "HsuKeyboard.languageModel.bigram"
    private let separator = "\u{1F}"
    private var codePreferences: [String: Int]
    private var unigrams: [String: Int]
    private var bigrams: [String: Int]

    init() {
        codePreferences = defaults.dictionary(forKey: codePreferenceKey) as? [String: Int] ?? [:]
        unigrams = defaults.dictionary(forKey: unigramKey) as? [String: Int] ?? [:]
        bigrams = defaults.dictionary(forKey: bigramKey) as? [String: Int] ?? [:]
    }

    func rank(
        _ candidates: [String],
        code: String,
        context: String?
    ) -> [String] {
        guard candidates.count > 1 else { return candidates }

        let previous = context?.last.map(String.init)
        return candidates.enumerated().sorted { lhs, rhs in
            let left = score(
                lhs.element,
                code: code,
                previous: previous,
                codePreferences: codePreferences,
                unigrams: unigrams,
                bigrams: bigrams
            )
            let right = score(
                rhs.element,
                code: code,
                previous: previous,
                codePreferences: codePreferences,
                unigrams: unigrams,
                bigrams: bigrams
            )
            return left == right ? lhs.offset < rhs.offset : left > right
        }.map(\.element)
    }

    /// Records a deliberate confirmation. A single choice is enough to pin a
    /// candidate ahead of the dictionary order for the same Hsu code.
    func learn(selection: String, code: String, context: String?) {
        codePreferences[codePreferenceKey(for: selection, code: code), default: 0] += 1
        defaults.set(codePreferences, forKey: codePreferenceKey)

        unigrams[selection, default: 0] += 1
        defaults.set(unigrams, forKey: unigramKey)

        guard let previous = context?.last else { return }
        let key = "\(previous)\(separator)\(selection)"
        bigrams[key, default: 0] += 1
        defaults.set(bigrams, forKey: bigramKey)
    }

    func isPreferred(selection: String, code: String) -> Bool {
        return codePreferences[codePreferenceKey(for: selection, code: code), default: 0] > 0
    }

    private func score(
        _ candidate: String,
        code: String,
        previous: String?,
        codePreferences: [String: Int],
        unigrams: [String: Int],
        bigrams: [String: Int]
    ) -> Int {
        // Code-specific choice is deliberately dominant: users should see a
        // choice take effect on their very next lookup of that exact code.
        let codeScore = codePreferences[codePreferenceKey(for: candidate, code: code), default: 0] * 1_000
        let unigramScore = unigrams[candidate, default: 0]
        guard let previous else { return codeScore + unigramScore }
        // Context matches carry substantially more weight than a global habit.
        let bigramScore = bigrams["\(previous)\(separator)\(candidate)", default: 0]
        return codeScore + unigramScore + bigramScore * 8
    }

    private func codePreferenceKey(for selection: String, code: String) -> String {
        "\(code)\(separator)\(selection)"
    }
}
