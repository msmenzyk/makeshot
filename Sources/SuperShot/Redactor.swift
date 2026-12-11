import Foundation
import Vision

/// Finds sensitive text in a screenshot (emails, keys, account and phone numbers) with local OCR.
enum Redactor {
    struct Hit: Equatable {
        let kind: String
        let range: Range<String.Index>
    }

    /// Ordered from most to least specific; overlapping matches keep the first one.
    static let patterns: [(kind: String, regex: String)] = [
        ("email", #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#),
        ("key", #"\b(?:sk-(?:ant-|proj-)?[A-Za-z0-9_-]{16,}|xox[abprs]-[A-Za-z0-9-]{10,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{30,})"#),
        ("iban", #"\b[A-Z]{2}\d{2}(?:[ ]?[A-Z0-9]{4}){3,7}(?:[ ]?[A-Z0-9]{1,4})?\b"#),
        ("account", #"\b\d{2}(?:[ ]?\d{4}){6}\b"#),
        ("card", #"\b(?:\d{4}[ -]?){3}\d{1,4}\b"#),
        ("ip", #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#),
        ("phone", #"(?<![\w.])\+?\d[\d ()-]{7,}\d\b"#),
        // Long random-looking tokens: at least 32 characters with both letters and digits.
        ("token", #"\b(?=[A-Za-z0-9_-]*\d)(?=[A-Za-z0-9_-]*[A-Za-z])[A-Za-z0-9_-]{32,}\b"#),
    ]

    static func find(in text: String) -> [Hit] {
        var hits: [Hit] = []
        for (kind, pattern) in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(m.range, in: text) else { continue }
                // Phone numbers need at least 9 digits, so dates and prices stay readable.
                if kind == "phone", text[r].filter(\.isNumber).count < 9 { continue }
                if hits.contains(where: { $0.range.overlaps(r) }) { continue }
                hits.append(Hit(kind: kind, range: r))
            }
        }
        return hits
    }

    /// Rectangles to cover, in image pixels with a top-left origin, padded a little.
    static func rects(in image: CGImage) async -> [CGRect] {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false // keys and numbers must stay as they are
            guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return [] }
            let w = CGFloat(image.width), h = CGFloat(image.height)
            var out: [CGRect] = []
            for obs in request.results ?? [] {
                guard let cand = obs.topCandidates(1).first else { continue }
                for hit in find(in: cand.string) {
                    guard let box = try? cand.boundingBox(for: hit.range)?.boundingBox else { continue }
                    let r = CGRect(x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h)
                    out.append(r.insetBy(dx: -6, dy: -5).integral)
                }
            }
            return out
        }.value
    }
}
