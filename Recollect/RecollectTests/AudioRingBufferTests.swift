import XCTest
@testable import Recollect

final class AudioRingBufferTests: XCTestCase {
    func testRingBufferPreservesTrailingOverlapWindow() {
        let ring = AudioRingBuffer(sampleRate: 10, overlapSeconds: 0.5) // capacity = 5
        ring.append([1, 2, 3])
        XCTAssertEqual(ring.snapshot(), [1, 2, 3])

        ring.append([4, 5, 6, 7])
        XCTAssertEqual(ring.snapshot(), [3, 4, 5, 6, 7])

        ring.reset()
        XCTAssertTrue(ring.snapshot().isEmpty)
    }
}
