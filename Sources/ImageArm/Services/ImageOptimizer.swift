import Foundation
import ImageIO

/// Actor qui orchestre le pipeline d'optimisation multi-outils.
/// Bien que ce soit un actor, la concurrence fonctionne car `run()` suspend via
/// `withCheckedContinuation` + `terminationHandler`, libérant l'actor pour d'autres appels.
actor ImageOptimizer {
    private let toolManager = ToolManager()
    private let gpu = GPUProcessor.shared

    func optimize(file: ImageFile, level: OptimizationLevel, overrides: QualityOverrides = .none) async {
        guard !Task.isCancelled else {
            await MainActor.run { file.status = .pending }
            return
        }

        switch file.format {
        case .png:   await optimizePNG(file: file, level: level, overrides: overrides)
        case .jpeg:  await optimizeJPEG(file: file, level: level, overrides: overrides)
        case .heif:  await optimizeHEIF(file: file, level: level, overrides: overrides)
        case .gif:   await optimizeGIF(file: file, level: level, overrides: overrides)
        case .tiff:  await optimizeTIFF(file: file, level: level, overrides: overrides)
        case .avif:  await optimizeAVIF(file: file, level: level, overrides: overrides)
        case .svg:   await optimizeSVG(file: file, level: level, overrides: overrides)
        case .webp:  await optimizeWebP(file: file, level: level, overrides: overrides)
        case .icns:  await optimizeICNS(file: file, level: level, overrides: overrides)
        case .unknown:
            await MainActor.run { file.status = .failed(String(localized: "Format non supporté")) }
            return
        }

        // Un outil interrompu par l'annulation sort en erreur : certains
        // pipelines marquaient alors le fichier « échec ». Ce n'en est pas un —
        // il repasse en attente, pour être repris au prochain « Optimiser ».
        if Task.isCancelled {
            await MainActor.run {
                switch file.status {
                case .failed, .processing: file.status = .pending
                default: break
                }
            }
        }
    }

    // MARK: - Actual step counts (accounts for missing tools)

    private func actualPNGSteps(level: OptimizationLevel, overrides: QualityOverrides) -> Int {
        let pngIsLossy = overrides.effectivePNGLossy(level: level)
        var steps = 0
        if pngIsLossy && toolManager.find("pngquant") != nil { steps += 1 }
        if toolManager.find("oxipng") != nil { steps += 1 }
        return max(steps, 1)
    }

    private func actualJPEGSteps(level: OptimizationLevel, overrides: QualityOverrides) -> Int {
        let jpegIsLossy = overrides.effectiveJPEGLossy(level: level)
        var steps = 0
        if jpegIsLossy && gpu != nil { steps += 1 }
        if toolManager.find("jpegtran") != nil { steps += 1 }
        return max(steps, 1)
    }

    // MARK: - PNG

    private func optimizePNG(file: ImageFile, level: OptimizationLevel, overrides: QualityOverrides) async {
        let path = targetPath(of: file)
        let tempPath = path + ".imagearm.tmp"
        let total = actualPNGSteps(level: level, overrides: overrides)
        var step = 0
        defer { cleanupTemps(around: path) }

        guard copyFile(from: path, to: tempPath) else {
            await setFailed(file, String(localized: "Erreur de copie"))
            return
        }

        var bestPath = tempPath
        var bestSize = fileSize(tempPath)
        let pngIsLossy = overrides.effectivePNGLossy(level: level)
        let pngQRange = overrides.effectivePNGQualityRange(level: level)

        // --- pngquant (lossy quantization) ---
        // Benchmark 2026-03-31: GPU Metal PNG retiré (0/50 victoires, +68% taille)
        if pngIsLossy, let pngquant = toolManager.find("pngquant") {
            step += 1
            await setProcessing(file, "pngquant", step: step, total: total)
            let quantOut = tempPath + ".quant.png"
            let (minQ, maxQ) = pngQRange
            let result = await run(pngquant, args: [
                "--force",
                "--quality=\(minQ)-\(maxQ)",
                "--speed=1",
                "--strip",
                "--output", quantOut,
                tempPath
            ])
            if result.exitCode == 0 {
                bestPath = keepBest(&bestSize, candidate: quantOut, current: bestPath, tempBase: tempPath)
            }
            cleanupIfNot(quantOut, keep: bestPath)
        }

        guard !Task.isCancelled else {
            await MainActor.run { file.status = .pending }
            return
        }

        // --- oxipng (lossless recompression on best candidate) ---
        if let oxipng = toolManager.find("oxipng"), copyFile(from: bestPath, to: tempPath + ".oxi.png") {
            step += 1
            await setProcessing(file, "oxipng", step: step, total: total)
            let oxiOut = tempPath + ".oxi.png"
            var args = ["-o", "\(level.oxipngLevel)", "--threads", "1"]
            if overrides.effectiveStripMetadata(level: level) { args += ["--strip", "safe"] }
            args.append(oxiOut)
            let result = await run(oxipng, args: args)
            if result.exitCode == 0 {
                bestPath = keepBest(&bestSize, candidate: oxiOut, current: bestPath, tempBase: tempPath)
            }
            cleanupIfNot(oxiOut, keep: bestPath)
        }

        // pngcrush retiré — Benchmark 2026-03-31: 0/50 victoires

        guard !Task.isCancelled else {
            await MainActor.run { file.status = .pending }
            return
        }
        await finalize(file: file, originalPath: path, bestPath: bestPath, bestSize: bestSize, overrides: overrides)
    }

    // MARK: - JPEG

    private func optimizeJPEG(file: ImageFile, level: OptimizationLevel, overrides: QualityOverrides) async {
        let path = targetPath(of: file)
        let tempPath = path + ".imagearm.tmp"
        let total = actualJPEGSteps(level: level, overrides: overrides)
        var step = 0
        defer { cleanupTemps(around: path) }

        guard copyFile(from: path, to: tempPath) else {
            await setFailed(file, String(localized: "Erreur de copie"))
            return
        }

        var bestPath = tempPath
        var bestSize = fileSize(tempPath)
        let jpegIsLossy = overrides.effectiveJPEGLossy(level: level)
        let jpegQ = overrides.effectiveJPEGQuality(level: level)

        // --- GPU hardware JPEG encoding (Apple Silicon media engine) ---
        if jpegIsLossy, let gpu = gpu {
            step += 1
            await setProcessing(file, "Metal GPU", step: step, total: total)
            let gpuOut = tempPath + ".gpu.jpg"
            do {
                try gpu.encodeJPEGHardware(
                    inputPath: tempPath,
                    outputPath: gpuOut,
                    quality: jpegQ,
                    stripMetadata: overrides.effectiveStripMetadata(level: level)
                )
                bestPath = keepBest(&bestSize, candidate: gpuOut, current: bestPath, tempBase: tempPath)
            } catch {
                optiLog(String(localized: "Metal GPU JPEG : \(error.localizedDescription)"), level: .warning)
            }
            cleanupIfNot(gpuOut, keep: bestPath)
        }

        guard !Task.isCancelled else {
            await MainActor.run { file.status = .pending }
            return
        }

        // --- mozjpeg jpegtran (lossless progressive recompression) ---
        if let jpegtran = toolManager.find("jpegtran") {
            step += 1
            await setProcessing(file, "mozjpeg", step: step, total: total)
            let mozOut = tempPath + ".moz.jpg"
            var args = [
                "-copy", overrides.effectiveStripMetadata(level: level) ? "none" : "all",
                "-optimize",
            ]
            if level.jpegProgressive { args.append("-progressive") }
            args += ["-outfile", mozOut, bestPath]
            let result = await run(jpegtran, args: args)
            if result.exitCode == 0 {
                bestPath = keepBest(&bestSize, candidate: mozOut, current: bestPath, tempBase: tempPath)
            }
            cleanupIfNot(mozOut, keep: bestPath)
        }

        guard !Task.isCancelled else {
            await MainActor.run { file.status = .pending }
            return
        }
        await finalize(file: file, originalPath: path, bestPath: bestPath, bestSize: bestSize, overrides: overrides)
    }

    // MARK: - HEIF

    private func optimizeHEIF(file: ImageFile, level: OptimizationLevel, overrides: QualityOverrides) async {
        let path = targetPath(of: file)
        let tempPath = path + ".imagearm.tmp"
        let total = actualHEIFSteps(level: level)
        var step = 0
        defer { cleanupTemps(around: path) }

        // Le ré-encodage ImageIO n'écrit que l'image principale : une séquence
        // ou une image avec gain map HDR / profondeur serait aplatie, et la
        // sortie — forcément plus petite — remplacerait l'original.
        guard !Self.reencodingWouldDropContent(atPath: path) else {
            optiLog("\(file.url.lastPathComponent) : plusieurs images ou données auxiliaires (HDR, profondeur), ignoré pour ne rien perdre", level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
            return
        }

        guard copyFile(from: path, to: tempPath) else {
            await setFailed(file, String(localized: "Erreur de copie"))
            return
        }

        var bestPath = tempPath
        var bestSize = fileSize(tempPath)
        let heifIsLossy = level.heifLossy

        // --- Lossy HEIF encoding (GPU hardware, configurable quality) ---
        if heifIsLossy, let gpu = gpu {
            step += 1
            await setProcessing(file, "HEIF lossy", step: step, total: total)
            let lossyOut = tempPath + ".imagearm.heif.lossy"
            do {
                try gpu.encodeHEIFHardware(
                    inputPath: tempPath,
                    outputPath: lossyOut,
                    quality: level.heifQuality,
                    stripMetadata: overrides.effectiveStripMetadata(level: level)
                )
                bestPath = keepBest(&bestSize, candidate: lossyOut, current: bestPath, tempBase: tempPath)
            } catch {
                optiLog(String(localized: "HEIF lossy : \(error.localizedDescription)"), level: .warning)
            }
            cleanupIfNot(lossyOut, keep: bestPath)
        }

        guard !Task.isCancelled else {
            await MainActor.run { file.status = .pending }
            return
        }

        // --- Max quality HEIF encoding (GPU hardware, quality = 1.0) ---
        if let gpu = gpu {
            step += 1
            await setProcessing(file, "HEIF qualité max", step: step, total: total)
            let losslessOut = tempPath + ".imagearm.heif.lossless"
            do {
                try gpu.encodeHEIFMaxQuality(
                    inputPath: tempPath,
                    outputPath: losslessOut,
                    stripMetadata: overrides.effectiveStripMetadata(level: level)
                )
                bestPath = keepBest(&bestSize, candidate: losslessOut, current: bestPath, tempBase: tempPath)
            } catch {
                optiLog(String(localized: "HEIF qualité max : \(error.localizedDescription)"), level: .warning)
            }
            cleanupIfNot(losslessOut, keep: bestPath)
        }

        guard !Task.isCancelled else {
            await MainActor.run { file.status = .pending }
            return
        }
        await finalize(file: file, originalPath: path, bestPath: bestPath, bestSize: bestSize, overrides: overrides)
    }

    private func actualHEIFSteps(level: OptimizationLevel) -> Int {
        var steps = 0
        if gpu != nil {
            if level.heifLossy { steps += 1 }  // lossy
            steps += 1                           // lossless (always)
        }
        return max(steps, 1)
    }

    // MARK: - GIF

    private func optimizeGIF(file: ImageFile, level: OptimizationLevel, overrides: QualityOverrides) async {
        let path = targetPath(of: file)
        guard let gifsicle = toolManager.find("gifsicle") else {
            optiLog("\(file.url.lastPathComponent) : gifsicle non disponible, ignoré", level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
            return
        }

        await setProcessing(file, "gifsicle", step: 1, total: 1)
        let tempOut = path + ".imagearm.gif"
        defer { cleanupTemps(around: path) }

        let origSize = fileSize(path)
        var args = ["--optimize=\(level.gifOptimizeLevel)"]
        if level.gifLossy { args.append("--lossy=\(level.gifLossyLevel)") }
        if overrides.effectiveStripMetadata(level: level) { args.append("--no-comments") }
        args += [path, "--output", tempOut]

        let result = await run(gifsicle, args: args)
        guard result.exitCode == 0 else {
            await setFailed(file, result.stderr.prefix(200).description)
            return
        }

        let newSize = fileSize(tempOut)
        if newSize < origSize && newSize > 0 {
            await safeReplace(file: file, originalPath: path, optimizedPath: tempOut, originalSize: origSize, optimizedSize: newSize, preserveTimestamps: overrides.preserveTimestamps)
        } else {
            optiLog(String(localized: "\(file.url.lastPathComponent) : déjà optimal (\(formatBytes(origSize)))"), level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
        }
    }

    // MARK: - TIFF

    private func optimizeTIFF(file: ImageFile, level: OptimizationLevel, overrides: QualityOverrides) async {
        let path = targetPath(of: file)
        guard let tiffutil = toolManager.find("tiffutil") else {
            optiLog("\(file.url.lastPathComponent) : tiffutil non disponible, ignoré", level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
            return
        }

        await setProcessing(file, "tiffutil", step: 1, total: 1)
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        let tempOut = path + ".imagearm.\(ext)"
        defer { cleanupTemps(around: path) }

        let origSize = fileSize(path)
        let result = await run(tiffutil, args: ["-lzw", path, "-out", tempOut])
        guard result.exitCode == 0 else {
            await setFailed(file, result.stderr.prefix(200).description)
            return
        }

        let newSize = fileSize(tempOut)
        if newSize < origSize && newSize > 0 {
            await safeReplace(file: file, originalPath: path, optimizedPath: tempOut, originalSize: origSize, optimizedSize: newSize, preserveTimestamps: overrides.preserveTimestamps)
        } else {
            optiLog(String(localized: "\(file.url.lastPathComponent) : déjà optimal (\(formatBytes(origSize)))"), level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
        }
    }

    // MARK: - ICNS

    private func optimizeICNS(file: ImageFile, level: OptimizationLevel, overrides: QualityOverrides) async {
        let path = targetPath(of: file)
        guard let iconutil = toolManager.find("iconutil") else {
            optiLog("\(file.url.lastPathComponent) : iconutil non disponible, ignoré", level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
            return
        }

        let tmpIconset = path + ".imagearm.iconset"
        let tempOut    = path + ".imagearm.icns"
        defer {
            try? FileManager.default.removeItem(atPath: tmpIconset)
            try? FileManager.default.removeItem(atPath: tempOut)
        }

        let origSize = fileSize(path)

        // Supprimer un éventuel dossier orphelin d'un run précédent (crash sans defer).
        // Sans cette ligne, iconutil échouerait avec "file exists".
        try? FileManager.default.removeItem(atPath: tmpIconset)

        // Étape 1 : extraire .icns → .iconset (dossier de PNGs)
        await setProcessing(file, "iconutil", step: 1, total: 2)
        let extractResult = await run(iconutil, args: ["-c", "iconset", path, "-o", tmpIconset])
        guard extractResult.exitCode == 0 else {
            await setFailed(file, extractResult.stderr.prefix(200).description)
            return
        }

        // Lire le contenu du .iconset (F1: découpler oxipng de la lecture du répertoire)
        guard let allEntries = try? FileManager.default.contentsOfDirectory(atPath: tmpIconset) else {
            await setFailed(file, "Impossible de lire le .iconset temporaire")
            return
        }
        // Fichiers .icns legacy (sans ressources PNG) → pas de compression possible (F3)
        guard allEntries.contains(where: { $0.hasSuffix(".png") }) else {
            optiLog("\(file.url.lastPathComponent) : .icns sans ressources PNG (format legacy), ignoré", level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
            return
        }

        // Optimiser chaque PNG du .iconset avec oxipng (in-place)
        if let oxipng = toolManager.find("oxipng") {
            let pngs = allEntries.filter { $0.hasSuffix(".png") }
            for png in pngs {
                if Task.isCancelled { break }
                let pngPath = (tmpIconset as NSString).appendingPathComponent(png)
                var args = ["-o", "\(level.oxipngLevel)", "--threads", "1"]
                if overrides.effectiveStripMetadata(level: level) { args += ["--strip", "safe"] }
                args.append(pngPath)
                _ = await run(oxipng, args: args)
            }
        } else {
            optiLog("\(file.url.lastPathComponent) : oxipng non disponible, optimisation PNG ignorée (iconutil seul)", level: .info)
        }

        // Vérifier la cancellation avant l'étape de recompilation (F2)
        guard !Task.isCancelled else {
            await MainActor.run { file.status = .pending }
            return
        }

        // Étape 2 : recompiler .iconset → .icns
        await setProcessing(file, "iconutil", step: 2, total: 2)
        let compileResult = await run(iconutil, args: ["-c", "icns", tmpIconset, "-o", tempOut])
        guard compileResult.exitCode == 0 else {
            await setFailed(file, compileResult.stderr.prefix(200).description)
            return
        }

        let newSize = fileSize(tempOut)
        if newSize < origSize && newSize > 0 {
            await safeReplace(file: file, originalPath: path, optimizedPath: tempOut,
                              originalSize: origSize, optimizedSize: newSize,
                              preserveTimestamps: overrides.preserveTimestamps)
        } else {
            optiLog(String(localized: "\(file.url.lastPathComponent) : déjà optimal (\(formatBytes(origSize)))"), level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
        }
    }

    // MARK: - AVIF

    private func optimizeAVIF(file: ImageFile, level: OptimizationLevel, overrides: QualityOverrides) async {
        let path = targetPath(of: file)
        let tempPath = path + ".imagearm.tmp"
        let total = actualAVIFSteps(level: level)
        var step = 0
        defer { cleanupTemps(around: path) }

        // Le ré-encodage ImageIO n'écrit que l'image principale : une séquence
        // ou une image avec gain map HDR / profondeur serait aplatie, et la
        // sortie — forcément plus petite — remplacerait l'original.
        guard !Self.reencodingWouldDropContent(atPath: path) else {
            optiLog("\(file.url.lastPathComponent) : plusieurs images ou données auxiliaires (HDR, profondeur), ignoré pour ne rien perdre", level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
            return
        }

        guard copyFile(from: path, to: tempPath) else {
            await setFailed(file, String(localized: "Erreur de copie"))
            return
        }

        var bestPath = tempPath
        var bestSize = fileSize(tempPath)

        // --- Lossy AVIF encoding (GPU hardware, qualité configurable) ---
        if level.avifLossy, let gpu = gpu {
            step += 1
            await setProcessing(file, "AVIF lossy", step: step, total: total)
            let lossyOut = tempPath + ".imagearm.avif.lossy"
            do {
                try gpu.encodeAVIFHardware(
                    inputPath: tempPath,
                    outputPath: lossyOut,
                    quality: level.avifQuality,
                    stripMetadata: overrides.effectiveStripMetadata(level: level)
                )
                bestPath = keepBest(&bestSize, candidate: lossyOut, current: bestPath, tempBase: tempPath)
            } catch {
                optiLog(String(localized: "AVIF lossy : \(error.localizedDescription)"), level: .warning)
            }
            cleanupIfNot(lossyOut, keep: bestPath)
        }

        guard !Task.isCancelled else {
            await MainActor.run { file.status = .pending }
            return
        }

        // --- Max quality AVIF encoding (GPU hardware, qualité = 100) ---
        if let gpu = gpu {
            step += 1
            await setProcessing(file, "AVIF qualité max", step: step, total: total)
            let maxOut = tempPath + ".imagearm.avif.max"
            do {
                try gpu.encodeAVIFMaxQuality(
                    inputPath: tempPath,
                    outputPath: maxOut,
                    stripMetadata: overrides.effectiveStripMetadata(level: level)
                )
                bestPath = keepBest(&bestSize, candidate: maxOut, current: bestPath, tempBase: tempPath)
            } catch {
                optiLog(String(localized: "AVIF qualité max : \(error.localizedDescription)"), level: .warning)
            }
            cleanupIfNot(maxOut, keep: bestPath)
        }

        guard !Task.isCancelled else {
            await MainActor.run { file.status = .pending }
            return
        }
        await finalize(file: file, originalPath: path, bestPath: bestPath, bestSize: bestSize, overrides: overrides)
    }

    private func actualAVIFSteps(level: OptimizationLevel) -> Int {
        var steps = 0
        if gpu != nil {
            if level.avifLossy { steps += 1 }
            steps += 1  // max quality (always)
        }
        return max(steps, 1)
    }

    // MARK: - SVG

    private func optimizeSVG(file: ImageFile, level: OptimizationLevel, overrides: QualityOverrides) async {
        let path = targetPath(of: file)
        guard let svgo = toolManager.find("svgo") else {
            optiLog("\(file.url.lastPathComponent) : svgo non disponible, ignoré", level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
            return
        }

        await setProcessing(file, "svgo", step: 1, total: 1)
        let tempOut = path + ".imagearm.svg"
        defer { cleanupTemps(around: path) }

        let origSize = fileSize(path)
        var args = ["-i", path, "-o", tempOut]
        if level.svgoMultipass { args.append("--multipass") }
        if !overrides.effectiveStripMetadata(level: level) {
            let svgoConfigURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("imagearm-svgo-preserve.mjs")
            let config = """
            export default {
              plugins: [{
                name: 'preset-default',
                params: { overrides: { removeComments: false, removeMetadata: false } }
              }]
            }
            """
            try? config.write(to: svgoConfigURL, atomically: true, encoding: .utf8)
            args += ["--config", svgoConfigURL.path]
        }
        let result = await run(svgo, args: args)
        guard result.exitCode == 0 else {
            await setFailed(file, result.stderr.prefix(200).description)
            return
        }

        let newSize = fileSize(tempOut)
        if newSize < origSize && newSize > 0 {
            await safeReplace(file: file, originalPath: path, optimizedPath: tempOut, originalSize: origSize, optimizedSize: newSize, preserveTimestamps: overrides.preserveTimestamps)
        } else {
            optiLog(String(localized: "\(file.url.lastPathComponent) : déjà optimal (\(formatBytes(origSize)))"), level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
        }
    }

    // MARK: - WebP

    private func optimizeWebP(file: ImageFile, level: OptimizationLevel, overrides: QualityOverrides) async {
        let path = targetPath(of: file)
        guard let cwebp = toolManager.find("cwebp") else {
            optiLog("\(file.url.lastPathComponent) : cwebp non disponible, ignoré", level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
            return
        }

        await setProcessing(file, "cwebp", step: 1, total: 1)
        let tempOut = path + ".imagearm.webp"
        defer { cleanupTemps(around: path) }

        var args: [String]
        if level.webpLossless {
            args = ["-lossless", "-z", "\(level.webpCompressionLevel)", path, "-o", tempOut]
        } else {
            args = ["-q", "\(level.webpQuality)", "-m", "\(level.webpCompressionLevel)", path, "-o", tempOut]
        }
        if !overrides.effectiveStripMetadata(level: level) { args += ["-metadata", "all"] }

        let result = await run(cwebp, args: args)
        guard result.exitCode == 0 else {
            await setFailed(file, result.stderr.prefix(200).description)
            return
        }

        let origSize = fileSize(path)
        let newSize = fileSize(tempOut)
        if newSize < origSize && newSize > 0 {
            await safeReplace(file: file, originalPath: path, optimizedPath: tempOut, originalSize: origSize, optimizedSize: newSize, preserveTimestamps: overrides.preserveTimestamps)
        } else {
            optiLog(String(localized: "\(file.url.lastPathComponent) : déjà optimal (\(formatBytes(origSize)))"), level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
        }
    }

    // MARK: - Helpers

    private func finalize(file: ImageFile, originalPath: String, bestPath: String, bestSize: Int64, overrides: QualityOverrides) async {
        let originalSize = fileSize(originalPath)

        if bestSize < originalSize && bestSize > 0 && bestPath != originalPath {
            await safeReplace(file: file, originalPath: originalPath, optimizedPath: bestPath, originalSize: originalSize, optimizedSize: bestSize, preserveTimestamps: overrides.preserveTimestamps)
        } else {
            let name = URL(fileURLWithPath: originalPath).lastPathComponent
            let formattedSize = formatBytes(originalSize)
            optiLog(String(localized: "\(name) : déjà optimal (\(formattedSize))"), level: .info)
            await MainActor.run { file.status = .alreadyOptimal }
        }
    }

    /// Safe in-place replace: backup original, move optimized, trash backup
    private func safeReplace(file: ImageFile, originalPath: String, optimizedPath: String, originalSize: Int64, optimizedSize: Int64, preserveTimestamps: Bool) async {
        let name = URL(fileURLWithPath: originalPath).lastPathComponent
        let originalAttrs = preserveTimestamps
            ? (try? FileManager.default.attributesOfItem(atPath: originalPath))
            : nil
        let backupPath = originalPath + ".imagearm.backup"
        do {
            try FileManager.default.moveItem(atPath: originalPath, toPath: backupPath)
            try FileManager.default.moveItem(atPath: optimizedPath, toPath: originalPath)
            try? FileManager.default.trashItem(at: URL(fileURLWithPath: backupPath), resultingItemURL: nil)
            if FileManager.default.fileExists(atPath: backupPath) {
                try? FileManager.default.removeItem(atPath: backupPath)
            }
            if let attrs = originalAttrs {
                var tsAttrs: [FileAttributeKey: Any] = [:]
                if let cd = attrs[.creationDate] { tsAttrs[.creationDate] = cd }
                if let md = attrs[.modificationDate] { tsAttrs[.modificationDate] = md }
                if !tsAttrs.isEmpty {
                    do {
                        try FileManager.default.setAttributes(tsAttrs, ofItemAtPath: originalPath)
                    } catch {
                        optiLog(String(localized: "\(name) : impossible de restaurer les dates (\(error.localizedDescription))"), level: .warning)
                    }
                }
            }
            let saved = originalSize - optimizedSize
            let pct = originalSize > 0 ? Double(saved) / Double(originalSize) * 100 : 0
            optiLog("\(name) : \(formatBytes(originalSize)) -> \(formatBytes(optimizedSize)) (-\(formatBytes(saved)), \(String(format: "%.1f%%", pct)))", level: .success)
            await MainActor.run {
                file.optimizedSize = optimizedSize
                file.status = .done(savedBytes: saved)
            }
        } catch {
            if !FileManager.default.fileExists(atPath: originalPath),
               FileManager.default.fileExists(atPath: backupPath) {
                do {
                    try FileManager.default.moveItem(atPath: backupPath, toPath: originalPath)
                } catch let restoreError {
                    optiLog("\(name) : \(String(localized: "ERREUR restauration backup")) - \(restoreError.localizedDescription)", level: .error)
                }
            }
            optiLog("\(name) : \(String(localized: "ERREUR")) - \(error.localizedDescription)", level: .error)
            await MainActor.run { file.status = .failed(String(localized: "Erreur remplacement")) }
        }
    }

    private func keepBest(_ bestSize: inout Int64, candidate: String, current: String, tempBase: String) -> String {
        let candidateSize = fileSize(candidate)
        if candidateSize < bestSize && candidateSize > 0 {
            let formattedCandidate = formatBytes(candidateSize)
            let formattedBest = formatBytes(bestSize)
            optiLog(String(localized: "  meilleur résultat : \(formattedCandidate) (vs \(formattedBest))"), level: .info)
            if current != tempBase {
                try? FileManager.default.removeItem(atPath: current)
            }
            bestSize = candidateSize
            return candidate
        }
        return current
    }

    private func cleanupIfNot(_ path: String, keep: String) {
        if path != keep {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    /// Clean temp files only for a specific file (not all .imagearm files in directory)
    private func cleanupTemps(around path: String) {
        let baseName = URL(fileURLWithPath: path).lastPathComponent
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().path
        if let items = try? FileManager.default.contentsOfDirectory(atPath: dir) {
            for item in items where item.hasPrefix(baseName + ".imagearm.") && !item.hasSuffix(".imagearm.backup") {
                try? FileManager.default.removeItem(atPath: dir + "/" + item)
            }
        }
    }

    /// Chemin du fichier réellement traité. Si l'entrée est un lien symbolique,
    /// on travaille sur sa cible : `copyItem` recopierait le lien lui-même, et
    /// les outils écriraient alors à travers la « copie de travail » directement
    /// dans l'original — sans backup ni corbeille. En résolvant le lien, la
    /// cible passe par le pipeline normal (temporaires, backup, corbeille) et
    /// le lien reste intact.
    private func targetPath(of file: ImageFile) -> String {
        let path = file.url.path
        let type = try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType
        guard type == .typeSymbolicLink else { return path }
        return file.url.resolvingSymlinksInPath().path
    }

    /// Vrai si ré-encoder ce fichier via ImageIO ferait perdre du contenu :
    /// conteneur à plusieurs images (animation, rafale) ou données auxiliaires
    /// attachées à l'image principale (gain map HDR, profondeur, masques).
    /// Les encodeurs de `GPUProcessor` n'écrivent que l'image d'index 0.
    static func reencodingWouldDropContent(atPath path: String) -> Bool {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else {
            return false  // illisible : le pipeline échouera proprement plus loin
        }
        if CGImageSourceGetCount(source) > 1 { return true }

        var auxiliaryTypes: [CFString] = [
            kCGImageAuxiliaryDataTypeHDRGainMap,
            kCGImageAuxiliaryDataTypeDepth,
            kCGImageAuxiliaryDataTypeDisparity,
            kCGImageAuxiliaryDataTypePortraitEffectsMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationSkinMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationHairMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationTeethMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationGlassesMatte,
            kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte,
        ]
        if #available(macOS 15.0, *) {
            auxiliaryTypes.append(kCGImageAuxiliaryDataTypeISOGainMap)
        }
        return auxiliaryTypes.contains {
            CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, $0) != nil
        }
    }

    private func copyFile(from src: String, to dst: String) -> Bool {
        try? FileManager.default.removeItem(atPath: dst)
        return (try? FileManager.default.copyItem(atPath: src, toPath: dst)) != nil
    }

    private func fileSize(_ path: String) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
    }

    private func setProcessing(_ file: ImageFile, _ tool: String, step: Int, total: Int) async {
        let name = file.url.lastPathComponent
        let isGPU = tool.contains("Metal") || tool.contains("GPU")
        optiLog("[\(step)/\(total)] \(name) : \(tool)...", level: isGPU ? .gpu : .info)
        await MainActor.run { file.status = .processing(tool: tool, step: step, totalSteps: total) }
    }

    private func setFailed(_ file: ImageFile, _ msg: String) async {
        optiLog("\(file.url.lastPathComponent) : \(String(localized: "ERREUR")) - \(msg)", level: .error)
        await MainActor.run { file.status = .failed(msg) }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private struct ProcessResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private static let extendedPATH: String = {
        let extra = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/opt/homebrew/opt/mozjpeg/bin",
            "/usr/local/opt/mozjpeg/bin",
        ]
        let current = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        return (extra + [current]).joined(separator: ":")
    }()

    private func run(_ executable: String, args: [String]) async -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Self.extendedPATH
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdoutHandle = stdoutPipe.fileHandleForReading
        let stderrHandle = stderrPipe.fileHandleForReading
        let readGroup = DispatchGroup()

        nonisolated(unsafe) var stdoutData = Data()
        nonisolated(unsafe) var stderrData = Data()

        // `Process.terminate()` lève une exception Objective-C (« task not
        // launched ») si le processus n'a pas démarré. Or `onCancel` s'exécute
        // immédiatement quand la tâche est déjà annulée à l'entrée de `run()`,
        // donc avant `process.run()`. Le verrou sérialise lancement et
        // annulation : on ne termine qu'un processus lancé, et on ne lance pas
        // un processus déjà annulé.
        let launch = LaunchState()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Enter group BEFORE run() so terminationHandler always finds count > 0,
                // even if the process exits before the async reads are dispatched.
                readGroup.enter()
                readGroup.enter()

                // Set terminationHandler BEFORE run() to avoid race condition
                // where process exits before handler is assigned.
                process.terminationHandler = { _ in
                    readGroup.notify(queue: .global()) {
                        continuation.resume(returning: ProcessResult(
                            exitCode: process.terminationStatus,
                            stdout: String(data: stdoutData, encoding: .utf8) ?? "",
                            stderr: String(data: stderrData, encoding: .utf8) ?? ""
                        ))
                    }
                }

                let outcome = launch.start { try process.run() }
                if outcome != .launched {
                    process.terminationHandler = nil
                    readGroup.leave()
                    readGroup.leave()
                    // Annulé avant lancement : pas de message, comme pour un
                    // processus terminé par l'annulation (stderr vide).
                    var message = ""
                    if case .failed(let description) = outcome { message = description }
                    continuation.resume(returning: ProcessResult(exitCode: -1, stdout: "", stderr: message))
                    return
                }

                // Read pipe data AFTER process started to avoid deadlock
                // when the pipe buffer (64KB) fills up.
                DispatchQueue.global().async {
                    stdoutData = stdoutHandle.readDataToEndOfFile()
                    readGroup.leave()
                }
                DispatchQueue.global().async {
                    stderrData = stderrHandle.readDataToEndOfFile()
                    readGroup.leave()
                }
            }
        } onCancel: {
            launch.cancel { process.terminate() }
        }
    }
}

/// État de lancement d'un `Process`, partagé entre le corps de `run()` et son
/// gestionnaire d'annulation (qui s'exécute sur un thread quelconque).
private final class LaunchState: @unchecked Sendable {
    enum Outcome: Equatable {
        case launched
        case cancelled
        case failed(String)
    }

    private let lock = NSLock()
    private var launched = false
    private var cancelled = false

    /// Lance le processus, sauf si l'annulation est déjà arrivée.
    func start(_ launchProcess: () throws -> Void) -> Outcome {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return .cancelled }
        do {
            try launchProcess()
            launched = true
            return .launched
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Termine le processus s'il est lancé ; sinon mémorise l'annulation pour
    /// que `start` ne le lance pas.
    func cancel(_ terminate: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        if launched { terminate() }
    }
}

/// Execute async work on `items` with at most `maxConcurrent` tasks in flight.
/// Stops submitting new tasks as soon as the parent Task is cancelled.
func withBoundedConcurrency<T: Sendable>(
    over items: [T],
    maxConcurrent: Int,
    body: @escaping @Sendable (T) async -> Void
) async {
    await withTaskGroup(of: Void.self) { group in
        var running = 0
        var index = 0
        while index < items.count {
            guard !Task.isCancelled else { break }
            if running < maxConcurrent {
                let item = items[index]
                index += 1
                running += 1
                group.addTask { await body(item) }
            } else {
                await group.next()
                running -= 1
            }
        }
        for await _ in group {}
    }
}
