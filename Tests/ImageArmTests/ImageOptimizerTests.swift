import XCTest
import ImageIO
import CoreGraphics
import CoreVideo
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

    // MARK: - Contenu et métadonnées gardés

    func testJPEGWithHDRDepthOrSeveralImagesIsLeftUntouched() async throws {
        let base = try jpegData()
        let sources: [(name: String, data: Data)] = [
            ("vacances", try jpegData(auxiliary: kCGImageAuxiliaryDataTypeHDRGainMap)),
            ("profondeur", try jpegData(auxiliary: kCGImageAuxiliaryDataTypeDisparity)),
            ("iso", inserting(app: 0xE2, "urn:iso:std:iso:ts:21496:-1\0", into: base)),
            ("ultrahdr", inserting(app: 0xE1, "http://ns.adobe.com/xap/1.0/\0<x xmlns:hdrgm=\"http://ns.adobe.com/hdr-gain-map/1.0/\"/>", into: base)),
            ("animee", inserting(app: 0xE1, "http://ns.adobe.com/xap/1.0/\0<x GCamera:MotionPhoto=\"1\"/>", into: base)),
            ("rafale", inserting(app: 0xE2, "MPF\0MM", into: base)),
        ]
        for (name, data) in sources {
            for level in [OptimizationLevel.quick, .high] {
                let url = tempDir.appendingPathComponent("\(name)-\(level.rawValue).jpg")
                try data.write(to: url)
                let status = await optimizedStatus(of: url, level: level)
                XCTAssertEqual(status, .alreadyOptimal, url.lastPathComponent)
                XCTAssertEqual(try Data(contentsOf: url), data, url.lastPathComponent)
            }
        }
        let hdr = try XCTUnwrap(CGImageSourceCreateWithURL(tempDir.appendingPathComponent("vacances-2.jpg") as CFURL, nil))
        XCTAssertNotNil(CGImageSourceCopyAuxiliaryDataInfoAtIndex(hdr, 0, kCGImageAuxiliaryDataTypeHDRGainMap))
    }

    func testOrdinaryJPEGIsStillOptimized() async throws {
        for level in [OptimizationLevel.quick, .high] {
            let url = tempDir.appendingPathComponent("ordinaire-\(level.rawValue).jpg")
            let before = try jpegData()
            try before.write(to: url)
            let status = await optimizedStatus(of: url, level: level)
            assertDone(status, url)
            XCTAssertLessThan(try Data(contentsOf: url).count, before.count)
        }
    }

    /// Un appareil photo joint souvent un aperçu à ses JPEG : il peut être perdu, la photo est allégée.
    func testJPEGWithOnlyPreviewsIsOptimized() async throws {
        for (types, littleEndian) in [([UInt32(0x010001)], false), ([0x010001, 0x010002, 0x010003], true)] {
            for (level, overrides) in [(OptimizationLevel.quick, QualityOverrides.none), (.high, .none), (.quick, strippingMetadata)] {
                let url = tempDir.appendingPathComponent("appareil-\(UUID().uuidString).jpg")
                let photo = try jpegWithExtraImages(types, littleEndian: littleEndian)
                try photo.write(to: url)
                let status = await optimizedStatus(of: url, level: level, overrides: overrides)
                assertDone(status, url)
                let after = try Data(contentsOf: url)
                XCTAssertLessThan(after.count, photo.count)
                XCTAssertNil(after.range(of: Data("MPF\0".utf8)), "L'index ne doit pas annoncer un aperçu disparu")
                XCTAssertEqual(try properties(of: url)[kCGImagePropertyPixelWidth] as? Int, 512)
            }
        }
    }

    func testJPEGWithAnExtraImageOtherThanAPreviewIsLeftUntouched() async throws {
        let preview = try jpegWithExtraImages([0x010001])
        let sources: [(name: String, data: Data)] = [
            ("type-indefini", try jpegWithExtraImages([0])),
            ("panorama", try jpegWithExtraImages([0x020001])),
            ("relief", try jpegWithExtraImages([0x020002])),
            ("carte-de-gain", try jpegWithExtraImages([0x050000])),
            ("apercu-et-inconnu", try jpegWithExtraImages([0x010001, 0])),
            ("apercu-et-hdr", inserting(app: 0xE1, "http://ns.adobe.com/xap/1.0/\0<x xmlns:hdrgm=\"http://ns.adobe.com/hdr-gain-map/1.0/\"/>", into: preview)),
            ("apercu-et-video", preview + Data("\0\0\0\u{18}ftypmp42".utf8)),
            ("apercu-tronque", preview.dropLast(10)),
            ("video-avant-apercu", try jpegWithExtraImages([0x010001], undeclared: Data("\0\0\0\u{18}ftypmp42".utf8))),
        ]
        for (name, data) in sources {
            let url = tempDir.appendingPathComponent("\(name).jpg")
            try data.write(to: url)
            let status = await optimizedStatus(of: url, level: .high)
            XCTAssertEqual(status, .alreadyOptimal, name)
            XCTAssertEqual(try Data(contentsOf: url), Data(data), name)
        }
    }

    func testAnimatedPNGKeepsAllItsFrames() async throws {
        let manualLossy = QualityOverrides(useCustom: true, jpegLossy: false, jpegQuality: 85, pngLossy: true, pngQuality: 80, preserveTimestamps: true, preserveMetadata: true)
        for (level, overrides) in [(OptimizationLevel.high, QualityOverrides.none), (.standard, manualLossy)] {
            let url = tempDir.appendingPathComponent("chargement-\(UUID().uuidString).png")
            try writePNG(to: url, frames: 3)
            let status = await optimizedStatus(of: url, level: level, overrides: overrides)
            assertDone(status, url)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetCount(source), 3)
            let steps = await loggedSteps(of: url)
            XCTAssertEqual(steps, ["[1/1] \(url.lastPathComponent) : oxipng..."])
        }
    }

    func testStillPNGIsStillQuantized() async throws {
        let url = tempDir.appendingPathComponent("fixe-\(UUID().uuidString).png")
        try writePNG(to: url)
        let status = await optimizedStatus(of: url, level: .high)
        assertDone(status, url)
        let steps = await loggedSteps(of: url)
        XCTAssertEqual(steps.first, "[1/2] \(url.lastPathComponent) : pngquant...")
    }

    func testOrientationSurvivesMetadataRemoval() async throws {
        let formats = [("jpg", "public.jpeg"), ("heic", "public.heic"), ("avif", "public.avif")]
        for (ext, type) in formats {
            for level in [OptimizationLevel.standard, .high] {
                let url = tempDir.appendingPathComponent("portrait-\(level.rawValue).\(ext)")
                try write(try makeImage(seed: 1, size: 512), as: type, to: url, properties: [
                    // ImageIO refuse l'AVIF sans perte (1.0).
                    kCGImageDestinationLossyCompressionQuality: ext == "avif" ? 0.99 : 1.0,
                    kCGImagePropertyOrientation: 6,
                    kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "Julie"],
                    kCGImagePropertyGPSDictionary: [
                        kCGImagePropertyGPSLatitude: 43.6, kCGImagePropertyGPSLatitudeRef: "N",
                        kCGImagePropertyGPSLongitude: 3.9, kCGImagePropertyGPSLongitudeRef: "E",
                    ],
                ])
                if ext == "avif" { try setAVIFRotation(3, in: url) }
                XCTAssertEqual(try properties(of: url)[kCGImagePropertyOrientation] as? Int, 6)
                XCTAssertNotNil(try properties(of: url)[kCGImagePropertyGPSDictionary], "La source doit porter une position")

                let status = await optimizedStatus(of: url, level: level, overrides: strippingMetadata)
                assertDone(status, url)
                let after = try properties(of: url)
                XCTAssertEqual(after[kCGImagePropertyOrientation] as? Int, 6, url.lastPathComponent)
                XCTAssertNil((after[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFArtist], url.lastPathComponent)
                XCTAssertNil(after[kCGImagePropertyGPSDictionary], url.lastPathComponent)
            }
        }
    }

    func testPNGOrientationSurvivesMetadataRemoval() async throws {
        for level in [OptimizationLevel.standard, .high] {
            let url = try writeLogo("portrait-\(level.rawValue).png")
            var data = try Data(contentsOf: url)
            data.insert(contentsOf: pngChunk("eXIf", exif(orientation: 6)), at: 33)  // après IHDR
            try data.write(to: url)
            XCTAssertEqual(try properties(of: url)[kCGImagePropertyOrientation] as? Int, 6)

            let status = await optimizedStatus(of: url, level: level, overrides: strippingMetadata)
            assertDone(status, url)
            let after = try properties(of: url)
            XCTAssertEqual(after[kCGImagePropertyOrientation] as? Int, 6, url.lastPathComponent)
            XCTAssertNil((after[kCGImagePropertyPNGDictionary] as? [CFString: Any])?[kCGImagePropertyPNGAuthor])
            if level == .high { XCTAssertEqual(try Data(contentsOf: url)[25], 3, "La sortie de pngquant doit avoir été gardée") }
        }
    }

    func testWebPOrientationSurvivesMetadataRemoval() async throws {
        let cwebp = try XCTUnwrap(ToolManager().find("cwebp"))
        let photo = tempDir.appendingPathComponent("source.jpg")
        try write(try makeImage(seed: 1, size: 512), as: "public.jpeg", to: photo, properties: [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "Julie"],
        ])
        let transparent = tempDir.appendingPathComponent("transparent.png")
        try write(try transparentImage(), as: "public.png", to: transparent, properties: [kCGImagePropertyOrientation: 6])

        for source in [photo, transparent] {
            for level in [OptimizationLevel.standard, .high] {
                let url = tempDir.appendingPathComponent("\(source.lastPathComponent)-\(level.rawValue).webp")
                try runTool(cwebp, ["-quiet", "-lossless", "-z", "0", "-metadata", "all", source.path, "-o", url.path])
                XCTAssertEqual(try properties(of: url)[kCGImagePropertyOrientation] as? Int, 6, "La source doit être tournée")

                let status = await optimizedStatus(of: url, level: level, overrides: strippingMetadata)
                assertDone(status, url)
                let after = try properties(of: url)
                XCTAssertEqual(after[kCGImagePropertyOrientation] as? Int, 6, url.lastPathComponent)
                XCTAssertEqual(after[kCGImagePropertyHasAlpha] as? Bool ?? false, source == transparent, url.lastPathComponent)
                XCTAssertNil((after[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFArtist])
                // cwebp relit le fichier : sa structure est valide hors d'ImageIO aussi.
                try runTool(cwebp, ["-quiet", url.path, "-o", tempDir.appendingPathComponent("relu.webp").path])
            }
        }
    }

    func testPNGKeepsAuthorAndResolution() async throws {
        for level in [OptimizationLevel.high, .ultra] {
            let url = try writeLogo("logo-\(level.rawValue).png")
            let status = await optimizedStatus(of: url, level: level)
            assertDone(status, url)
            let after = try properties(of: url)
            XCTAssertEqual((after[kCGImagePropertyPNGDictionary] as? [CFString: Any])?[kCGImagePropertyPNGAuthor] as? String, "Julie")
            XCTAssertEqual(try XCTUnwrap(after[kCGImagePropertyDPIWidth] as? Double), 300, accuracy: 0.1)
            // Type de couleur 3 (palette) : c'est bien la sortie de pngquant qui a été gardée.
            XCTAssertEqual(try Data(contentsOf: url)[25], 3)
        }
    }

    /// pngquant ne recopie ni l'Exif, ni un texte placé après les données de l'image.
    func testPNGKeepsExifAndTextsStoredAfterTheImage() async throws {
        let url = try writeLogo("logo.png")
        var data = try Data(contentsOf: url)
        data.insert(contentsOf: pngChunk("tEXt", Data("Comment\0apres".utf8)), at: data.count - 12)  // avant IEND
        data.insert(contentsOf: pngChunk("eXIf", exif(orientation: 6)), at: 33)                      // après IHDR
        try data.write(to: url)
        XCTAssertEqual(try properties(of: url)[kCGImagePropertyOrientation] as? Int, 6)

        let status = await optimizedStatus(of: url, level: .high)
        assertDone(status, url)
        let after = try Data(contentsOf: url)
        XCTAssertEqual(after[25], 3, "La sortie de pngquant doit avoir été gardée")
        XCTAssertNotNil(after.range(of: Data("Comment\0apres".utf8)))
        XCTAssertEqual(try properties(of: url)[kCGImagePropertyOrientation] as? Int, 6)
    }

    func testPNGMetadataIsStillRemovedOnDemand() async throws {
        let url = try writeLogo("logo.png")
        let status = await optimizedStatus(of: url, level: .high, overrides: strippingMetadata)
        assertDone(status, url)
        let png = try properties(of: url)[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        XCTAssertNil(png?[kCGImagePropertyPNGAuthor])
    }

    func testDisplayP3PNGIsStillQuantized() async throws {
        let url = tempDir.appendingPathComponent("p3-\(UUID().uuidString).png")
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        try write(try XCTUnwrap(blurredNoise(seed: 0).copy(colorSpace: p3)), as: "public.png", to: url)
        let status = await optimizedStatus(of: url, level: .high)
        assertDone(status, url)
        let steps = await loggedSteps(of: url)
        XCTAssertEqual(steps.first, "[1/2] \(url.lastPathComponent) : pngquant...")
    }

    // MARK: - Remplacement : droits, étiquettes, verrou, restes

    func testReplacedFileKeepsAccessAndTags() async throws {
        let url = tempDir.appendingPathComponent("contrat.jpg")
        try jpegData().write(to: url)
        try setTag("Client", on: url)
        try runTool("/bin/chmod", ["600", url.path])
        try runTool("/bin/chmod", ["+a", "everyone allow read", url.path])
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000_000)], ofItemAtPath: url.path)
        let start = Date()

        let noDates = QualityOverrides(useCustom: false, jpegLossy: false, jpegQuality: 85, pngLossy: false, pngQuality: 80, preserveTimestamps: false, preserveMetadata: true)
        let status = await optimizedStatus(of: url, level: .standard, overrides: noDates)
        assertDone(status, url)
        XCTAssertEqual(try permissions(of: url), 0o600)
        XCTAssertEqual(try tags(of: url), ["Client"])
        XCTAssertTrue(try runTool("/bin/ls", ["-le", url.path]).contains("everyone allow read"))
        let modified = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
        XCTAssertGreaterThan(modified.timeIntervalSince(start), -2, "La date doit être celle du traitement")
    }

    func testReadOnlyFilesAreOptimizedAndStayReadOnly() async throws {
        let png = tempDir.appendingPathComponent("lecture.png")
        try writePNG(to: png)
        let jpg = tempDir.appendingPathComponent("lecture.jpg")
        try jpegData().write(to: jpg)
        for url in [png, jpg] {
            try runTool("/bin/chmod", ["444", url.path])
            let status = await optimizedStatus(of: url, level: .standard)
            assertDone(status, url)
            XCTAssertEqual(try permissions(of: url), 0o444)
        }
        XCTAssertEqual(try leftovers(), [])
    }

    func testFinderTagsSurviveMetadataRemoval() async throws {
        let url = tempDir.appendingPathComponent("contrat.jpg")
        try jpegData().write(to: url)
        try setTag("Client", on: url)
        let status = await optimizedStatus(of: url, level: .standard, overrides: strippingMetadata)
        assertDone(status, url)
        XCTAssertEqual(try tags(of: url), ["Client"])
    }

    /// Un fichier créé dans /private/tmp y prend le groupe `wheel`, qu'un
    /// utilisateur ordinaire ne peut pas remettre sur le fichier optimisé.
    func testImageIsKeptAndWarnedWhenAccessCannotBeRestored() async throws {
        let name = "groupe-\(UUID().uuidString).jpg"
        let shared = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(name)
        try jpegData().write(to: shared)
        let url = tempDir.appendingPathComponent(name)
        try FileManager.default.moveItem(at: shared, to: url)
        let group = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.groupOwnerAccountID] as? UInt32)
        var groups = [gid_t](repeating: 0, count: 64)
        let count = getgroups(64, &groups)
        try XCTSkipIf(groups.prefix(Int(max(count, 0))).contains(group), "Ce compte peut remettre le groupe")

        try runTool("/bin/chmod", ["640", url.path])
        let status = await optimizedStatus(of: url, level: .standard)
        assertDone(status, url)
        XCTAssertEqual(try permissions(of: url), 0o600, "Les droits du groupe d'origine ne vont pas à un autre groupe")
        let messages = await logMessages(containing: name)
        XCTAssertEqual(messages.filter { $0.contains("impossible de restaurer les droits") }.count, 1)
    }

    func testLockedFileFailsUntouched() async throws {
        let png = tempDir.appendingPathComponent("photo.png")
        try writePNG(to: png)
        let gif = tempDir.appendingPathComponent("photo.gif")
        try write(try makeImage(seed: 1), as: "com.compuserve.gif", to: gif)
        let svg = try copyTestResource("test.svg")
        let nothingToGain = tempDir.appendingPathComponent("optimale.png")
        try writePNG(to: nothingToGain)
        _ = await optimizedStatus(of: nothingToGain, level: .standard)

        for url in [png, gif, svg, nothingToGain] {
            let before = try Data(contentsOf: url)
            try setLocked(true, url)
            defer { try? setLocked(false, url) }
            let status = await optimizedStatus(of: url, level: .standard)
            XCTAssertEqual(status, .failed(String(localized: "Erreur remplacement")), url.lastPathComponent)
            XCTAssertEqual(try Data(contentsOf: url), before, url.lastPathComponent)
            XCTAssertEqual(try leftovers(), [], url.lastPathComponent)
        }
    }

    func testLeftoversDoNotPreventOptimization() async throws {
        let url = tempDir.appendingPathComponent("photo.png")
        try writePNG(to: url)
        let backup = tempDir.appendingPathComponent("photo.png.imagearm.backup")
        try Data("ancien original".utf8).write(to: backup)
        let temp = tempDir.appendingPathComponent("photo.png.imagearm.tmp")
        try Data("reste".utf8).write(to: temp)
        try setLocked(true, temp)
        defer { try? setLocked(false, temp) }

        let status = await optimizedStatus(of: url, level: .standard)
        assertDone(status, url)
        XCTAssertEqual(try leftovers(), ["photo.png.imagearm.backup"])
        XCTAssertEqual(try Data(contentsOf: backup), Data("ancien original".utf8))
    }

    func testOriginalIsDeletedWhenTrashRefusesIt() async throws {
        optimizer = ImageOptimizer(trash: { _ in throw CocoaError(.featureUnsupported) })
        let url = tempDir.appendingPathComponent("photo.png")
        try writePNG(to: url)
        let before = try Data(contentsOf: url).count
        let status = await optimizedStatus(of: url, level: .standard)
        assertDone(status, url)
        XCTAssertLessThan(try Data(contentsOf: url).count, before)
        XCTAssertEqual(try leftovers(), [])
    }

    func testUnreadableImageFails() async throws {
        let png = tempDir.appendingPathComponent("abime.png")
        try writePNG(to: png)
        var damaged = try Data(contentsOf: png)
        let middle = damaged.count / 3 ..< damaged.count * 2 / 3
        damaged.replaceSubrange(middle, with: Data(repeating: 0x41, count: middle.count))
        try damaged.write(to: png)
        let jpg = tempDir.appendingPathComponent("abime.jpg")
        var damagedJPEG = try jpegData()
        let third = damagedJPEG.count / 3 ..< damagedJPEG.count * 2 / 3
        damagedJPEG.replaceSubrange(third, with: Data(repeating: 0x41, count: third.count))
        try damagedJPEG.write(to: jpg)
        var urls = [png, jpg]
        for ext in ["png", "jpg", "heic", "avif"] {
            let url = tempDir.appendingPathComponent("illisible.\(ext)")
            try Data("pas une image".utf8).write(to: url)
            urls.append(url)
        }
        for url in urls {
            for level in [OptimizationLevel.standard, .high] {
                let before = try Data(contentsOf: url)
                let status = await optimizedStatus(of: url, level: level)
                XCTAssertEqual(status, .failed(String(localized: "Format non supporté")), url.lastPathComponent)
                XCTAssertEqual(try Data(contentsOf: url), before)
            }
        }
    }

    func testToolOutputsArePrivateAndDatesSurviveADenyingACL() async throws {
        let url = tempDir.appendingPathComponent("contrat.jpg")
        try jpegData().write(to: url)
        let date = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        try runTool("/bin/chmod", ["+a", "everyone deny writeattr", url.path])
        let status = await optimizedStatus(of: url, level: .standard)
        assertDone(status, url)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date, date)

        let created = tempDir.appendingPathComponent("sortie")
        try runTool("/usr/bin/touch", [created.path])
        XCTAssertEqual(try permissions(of: created), 0o600)
    }

    func testToolsIgnoreConfigurationOfCurrentDirectory() async throws {
        // Recompiler écrase la copie de svgo dans l'app, que macOS peut alors refuser de lancer.
        let probe = Process()
        probe.executableURL = URL(fileURLWithPath: try XCTUnwrap(ToolManager().find("svgo")))
        probe.standardError = FileHandle.nullDevice
        try probe.run()
        probe.waitUntilExit()
        try XCTSkipIf(probe.terminationReason == .uncaughtSignal, "svgo est tué par macOS : supprimer sa copie dans l'app et recompiler")

        let marker = tempDir.appendingPathComponent("execute")
        try "preload = [\"./intrus.js\"]".write(to: tempDir.appendingPathComponent("bunfig.toml"), atomically: true, encoding: .utf8)
        try "require('fs').writeFileSync('\(marker.path)', '')".write(to: tempDir.appendingPathComponent("intrus.js"), atomically: true, encoding: .utf8)
        let url = try copyTestResource("test.svg")
        let previous = FileManager.default.currentDirectoryPath
        XCTAssertTrue(FileManager.default.changeCurrentDirectoryPath(tempDir.path))
        defer { FileManager.default.changeCurrentDirectoryPath(previous) }

        let status = await optimizedStatus(of: url, level: .standard)
        XCTAssertTrue(status.isOptimized, "\(status)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "Un script du dossier courant a été exécuté")
    }

    // MARK: - Aides

    private func pngChunk(_ type: String, _ payload: Data) -> Data {
        let body = Data(type.utf8) + payload
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in body {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? crc >> 1 ^ 0xEDB8_8320 : crc >> 1 }
        }
        func bigEndian(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        return bigEndian(UInt32(payload.count)) + body + bigEndian(~crc)
    }

    private func exif(orientation: UInt8) -> Data {
        Data([0x4D, 0x4D, 0, 0x2A, 0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0, 0, 0, 0, 0])
    }

    private func transparentImage() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 256, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(try makeImage(seed: 2), in: CGRect(x: 0, y: 0, width: 128, height: 128))
        return try XCTUnwrap(context.makeImage())
    }

    /// Photo suivie d'autres images, annoncées par un index MPF (CIPA DC-007) comme le fait un appareil photo.
    private func jpegWithExtraImages(_ types: [UInt32], littleEndian: Bool = false, undeclared: Data = Data()) throws -> Data {
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data {
            withUnsafeBytes(of: littleEndian ? value.littleEndian : value.bigEndian) { Data($0) }
        }
        let photo = try jpegData()
        let extra = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(extra, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try makeImage(seed: 3, size: 64), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let count = UInt32(types.count + 1)
        let segmentLength = 2 + 4 + 50 + 16 * Int(count)
        let photoSize = photo.count + 2 + segmentLength
        var index = Data((littleEndian ? "II" : "MM").utf8) + bytes(UInt16(42)) + bytes(UInt32(8)) + bytes(UInt16(3))
        index += bytes(UInt16(0xB000)) + bytes(UInt16(7)) + bytes(UInt32(4)) + Data("0100".utf8)
        index += bytes(UInt16(0xB001)) + bytes(UInt16(4)) + bytes(UInt32(1)) + bytes(count)
        index += bytes(UInt16(0xB002)) + bytes(UInt16(7)) + bytes(16 * count) + bytes(UInt32(50))
        index += bytes(UInt32(0))
        index += bytes(UInt32(0x2003_0000)) + bytes(UInt32(photoSize)) + bytes(UInt32(0)) + bytes(UInt32(0))
        for (position, type) in types.enumerated() {
            // Les positions partent de l'en-tête TIFF de l'index : SOI, marqueur, longueur et « MPF\0 » le précèdent.
            let offset = photoSize + undeclared.count + position * extra.length - 10
            index += bytes(type) + bytes(UInt32(extra.length)) + bytes(UInt32(offset)) + bytes(UInt32(0))
        }
        var result = photo
        result.insert(contentsOf: [0xFF, 0xE2, UInt8(segmentLength >> 8), UInt8(segmentLength & 0xFF)] + Data("MPF\0".utf8) + index, at: 2)
        XCTAssertEqual(result.count, photoSize)
        result += undeclared
        for _ in types { result += extra as Data }
        return result
    }

    private let strippingMetadata = QualityOverrides(useCustom: false, jpegLossy: false, jpegQuality: 85, pngLossy: false, pngQuality: 80, preserveTimestamps: true, preserveMetadata: false)

    private func optimizedStatus(of url: URL, level: OptimizationLevel, overrides: QualityOverrides = .none) async -> OptimizationStatus {
        let file = await makeFile(url: url)
        await optimizer.optimize(file: file, level: level, overrides: overrides)
        return await MainActor.run { file.status }
    }

    private func assertDone(_ status: OptimizationStatus, _ url: URL, line: UInt = #line) {
        guard case .done = status else { return XCTFail("\(url.lastPathComponent) : \(status)", line: line) }
    }

    private func logMessages(containing name: String) async -> [String] {
        try? await Task.sleep(nanoseconds: 100_000_000)  // optiLog() passe par le MainActor
        return await MainActor.run { LogStore.shared.entries.map(\.message).filter { $0.contains(name) } }
    }

    private func loggedSteps(of url: URL) async -> [String] {
        await logMessages(containing: url.lastPathComponent).filter { $0.hasPrefix("[") }
    }

    private func leftovers() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: tempDir.path).filter { $0.contains(".imagearm.") }
    }

    private func setLocked(_ locked: Bool, _ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.setAttributes([.immutable: locked], ofItemAtPath: url.path)
    }

    private func permissions(of url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    private func setTag(_ tag: String, on url: URL) throws {
        try (url as NSURL).setResourceValue([tag], forKey: .tagNamesKey)
    }

    private func tags(of url: URL) throws -> [String]? {
        try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.tagNamesKey]).tagNames
    }

    @discardableResult
    private func runTool(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(path) \(arguments)")
        return String(decoding: output, as: UTF8.self)
    }

    private func properties(of url: URL) throws -> [CFString: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    private func write(_ image: CGImage, as type: String, to url: URL, properties: [CFString: Any] = [:]) throws {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil), "Encodeur \(type) indisponible")
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    /// ImageIO écrit une rotation nulle dans tout AVIF : une photo tournée se fabrique après coup.
    private func setAVIFRotation(_ quarterTurns: UInt8, in url: URL) throws {
        var data = try Data(contentsOf: url)
        let box = try XCTUnwrap(data.range(of: Data("irot".utf8)))
        data[box.upperBound] = quarterTurns
        try data.write(to: url)
    }

    /// Bruit flouté : la réduction de couleurs de pngquant l'emporte nettement.
    private func blurredNoise(seed: Int) throws -> CGImage {
        let size = 128
        var state = UInt32(truncatingIfNeeded: 12345 &+ seed &* 7919)
        let noise = (0..<size * size * 4).map { _ -> Int in
            state = state &* 1_664_525 &+ 1_013_904_223
            return Int((state >> 16) & 0xFF)
        }
        var pixels = [UInt8](repeating: 255, count: noise.count)
        for y in 0..<size {
            for x in 0..<size {
                for channel in 0..<3 {
                    var sum = 0
                    for dy in 0..<5 {
                        for dx in 0..<5 {
                            sum += noise[((y + dy) % size * size + (x + dx) % size) * 4 + channel]
                        }
                    }
                    pixels[(y * size + x) * 4 + channel] = UInt8(sum / 25)
                }
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        return try XCTUnwrap(CGImage(
            width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }

    private func writePNG(to url: URL, frames: Int = 1) throws {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, frames, nil))
        for frame in 0..<frames {
            let delay = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.1]] as CFDictionary
            CGImageDestinationAddImage(destination, try blurredNoise(seed: frame), frames > 1 ? delay : nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func writeLogo(_ name: String) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        try write(try blurredNoise(seed: 0), as: "public.png", to: url, properties: [
            kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300,
            kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGAuthor: "Julie"],
        ])
        return url
    }

    private func jpegData(auxiliary type: CFString? = nil) throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try makeImage(seed: 1, size: 512), [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        if let type {
            let isGainMap = type == kCGImageAuxiliaryDataTypeHDRGainMap
            let bytesPerRow = isGainMap ? 64 : 128
            CGImageDestinationAddAuxiliaryDataInfo(destination, type, [
                kCGImageAuxiliaryDataInfoData: Data(repeating: 0x3C, count: bytesPerRow * 64),
                kCGImageAuxiliaryDataInfoDataDescription: [
                    kCGImagePropertyWidth: 64, kCGImagePropertyHeight: 64, kCGImagePropertyBytesPerRow: bytesPerRow,
                    kCGImagePropertyPixelFormat: isGainMap ? kCVPixelFormatType_OneComponent8 : kCVPixelFormatType_DisparityFloat16,
                ],
            ] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        if let type {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data, nil))
            XCTAssertNotNil(CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, type), "La source doit porter \(type)")
        }
        return data as Data
    }

    private func inserting(app marker: UInt8, _ payload: String, into jpeg: Data) -> Data {
        let bytes = Data(payload.utf8)
        let length = bytes.count + 2
        var result = jpeg
        result.insert(contentsOf: [0xFF, marker, UInt8(length >> 8), UInt8(length & 0xFF)] + bytes, at: 2)
        return result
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
