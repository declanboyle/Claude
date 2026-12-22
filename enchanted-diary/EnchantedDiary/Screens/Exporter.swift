import DiaryCore
import PencilKit
import SwiftUI
import UIKit

struct ExportedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Makes files the writer can take away.
@MainActor
enum Exporter {
    private static func freshFolder() throws -> URL {
        // Clear away earlier exports, so copies of the diary do not pile up.
        let root = URL.temporaryDirectory.appending(path: "Export", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        return root
    }

    private static func name(of conversation: Conversation) -> String {
        conversation.startedAt.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash)
            .time(includingFractionalSeconds: false).timeSeparator(.omitted).dateTimeSeparator(.space))
    }

    static func pdf(of conversation: Conversation, preferences: Preferences) throws -> URL {
        let url = try freshFolder().appending(path: "Diary \(name(of: conversation)).pdf")
        try pdfData(of: conversation, preferences: preferences).write(to: url, options: .completeFileProtectionUnlessOpen)
        return url
    }

    static func pdfData(of conversation: Conversation, preferences: Preferences) -> Data {
        let entries = conversation.orderedEntries.map { (entry: $0, layout: $0.layout()) }
        let sheet = CGRect(x: 0, y: 0, width: Sheet.width, height: Sheet.height)
        return UIGraphicsPDFRenderer(bounds: sheet).pdfData { pdf in
            for page in conversation.orderedPages {
                let ink = page.drawing.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
                // A page written past its foot is exported whole.
                let height = ink.strokes.isEmpty ? Sheet.height : max(Sheet.height, ink.bounds.maxY + 40)
                let bounds = CGRect(x: 0, y: 0, width: Sheet.width, height: height)
                pdf.beginPage(withBounds: bounds, pageInfo: [:])
                preferences.paper.color.setFill()
                UIRectFill(bounds)
                Ruling.draw(preferences.ruling)
                for (entry, layout) in entries {
                    guard let index = entry.replyPages.firstIndex(of: page.id) else { continue }
                    for line in layout.lines where line.page == index {
                        InkPainter.draw(line, color: entry.replyInk.color, paper: preferences.paper.color, in: pdf.cgContext)
                    }
                }
                if !ink.strokes.isEmpty {
                    let area = ink.bounds.insetBy(dx: -4, dy: -4)
                    UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                        ink.image(from: area, scale: 3).draw(in: area)
                    }
                }
            }
        }
    }

    static func text(of conversation: Conversation) -> String {
        conversation.orderedEntries.map { entry in
            var part = "[\(entry.writtenAt.formatted(date: .long, time: .shortened))]\n\(entry.text)\n"
            if !entry.replyText.isEmpty { part += "\n    \(entry.replyText.replacingOccurrences(of: "\n", with: "\n    "))\n" }
            return part
        }.joined(separator: "\n")
    }

    /// Everything the app has stored, in one zip file.
    static func archive(of store: DiaryStore, preferences: Preferences) async throws -> URL {
        struct SavedPage: Encodable { let number: Int; let pencilKitDrawing: Data? }
        struct SavedEntry: Encodable { let writtenAt: Date; let text, recognizedText, reply: String; let repliedAt: Date? }
        struct SavedConversation: Encodable { let startedAt: Date; let pages: [SavedPage]; let entries: [SavedEntry] }
        struct SavedMemory: Encodable { let text: String; let createdAt: Date; let approved: Bool }

        let root = try freshFolder()
        let folder = root.appending(path: "Diary", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        var used = Set<String>()
        for conversation in store.conversations() {
            var name = name(of: conversation)
            while !used.insert(name).inserted { name += " (2)" }
            try pdfData(of: conversation, preferences: preferences).write(to: folder.appending(path: name + ".pdf"))
            try Data(text(of: conversation).utf8).write(to: folder.appending(path: name + ".txt"))
            let saved = SavedConversation(
                startedAt: conversation.startedAt,
                pages: conversation.orderedPages.map { SavedPage(number: $0.number + 1, pencilKitDrawing: $0.drawing) },
                entries: conversation.orderedEntries.map {
                    SavedEntry(writtenAt: $0.writtenAt, text: $0.text, recognizedText: $0.recognizedText, reply: $0.replyText, repliedAt: $0.replyAt)
                })
            try encoder.encode(saved).write(to: folder.appending(path: name + ".json"))
            await Task.yield()
        }
        let memories = (store.memories(approved: true) + store.memories(approved: false))
            .map { SavedMemory(text: $0.text, createdAt: $0.createdAt, approved: $0.approved) }
        try encoder.encode(memories).write(to: folder.appending(path: "Memory.json"))

        let archive = root.appending(path: "Diary export.zip")
        return try await Task.detached {
            // Asking to read a folder "for uploading" is how the system makes a zip of it.
            var coordination: NSError?
            var copying: Error?
            NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordination) { zip in
                do { try FileManager.default.copyItem(at: zip, to: archive) } catch { copying = error }
            }
            if let error = coordination ?? copying { throw error }
            try FileManager.default.removeItem(at: folder)
            return archive
        }.value
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
