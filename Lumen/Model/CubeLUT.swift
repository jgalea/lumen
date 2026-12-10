import Foundation
import simd

/// A 3D LUT in the Adobe/Resolve .cube format. Red changes fastest in `values`, then green, then blue.
struct CubeLUT: Equatable {
    var title: String?
    var size: Int
    var domainMin = SIMD3<Float>(0, 0, 0)
    var domainMax = SIMD3<Float>(1, 1, 1)
    var values: [SIMD3<Float>]

    static let sizes = 2...129

    enum ParseError: Error, Equatable, LocalizedError {
        case notText
        case missingSize
        case oneDimensional
        case unsupportedSize(Int)
        case badLine(Int)
        case badDomain
        case wrongCount(expected: Int, found: Int)

        var errorDescription: String? {
            switch self {
            case .notText: "The file isn't a text .cube LUT."
            case .missingSize: "The file has no LUT_3D_SIZE line."
            case .oneDimensional: "Only 3D LUTs are supported, and this one is 1D."
            case .unsupportedSize(let n): "A LUT size of \(n) isn't supported."
            case .badLine(let n): "Line \(n) couldn't be read."
            case .badDomain: "The LUT's DOMAIN_MIN must be below its DOMAIN_MAX."
            case .wrongCount(let expected, let found): "The LUT should have \(expected) entries but has \(found)."
            }
        }
    }

    init(title: String? = nil, size: Int, domainMin: SIMD3<Float> = SIMD3(0, 0, 0), domainMax: SIMD3<Float> = SIMD3(1, 1, 1), values: [SIMD3<Float>]) {
        self.title = title
        self.size = size
        self.domainMin = domainMin
        self.domainMax = domainMax
        self.values = values
    }

    static func identity(size n: Int) -> CubeLUT {
        let step = Float(n - 1)
        var values: [SIMD3<Float>] = []
        values.reserveCapacity(n * n * n)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n { values.append(SIMD3(Float(r), Float(g), Float(b)) / step) }
            }
        }
        return CubeLUT(size: n, values: values)
    }

    init(data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { throw ParseError.notText }
        try self.init(text: text)
    }

    init(text: String) throws {
        var title: String?
        var size: Int?
        var domainMin = SIMD3<Float>(0, 0, 0)
        var domainMax = SIMD3<Float>(1, 1, 1)
        var values: [SIMD3<Float>] = []

        func triple(_ fields: ArraySlice<Substring>, line: Int) throws -> SIMD3<Float> {
            let numbers = fields.compactMap { Float($0) }
            guard fields.count == 3, numbers.count == 3, numbers.allSatisfy(\.isFinite) else { throw ParseError.badLine(line) }
            return SIMD3(numbers[0], numbers[1], numbers[2])
        }

        var lineNumber = 0
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            lineNumber += 1
            var line = raw
            if let hash = line.firstIndex(of: "#") { line = line[..<hash] }
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = fields.first else { continue }

            if let c = first.utf8.first, c == UInt8(ascii: "-") || c == UInt8(ascii: ".") || (c >= UInt8(ascii: "0") && c <= UInt8(ascii: "9")) {
                guard size != nil else { throw ParseError.missingSize }
                values.append(try triple(fields[...], line: lineNumber))
                continue
            }
            switch first.uppercased() {
            case "TITLE":
                let rest = line.drop { $0 != "\"" }
                title = rest.isEmpty ? fields.dropFirst().joined(separator: " ") : String(rest.dropFirst().prefix { $0 != "\"" })
            case "LUT_3D_SIZE":
                guard fields.count == 2, let n = Int(fields[1]) else { throw ParseError.badLine(lineNumber) }
                guard Self.sizes.contains(n) else { throw ParseError.unsupportedSize(n) }
                size = n
                values.reserveCapacity(n * n * n)
            case "LUT_1D_SIZE":
                throw ParseError.oneDimensional
            case "DOMAIN_MIN":
                domainMin = try triple(fields.dropFirst(), line: lineNumber)
            case "DOMAIN_MAX":
                domainMax = try triple(fields.dropFirst(), line: lineNumber)
            case "LUT_3D_INPUT_RANGE":
                let numbers = fields.dropFirst().compactMap { Float($0) }
                guard fields.count == 3, numbers.count == 2 else { throw ParseError.badLine(lineNumber) }
                domainMin = SIMD3(repeating: numbers[0])
                domainMax = SIMD3(repeating: numbers[1])
            default:
                // Vendor keywords such as LUT_IN_VIDEO_RANGE don't change how the table is read.
                continue
            }
        }

        guard let size else { throw ParseError.missingSize }
        guard all(domainMin .< domainMax) else { throw ParseError.badDomain }
        let expected = size * size * size
        guard values.count == expected else { throw ParseError.wrongCount(expected: expected, found: values.count) }
        self.init(title: title, size: size, domainMin: domainMin, domainMax: domainMax, values: values)
    }
}

/// Imported LUTs, copied into Application Support so they survive the original file moving.
struct LUTStore {
    let directory: URL

    static let shared = LUTStore(directory: URL.applicationSupportDirectory.appending(path: "LUTs", directoryHint: .isDirectory))

    func url(for name: String) -> URL {
        directory.appending(path: name, directoryHint: .notDirectory)
    }

    /// One version of a stored file. A file replaced under the same name has a new modification date.
    struct Version: Equatable {
        let name: String
        let modified: Date?
    }

    func version(of name: String) -> Version {
        let modified = try? FileManager.default.attributesOfItem(atPath: url(for: name).path)[.modificationDate] as? Date
        return Version(name: name, modified: modified)
    }

    func load(_ name: String) throws -> CubeLUT {
        try CubeLUT(data: Data(contentsOf: url(for: name)))
    }

    /// Checks the file parses, then copies it in and returns the name it's stored under.
    /// A different LUT with the same file name is stored as "Name 2.cube" rather than replacing the first.
    func install(from source: URL) throws -> String {
        let data = try Data(contentsOf: source)
        _ = try CubeLUT(data: data)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension.isEmpty ? "cube" : source.pathExtension
        var name = source.lastPathComponent
        var n = 1
        while let existing = try? Data(contentsOf: url(for: name)) {
            if existing == data { return name }
            n += 1
            name = "\(base) \(n).\(ext)"
        }
        try data.write(to: url(for: name), options: .atomic)
        return name
    }

    static func failureMessage(for name: String) -> String {
        "The LUT \u{201C}\((name as NSString).deletingPathExtension)\u{201D} couldn't be loaded. Import it again."
    }

    func remove(_ name: String) {
        try? FileManager.default.removeItem(at: url(for: name))
    }
}
