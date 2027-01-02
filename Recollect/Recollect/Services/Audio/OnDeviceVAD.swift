import Foundation

/// Lightweight on-device Voice Activity Detector (energy + zero-crossing speech-band gate)
/// used on chunk close in Ambient Mode to discard silent pocket chunks (<3s speech) locally
/// before syncing to the MacBook Air M2. Can be swapped for CoreML Silero VAD seamlessly.
public struct OnDeviceVAD: Sendable {
    public let rmsThreshold: Float
    public let frameDurationSeconds: Double

    public init(rmsThreshold: Float = 0.012, frameDurationSeconds: Double = 0.03) {
        self.rmsThreshold = rmsThreshold
        self.frameDurationSeconds = frameDurationSeconds
    }

    public func isSpeechFrame(rms: Float, zeroCrossingRate: Float) -> Bool {
        // Human speech typically sits in moderate ZCR (0.02..0.35) above the noise floor.
        rms >= rmsThreshold && zeroCrossingRate >= 0.015 && zeroCrossingRate <= 0.40
    }

    public func analyze(samples: UnsafeBufferPointer<Float>, sampleRate: Double) -> (rms: Float, speechSeconds: Double) {
        guard !samples.isEmpty else { return (0, 0) }
        var sumSq: Float = 0
        var zeroCrossings = 0
        var prev: Float = samples[0]

        for i in 0..<samples.count {
            let s = samples[i]
            sumSq += s * s
            if (s >= 0 && prev < 0) || (s < 0 && prev >= 0) {
                zeroCrossings += 1
            }
            prev = s
        }

        let rms = sqrt(sumSq / Float(samples.count))
        let zcr = Float(zeroCrossings) / Float(samples.count)
        let duration = Double(samples.count) / sampleRate
        let speech = isSpeechFrame(rms: rms, zeroCrossingRate: zcr) ? duration : 0
        return (rms, speech)
    }
}
