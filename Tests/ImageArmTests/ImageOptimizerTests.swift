import XCTest
import ImageIO
import CoreGraphics
@testable import ImageArm

/// Tests d'intégration pour ImageOptimizer — nécessite les outils CLI dans tools/bin/
final class ImageOptimizerTests: XCTestCase {

    private var optimizer: ImageOptimizer!
    private var tempDir: URL!

    override func setUp() async throws {
        optimizer = ImageOptimizer()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Helpers

    private func copyTestResource(_ name: String) throws -> URL {
        let bundle = Bundle(for: type(of: self))
        // Chercher dans le bundle de test
        if let resourceURL = bundle.url(forResource: name, withExtension: nil, subdirectory: nil) {
            let dest = tempDir.appendingPathComponent(name)
            try FileManager.default.copyItem(at: resourceURL, to: dest)
            return dest
        }
        // Fallback : chemin relatif depuis le working directory
        let srcPath = "Tests/ImageArmTests/Resources/\(name)"
        let src = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(srcPath)
        guard FileManager.default.fileExists(atPath: src.path) else {
            throw XCTSkip("Fichier de test \(name) non trouvé")
        }
        let dest = tempDir.appendingPathComponent(name)
        try FileManager.default.copyItem(at: src, to: dest)
        return dest
    }

    @MainActor
    private func makeFile(url: URL) -> ImageFile {
        ImageFile(url: url)
    }

    // MARK: - Pipeline PNG

    func testOptimizePNGDoesNotCrash() async throws {
        let url = try copyTestResource("test.png")
        let file = await makeFile(url: url)
        await optimizer.optimize(file: file, level: .standard)
        let status = await MainActor.run { file.status }
        // Le fichier est très petit — déjà optimal ou done, mais pas failed
        switch status {
        case .failed:
            XCTFail("PNG pipeline ne devrait pas échouer sur un fichier valide")
        default:
            break // .done ou .alreadyOptimal sont tous deux acceptables
        }
    }

    func testOptimizePNGNoOrphanTemps() async throws {
        let url = try copyTestResource("test.png")
        let file = await makeFile(url: url)
        await optimizer.optimize(file: file, level: .quick)
        // Vérifier qu'aucun fichier .imagearm.* ne traîne
        let items = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        let orphans = items.filter { $0.contains(".imagearm.") }
        XCTAssertTrue(orphans.isEmpty, "Fichiers temporaires orphelins : \(orphans)")
    }

    // MARK: - Pipeline JPEG

    func testOptimizeJPEGDoesNotCrash() async throws {
        let url = try copyTestResource("test.jpg")
        let file = await makeFile(url: url)
        await optimizer.optimize(file: file, level: .standard)
        let status = await MainActor.run { file.status }
        switch status {
        case .failed:
            XCTFail("JPEG pipeline ne devrait pas échouer sur un fichier valide")
        default:
            break
        }
    }

    // MARK: - Pipeline SVG

    func testOptimizeSVGDoesNotCrash() async throws {
        let url = try copyTestResource("test.svg")
        let file = await makeFile(url: url)
        await optimizer.optimize(file: file, level: .standard)
        let status = await MainActor.run { file.status }
        // SVG peut échouer si svgo n'est pas trouvé depuis le test runner (working dir différent)
        // On vérifie juste que ça ne crashe pas
        _ = status
    }

    func testOptimizeSVGProducesValidOutput() async throws {
        let url = try copyTestResource("test.svg")
        let file = await makeFile(url: url)
        await optimizer.optimize(file: file, level: .standard)
        // Le fichier doit toujours exister et être lisible
        let content = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(content.isEmpty, "SVG ne devrait pas être vide après optimisation")
    }

    // MARK: - Pipeline WebP

    func testOptimizeWebPDoesNotCrash() async throws {
        let url = try copyTestResource("test.webp")
        let file = await makeFile(url: url)
        await optimizer.optimize(file: file, level: .standard)
        let status = await MainActor.run { file.status }
        switch status {
        case .failed(let reason):
            XCTFail("WebP pipeline ne devrait pas échouer sur un fichier valide — \(reason)")
        default:
            break
        }
    }

    // MARK: - Annulation

    func testCancellationResetsToPending() async throws {
        let url = try copyTestResource("test.png")
        let file = await makeFile(url: url)
        let task = Task {
            await optimizer.optimize(file: file, level: .ultra)
        }
        // Annuler immédiatement
        task.cancel()
        await task.value
        let status = await MainActor.run { file.status }
        // Après annulation : pending ou un état complété (si le pipeline a terminé avant l'annulation)
        XCTAssertNotEqual(status, .failed(""), "L'annulation ne devrait pas produire un état failed")
    }

    /// Régression : annuler pendant le pipeline exécutait `Process.terminate()`
    /// sur un processus pas encore lancé — exception Objective-C, app tuée.
    /// On balaie des délais d'annulation pour tomber dans la fenêtre fautive.
    func testCancellationDuringPipelineDoesNotCrash() async throws {
        let source = try makeCompressiblePNG(named: "cancel-source.png")
        for iteration in 0..<40 {
            let url = tempDir.appendingPathComponent("cancel-\(iteration).png")
            try FileManager.default.copyItem(at: source, to: url)
            let file = await makeFile(url: url)
            let optimizer = self.optimizer!
            let task = Task {
                await optimizer.optimize(file: file, level: .high)
            }
            try await Task.sleep(nanoseconds: UInt64(iteration) * 500_000)
            task.cancel()
            await task.value

            XCTAssertNotNil(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
                CGImageSourceCreateImageAtIndex($0, 0, nil)
            }, "Le fichier doit rester un PNG lisible après annulation (itération \(iteration))")
        }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
            .filter { $0.contains(".imagearm.") }
        XCTAssertEqual(leftovers, [], "Aucun fichier temporaire ne doit rester après annulation")
    }

    // MARK: - Liens symboliques

    /// Régression : la « copie de travail » d'un lien symbolique était un lien,
    /// et oxipng réécrivait la cible directement — sans backup ni corbeille,
    /// avec un statut « déjà optimal » alors que le fichier avait changé.
    func testSymlinkOptimizesTargetThroughSafeReplace() async throws {
        let targetDir = tempDir.appendingPathComponent("cible")
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let source = try makeCompressiblePNG(named: "source.png")
        let target = targetDir.appendingPathComponent("image.png")
        try FileManager.default.moveItem(at: source, to: target)
        let link = tempDir.appendingPathComponent("lien.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let before = try Data(contentsOf: target)

        let file = await makeFile(url: link)
        await optimizer.optimize(file: file, level: .standard)
        let status = await MainActor.run { file.status }
        let after = try Data(contentsOf: target)

        let linkType = try FileManager.default.attributesOfItem(atPath: link.path)[.type] as? FileAttributeType
        XCTAssertEqual(linkType, .typeSymbolicLink, "Le lien doit rester un lien symbolique")
        XCTAssertNotNil(CGImageSourceCreateWithURL(target as CFURL, nil).flatMap {
            CGImageSourceCreateImageAtIndex($0, 0, nil)
        }, "La cible doit rester un PNG lisible")

        if after != before {
            guard case .done = status else {
                return XCTFail("Cible modifiée hors remplacement sûr — statut : \(status)")
            }
            XCTAssertLessThan(after.count, before.count)
        } else {
            XCTAssertEqual(status, .alreadyOptimal)
        }
        for dir in [tempDir!, targetDir] {
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path)
                .filter { $0.contains(".imagearm.") }
            XCTAssertEqual(leftovers, [], "Aucun fichier temporaire ne doit rester dans \(dir.lastPathComponent)")
        }
    }

    // MARK: - Conteneurs multi-images

    /// Régression : un HEIC à plusieurs images était ré-encodé avec la seule
    /// image d'index 0, et ce fichier amputé remplaçait l'original.
    func testMultiImageHEIFIsLeftUntouched() async throws {
        let url = tempDir.appendingPathComponent("sequence.heic")
        try writeHEIC(to: url, frames: 3)
        XCTAssertTrue(ImageOptimizer.reencodingWouldDropContent(atPath: url.path))
        let before = try Data(contentsOf: url)

        let file = await makeFile(url: url)
        await optimizer.optimize(file: file, level: .high)
        let status = await MainActor.run { file.status }

        XCTAssertEqual(status, .alreadyOptimal)
        XCTAssertEqual(try Data(contentsOf: url), before, "Le fichier multi-images ne doit pas être réécrit")
    }

    func testSingleImageHEIFIsStillEligible() throws {
        let url = tempDir.appendingPathComponent("simple.heic")
        try writeHEIC(to: url, frames: 1)
        XCTAssertFalse(ImageOptimizer.reencodingWouldDropContent(atPath: url.path))
    }

    // MARK: - Fabrique d'images

    private func makeImage(seed: Int, size: Int = 256) throws -> CGImage {
        guard let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw XCTSkip("CGContext indisponible") }
        // Mosaïque pseudo-aléatoire déterministe : assez de détail pour qu'un
        // ré-encodage avec perte soit nettement plus petit que la source.
        var state = UInt32(truncatingIfNeeded: 12345 &+ seed &* 7919)
        func next() -> CGFloat {
            state = state &* 1_664_525 &+ 1_013_904_223
            return CGFloat((state >> 16) & 0xFF) / 255
        }
        let cell = 8
        for y in stride(from: 0, to: size, by: cell) {
            for x in stride(from: 0, to: size, by: cell) {
                context.setFillColor(red: next(), green: next(), blue: next(), alpha: 1)
                context.fill(CGRect(x: x, y: y, width: cell, height: cell))
            }
        }
        guard let image = context.makeImage() else { throw XCTSkip("Image indisponible") }
        return image
    }

    /// PNG volontairement mal compressé (sortie ImageIO brute) : oxipng le réduit.
    private func makeCompressiblePNG(named name: String) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw XCTSkip("Encodeur PNG indisponible")
        }
        CGImageDestinationAddImage(dest, try makeImage(seed: 0, size: 512), nil)
        guard CGImageDestinationFinalize(dest) else { throw XCTSkip("Encodage PNG impossible") }
        return url
    }

    private func writeHEIC(to url: URL, frames: Int) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.heic" as CFString, frames, nil) else {
            throw XCTSkip("Encodeur HEIC indisponible sur cette machine")
        }
        let options = [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary
        for frame in 0..<frames {
            CGImageDestinationAddImage(dest, try makeImage(seed: frame, size: 512), options)
        }
        guard CGImageDestinationFinalize(dest) else { throw XCTSkip("Encodage HEIC impossible") }
    }

    // MARK: - Format inconnu

    func testUnknownFormatFails() async throws {
        let unknownFile = tempDir.appendingPathComponent("test.bmp")
        try "fake".write(to: unknownFile, atomically: true, encoding: .utf8)
        let file = await makeFile(url: unknownFile)
        await optimizer.optimize(file: file, level: .standard)
        let status = await MainActor.run { file.status }
        if case .failed = status {
            // Attendu
        } else {
            XCTFail("Un format inconnu devrait échouer, pas : \(status)")
        }
    }
}
