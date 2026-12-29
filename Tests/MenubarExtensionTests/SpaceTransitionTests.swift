import XCTest
@testable import MenubarExtension

final class SpaceTransitionTests: XCTestCase {
    @MainActor
    func testMissingFramesDoNotRetractAnAlreadyHiddenGroup() async throws {
        let missing = SpacerPlacement(ready: false, length: 10_000, actualWidth: 0, displayWidth: 0)
        let settled = SpacerPlacement(ready: true, length: 10_000, actualWidth: 10_000, displayWidth: 1512)
        var frames = [missing, missing, settled].makeIterator()
        let result = try await SpacerPlacement.restore(delays: [.zero, .zero]) {
            frames.next() ?? .unsettled
        } expand: { _ in
            XCTFail("A Space switch should leave a working spacer untouched")
        }
        XCTAssertTrue(result)
    }

    @MainActor
    func testReassertsSpacerWhenWindowServerLosesTheRequestedWidth() async throws {
        for length: CGFloat in [1, 10_000] {
            var width: CGFloat = 1
            var requestedLength = length
            let restored = try await SpacerPlacement.restore(delays: [.zero]) {
                SpacerPlacement(ready: true, length: requestedLength, actualWidth: width, displayWidth: 1512)
            } expand: { newWidth in
                guard requestedLength != newWidth else { return }
                requestedLength = newWidth
                width = newWidth
            }
            XCTAssertTrue(restored)
            XCTAssertGreaterThan(width, 1512)
        }
    }

    @MainActor
    func testSeparatedControlsStopRetryingAndNeverExpandInTheWrongPlace() async throws {
        var reads = 0
        let confirmed = try await SpacerPlacement.restore(delays: [.zero, .zero]) {
            reads += 1
            return SpacerPlacement(ready: false, length: 1, actualWidth: 1, displayWidth: 1728)
        } expand: { _ in
            XCTFail("Do not hide an unrelated group")
        }
        XCTAssertFalse(confirmed)
        XCTAssertLessThanOrEqual(reads, 3)
    }

    @MainActor
    func testExplicitRevealCancelsPendingRestoration() async {
        let check = Task { @MainActor in
            try await SpacerPlacement.restore {
                .expand(10_000)
            } expand: { _ in
                XCTFail("A canceled check must not hide the icons again")
            }
        }
        check.cancel()
        do {
            _ = try await check.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testEmptyCapturesAreRejectedWithoutRejectingRealAppArtwork() {
        func inspect(_ bytes: [UInt8], capture: Bool = true) -> IconPixels {
            bytes.withUnsafeBufferPointer { IconPixels($0, capture: capture) }
        }
        XCTAssertEqual(inspect([0, 0, 0, 0]), .empty)
        XCTAssertEqual(inspect([149, 154, 163, 255, 151, 154, 164, 255]), .empty)
        XCTAssertEqual(inspect([32, 32, 32, 32, 0, 0, 0, 0]), .empty)
        XCTAssertEqual(inspect([0, 0, 0, 0, 255, 255, 255, 255]), .template)
        XCTAssertEqual(inspect([0, 0, 0, 0, 0, 0, 0, 255]), .template)
        XCTAssertEqual(inspect([255, 0, 0, 255, 0, 0, 255, 255]), .original)
        XCTAssertEqual(inspect([160, 0, 255, 255], capture: false), .original)
    }
}
