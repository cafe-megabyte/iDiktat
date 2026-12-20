import Foundation

/// Owns the Parakeet model and runs all recognition strictly in order on one background queue.
/// Used by the keyboard (keyboard mode) and by the app (app mode, probe dictation).
/// Every completion handler is called on the main thread.
final class TranscriptionWorker: @unchecked Sendable {
    private let queue: DispatchQueue
    /// Only touched on `queue`.
    private var transcriber: ParakeetTranscriber?

    init(label: String) {
        queue = DispatchQueue(label: label, qos: .userInitiated)
    }

    /// Loads the model; the completion receives the load time in seconds.
    func load(from directory: URL, completion: @escaping (Result<TimeInterval, Error>) -> Void) {
        queue.async {
            let started = Date()
            let result = Result { try ParakeetTranscriber(modelDirectory: directory) }
            if case .success(let transcriber) = result { self.transcriber = transcriber }
            let outcome = result.map { _ in Date().timeIntervalSince(started) }
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    /// Frees the model's memory.
    func unload() {
        queue.async {
            self.transcriber = nil
        }
    }

    /// Transcribes one piece of a dictation. The first piece's text has no leading space.
    func transcribe(_ piece: DictationSegmenter.Piece, completion: @escaping (Result<String, Error>) -> Void) {
        queue.async {
            let result: Result<String, Error>
            if let transcriber = self.transcriber {
                result = Result {
                    let text = try transcriber.transcribe(piece.samples, keeping: piece.keptFrames)
                    return piece.isFirst ? String(text.drop(while: { $0 == " " })) : text
                }
            } else {
                result = .failure(ParakeetTranscriber.TranscriberError.notReady)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
