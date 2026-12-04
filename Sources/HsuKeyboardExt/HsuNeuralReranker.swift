import Foundation
import CChineseIMELM

/// Apache-2.0 Chinese IME LM adapter.  The model only scores candidates that
/// Hsu parsing has already accepted; it never generates text or sends input
/// off-device.
final class HsuNeuralReranker {
    private var model: OpaquePointer?
    private var reranker: OpaquePointer?

    init() {
        guard let url = Bundle.module.url(forResource: "sentence-model", withExtension: "safetensors"),
              let data = try? Data(contentsOf: url) else {
            return
        }
        var loadedModel: OpaquePointer?
        let loadStatus = data.withUnsafeBytes { bytes in
            cimelm_model_load(bytes.bindMemory(to: UInt8.self).baseAddress, data.count, &loadedModel)
        }
        guard loadStatus == CIMELM_STATUS_OK, let loadedModel else { return }

        var loadedReranker: OpaquePointer?
        guard cimelm_reranker_new(loadedModel, &loadedReranker) == CIMELM_STATUS_OK,
              let loadedReranker else {
            cimelm_model_free(loadedModel)
            return
        }
        model = loadedModel
        reranker = loadedReranker
    }

    deinit {
        cimelm_reranker_free(reranker)
        cimelm_model_free(model)
    }

    /// Returns mean character log probabilities for at most nine candidate
    /// strings. The caller combines them with its own dictionary and personal
    /// learning scores.
    func scores(candidates: [String], context: String?) -> [String: Double]? {
        guard let reranker, !candidates.isEmpty else { return nil }
        let requested = Array(candidates.prefix(9))
        let allocated = requested.map { value in
            value.withCString { strdup($0) }
        }
        guard allocated.allSatisfy({ $0 != nil }) else {
            allocated.forEach { free($0) }
            return nil
        }
        defer { allocated.forEach { free($0) } }

        let candidateValues = zip(requested, allocated).map { candidate, pointer in
            cimelm_str(data: UnsafePointer(pointer!), len: candidate.lengthOfBytes(using: .utf8))
        }
        var output = Array(repeating: Float.zero, count: candidateValues.count)
        let text = context ?? ""
        let status = text.withCString { textPointer in
            candidateValues.withUnsafeBufferPointer { candidatePointer in
                output.withUnsafeMutableBufferPointer { scorePointer in
                    cimelm_reranker_log_probabilities(
                        reranker,
                        cimelm_str(data: textPointer, len: text.lengthOfBytes(using: .utf8)),
                        candidatePointer.baseAddress,
                        candidateValues.count,
                        scorePointer.baseAddress
                    )
                }
            }
        }
        guard status == CIMELM_STATUS_OK else { return nil }
        return Dictionary(uniqueKeysWithValues: zip(requested, output.map(Double.init)))
    }
}
