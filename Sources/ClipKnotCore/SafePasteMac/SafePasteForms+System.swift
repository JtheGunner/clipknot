import Foundation

extension SafePasteForms {
    /// The forms as the app uses them: HTML and RTF go through the checks of the clipboard
    /// history, images through the text recognition when there is one.
    public static func standard(
        engine: SafePasteEngine = SafePasteEngine(), detector: SecretDetector = SecretDetector(),
        recognizer: (any TextRecognizing)? = nil
    ) -> SafePasteForms {
        let vetting = FlavourVetting(detector: detector)
        return SafePasteForms(
            engine: engine, detector: detector,
            acceptsMarkup: { type, data in !vetting.accepted([type: data]).isEmpty },
            markupTexts: { type, source in
                guard type == RichFlavour.html else { return [MarkupText.plainText(ofRTF: source)] }
                let decoded = MarkupText.decodingEntities(source)
                return [
                    decoded, MarkupText.removingTags(decoded, separator: ""),
                    MarkupText.removingTags(decoded, separator: " "),
                ]
            },
            imageText: recognizer.map(reading))
    }

    private static func reading(
        _ recognizer: any TextRecognizing
    ) -> @Sendable (Data) -> String? {
        { data in
            guard let image = PasteboardImage(detecting: data) else { return nil }
            // An image that cannot be read shows nothing that could be recognised.
            return try? recognizer.recognizeLines(in: image).joined(separator: "\n")
        }
    }
}
