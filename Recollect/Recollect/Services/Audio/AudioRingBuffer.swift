import Foundation

/// Fixed-capacity ring buffer holding the trailing 2.0 seconds of 16 kHz mono Float32 PCM samples
/// so consecutive 5-minute chunks overlap seamlessly without clipping words across boundaries.
public final class AudioRingBuffer: @unchecked Sendable {
    private var storage: [Float]
    private var writeIndex: Int = 0
    private var count: Int = 0
    public let capacity: Int

    public init(sampleRate: Int = 16_000, overlapSeconds: Double = 2.0) {
        self.capacity = max(1, Int(Double(sampleRate) * overlapSeconds))
        self.storage = Array(repeating: 0, count: self.capacity)
    }

    public func append(_ samples: UnsafeBufferPointer<Float>) {
        for sample in samples {
            storage[writeIndex] = sample
            writeIndex = (writeIndex + 1) % capacity
            if count < capacity { count += 1 }
        }
    }

    public func append(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { append($0) }
    }

    public func snapshot() -> [Float] {
        guard count > 0 else { return [] }
        if count < capacity {
            return Array(storage[0..<count])
        }
        var result = [Float]()
        result.reserveCapacity(capacity)
        result.append(contentsOf: storage[writeIndex..<capacity])
        result.append(contentsOf: storage[0..<writeIndex])
        return result
    }

    public func reset() {
        writeIndex = 0
        count = 0
    }
}
