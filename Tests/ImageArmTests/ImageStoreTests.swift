import XCTest
import ImageIO
import CoreGraphics
@testable import ImageArm

/// Tests pour ImageStore — addFiles, filtrage, propriétés calculées
@MainActor
final class ImageStoreTests: XCTestCase {

    private var store: ImageStore!
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        store = ImageStore()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        super.tearDown()
    }

    // MARK: - addFiles

    func testAddFilesWithSupportedExtensions() throws {
        let png = tempDir.appendingPathComponent("image.png")
        let jpg = tempDir.appendingPathComponent("photo.jpg")
        try "fake".write(to: png, atomically: true, encoding: .utf8)
        try "fake".write(to: jpg, atomically: true, encoding: .utf8)

        store.addFiles(urls: [png, jpg])
        XCTAssertEqual(store.files.count, 2)
    }

    func testAddFilesFiltersUnsupported() throws {
        let png = tempDir.appendingPathComponent("image.png")
        let txt = tempDir.appendingPathComponent("readme.txt")
        let pdf = tempDir.appendingPathComponent("doc.pdf")
        for url in [png, txt, pdf] {
            try "fake".write(to: url, atomically: true, encoding: .utf8)
        }

        store.addFiles(urls: [png, txt, pdf])
        XCTAssertEqual(store.files.count, 1, "Seul le PNG devrait être accepté")
    }

    func testAddFilesNoDuplicates() throws {
        let png = tempDir.appendingPathComponent("image.png")
        try "fake".write(to: png, atomically: true, encoding: .utf8)

        store.addFiles(urls: [png])
        store.addFiles(urls: [png]) // doublon
        XCTAssertEqual(store.files.count, 1, "Pas de doublons")
    }

    func testAddFilesHEIFSupported() throws {
        let heic = tempDir.appendingPathComponent("photo.heic")
        let heif = tempDir.appendingPathComponent("photo.heif")
        try "fake".write(to: heic, atomically: true, encoding: .utf8)
        try "fake".write(to: heif, atomically: true, encoding: .utf8)

        store.addFiles(urls: [heic, heif])
        XCTAssertEqual(store.files.count, 2)
    }

    // MARK: - Propriétés calculées

    func testInitialState() {
        XCTAssertTrue(store.files.isEmpty)
        XCTAssertFalse(store.isProcessing)
        XCTAssertEqual(store.totalSavings, 0)
        XCTAssertEqual(store.completedCount, 0)
    }

    func testCompletedCount() throws {
        let png1 = tempDir.appendingPathComponent("a.png")
        let png2 = tempDir.appendingPathComponent("b.png")
        try "fake".write(to: png1, atomically: true, encoding: .utf8)
        try "fake".write(to: png2, atomically: true, encoding: .utf8)

        store.addFiles(urls: [png1, png2])
        XCTAssertEqual(store.completedCount, 0)

        store.files[0].status = .done(savedBytes: 100)
        XCTAssertEqual(store.completedCount, 1)

        store.files[1].status = .alreadyOptimal
        XCTAssertEqual(store.completedCount, 2)
    }

    // MARK: - clearAll / clearCompleted

    func testClearAll() throws {
        let png = tempDir.appendingPathComponent("test.png")
        try "fake".write(to: png, atomically: true, encoding: .utf8)
        store.addFiles(urls: [png])
        XCTAssertEqual(store.files.count, 1)

        store.clearAll()
        XCTAssertTrue(store.files.isEmpty)
    }

    func testClearCompleted() throws {
        let a = tempDir.appendingPathComponent("a.png")
        let b = tempDir.appendingPathComponent("b.png")
        try "fake".write(to: a, atomically: true, encoding: .utf8)
        try "fake".write(to: b, atomically: true, encoding: .utf8)

        store.addFiles(urls: [a, b])
        store.files[0].status = .done(savedBytes: 50)
        // files[1] reste .pending

        store.clearCompleted()
        XCTAssertEqual(store.files.count, 1, "Seul le fichier pending devrait rester")
    }

    // MARK: - removeFiles

    func testRemoveFiles() throws {
        let a = tempDir.appendingPathComponent("a.png")
        let b = tempDir.appendingPathComponent("b.png")
        try "fake".write(to: a, atomically: true, encoding: .utf8)
        try "fake".write(to: b, atomically: true, encoding: .utf8)

        store.addFiles(urls: [a, b])
        let idToRemove = store.files[0].id
        store.removeFiles(Set([idToRemove]))
        XCTAssertEqual(store.files.count, 1)
    }

    // MARK: - supportedExtensions

    func testSupportedExtensions() {
        let expected = Set(["png", "jpg", "jpeg", "heic", "heif", "gif", "tiff", "tif", "avif", "svg", "webp", "icns"])
        XCTAssertEqual(ImageStore.supportedExtensions, expected)
    }

    func testAnimatedAndContainerFormatsSupported() {
        // GIF (v1.2), TIFF/AVIF (v1.2), ICNS (v1.5) — ajoutés au fil des versions
        XCTAssertTrue(ImageStore.supportedExtensions.contains("gif"))
        XCTAssertTrue(ImageStore.supportedExtensions.contains("tiff"))
        XCTAssertTrue(ImageStore.supportedExtensions.contains("avif"))
        XCTAssertTrue(ImageStore.supportedExtensions.contains("icns"))
    }

    // MARK: - Conditions d'activation (barre d'outils + barre des menus)

    func testCanOptimizeRequiresFiles() throws {
        XCTAssertFalse(store.canOptimize, "Liste vide : rien à optimiser")

        let png = tempDir.appendingPathComponent("test.png")
        try "fake".write(to: png, atomically: true, encoding: .utf8)
        store.addFiles(urls: [png])
        XCTAssertTrue(store.canOptimize)

        store.isProcessing = true
        XCTAssertFalse(store.canOptimize, "Traitement en cours : pas de relance")
    }

    func testCanStopMirrorsIsProcessing() {
        XCTAssertFalse(store.canStop)
        store.isProcessing = true
        XCTAssertTrue(store.canStop)
    }

    func testCanClearRequiresFiles() throws {
        XCTAssertFalse(store.canClear)

        let png = tempDir.appendingPathComponent("test.png")
        try "fake".write(to: png, atomically: true, encoding: .utf8)
        store.addFiles(urls: [png])
        XCTAssertTrue(store.canClear)
    }

    func testCanClearCompletedRequiresCompleted() throws {
        let png = tempDir.appendingPathComponent("test.png")
        try "fake".write(to: png, atomically: true, encoding: .utf8)
        store.addFiles(urls: [png])
        XCTAssertFalse(store.canClearCompleted, "Aucun fichier terminé")

        store.files[0].status = .done(savedBytes: 10)
        XCTAssertTrue(store.canClearCompleted)
    }

    // MARK: - Son de fin de traitement

    /// Le son doit rester actif par défaut (comportement historique) et la clé
    /// de préférence ne doit pas changer : la renommer ferait perdre le choix
    /// des utilisateurs.
    func testCompletionSoundPreferenceDefaultsToOnAndPersists() {
        let key = "playCompletionSound"
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }

        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertTrue(ImageStore().playCompletionSound, "Actif par défaut")

        store.playCompletionSound = false
        XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? Bool, false)
        XCTAssertFalse(ImageStore().playCompletionSound, "Le choix doit survivre à un relancement")
    }

    // MARK: - Dédoublonnage dans un même lot

    /// Régression : déposer un dossier et un fichier qu'il contient créait deux
    /// entrées pour le même chemin, optimisées en parallèle.
    func testAddFilesDeduplicatesFolderAndItsFile() throws {
        let folder = tempDir.appendingPathComponent("dossier", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let png = folder.appendingPathComponent("image.png")
        try "fake".write(to: png, atomically: true, encoding: .utf8)

        store.addFiles(urls: [folder, png])
        XCTAssertEqual(store.files.count, 1)

        store.addFiles(urls: [png, png, folder])
        XCTAssertEqual(store.files.count, 1)
    }

    func testAddFilesDeduplicatesSymlinkAndTarget() throws {
        let png = tempDir.appendingPathComponent("cible.png")
        try "fake".write(to: png, atomically: true, encoding: .utf8)
        let link = tempDir.appendingPathComponent("lien.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: png)

        store.addFiles(urls: [png, link])
        XCTAssertEqual(store.files.count, 1, "Un lien et sa cible désignent le même fichier")
    }

    // MARK: - Paquets

    /// Régression : un dossier déposé était parcouru jusque dans les paquets,
    /// et les .png/.icns d'une .app étaient réécrits (signature cassée).
    func testAddFilesDoesNotDescendIntoPackages() throws {
        let folder = tempDir.appendingPathComponent("projet", isDirectory: true)
        let resources = folder.appendingPathComponent("Demo.app/Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try "fake".write(to: resources.appendingPathComponent("icone.png"), atomically: true, encoding: .utf8)
        try "fake".write(to: folder.appendingPathComponent("photo.png"), atomically: true, encoding: .utf8)

        store.addFiles(urls: [folder])
        XCTAssertEqual(store.files.map(\.fileName), ["photo.png"])
    }

    func testAddFilesIgnoresPackageDroppedDirectly() throws {
        let app = tempDir.appendingPathComponent("Demo.app", isDirectory: true)
        let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try "fake".write(to: resources.appendingPathComponent("icone.png"), atomically: true, encoding: .utf8)

        store.addFiles(urls: [app])
        XCTAssertTrue(store.files.isEmpty)
    }

    // MARK: - Lots : un fichier n'est traité qu'une fois à la fois

    /// Les lots écrivent dans les préférences réelles de l'app hôte
    /// (compteurs de don) : on les restaure après chaque test de lot.
    /// Le son de fin est coupé le temps du test, puis le réglage restauré.
    private func withPreservedDonationCounters(_ body: () async throws -> Void) async rethrows {
        let keys = ["donationBatchCount", "donationNextPromptAt", "playCompletionSound"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        store.playCompletionSound = false
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { UserDefaults.standard.set(value, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        try await body()
    }

    /// PNG valides et mal compressés (sortie ImageIO brute), au nom unique.
    private func makePNGs(count: Int, prefix: String) throws -> [URL] {
        guard let context = CGContext(
            data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw XCTSkip("CGContext indisponible") }
        return try (0..<count).map { index in
            for band in 0..<16 {
                let shade = CGFloat((band * 16 + index * 13) % 256) / 255
                context.setFillColor(red: shade, green: 1 - shade, blue: CGFloat(band) / 16, alpha: 1)
                context.fill(CGRect(x: band * 16, y: 0, width: 16, height: 256))
            }
            let url = tempDir.appendingPathComponent("\(prefix)-\(index).png")
            guard let image = context.makeImage(),
                  let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
            else { throw XCTSkip("Encodeur PNG indisponible") }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else { throw XCTSkip("Encodage PNG impossible") }
            return url
        }
    }

    private func waitUntilIdle(timeout: TimeInterval = 60) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while store.isProcessing {
            guard Date() < deadline else { return XCTFail("Traitement toujours en cours après \(timeout) s") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        // Laisser passer les optiLog() en attente sur le MainActor.
        try await Task.sleep(nanoseconds: 100_000_000)
    }

    /// Nombre de démarrages du pipeline consignés pour ce fichier.
    private func pipelineStarts(of url: URL) -> Int {
        // Une ligne « [étape/total] nom : outil... » par étape : seule la
        // première étape compte un démarrage.
        LogStore.shared.entries.filter {
            $0.message.hasPrefix("[1/") && $0.message.contains("] \(url.lastPathComponent) : ")
        }.count
    }

    private func assertCleanOutcome(_ urls: [URL], file: StaticString = #filePath, line: UInt = #line) throws {
        for imageFile in store.files {
            if case .failed(let reason) = imageFile.status {
                XCTFail("\(imageFile.fileName) en échec : \(reason)", file: file, line: line)
            }
            XCTAssertTrue(imageFile.status.isComplete, "\(imageFile.fileName) : \(imageFile.status)", file: file, line: line)
        }
        for url in urls {
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)
            XCTAssertNotNil(source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) },
                            "\(url.lastPathComponent) n'est plus un PNG lisible", file: file, line: line)
        }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
            .filter { $0.contains(".imagearm.") }
        XCTAssertEqual(leftovers, [], "Fichiers temporaires orphelins", file: file, line: line)
    }

    /// Régression : un second `optimizeAll()` pendant un traitement (dépôt de
    /// nouveaux fichiers) relançait aussi les fichiers déjà en file.
    func testOptimizeAllWhileProcessingDoesNotRequeueClaimedFiles() async throws {
        try await withPreservedDonationCounters {
            let urls = try makePNGs(count: 12, prefix: "requeue-\(UUID().uuidString.prefix(8))")
            store.addFiles(urls: urls)

            store.optimizeAll()
            store.optimizeAll()   // même instant : tous les fichiers sont encore .pending
            try await waitUntilIdle()

            for url in urls {
                XCTAssertEqual(pipelineStarts(of: url), 1, "\(url.lastPathComponent) traité plusieurs fois")
            }
            try assertCleanOutcome(urls)
        }
    }

    /// Régression : « Réoptimiser » acceptait un fichier qui attendait déjà
    /// dans la file d'un lot.
    func testReoptimizeIgnoresFileAlreadyQueued() async throws {
        try await withPreservedDonationCounters {
            let urls = try makePNGs(count: 12, prefix: "reopt-\(UUID().uuidString.prefix(8))")
            store.addFiles(urls: urls)

            store.optimizeAll()
            store.reoptimize(store.files[11])   // en file, pas encore démarré
            try await waitUntilIdle()

            XCTAssertEqual(pipelineStarts(of: urls[11]), 1)
            try assertCleanOutcome(urls)
        }
    }

    /// Régression : Stop puis Optimiser lançait un nouveau lot alors que les
    /// tâches annulées travaillaient encore sur les mêmes fichiers.
    func testStopThenOptimizeLeavesEveryFileConsistent() async throws {
        try await withPreservedDonationCounters {
            let urls = try makePNGs(count: 12, prefix: "stop-\(UUID().uuidString.prefix(8))")
            store.addFiles(urls: urls)

            for delay in [0, 2_000_000, 8_000_000, 20_000_000] as [UInt64] {
                store.optimizeAll()
                try await Task.sleep(nanoseconds: delay)
                store.stopAll()
            }
            store.optimizeAll()
            try await waitUntilIdle()

            try assertCleanOutcome(urls)
        }
    }
}
