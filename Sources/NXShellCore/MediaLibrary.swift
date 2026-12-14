import Combine
import Foundation

public enum MediaKind: String, Codable, Sendable {
    case screenshot
    case clip
}

public struct MediaItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let url: URL
    public let kind: MediaKind
    public let titleID: String?
    public let createdAt: Date
    public let bytes: Int64

    public var name: String { url.deletingPathExtension().lastPathComponent }
    public var fileExtension: String { url.pathExtension.lowercased() }
}

@MainActor
public final class MediaLibrary: ObservableObject {
    @Published public private(set) var items: [MediaItem] = []
    @Published public var lastError: String?

    public let root: URL

    public init(root: URL = AppPaths.media) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        reload()
    }

    public func reload() {
        let urls = (FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]))?.allObjects as? [URL] ?? []
        items = urls.compactMap { url in
            let ext = url.pathExtension.lowercased()
            let kind: MediaKind
            switch ext {
            case "png", "jpg", "jpeg", "heic": kind = .screenshot
            case "mp4", "mov": kind = .clip
            default: return nil
            }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let folder = url.deletingLastPathComponent().lastPathComponent
            let titleID = folder.count == 16 && folder.allSatisfy(\.isHexDigit) ? folder.uppercased() : nil
            return MediaItem(
                id: url.path,
                url: url,
                kind: kind,
                titleID: titleID,
                createdAt: values?.contentModificationDate ?? .distantPast,
                bytes: Int64(values?.fileSize ?? 0)
            )
        }.sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    public func add(_ source: URL, kind: MediaKind, titleID: String?) throws -> MediaItem {
        let folder = root.appendingPathComponent(titleID ?? "Captures", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Self.stamp(Date())
        let ext = source.pathExtension.isEmpty ? (kind == .clip ? "mp4" : "png") : source.pathExtension
        let name = kind == .clip ? "Clip-\(stamp).\(ext)" : "Capture-\(stamp).\(ext)"
        let destination = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: source, to: destination)
        reload()
        guard let item = items.first(where: { $0.url == destination }) else {
            throw NSError(domain: "nxshell", code: 1, userInfo: [NSLocalizedDescriptionKey: "The capture could not be added to the gallery."])
        }
        return item
    }

    public func delete(_ item: MediaItem) throws {
        try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        reload()
    }

    public func folder(for titleID: String?) -> URL {
        root.appendingPathComponent(titleID ?? "Captures", isDirectory: true)
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
