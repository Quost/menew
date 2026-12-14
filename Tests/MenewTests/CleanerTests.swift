import XCTest
@testable import Menew

// O Cleaner mexe em arquivos do usuário: o que ele considera "cópia" e "grande" precisa estar certo.
// Tudo aqui roda numa pasta temporária; nada toca a pasta pessoal de verdade.

final class CleanerTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("menew-cleaner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // /var é um link para /private/var: o enumerador devolve o caminho real e a pasta "Library" só é
        // pulada se os dois caminhos forem iguais (numa pasta pessoal real não há link).
        // `resolvingSymlinksInPath` tira o /private, então usa `realpath`.
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let real = realpath(dir.path, &buffer) != nil ? String(cString: buffer) : dir.path
        home = URL(fileURLWithPath: real, isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func write(_ name: String, byte: UInt8, count: Int = 1_100_000, created: Date? = nil) throws -> URL {
        let url = home.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: byte, count: count).write(to: url)
        if let created { try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: url.path) }
        return url
    }

    func testDigestIsEqualOnlyForIdenticalContent() throws {
        let a = try write("a.bin", byte: 1)
        let b = try write("b.bin", byte: 1)
        let c = try write("c.bin", byte: 2)
        XCTAssertEqual(Cleaner.digest(a, limit: nil), Cleaner.digest(b, limit: nil))
        XCTAssertNotEqual(Cleaner.digest(a, limit: nil), Cleaner.digest(c, limit: nil))
        XCTAssertNil(Cleaner.digest(home.appendingPathComponent("missing"), limit: nil))
    }

    func testDigestWithLimitOnlyLooksAtThePrefix() throws {
        let a = try write("a.bin", byte: 1, count: 200_000)
        let url = home.appendingPathComponent("b.bin")
        var data = Data(repeating: 1, count: 100_000)
        data.append(Data(repeating: 9, count: 100_000))
        try data.write(to: url)
        XCTAssertEqual(Cleaner.digest(a, limit: 100_000), Cleaner.digest(url, limit: 100_000))
        XCTAssertNotEqual(Cleaner.digest(a, limit: nil), Cleaner.digest(url, limit: nil))
    }

    func testSizeOfAFolderSumsItsFiles() throws {
        _ = try write("dir/one.bin", byte: 1, count: 100_000)
        _ = try write("dir/sub/two.bin", byte: 2, count: 100_000)
        let total = Cleaner.size(of: home.appendingPathComponent("dir"))
        XCTAssertGreaterThanOrEqual(total, 200_000)
        XCTAssertEqual(Cleaner.size(of: home.appendingPathComponent("missing")), 0)
    }

    func testDuplicatesKeepTheOldestAndListOnlyTheCopies() throws {
        let old = Date(timeIntervalSince1970: 1_600_000_000)
        let new = Date(timeIntervalSince1970: 1_700_000_000)
        let original = try write("a.bin", byte: 7, created: old)
        let copy = try write("Docs/copy.bin", byte: 7, created: new)
        _ = try write("different.bin", byte: 8)   // mesmo tamanho, conteúdo diferente
        let r = Cleaner.walkHome(home)
        let listed = r.duplicates.items.map(\.0.lastPathComponent)
        XCTAssertEqual(listed, ["copy.bin"])
        XCTAssertNotEqual(listed.first, original.lastPathComponent)
        XCTAssertEqual(r.duplicates.notes[r.duplicates.items[0].0]?.hasSuffix("a.bin"), true)
        XCTAssertTrue(r.duplicates.review, "duplicates always go to the Trash for review, never straight to deletion")
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "scanning must not delete anything")
    }

    func testLibraryApplicationsAndHiddenFilesAreSkipped() throws {
        _ = try write("a.bin", byte: 5)
        _ = try write("Library/x.bin", byte: 5)
        _ = try write("Applications/y.bin", byte: 5)
        _ = try write(".hidden/z.bin", byte: 5)
        let r = Cleaner.walkHome(home)
        XCTAssertTrue(r.duplicates.items.isEmpty, "unexpected: \(r.duplicates.items.map(\.0.path)) in \(home.path)")
    }

    func testSmallFilesAreNeverDuplicates() throws {
        _ = try write("s1.bin", byte: 3, count: 1_000)
        _ = try write("s2.bin", byte: 3, count: 1_000)
        XCTAssertTrue(Cleaner.walkHome(home).duplicates.items.isEmpty)
    }

    func testRecentDownloadsAreNotListed() throws {
        _ = try write("fresh.bin", byte: 1, count: 10_000)
        XCTAssertTrue(Cleaner.oldDownloads(home).isEmpty)
    }
}
