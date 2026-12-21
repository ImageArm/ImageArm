import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ImageStore: ObservableObject {
    @Published var files: [ImageFile] = [] {
        didSet { subscribeToFiles() }
    }
    @Published var showFilePicker = false
    @Published var isProcessing = false
    @Published var level: OptimizationLevel {
        didSet { UserDefaults.standard.set(level.rawValue, forKey: "optimizationLevel") }
    }

    @AppStorage("maxConcurrent") var maxConcurrent = 4
    @AppStorage("jpegLossy") var jpegLossyOverride = false
    @AppStorage("jpegQualityCustom") var jpegQualityCustom = 85.0
    @AppStorage("pngLossy") var pngLossyOverride = false
    @AppStorage("pngQualityCustom") var pngQualityCustom = 80.0
    @AppStorage("useCustomQuality") var useCustomQuality = false
    @AppStorage("preserveTimestamps") var preserveTimestamps = true
    @AppStorage("preserveMetadata") var preserveMetadata = true
    @AppStorage("playCompletionSound") var playCompletionSound = true

    private static let donationPromptsEnabled = true
    @AppStorage("donationBatchCount") var donationBatchCount = 0
    @AppStorage("donationNextPromptAt") var donationNextPromptAt = 2
    @AppStorage("donationDone") var donationDone = false
    @Published var showDonationPrompt = false
    @Published var donationTriggerCompletedCount = 0
    @Published var donationTriggerTotalSavings: Int64 = 0

    private let optimizer = ImageOptimizer()
    private var optimizationTask: Task<Void, Never>?
    private var auxiliaryTasks: [UUID: Task<Void, Never>] = [:]
    private var mainTaskRunning = false
    private var fileCancellables = Set<AnyCancellable>()
    private static let completionSound = NSSound(contentsOf: URL(fileURLWithPath: "/System/Library/Sounds/Glass.aiff"), byReference: true)

    init() {
        let hasStoredLevel = UserDefaults.standard.object(forKey: "optimizationLevel") != nil
        let saved = hasStoredLevel ? UserDefaults.standard.integer(forKey: "optimizationLevel") : OptimizationLevel.standard.rawValue
        self.level = OptimizationLevel(rawValue: saved) ?? .standard
        subscribeToFiles()
        resetDonationCountersIfVersionChanged()
    }

    private func resetDonationCountersIfVersionChanged() {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String ?? "") + "." + (info?["CFBundleVersion"] as? String ?? "")
        let stored = UserDefaults.standard.string(forKey: "donationAppVersion") ?? ""
        guard version != ".", version != stored else { return }
        UserDefaults.standard.set(version, forKey: "donationAppVersion")
        UserDefaults.standard.set(0, forKey: "donationBatchCount")
        UserDefaults.standard.set(2, forKey: "donationNextPromptAt")
        // donationDone conservé — si l'utilisateur a déjà donné, on s'en souvient
    }

    private func subscribeToFiles() {
        fileCancellables.removeAll()
        for file in files {
            file.objectWillChange
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &fileCancellables)
        }
    }

    var totalOriginalSize: Int64 {
        files.reduce(0) { $0 + $1.originalSize }
    }

    var totalOptimizedSize: Int64 {
        files.reduce(0) { $0 + ($1.optimizedSize ?? $1.originalSize) }
    }

    var totalSavings: Int64 {
        totalOriginalSize - totalOptimizedSize
    }

    var completedCount: Int {
        files.filter { $0.status.isComplete }.count
    }

    var firstProcessingFileID: ImageFile.ID? {
        files.first(where: { $0.status.currentTool != nil })?.id
    }

    // MARK: - Conditions d'activation (barre d'outils + barre des menus)

    // Chaque action existe désormais à deux endroits : dans la barre d'outils
    // (qui peut être masquée ou vidée) et dans la barre des menus. Ces
    // prédicats évitent de dupliquer les conditions entre les deux.

    var canOptimize: Bool { !isProcessing && !files.isEmpty }
    var canStop: Bool { isProcessing }
    var canClear: Bool { !files.isEmpty }
    var canClearCompleted: Bool { completedCount > 0 }

    static let supportedTypes: [UTType] = ([.png, .jpeg, .heic, .gif, .tiff, .svg, .webP, .icns] as [UTType])
        + [UTType(filenameExtension: "avif")].compactMap { $0 }
    static let supportedExtensions = Set(["png", "jpg", "jpeg", "heic", "heif", "gif", "tiff", "tif", "avif", "svg", "webp", "icns"])

    func addFiles(urls: [URL]) {
        // Clé de dédoublonnage : chemin réel, liens symboliques résolus. Le Set
        // couvre aussi le lot en cours — déposer un dossier ET un fichier qu'il
        // contient (ou un lien et sa cible) créait deux entrées pour le même
        // fichier, optimisées en parallèle sur les mêmes fichiers temporaires.
        var seen = Set(files.map { Self.dedupKey(for: $0.url) })
        var newFiles: [ImageFile] = []
        for url in urls {
            if url.hasDirectoryPath {
                collectFilesFromDirectory(url, seen: &seen, into: &newFiles)
            } else if Self.supportedExtensions.contains(url.pathExtension.lowercased()),
                      seen.insert(Self.dedupKey(for: url)).inserted {
                newFiles.append(ImageFile(url: url))
            }
        }
        if !newFiles.isEmpty {
            files.append(contentsOf: newFiles)
        }
    }

    private static func dedupKey(for url: URL) -> String {
        url.resolvingSymlinksInPath().path
    }

    private func collectFilesFromDirectory(_ url: URL, seen: inout Set<String>, into newFiles: inout [ImageFile]) {
        // Ne jamais descendre dans un paquet (.app, photothèque, .xcodeproj…) :
        // réécrire les .png/.icns d'une application invalide sa signature.
        // `.skipsPackageDescendants` ne couvre que les paquets rencontrés en
        // chemin, pas la racine : un paquet déposé lui-même est donc écarté ici.
        let isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
        guard !isPackage else {
            optiLog("\(url.lastPathComponent) : paquet ignoré (son contenu n'est pas parcouru)", level: .info)
            return
        }

        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .isPackageKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return }

        for case let fileURL as URL in enumerator {
            if Self.supportedExtensions.contains(fileURL.pathExtension.lowercased()),
               seen.insert(Self.dedupKey(for: fileURL)).inserted {
                newFiles.append(ImageFile(url: fileURL))
            }
        }
    }

    // MARK: - Lots d'optimisation

    /// Fichiers confiés à un lot vivant (en file ou en traitement) → lot propriétaire.
    /// Un fichier `.pending` peut déjà attendre dans la file d'un lot : sans ce
    /// registre, un dépôt pendant un traitement ou un « Réoptimiser » le relançait
    /// une seconde fois, en parallèle, sur les mêmes fichiers temporaires.
    private var claims: [ImageFile.ID: UUID] = [:]

    /// Lots annulés par `stopAll()` dont les tâches n'ont pas fini de se dérouler.
    /// Un nouveau lot les attend avant de démarrer : sinon Stop puis Optimiser
    /// faisait tourner l'ancienne et la nouvelle tâche sur le même fichier.
    private var drainingTasks: [UUID: Task<Void, Never>] = [:]

    private var mainBatchID: UUID?

    private func claim(_ candidates: [ImageFile], for batchID: UUID) -> [ImageFile] {
        let batch = candidates.filter { claims[$0.id] == nil }
        for file in batch { claims[file.id] = batchID }
        return batch
    }

    /// Ne libère que si le lot est toujours propriétaire : après un Stop, le
    /// fichier peut avoir été repris par un nouveau lot.
    private func release(_ file: ImageFile, from batchID: UUID) {
        if claims[file.id] == batchID { claims[file.id] = nil }
    }

    private func currentOverrides() -> QualityOverrides {
        QualityOverrides(
            useCustom: useCustomQuality,
            jpegLossy: jpegLossyOverride,
            jpegQuality: Int(jpegQualityCustom),
            pngLossy: pngLossyOverride,
            pngQuality: Int(pngQualityCustom),
            preserveTimestamps: preserveTimestamps,
            preserveMetadata: preserveMetadata
        )
    }

    private func runBatch(
        _ batch: [ImageFile],
        id batchID: UUID,
        after previous: [Task<Void, Never>],
        level: OptimizationLevel,
        maxConcurrent: Int,
        overrides: QualityOverrides
    ) async {
        for task in previous { await task.value }
        await withBoundedConcurrency(over: batch, maxConcurrent: maxConcurrent) { file in
            await self.optimizer.optimize(file: file, level: level, overrides: overrides)
            await self.release(file, from: batchID)
        }
        // Fichiers jamais démarrés (lot annulé avant leur tour).
        for file in batch { release(file, from: batchID) }
        drainingTasks[batchID] = nil
    }

    func optimizeAll() {
        let batchID = UUID()
        let batch = claim(files.filter { $0.status == .pending }, for: batchID)
        guard !batch.isEmpty else { return }

        let previous = Array(drainingTasks.values)
        let level = self.level
        let maxConc = self.maxConcurrent
        let overrides = currentOverrides()

        // If already processing, queue new files with bounded concurrency
        // to avoid overwriting optimizationTask (orphan + premature isProcessing=false)
        if isProcessing {
            let task = Task {
                defer {
                    self.auxiliaryTasks.removeValue(forKey: batchID)
                    if self.auxiliaryTasks.isEmpty && !self.mainTaskRunning { self.isProcessing = false }
                }
                await runBatch(batch, id: batchID, after: previous, level: level, maxConcurrent: maxConc, overrides: overrides)
                // Même logique de don que optimizationTask (F3).
                // Thread-safe : Task créé depuis @MainActor hérite du contexte (F9).
                guard !Task.isCancelled else { return }
                donationBatchCount += 1
                if Self.donationPromptsEnabled && !donationDone && completedCount > 0
                    && donationBatchCount >= max(1, donationNextPromptAt) {
                    donationNextPromptAt += 10
                    donationTriggerCompletedCount = completedCount
                    donationTriggerTotalSavings = max(0, totalSavings)
                    showDonationPrompt = true
                }
            }
            auxiliaryTasks[batchID] = task
            return
        }

        isProcessing = true
        mainTaskRunning = true
        mainBatchID = batchID

        optimizationTask = Task {
            await runBatch(batch, id: batchID, after: previous, level: level, maxConcurrent: maxConc, overrides: overrides)
            // Thread-safe : Task créé depuis @MainActor hérite du contexte (F9).
            guard !Task.isCancelled else { return }
            donationBatchCount += 1
            if Self.donationPromptsEnabled && !donationDone && completedCount > 0
                && donationBatchCount >= max(1, donationNextPromptAt) {
                donationNextPromptAt += 10
                donationTriggerCompletedCount = completedCount        // snapshot (F4)
                donationTriggerTotalSavings = max(0, totalSavings)   // clamped ≥ 0 (F5)
                showDonationPrompt = true
            }
            mainTaskRunning = false
            if auxiliaryTasks.isEmpty { isProcessing = false }
            optiLog(String(localized: "Traitement terminé"), level: .success)
            if playCompletionSound {
                Self.completionSound?.stop()
                Self.completionSound?.play()
            }
        }
    }

    func stopAll() {
        // Les tâches annulées continuent de se dérouler un instant (processus
        // en cours de terminaison, nettoyage des temporaires) : on les garde
        // pour que le prochain lot les attende.
        if mainTaskRunning, let task = optimizationTask, let id = mainBatchID {
            task.cancel()
            drainingTasks[id] = task
        }
        for (id, task) in auxiliaryTasks {
            task.cancel()
            drainingTasks[id] = task
        }
        auxiliaryTasks.removeAll()
        claims.removeAll()
        mainTaskRunning = false
        isProcessing = false
        for file in files where file.status.currentTool != nil {
            file.status = .pending
        }
    }

    func clearCompleted() {
        files.removeAll { $0.status.isComplete }
    }

    func clearAll() {
        stopAll()
        files.removeAll()
    }

    func removeFiles(_ ids: Set<ImageFile.ID>) {
        files.removeAll { ids.contains($0.id) }
    }

    func reoptimize(_ file: ImageFile) {
        // Refuser un fichier en cours de traitement, mais aussi un fichier qui
        // attend déjà dans la file d'un lot (statut `.pending`, donc invisible
        // au seul test du statut).
        guard file.status.currentTool == nil, claims[file.id] == nil else { return }
        let batchID = UUID()
        claims[file.id] = batchID
        file.status = .pending
        file.optimizedSize = nil
        let previous = Array(drainingTasks.values)
        let level = self.level
        let overrides = currentOverrides()
        isProcessing = true
        let task = Task {
            defer {
                self.auxiliaryTasks.removeValue(forKey: batchID)
                if self.auxiliaryTasks.isEmpty && !self.mainTaskRunning { self.isProcessing = false }
            }
            await runBatch([file], id: batchID, after: previous, level: level, maxConcurrent: 1, overrides: overrides)
        }
        auxiliaryTasks[batchID] = task
    }
}
