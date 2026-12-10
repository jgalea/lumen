import XCTest
@testable import Lumen

final class CubeLUTTests: XCTestCase {
    private func cube(size n: Int, header: String = "", transform: (SIMD3<Float>) -> SIMD3<Float> = { $0 }) -> String {
        var lines = [header, "LUT_3D_SIZE \(n)"]
        lines.reserveCapacity(n * n * n + 2)
        let step = Float(n - 1)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let v = transform(SIMD3(Float(r), Float(g), Float(b)) / step)
                    lines.append("\(v.x) \(v.y) \(v.z)")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    func testReadsCommonSizes() throws {
        for n in [17, 33, 65] {
            let lut = try CubeLUT(text: cube(size: n))
            XCTAssertEqual(lut.size, n)
            XCTAssertEqual(lut.values.count, n * n * n)
            XCTAssertEqual(lut.values[0], SIMD3(0, 0, 0))
            XCTAssertEqual(lut.values[n * n * n - 1], SIMD3(1, 1, 1))
        }
    }

    func testRedChangesFastest() throws {
        let lut = try CubeLUT(text: cube(size: 3))
        XCTAssertEqual(lut.values[1], SIMD3(0.5, 0, 0))
        XCTAssertEqual(lut.values[3], SIMD3(0, 0.5, 0))
        XCTAssertEqual(lut.values[9], SIMD3(0, 0, 0.5))
    }

    func testDefaultDomainIsZeroToOne() throws {
        let lut = try CubeLUT(text: cube(size: 2))
        XCTAssertEqual(lut.domainMin, SIMD3(0, 0, 0))
        XCTAssertEqual(lut.domainMax, SIMD3(1, 1, 1))
    }

    func testReadsDomainMinAndMax() throws {
        let lut = try CubeLUT(text: cube(size: 2, header: "DOMAIN_MIN -0.1 0 0.05\nDOMAIN_MAX 1.2 1 4"))
        XCTAssertEqual(lut.domainMin, SIMD3(-0.1, 0, 0.05))
        XCTAssertEqual(lut.domainMax, SIMD3(1.2, 1, 4))
    }

    func testReadsResolveInputRange() throws {
        let lut = try CubeLUT(text: cube(size: 2, header: "LUT_3D_INPUT_RANGE 0.0 2.0"))
        XCTAssertEqual(lut.domainMin, SIMD3(repeating: 0))
        XCTAssertEqual(lut.domainMax, SIMD3(repeating: 2))
    }

    func testSkipsCommentsBlankLinesAndVendorKeywords() throws {
        let text = """
        # Made by a camera maker
        TITLE "Log to Rec.709"   # trailing comment

        LUT_IN_VIDEO_RANGE
        LUT_3D_SIZE 2
        0 0 0
        # a comment between entries
        1 0 0  # red
        0 1 0
        1 1 0
        0 0 1
        1 0 1

        0 1 1
        1 1 1
        """
        let lut = try CubeLUT(text: text)
        XCTAssertEqual(lut.title, "Log to Rec.709")
        XCTAssertEqual(lut.values.count, 8)
        XCTAssertEqual(lut.values[1], SIMD3(1, 0, 0))
    }

    func testAcceptsWindowsLineEndingsAndTabs() throws {
        let text = "LUT_3D_SIZE 2\r\n" + Array(repeating: "0.5\t0.25\t1", count: 8).joined(separator: "\r\n") + "\r\n"
        let lut = try CubeLUT(text: text)
        XCTAssertEqual(lut.values[7], SIMD3(0.5, 0.25, 1))
    }

    func testReadsBundledFixture() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "teal-orange-17", withExtension: "cube"))
        let lut = try CubeLUT(data: Data(contentsOf: url))
        XCTAssertEqual(lut.title, "Teal Orange")
        XCTAssertEqual(lut.size, 17)
        XCTAssertEqual(lut.values.count, 4913)
    }

    func testRejectsMissingSize() {
        XCTAssertThrowsError(try CubeLUT(text: "TITLE \"x\"\n0 0 0\n")) { XCTAssertEqual($0 as? CubeLUT.ParseError, .missingSize) }
        XCTAssertThrowsError(try CubeLUT(text: "# nothing here\n")) { XCTAssertEqual($0 as? CubeLUT.ParseError, .missingSize) }
    }

    func testRejectsTooFewOrTooManyEntries() {
        var text = cube(size: 3)
        text = text.split(separator: "\n").dropLast().joined(separator: "\n")
        XCTAssertThrowsError(try CubeLUT(text: text)) { XCTAssertEqual($0 as? CubeLUT.ParseError, .wrongCount(expected: 27, found: 26)) }
        XCTAssertThrowsError(try CubeLUT(text: cube(size: 3) + "\n0 0 0")) { XCTAssertEqual($0 as? CubeLUT.ParseError, .wrongCount(expected: 27, found: 28)) }
    }

    func testRejectsBadDataLines() {
        let twoValues = "LUT_3D_SIZE 2\n0 0\n"
        XCTAssertThrowsError(try CubeLUT(text: twoValues)) { XCTAssertEqual($0 as? CubeLUT.ParseError, .badLine(2)) }
        let fourValues = "LUT_3D_SIZE 2\n0 0 0 0\n"
        XCTAssertThrowsError(try CubeLUT(text: fourValues)) { XCTAssertEqual($0 as? CubeLUT.ParseError, .badLine(2)) }
        let word = "LUT_3D_SIZE 2\n0 0 0\n0.5 abc 1\n"
        XCTAssertThrowsError(try CubeLUT(text: word)) { XCTAssertEqual($0 as? CubeLUT.ParseError, .badLine(3)) }
        XCTAssertThrowsError(try CubeLUT(text: "LUT_3D_SIZE many\n")) { XCTAssertEqual($0 as? CubeLUT.ParseError, .badLine(1)) }
        XCTAssertThrowsError(try CubeLUT(text: "DOMAIN_MIN 0 0\nLUT_3D_SIZE 2\n")) { XCTAssertEqual($0 as? CubeLUT.ParseError, .badLine(1)) }
    }

    func testRejectsOneDimensionalLUTs() {
        XCTAssertThrowsError(try CubeLUT(text: "LUT_1D_SIZE 1024\n0 0 0\n")) { XCTAssertEqual($0 as? CubeLUT.ParseError, .oneDimensional) }
    }

    func testRejectsUnsupportedSizes() {
        XCTAssertThrowsError(try CubeLUT(text: "LUT_3D_SIZE 1\n0 0 0\n")) { XCTAssertEqual($0 as? CubeLUT.ParseError, .unsupportedSize(1)) }
        XCTAssertThrowsError(try CubeLUT(text: "LUT_3D_SIZE 4096\n")) { XCTAssertEqual($0 as? CubeLUT.ParseError, .unsupportedSize(4096)) }
    }

    func testRejectsInvertedDomain() {
        XCTAssertThrowsError(try CubeLUT(text: cube(size: 2, header: "DOMAIN_MIN 0 0 1\nDOMAIN_MAX 1 1 1"))) {
            XCTAssertEqual($0 as? CubeLUT.ParseError, .badDomain)
        }
    }

    func testRejectsBinaryData() {
        XCTAssertThrowsError(try CubeLUT(data: Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]))) { XCTAssertNotNil($0 as? CubeLUT.ParseError) }
    }

    func testIdentityMatchesParsedIdentity() throws {
        XCTAssertEqual(CubeLUT.identity(size: 5).values, try CubeLUT(text: cube(size: 5)).values)
    }

    func testStoreInstallsLoadsAndKeepsDifferentLUTsApart() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "LUTStoreTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LUTStore(directory: root.appending(path: "LUTs"))
        let incoming = root.appending(path: "incoming")
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)

        let source = incoming.appending(path: "Rec709.cube")
        try cube(size: 2).write(to: source, atomically: true, encoding: .utf8)
        let name = try store.install(from: source)
        XCTAssertEqual(name, "Rec709.cube")
        XCTAssertEqual(try store.load(name).size, 2)
        XCTAssertEqual(try store.install(from: source), "Rec709.cube", "the same file again reuses the stored copy")

        try cube(size: 3).write(to: source, atomically: true, encoding: .utf8)
        let second = try store.install(from: source)
        XCTAssertEqual(second, "Rec709 2.cube")
        XCTAssertEqual(try store.load(second).size, 3)
        XCTAssertEqual(try store.load(name).size, 2)

        store.remove(name)
        XCTAssertThrowsError(try store.load(name))
    }

    func testAFileReplacedUnderTheSameNameIsANewVersion() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "LUTStoreTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LUTStore(directory: root.appending(path: "LUTs"))
        let incoming = root.appending(path: "incoming")
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let source = incoming.appending(path: "Show.cube")

        try cube(size: 2).write(to: source, atomically: true, encoding: .utf8)
        let name = try store.install(from: source)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: store.url(for: name).path)
        let first = store.version(of: name)
        XCTAssertEqual(store.version(of: name), first)
        XCTAssertNotNil(first.modified)

        store.remove(name)
        XCTAssertNil(store.version(of: name).modified)
        try cube(size: 3).write(to: source, atomically: true, encoding: .utf8)
        XCTAssertEqual(try store.install(from: source), name, "the name is free again after Remove")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2_000_000)], ofItemAtPath: store.url(for: name).path)
        XCTAssertNotEqual(store.version(of: name), first)
        XCTAssertEqual(store.version(of: name).name, first.name)
    }

    func testStoreRefusesFilesThatDontParse() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "LUTStoreTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LUTStore(directory: root.appending(path: "LUTs"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let bad = root.appending(path: "notes.cube")
        try "LUT_3D_SIZE 2\n0 0 0\n".write(to: bad, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try store.install(from: bad))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(for: "notes.cube").path))
    }
}
