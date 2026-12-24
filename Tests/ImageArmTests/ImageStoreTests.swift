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
        let keys = ["donationBatchCount", "donationNextPromptAt", "donationDone", "playCompletionSound", "maxConcurrent"]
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

    // MARK: - Retrait de la liste pendant un lot

    func testFileRemovedBeforeItsTurnIsNotProcessed() async throws {
        try await withPreservedDonationCounters {
            let urls = try makePNGs(count: 12, prefix: "retrait-\(UUID().uuidString.prefix(8))")
            let last = urls[11]
            let before = try Data(contentsOf: last)
            store.maxConcurrent = 1
            store.addFiles(urls: urls)
            store.optimizeAll()
            store.removeFiles([store.files[11].id])
            try await waitUntilIdle()

            XCTAssertEqual(try Data(contentsOf: last), before)
            XCTAssertEqual(pipelineStarts(of: last), 0)

            store.addFiles(urls: [last])
            store.optimizeAll()
            try await waitUntilIdle()
            XCTAssertEqual(pipelineStarts(of: last), 1)
            try assertCleanOutcome(urls)
        }
    }

    func testFileRemovedThenAddedBackDuringTheBatchIsProcessedOnce() async throws {
        try await withPreservedDonationCounters {
            let urls = try makePNGs(count: 12, prefix: "remis-\(UUID().uuidString.prefix(8))")
            store.maxConcurrent = 1
            store.addFiles(urls: urls)
            store.optimizeAll()
            store.removeFiles([store.files[11].id])
            store.addFiles(urls: [urls[11]])
            store.optimizeAll()
            try await waitUntilIdle()

            XCTAssertEqual(pipelineStarts(of: urls[11]), 1)
            try assertCleanOutcome(urls)
        }
    }

    func testFileAddedBackWaitsForItsFirstProcessing() async throws {
        try await withPreservedDonationCounters {
            let url = try makePNGs(count: 1, prefix: "double-\(UUID().uuidString.prefix(8))")[0]
            store.addFiles(urls: [url])
            let first = store.files[0]
            store.optimizeAll()
            try await waitUntilStarted(first)
            store.removeFiles([first.id])
            store.addFiles(urls: [url])
            let second = store.files[0]
            store.optimizeAll()
            try await waitUntilIdle()

            let messages = LogStore.shared.entries.map(\.message).filter { $0.contains(url.lastPathComponent) }
            let starts = messages.indices.filter { messages[$0].hasPrefix("[1/") }
            let firstEnd = try XCTUnwrap(messages.firstIndex { $0.hasPrefix("\(url.lastPathComponent) : ") })
            XCTAssertEqual(starts.count, 2)
            XCTAssertLessThan(firstEnd, starts[1], "Le second traitement a commencé avant la fin du premier")
            guard case .done = first.status else { return XCTFail("Premier traitement : \(first.status)") }
            XCTAssertEqual(second.originalSize, first.optimizedSize)
            try assertCleanOutcome([url])
        }
    }

    func testFileRemovedDuringProcessingIsFinished() async throws {
        try await withPreservedDonationCounters {
            let url = try makePNGs(count: 1, prefix: "encours-\(UUID().uuidString.prefix(8))")[0]
            store.addFiles(urls: [url])
            let file = store.files[0]
            store.optimizeAll()
            try await waitUntilStarted(file)
            store.removeFiles([file.id])
            try await waitUntilIdle()

            guard case .done = file.status else { return XCTFail("Statut : \(file.status)") }
            try assertCleanOutcome([url])
        }
    }

    // MARK: - Fichiers optimisés annoncés

    func testFailedFileIsNotCountedAsOptimized() async throws {
        try await withPreservedDonationCounters {
            var urls = try makePNGs(count: 2, prefix: "compte-\(UUID().uuidString.prefix(8))")
            urls.append(try makeBrokenGIF())
            store.donationDone = false
            store.donationNextPromptAt = 0
            store.addFiles(urls: urls)
            store.optimizeAll()
            try await waitUntilIdle()

            XCTAssertEqual(store.optimizedCount, 2)
            XCTAssertTrue(store.resultSummary.hasPrefix("ImageArm : 2 fichiers optimisés"), store.resultSummary)
            XCTAssertTrue(store.headlessSummary.hasPrefix("2/3 fichiers optimisés"), store.headlessSummary)
            XCTAssertTrue(store.showDonationPrompt)
            XCTAssertEqual(store.donationTriggerCompletedCount, 2)
            XCTAssertEqual(store.completedCount, 3)
        }
    }

    func testOnlyFailuresCanBeClearedAndAskNoDonation() async throws {
        try await withPreservedDonationCounters {
            store.donationDone = false
            store.donationNextPromptAt = 0
            store.addFiles(urls: [try makeBrokenGIF()])
            store.optimizeAll()
            try await waitUntilIdle()

            XCTAssertEqual(store.optimizedCount, 0)
            XCTAssertFalse(store.showDonationPrompt)
            XCTAssertTrue(store.canClearCompleted)
        }
    }

    func testAlreadyOptimalFileIsCountedAsOptimized() throws {
        store.addFiles(urls: try makePNGs(count: 2, prefix: "optimale"))
        store.files[0].status = .done(savedBytes: 100)
        store.files[1].status = .alreadyOptimal
        XCTAssertEqual(store.optimizedCount, 2)
    }

    // MARK: - Gain affiché

    func testReoptimizingWithoutGainKeepsTheGain() async throws {
        try await withPreservedDonationCounters {
            store.addFiles(urls: try makePNGs(count: 1, prefix: "gain-\(UUID().uuidString.prefix(8))"))
            let file = store.files[0]
            store.optimizeAll()
            try await waitUntilIdle()
            let gain = try XCTUnwrap(file.savedBytes)
            XCTAssertGreaterThan(gain, 0)

            store.reoptimize(file)
            XCTAssertEqual(file.savedBytes, gain)
            try await waitUntilIdle()
            XCTAssertEqual(file.status, .alreadyOptimal)
            XCTAssertEqual(file.savedBytes, gain)
            XCTAssertEqual(store.totalSavings, gain)
        }
    }

    func testGainSurvivesFailureAndStopButNotAChangedImage() async throws {
        try await withPreservedDonationCounters {
            let url = tempDir.appendingPathComponent("photo.png")
            try Data(count: 1_000).write(to: url)
            store.addFiles(urls: [url])
            let file = store.files[0]
            try Data(count: 600).write(to: url)
            file.optimizedSize = 600
            file.status = .done(savedBytes: 400)

            store.reoptimize(file)
            store.stopAll()
            XCTAssertEqual(file.status, .pending)
            XCTAssertEqual(file.savedBytes, 400)

            store.reoptimize(file)
            try await waitUntilIdle()
            guard case .failed = file.status else { return XCTFail("Statut : \(file.status)") }
            XCTAssertEqual(file.savedBytes, 400)
            XCTAssertEqual(store.totalSavings, 400)

            file.refreshSize()
            file.optimizedSize = 550
            XCTAssertEqual(file.savedBytes, 450)

            try Data(count: 1_200).write(to: url)
            store.reoptimize(file)
            try await waitUntilIdle()
            XCTAssertEqual(file.originalSize, 1_200)
            XCTAssertEqual(store.totalSavings, 0)
        }
    }

    func testSymlinkShowsTheSizeOfItsTarget() throws {
        let target = tempDir.appendingPathComponent("cible.png")
        try Data(count: 6_372).write(to: target)
        let link = tempDir.appendingPathComponent("lien.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        store.addFiles(urls: [link])
        XCTAssertEqual(store.files[0].originalSize, 6_372)
    }

    // MARK: - Fin de traitement

    func testCompletionIsAnnouncedOnceWhenEverythingIsDone() async throws {
        try await withPreservedDonationCounters {
            let urls = try makePNGs(count: 13, prefix: "fin-\(UUID().uuidString.prefix(8))")
            store.addFiles(urls: [urls[12]])
            store.optimizeAll()
            try await waitUntilIdle()
            LogStore.shared.clear()

            var unfinished: [Int] = []
            let observer = LogStore.shared.$entries.sink { [store] entries in
                guard entries.last?.message == String(localized: "Traitement terminé") else { return }
                unfinished.append(store!.files.filter { !$0.status.isComplete }.count)
            }
            defer { observer.cancel() }

            store.addFiles(urls: Array(urls[0..<6]))
            store.optimizeAll()
            store.addFiles(urls: Array(urls[6..<12]))
            store.optimizeAll()
            store.reoptimize(store.files[0])
            try await waitUntilIdle()
            XCTAssertEqual(unfinished, [0])
        }
    }

    func testStopAnnouncesNothing() async throws {
        try await withPreservedDonationCounters {
            let urls = try makePNGs(count: 6, prefix: "stopfin-\(UUID().uuidString.prefix(8))")
            store.addFiles(urls: urls)
            LogStore.shared.clear()
            store.optimizeAll()
            try await waitUntilStarted(store.files[0])
            store.stopAll()
            try await Task.sleep(nanoseconds: 1_000_000_000)
            XCTAssertEqual(completionMessages, 0)
        }
    }

    func testReoptimizeAloneStaysSilent() async throws {
        try await withPreservedDonationCounters {
            store.addFiles(urls: try makePNGs(count: 1, prefix: "silence-\(UUID().uuidString.prefix(8))"))
            LogStore.shared.clear()
            store.reoptimize(store.files[0])
            try await waitUntilIdle()
            XCTAssertTrue(store.files[0].status.isComplete)
            XCTAssertEqual(completionMessages, 0)
        }
    }

    func testConsoleKeepsFollowingAfter500Lines() {
        let log = LogStore()
        for line in 1...500 { log.log("ligne \(line)") }
        let before = log.lastEntryID
        log.log("ligne 501")
        XCTAssertNotEqual(log.lastEntryID, before)
        XCTAssertEqual(log.lastEntryID, log.entries.last?.id)
        XCTAssertEqual(log.entries.count, 500)
    }

    private var completionMessages: Int {
        LogStore.shared.entries.filter { $0.message == String(localized: "Traitement terminé") }.count
    }

    private func makeBrokenGIF() throws -> URL {
        let url = tempDir.appendingPathComponent("abime.gif")
        try Data("pas un GIF".utf8).write(to: url)
        return url
    }

    private func waitUntilStarted(_ file: ImageFile) async throws {
        let deadline = Date().addingTimeInterval(30)
        while file.status.currentTool == nil {
            guard Date() < deadline, !file.status.isComplete else { return XCTFail("Traitement jamais vu en cours : \(file.status)") }
            await Task.yield()
        }
    }
}
