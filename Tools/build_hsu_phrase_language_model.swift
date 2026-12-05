import Foundation

struct Phrase: Codable {
    let text: String
    let score: Int
}

struct PhraseModel: Codable {
    let format: Int
    let source: String
    let codes: [String: [Phrase]]
}

guard CommandLine.arguments.count == 4 else {
    fputs("usage: build_hsu_phrase_language_model.swift phrase.occ BPMFMappings.txt output.json\n", stderr)
    exit(2)
}

let occurrenceURL = URL(fileURLWithPath: CommandLine.arguments[1])
let mappingsURL = URL(fileURLWithPath: CommandLine.arguments[2])
let outputURL = URL(fileURLWithPath: CommandLine.arguments[3])

let hsuKey: [Character: String] = [
    "ㄅ": "b", "ㄆ": "p", "ㄇ": "m", "ㄈ": "f", "ㄉ": "d", "ㄊ": "t",
    "ㄋ": "n", "ㄌ": "l", "ㄍ": "g", "ㄎ": "k", "ㄏ": "h", "ㄐ": "j",
    "ㄑ": "v", "ㄒ": "c", "ㄓ": "j", "ㄔ": "v", "ㄕ": "c", "ㄖ": "r",
    "ㄗ": "z", "ㄘ": "a", "ㄙ": "s", "ㄧ": "e", "ㄨ": "x", "ㄩ": "u",
    "ㄚ": "y", "ㄛ": "h", "ㄜ": "g", "ㄝ": "e", "ㄞ": "i", "ㄟ": "a",
    "ㄠ": "w", "ㄡ": "o", "ㄢ": "m", "ㄣ": "n", "ㄤ": "k", "ㄥ": "l",
    "ㄦ": "l",
]
let toneKey: [Character: String] = ["˙": "s", "ˊ": "d", "ˇ": "f", "ˋ": "j"]

var occurrences: [String: Int] = [:]
for line in try String(contentsOf: occurrenceURL, encoding: .utf8).split(whereSeparator: \.isNewline) {
    let parts = line.split(separator: " ", maxSplits: 1)
    guard parts.count == 2, let count = Int(parts[1]) else { continue }
    occurrences[String(parts[0])] = count
}

func syllable(_ reading: Substring) -> (base: String, tone: String)? {
    var base = ""
    var tone: String?
    for character in reading {
        if let key = hsuKey[character] {
            base += key
        } else if let key = toneKey[character] {
            tone = key
        } else {
            return nil
        }
    }
    guard !base.isEmpty else { return nil }
    return (base, tone ?? "_")
}

func toneFreeSurface(_ syllables: [(base: String, tone: String)]) -> String {
    syllables.map(\.base).joined()
}

var candidatesByCode: [String: [String: Int]] = [:]
for line in try String(contentsOf: mappingsURL, encoding: .utf8).split(whereSeparator: \.isNewline) {
    let parts = line.split(separator: " ")
    guard let wordPart = parts.first else { continue }
    let word = String(wordPart)
    guard word.count >= 2,
          word.count <= 5,
          let frequency = occurrences[word], frequency >= 10,
          parts.count == word.count + 1 else { continue }
    let readings = parts.dropFirst()
    let optionalSyllables = readings.map { syllable($0) }
    guard !optionalSyllables.contains(where: { $0 == nil }) else { continue }
    let syllables = optionalSyllables.compactMap { $0 }
    let surface = toneFreeSurface(syllables)
    candidatesByCode[surface, default: [:]][word] = max(
        candidatesByCode[surface]?[word] ?? 0,
        frequency
    )
}

var codes: [String: [Phrase]] = [:]
for (code, candidates) in candidatesByCode {
    let phrases = candidates.map { Phrase(text: $0.key, score: $0.value) }
    let sorted = phrases.sorted { lhs, rhs in
        lhs.score == rhs.score ? lhs.text < rhs.text : lhs.score > rhs.score
    }
    codes[code] = Array(sorted.prefix(8))
}
let data = try JSONEncoder().encode(PhraseModel(
    format: 1,
    source: "McBopomofo phrase.occ + BPMFMappings.txt",
    codes: codes
))
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try data.write(to: outputURL, options: .atomic)
print("wrote \(codes.count) mobile phrase-code entries")
