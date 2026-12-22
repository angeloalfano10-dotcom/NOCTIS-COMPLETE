import XCTest
@testable import NOCTIS

/// The 3D NOCTIS is the print files' own shape: the mesh must ship in the app and read back whole.
final class CaseModelTests: XCTestCase {
    func testThePrintedCaseShipsAndReads() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "noctis-body", withExtension: "bin"),
                                "noctis-body.bin is not in the app. Check that Resources/Model is copied.")
        let mesh = try XCTUnwrap(WorldRenderer.caseMesh(try Data(contentsOf: url)))
        let count = mesh.vertices.count / 9
        XCTAssertGreaterThan(count, 20_000)
        XCTAssertLessThan(Int(mesh.order.max() ?? 0), count)
        // 9.1 cm wide, 9.2 cm tall, 8.5 cm deep, standing on y = 0.
        func side(_ axis: Int) -> (low: Double, high: Double) {
            let all = stride(from: axis, to: mesh.vertices.count, by: 9).map { Double(mesh.vertices[$0]) }
            return (all.min() ?? 0, all.max() ?? 0)
        }
        let x = side(0), y = side(1), z = side(2)
        XCTAssertEqual(x.high - x.low, 9.1, accuracy: 0.05)
        XCTAssertEqual(y.high - y.low, 9.19, accuracy: 0.05)
        XCTAssertEqual(y.low, 0, accuracy: 0.01)
        XCTAssertEqual(z.high - z.low, 8.55, accuracy: 0.1)
    }

    func testTheAlpsShip() {
        XCTAssertNotNil(Bundle.main.url(forResource: "alps", withExtension: "bin"), "The mountains behind every page are missing.")
    }

    func testABrokenFileIsRefused() {
        XCTAssertNil(WorldRenderer.caseMesh(Data("NCM1".utf8) + Data(count: 40)))
        XCTAssertNil(WorldRenderer.caseMesh(Data(count: 64)))
    }
}
