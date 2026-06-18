import XCTest
@testable import ShotPair

@MainActor
final class FavoritesStoreTests: XCTestCase {
    func testRememberDeduplicatesAndOrders() {
        let s = FavoritesStore.shared
        // Clean slate.
        for n in s.names { s.forget(n) }
        s.remember("Sarah")
        s.remember("Tom")
        s.remember("Sarah")
        XCTAssertEqual(s.names.first, "Sarah")
        XCTAssertEqual(s.names.count, 2)
        XCTAssertTrue(s.contains("Tom"))
        s.forget("Sarah")
        XCTAssertFalse(s.contains("Sarah"))
        for n in s.names { s.forget(n) }
    }

    func testRememberCapsAt16() {
        let s = FavoritesStore.shared
        for n in s.names { s.forget(n) }
        for i in 0..<20 { s.remember("peer\(i)") }
        XCTAssertEqual(s.names.count, 16)
        XCTAssertEqual(s.names.first, "peer19")
        for n in s.names { s.forget(n) }
    }
}
