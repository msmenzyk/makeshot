import Foundation
import Vision

enum OCR {
    /// Recognised lines, top to bottom, or nil when Vision fails. Runs off the main thread.
    /// `language` is "auto" (Vision picks the language) or a code such as "pl-PL" or "en-US".
    static func recognizeLines(_ image: CGImage, language: String = "auto") async -> [String]? {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            if let languages = languages(for: language) {
                request.recognitionLanguages = languages
            } else {
                request.automaticallyDetectsLanguage = true
            }
            // perform is synchronous; try? reports a failed request as nil instead of a broad catch.
            guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return nil }
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }.value
    }

    /// Languages to ask Vision for, or nil to let it detect the language.
    static func languages(for pref: String) -> [String]? {
        let t = pref.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || t == "auto" ? nil : [t]
    }

    /// Language codes this macOS can recognise, for the Settings picker.
    static var supportedLanguages: [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        return (try? request.supportedRecognitionLanguages()) ?? ["en-US"]
    }

    /// Joins recognised lines. Without line breaks, words split with a hyphen at a line end are joined again.
    static func join(_ lines: [String], keepLineBreaks: Bool) -> String {
        if keepLineBreaks { return lines.joined(separator: "\n") }
        var out = ""
        for line in lines.map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if out.hasSuffix("-"), let first = line.first, first.isLowercase {
                out.removeLast()
                out += line
            } else {
                out += out.isEmpty ? line : " " + line
            }
        }
        return out
    }

    /// Repairs spaces that OCR puts into links ("https: //example. com/a" → "https://example.com/a").
    static func fixLinks(_ text: String) -> String {
        var t = text
        let fixes: [(String, String)] = [
            (#"(https?)\s*:\s*/\s*/\s*"#, "$1://"),
            (#"(?<=\b(?:https?://|www\.)[^\s]{0,200})\s*\.\s+(?=(?:com|org|net|dev|app|io|pl|eu|co|ai)\b)"#, "."),
        ]
        for (pattern, template) in fixes {
            t = t.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return t
    }

    static func links(in text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url)
            .filter { $0.scheme == "http" || $0.scheme == "https" }
    }
}
