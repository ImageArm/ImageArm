import XCTest
@testable import ImageArm

final class ToolManagerTests: XCTestCase {

    var toolManager: ToolManager!

    override func setUp() {
        super.setUp()
        toolManager = ToolManager()
    }

    // MARK: - find()

    func testFindReturnsStringOrNil() {
        // find() doit retourner un chemin ou nil, jamais crasher
        let result = toolManager.find("pngquant")
        if let path = result {
            XCTAssertFalse(path.isEmpty)
            XCTAssertTrue(FileManager.default.isExecutableFile(atPath: path))
        }
    }

    func testFindUnknownToolReturnsNil() {
        XCTAssertNil(toolManager.find("outil_inexistant_xyz"))
    }

    func testFindMozJpegTranMatchesFind() {
        XCTAssertEqual(toolManager.findMozJpegTran(), toolManager.find("jpegtran"))
    }

    // MARK: - allTools()

    func testAllToolsCount() {
        let tools = toolManager.allTools()
        XCTAssertEqual(tools.count, 9) // pngquant, oxipng, cjpeg, jpegtran, svgo, cwebp, gifsicle, tiffutil, iconutil
    }

    func testAllToolsHaveNames() {
        for tool in toolManager.allTools() {
            XCTAssertFalse(tool.name.isEmpty, "Outil sans nom détecté")
        }
    }

    func testAllToolsHaveInstallCommands() {
        for tool in toolManager.allTools() {
            XCTAssertFalse(tool.installCommand.isEmpty, "Outil \(tool.name) sans commande d'installation")
        }
    }

    func testToolInfoIsAvailable() {
        let tool = ToolManager.ToolInfo(name: "test", path: "/usr/bin/true", installCommand: "brew install test")
        XCTAssertTrue(tool.isAvailable)

        let missing = ToolManager.ToolInfo(name: "test", path: nil, installCommand: "brew install test")
        XCTAssertFalse(missing.isAvailable)
    }

    // MARK: - Outils droppés absents

    func testDroppedToolsNotInList() {
        let names = toolManager.allTools().map(\.name)
        XCTAssertFalse(names.contains("advpng"))
        XCTAssertFalse(names.contains("jpegoptim"))
        XCTAssertFalse(names.contains("pngcrush")) // retiré du pipeline PNG en v1.3.0
    }

    func testDroppedToolsNotFound() {
        XCTAssertNil(toolManager.find("advpng"))
        XCTAssertNil(toolManager.find("jpegoptim"))
    }

    // MARK: - Dossier courant

    func testInstalledAppIgnoresToolsOfCurrentDirectory() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bin = folder.appendingPathComponent("tools/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: bin.appendingPathComponent("tiffutil").path)
        let previous = FileManager.default.currentDirectoryPath
        defer {
            FileManager.default.changeCurrentDirectoryPath(previous)
            try? FileManager.default.removeItem(at: folder)
        }
        XCTAssertTrue(FileManager.default.changeCurrentDirectoryPath(folder.path))

        XCTAssertEqual(ToolManager().find("tiffutil"), "/usr/bin/tiffutil")
        let paths = ToolManager.searchPaths(isBundle: true)
        XCTAssertFalse(paths.contains { $0.hasPrefix(FileManager.default.currentDirectoryPath) })
        XCTAssertTrue(paths.contains("/opt/homebrew/bin"))
        XCTAssertTrue(paths.contains("/usr/local/bin"))
    }

    func testDevelopmentStillSearchesCurrentDirectoryFirst() {
        XCTAssertEqual(ToolManager.searchPaths(isBundle: false).first,
                       FileManager.default.currentDirectoryPath + "/tools/bin")
    }
}
