import Foundation
import UIKit

// ─────────────────────────────────────────────────────────────
//  Вложения. Сами байты лежат файлами в Application Support,
//  в истории чата остаются только ссылки — иначе UserDefaults
//  распухает на первой же фотографии.
// ─────────────────────────────────────────────────────────────

struct Attachment: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case image, file }

    var id = UUID()
    var kind: Kind
    var name: String
    var mimeType: String
    var filename: String
    var byteCount: Int

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)
    }

    var isImage: Bool { kind == .image }
}

enum AttachmentStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Attachments", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static func url(for attachment: Attachment) -> URL {
        directory.appendingPathComponent(attachment.filename)
    }

    static func data(for attachment: Attachment) -> Data? {
        try? Data(contentsOf: url(for: attachment))
    }

    static func text(for attachment: Attachment) -> String? {
        guard let data = data(for: attachment) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(data: Data, name: String, mime: String, kind: Attachment.Kind) -> Attachment? {
        let ext = (name as NSString).pathExtension.isEmpty
            ? (kind == .image ? "jpg" : "txt")
            : (name as NSString).pathExtension
        let filename = UUID().uuidString + "." + ext
        let fileURL = directory.appendingPathComponent(filename)
        do {
            try data.write(to: fileURL, options: .atomic)
            return Attachment(kind: kind, name: name, mimeType: mime,
                              filename: filename, byteCount: data.count)
        } catch {
            return nil
        }
    }

    static func delete(_ attachment: Attachment) {
        try? FileManager.default.removeItem(at: url(for: attachment))
    }

    /// Картинка сжимается до разумного размера: телефонные фото
    /// иначе превращаются в 5–8 МБ base64 на каждый запрос.
    static func compress(_ image: UIImage, maxSide: CGFloat = 1400) -> Data? {
        let longest = max(image.size.width, image.size.height)
        var prepared = image
        if longest > maxSide {
            let scale = maxSide / longest
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            prepared = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
        return prepared.jpegData(compressionQuality: 0.72)
    }

    /// Текст из файла: понимаем только то, что реально можно
    /// превратить в текст. Бинарники и PDF честно отсекаем.
    static func readableText(from data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let win = String(data: data, encoding: .windowsCP1251) { return win }
        return nil
    }
}
