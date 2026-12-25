import Foundation
import NaturalLanguage

/// Fits recognized text to the text it is inserted after.
///
/// The model writes every dictation as if it began a new sentence. When the text before the cursor
/// ends an unfinished sentence (for example because the user deleted the full stop the model put
/// in at a pause), the first word is written in lowercase instead, unless it is a German noun, a
/// name, "I" or an acronym. Uses only on-device NaturalLanguage tagging.
enum DictationJoiner {
    /// Adapts the first piece of a dictation to the text before the cursor.
    static func first(_ text: String, after before: String?) -> String {
        // A later piece can come first when the first one held no speech; it starts with a space.
        let words = String(text.drop(while: { $0 == " " }))
        guard !words.isEmpty else { return words }
        let before = before ?? ""
        // The character that decides the case: the last one before the cursor, ignoring spaces.
        let decisive = before.reversed()
            .drop(while: { $0 == " " || $0 == "\t" })
            .first(where: { !closingMarks.contains($0) })
        let startsSentence = startsListItem(before)
            || decisive.map { sentenceEnds.contains($0) || $0.isNewline } ?? true

        let fitted = startsSentence ? capitalizingFirstLetter(words) : lowercasingFirstWord(words, context: before)
        if let last = before.last, !last.isWhitespace { return " " + fitted }
        return fitted
    }

    /// Adapts a later piece of the same dictation to the piece before it: a punctuation mark the
    /// model wrote on both sides of a cut appears only once.
    static func next(_ text: String, afterPiece previous: String) -> String {
        guard let last = previous.last, punctuation.contains(last) else { return text }
        let start = text.drop(while: { $0 == " " })
        guard start.first == last else { return text }
        return String(start.dropFirst())
    }

    /// What to change at the end of a dictation, given the text it was inserted before.
    struct Ending: Equatable {
        /// Remove the full stop the model put at the end.
        var dropFullStop = false
        /// Add a space, because a word follows right after the cursor.
        var addSpace = false
    }

    /// The model ends every dictation with a full stop. When more text follows on the same line
    /// (the user replaced or inserted a word inside a sentence), that full stop goes; `?` and `!`
    /// stay, because the model only writes them when it heard them. A line break or nothing at
    /// all after the cursor ends the dictation as it is.
    static func ending(of inserted: String, before after: String?) -> Ending {
        let rest = (after ?? "").drop(while: { $0 == " " || $0 == "\t" })
        guard let next = rest.first, !next.isNewline else { return Ending() }
        let endsWithFullStop = inserted.hasSuffix(".") && !inserted.hasSuffix("..")
        let wordFollows = after?.first.map { $0.isLetter || $0.isNumber } ?? false
        return Ending(dropFullStop: endsWithFullStop, addSpace: wordFollows)
    }

    private static let sentenceEnds: Set<Character> = [".", "!", "?"]
    /// Closing quotes and brackets after a full stop still end the sentence: `."` or `.)`.
    private static let closingMarks: Set<Character> = ["\"", "'", "”", "’", "“", "«", "»", ")", "]"]
    private static let punctuation: Set<Character> = [".", ",", ";", ":", "!", "?"]

    /// True if the cursor's line holds only a list marker (`- ` or `* `). A dash inside a sentence
    /// does not count: the sentence goes on after it.
    private static func startsListItem(_ before: String) -> Bool {
        let line = before.suffix(from: before.lastIndex(where: \.isNewline).map(before.index(after:)) ?? before.startIndex)
        return ["-", "*"].contains(line.trimmingCharacters(in: .whitespaces))
    }

    private static func capitalizingFirstLetter(_ text: String) -> String {
        guard let index = text.firstIndex(where: { $0.isLetter }) else { return text }
        return text.replacingCharacters(in: index...index, with: text[index].uppercased())
    }

    private static func lowercasingFirstWord(_ text: String, context before: String) -> String {
        guard let start = text.firstIndex(where: { $0.isLetter }) else { return text }
        let end = text[start...].firstIndex(where: { !$0.isLetter && $0 != "'" && $0 != "’" }) ?? text.endIndex
        let word = text[start..<end]
        guard word.first?.isUppercase == true, !keepsCapital(word, in: text, at: start, context: before) else {
            return text
        }
        return text.replacingCharacters(in: start...start, with: text[start].lowercased())
    }

    /// True if the word is written with a capital letter in the middle of a sentence too.
    private static func keepsCapital(_ word: Substring, in text: String, at start: String.Index, context before: String) -> Bool {
        // "I", "I'm", "I'll" and acronyms such as "USA" or "iOS"-style mixed case.
        if word == "I" || word.hasPrefix("I'") || word.hasPrefix("I’") { return true }
        if word.dropFirst().contains(where: { $0.isUppercase }) { return true }

        // Tag the word in its sentence: the end of the text before plus the dictated text.
        let context = String(before.suffix(200))
        let joined = context + (context.last?.isWhitespace == false ? " " : "") + text
        let offset = joined.count - text.count + text.distance(from: text.startIndex, to: start)
        let position = joined.index(joined.startIndex, offsetBy: offset)

        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.german, .english]
        recognizer.processString(joined)
        let language = recognizer.dominantLanguage ?? .german

        let tagger = NLTagger(tagSchemes: [.lexicalClass, .nameType])
        tagger.string = joined
        tagger.setLanguage(language, range: joined.startIndex..<joined.endIndex)
        let lexicalClass = tagger.tag(at: position, unit: .word, scheme: .lexicalClass).0
        let nameType = tagger.tag(at: position, unit: .word, scheme: .nameType).0
        let isName = lexicalClass == .noun && [.personalName, .placeName, .organizationName].contains(nameType)
        if isName { return true }
        guard language == .german, lexicalClass == .noun else { return false }

        // The tagger leans towards "noun" for any capitalized word. A verb such as "Zuzuschauen"
        // shows its true class once it is written in lowercase.
        let lowered = joined.replacingCharacters(in: position...position, with: joined[position].lowercased())
        let check = NLTagger(tagSchemes: [.lexicalClass])
        check.string = lowered
        check.setLanguage(language, range: lowered.startIndex..<lowered.endIndex)
        let loweredPosition = lowered.index(lowered.startIndex, offsetBy: offset)
        return check.tag(at: loweredPosition, unit: .word, scheme: .lexicalClass).0 != .verb
    }
}
