import SceneKit
import XCTest
@testable import NOCTIS

/// The 3D NOCTIS is the print files' own shape: the mesh must ship in the app and read back whole.
@MainActor
final class CaseModelTests: XCTestCase {
    func testThePrintedCaseShipsAndReads() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "noctis-body", withExtension: "bin"),
                                "noctis-body.bin is not in the app. Check that Resources/Model is copied.")
        let geometry = try XCTUnwrap(NoctisScene.caseGeometry(try Data(contentsOf: url)))
        let vertices = try XCTUnwrap(geometry.sources(for: .vertex).first)
        XCTAssertGreaterThan(vertices.vectorCount, 20_000)
        XCTAssertEqual(geometry.sources(for: .color).first?.vectorCount, vertices.vectorCount)
        // 9.1 cm wide, 9.2 cm tall, 8.5 cm deep, standing on y = 0.
        let (lo, hi) = geometry.boundingBox
        XCTAssertEqual(Double(hi.x - lo.x), 9.1, accuracy: 0.05)
        XCTAssertEqual(Double(hi.y - lo.y), 9.19, accuracy: 0.05)
        XCTAssertEqual(Double(lo.y), 0, accuracy: 0.01)
        XCTAssertEqual(Double(hi.z - lo.z), 8.55, accuracy: 0.1)
        XCTAssertFalse(NoctisScene.printedCase is SCNBox, "The app fell back to the plain block.")
    }

    func testABrokenFileIsRefused() {
        XCTAssertNil(NoctisScene.caseGeometry(Data("NCM1".utf8) + Data(count: 40)))
        XCTAssertNil(NoctisScene.caseGeometry(Data(count: 64)))
    }
}
