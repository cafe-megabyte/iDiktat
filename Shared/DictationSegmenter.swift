import Foundation

/// Splits a growing 16 kHz recording into overlapping windows the model can handle (at most 15 s each).
///
/// Every window carries up to 2 s of audio before and 2 s after its own part. The model hears the
/// words around each cut, so it neither drops words there nor ends the sentence at the cut; only
/// the text of the window's own part is kept (`Piece.keptFrames`). Each cut is placed at the
/// quietest 100 ms between 6 s and 10.5 s into the pending audio, which is usually a pause between
/// words, and on an encoder frame boundary, so consecutive pieces line up frame by frame.
struct DictationSegmenter {
    /// One model window and the encoder frames of it whose text belongs to this piece.
    struct Piece {
        let samples: [Float]
        let keptFrames: Range<Int>
        /// True for the first piece of a dictation.
        let isFirst: Bool
    }

    private static let rate = ParakeetTranscriber.sampleRate
    private static let frame = ParakeetTranscriber.samplesPerFrame
    /// Audio before the piece's own part (2 s, a whole number of encoder frames).
    private static let contextBefore = 25 * frame
    /// Audio after the piece's own part.
    private static let contextAfter = 2 * rate
    private static let earliestCut = 6 * rate
    private static let latestCut = rate * 21 / 2
    private static let probe = rate / 10

    /// Audio just before `pending`, already part of an earlier piece.
    private var history: [Float] = []
    private(set) var pending: [Float] = []
    private var isFirst = true

    /// Adds audio and returns any pieces that are now complete.
    mutating func append(_ samples: [Float]) -> [Piece] {
        pending.append(contentsOf: samples)
        var ready: [Piece] = []
        while pending.count >= Self.latestCut + Self.probe + Self.contextAfter {
            let cut = quietestPoint()
            ready.append(piece(samples: history + pending[..<(cut + Self.contextAfter)], length: cut))
            history = Array((history + pending[..<cut]).suffix(Self.contextBefore))
            pending.removeFirst(cut)
        }
        return ready
    }

    /// Returns the remaining audio at the end of a dictation (nil if it is too short to hold speech).
    mutating func finish() -> Piece? {
        defer {
            history = []
            pending = []
            isFirst = true
        }
        guard pending.count >= Self.rate / 4 else { return nil }
        return piece(samples: history + pending, length: pending.count)
    }

    /// A window made of `history`, then `length` samples of the piece's own part, then any context after.
    private mutating func piece(samples: [Float], length: Int) -> Piece {
        let firstFrame = history.count / Self.frame
        let lastFrame = (history.count + length + Self.frame - 1) / Self.frame
        defer { isFirst = false }
        return Piece(samples: samples, keptFrames: firstFrame..<lastFrame, isFirst: isFirst)
    }

    /// Start of the quietest 100 ms between the earliest and latest cut, rounded to an encoder frame.
    private func quietestPoint() -> Int {
        var bestStart = Self.latestCut - Self.probe
        var bestEnergy = Float.infinity
        var start = Self.earliestCut
        while start + Self.probe <= Self.latestCut {
            var energy: Float = 0
            for index in start..<(start + Self.probe) { energy += pending[index] * pending[index] }
            if energy < bestEnergy {
                bestEnergy = energy
                bestStart = start
            }
            start += Self.probe / 2
        }
        return (bestStart + Self.probe / 2) / Self.frame * Self.frame
    }
}
