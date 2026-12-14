import Foundation

/// The owner's bar (answer 13 of 13 December 2026), measured: captions' word error rate against a
/// reference, and a summary's share of a golden conversation's facts (on-device-ai.md 7.6). Used by
/// the device's own check after a model is prepared (`DeviceCheck`) and by the bench.
public enum Quality {
    /// Words as WER counts them: case and punctuation folded (NFKC, lower case), split on spaces.
    public static func words(_ text: String) -> [String] {
        let folded = text.precomposedStringWithCompatibilityMapping.lowercased()
        let kept = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) || scalar == "'" ? Character(scalar) : " "
        }
        return String(kept).split(separator: " ").map(String.init)
    }

    /// Word error rate: (substitutions + deletions + insertions) / reference words, by edit distance.
    public static func wordErrorRate(reference: String, hypothesis: String) -> Double {
        let ref = words(reference)
        let hyp = words(hypothesis)
        guard !ref.isEmpty else { return hyp.isEmpty ? 0 : 1 }
        var row = Array(0...hyp.count)
        for i in 1...ref.count {
            var previous = row[0]
            row[0] = i
            for j in stride(from: 1, through: hyp.count, by: 1) {
                let kept = row[j]
                row[j] = ref[i - 1] == hyp[j - 1] ? previous : min(previous, row[j], row[j - 1]) + 1
                previous = kept
            }
        }
        return Double(row[hyp.count]) / Double(ref.count)
    }

    /// The share of facts a text holds: a fact is a list of alternatives, present when any of them is
    /// found in the folded text.
    public static func factsShare(_ text: String, facts: [[String]]) -> Double {
        guard !facts.isEmpty else { return 1 }
        let folded = " " + words(text).joined(separator: " ") + " "
        let found = facts.filter { alternatives in
            alternatives.contains { folded.contains(" " + words($0).joined(separator: " ") + " ") }
        }
        return Double(found.count) / Double(facts.count)
    }
}
