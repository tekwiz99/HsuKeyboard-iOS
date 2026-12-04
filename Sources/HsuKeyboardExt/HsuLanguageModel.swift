import Foundation

/// A tiny on-device adaptive n-gram model.
///
/// It learns only the candidates selected in this keyboard extension.  The
/// counts are stored in the extension's standard defaults, so no keystrokes
/// leave the device and Full Access is not required.
final class HsuLanguageModel {
    private let coreMLRanker = HsuCoreMLCandidateRanker()
    private let neuralReranker = HsuNeuralReranker()
    private let defaults = UserDefaults.standard
    private let unigramKey = "HsuKeyboard.languageModel.unigram"
    private let bigramKey = "HsuKeyboard.languageModel.bigram"
    private let autoCommitRejectionKey = "HsuKeyboard.languageModel.autoCommitRejection"
    private let separator = "\u{1F}"

    func rank(_ candidates: [String], code: String, context: String?, useNeuralReranker: Bool = false) -> [String] {
        guard candidates.count > 1 else { return candidates }

        let unigrams = defaults.dictionary(forKey: unigramKey) as? [String: Int] ?? [:]
        let bigrams = defaults.dictionary(forKey: bigramKey) as? [String: Int] ?? [:]
        let previous = context?.last.map(String.init)
        let coreMLScores = coreMLRanker.scores(candidates: candidates, code: code, context: context)
        let neuralScores = useNeuralReranker
            ? neuralReranker.scores(candidates: candidates, context: context)
            : nil

        return candidates.enumerated().sorted { lhs, rhs in
            let left = score(lhs.element, previous: previous, unigrams: unigrams, bigrams: bigrams)
                + Int((coreMLScores?[lhs.element] ?? 0) * 1_000)
                + Int((neuralScores?[lhs.element] ?? 0) * 100)
            let right = score(rhs.element, previous: previous, unigrams: unigrams, bigrams: bigrams)
                + Int((coreMLScores?[rhs.element] ?? 0) * 1_000)
                + Int((neuralScores?[rhs.element] ?? 0) * 100)
            return left == right ? lhs.offset < rhs.offset : left > right
        }.map(\.element)
    }

    func learn(selection: String, context: String?) {
        var unigrams = defaults.dictionary(forKey: unigramKey) as? [String: Int] ?? [:]
        unigrams[selection, default: 0] += 1
        defaults.set(unigrams, forKey: unigramKey)

        guard let previous = context?.last else { return }
        var bigrams = defaults.dictionary(forKey: bigramKey) as? [String: Int] ?? [:]
        let key = "\(previous)\(separator)\(selection)"
        bigrams[key, default: 0] += 1
        defaults.set(bigrams, forKey: bigramKey)
    }

    /// Automatic commits are deliberately more conservative than ranking. A
    /// candidate must have been explicitly confirmed twice in the same
    /// preceding-character context (or three times with no available context).
    /// A quick backspace after an automatic commit raises the requirement by
    /// one, so the user has to explicitly re-confirm it before it earns back
    /// continuous typing.
    func isSafeToAutoCommit(selection: String, context: String?) -> Bool {
        let unigrams = defaults.dictionary(forKey: unigramKey) as? [String: Int] ?? [:]
        let bigrams = defaults.dictionary(forKey: bigramKey) as? [String: Int] ?? [:]
        let rejections = defaults.dictionary(forKey: autoCommitRejectionKey) as? [String: Int] ?? [:]
        let key = learningKey(selection: selection, context: context)
        let explicitConfirmations: Int
        if let previous = context?.last {
            explicitConfirmations = bigrams["\(previous)\(separator)\(selection)", default: 0]
        } else {
            explicitConfirmations = unigrams[selection, default: 0]
        }
        let baseline = context?.last == nil ? 3 : 2
        return explicitConfirmations >= baseline + rejections[key, default: 0]
    }

    /// Called only when the user deletes an automatically inserted candidate
    /// before continuing the next Hsu sound shape. Manual selections are never
    /// penalized.
    func rejectAutomaticCommit(selection: String, context: String?) {
        var rejections = defaults.dictionary(forKey: autoCommitRejectionKey) as? [String: Int] ?? [:]
        let key = learningKey(selection: selection, context: context)
        rejections[key, default: 0] += 1
        defaults.set(rejections, forKey: autoCommitRejectionKey)
    }

    /// A local-only confidence measure for subtle UI feedback.  It intentionally
    /// excludes any future Core ML score so the animation reflects learned user
    /// behaviour rather than an opaque model prediction.
    func learnedConfidence(for candidate: String, context: String?) -> Int {
        let unigrams = defaults.dictionary(forKey: unigramKey) as? [String: Int] ?? [:]
        let bigrams = defaults.dictionary(forKey: bigramKey) as? [String: Int] ?? [:]
        return score(
            candidate,
            previous: context?.last.map(String.init),
            unigrams: unigrams,
            bigrams: bigrams
        )
    }

    private func score(
        _ candidate: String,
        previous: String?,
        unigrams: [String: Int],
        bigrams: [String: Int]
    ) -> Int {
        let unigramScore = unigrams[candidate, default: 0]
        guard let previous else { return unigramScore }
        // Context matches carry substantially more weight than a global habit.
        let bigramScore = bigrams["\(previous)\(separator)\(candidate)", default: 0]
        return unigramScore + bigramScore * 8
    }

    private func learningKey(selection: String, context: String?) -> String {
        guard let previous = context?.last else { return "∅\(separator)\(selection)" }
        return "\(previous)\(separator)\(selection)"
    }
}
