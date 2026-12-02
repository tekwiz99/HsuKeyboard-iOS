import Foundation

#if canImport(CoreML)
import CoreML

/// Optional Core ML candidate reranker.
///
/// A future `HsuTinyRanker.mlmodel` is expected to accept three string inputs
/// named `context`, `code`, and `candidate`, then return a scalar `score`.
/// It is evaluated only for candidates already allowed by the Hsu dictionary;
/// the model never gets to invent a character that does not match the code.
final class HsuCoreMLCandidateRanker {
    private let model: MLModel?

    init() {
        guard let url = Bundle.module.url(forResource: "HsuTinyRanker", withExtension: "mlmodelc") else {
            model = nil
            return
        }
        model = try? MLModel(contentsOf: url)
    }

    func scores(candidates: [String], code: String, context: String?) -> [String: Double]? {
        guard let model else { return nil }
        var scores: [String: Double] = [:]
        for candidate in candidates {
            guard let input = try? MLDictionaryFeatureProvider(dictionary: [
                "context": context ?? "",
                "code": code,
                "candidate": candidate,
            ]),
            let output = try? model.prediction(from: input),
            let score = output.featureValue(for: "score")?.doubleValue else {
                return nil
            }
            scores[candidate] = score
        }
        return scores
    }
}
#else
/// Keeps non-Apple builds parseable; iOS uses the Core ML implementation above.
final class HsuCoreMLCandidateRanker {
    func scores(candidates: [String], code: String, context: String?) -> [String: Double]? { nil }
}
#endif
