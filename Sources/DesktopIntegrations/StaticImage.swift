import Foundation
import ImageIO
import UniformTypeIdentifiers

enum IntegrationFailure: LocalizedError {
    case blocked(String)
    case invalidImage
    case invalidSnapshot
    case failedWrite(String)

    var errorDescription: String? {
        switch self {
        case let .blocked(reason), let .failedWrite(reason):
            reason
        case .invalidImage:
            "Choose a supported single-frame image no larger than 32 MB and 32 megapixels."
        case .invalidSnapshot:
            "A saved desktop value could not be read or restored."
        }
    }
}

struct StaticImage {
    static let maximumBytes = 32 * 1024 * 1024
    let data: Data
    let fileExtension: String
    let source: CGImageSource

    init(url: URL, allowsStaticHEIC: Bool = false) throws {
        let resource = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard url.isFileURL, resource.isRegularFile == true,
              let length = resource.fileSize, length > 0, length <= Self.maximumBytes else {
            throw IntegrationFailure.invalidImage
        }
        let reader = try FileHandle(forReadingFrom: url)
        defer { try? reader.close() }
        guard let data = try reader.read(upToCount: Self.maximumBytes + 1) else {
            throw IntegrationFailure.invalidImage
        }
        try self.init(data: data, allowsStaticHEIC: allowsStaticHEIC)
    }

    init(data: Data, allowsStaticHEIC: Bool = false) throws {
        guard !data.isEmpty, data.count <= Self.maximumBytes,
              let source = CGImageSourceCreateWithData(
                  data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary
              ),
              let type = CGImageSourceGetType(source), CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 8192, height <= 8192,
              width * height <= 32_000_000 else {
            throw IntegrationFailure.invalidImage
        }
        switch type as String {
        case UTType.png.identifier:
            fileExtension = "png"
        case UTType.jpeg.identifier:
            fileExtension = "jpg"
        case UTType.heic.identifier where allowsStaticHEIC && Self.isStaticHEIC(source):
            fileExtension = "heic"
        default:
            throw IntegrationFailure.invalidImage
        }
        self.data = data
        self.source = source
    }

    private static func isStaticHEIC(_ source: CGImageSource) -> Bool {
        let dictionaries = [CGImageSourceCopyProperties(source, nil), CGImageSourceCopyPropertiesAtIndex(source, 0, nil)]
        guard CGImageSourceGetStatus(source) == .statusComplete,
              !dictionaries.compactMap({ $0 as? [String: Any] }).contains(where: containsDynamicHEICMetadata) else {
            return false
        }
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return true }
        var dynamic = false
        CGImageMetadataEnumerateTagsUsingBlock(
            metadata, nil, [kCGImageMetadataEnumerateRecursively: true] as CFDictionary
        ) { _, tag in
            let namespaces = [CGImageMetadataTagCopyNamespace(tag), CGImageMetadataTagCopyPrefix(tag)]
            let name = CGImageMetadataTagCopyName(tag) as String? ?? ""
            let value = CGImageMetadataTagCopyValue(tag) as Any
            dynamic = namespaces.compactMap { $0 as String? }.contains(where: isDynamicMetadataKey) ||
                marksDynamicImage(name, value)
            return !dynamic
        }
        return !dynamic
    }

    static func containsDynamicHEICMetadata(_ dictionary: [String: Any]) -> Bool {
        dictionary.contains { key, value in
            marksDynamicImage(key, value) || containsNestedDynamicMetadata(value)
        }
    }

    private static func containsNestedDynamicMetadata(_ value: Any) -> Bool {
        if let dictionary = value as? [String: Any] {
            return containsDynamicHEICMetadata(dictionary)
        }
        if let array = value as? [Any] {
            return array.contains(where: containsNestedDynamicMetadata)
        }
        return false
    }

    private static func marksDynamicImage(_ name: String, _ value: Any) -> Bool {
        let key = name.lowercased().filter { $0.isLetter || $0.isNumber }
        if key.hasSuffix("cananimate") {
            if let flag = value as? NSNumber { return flag.boolValue }
            if let text = value as? String { return !["false", "0"].contains(text.lowercased()) }
            return true
        }
        return isDynamicMetadataKey(name)
    }

    private static func isDynamicMetadataKey(_ name: String) -> Bool {
        let parts = name.lowercased().split { !$0.isLetter && !$0.isNumber }
        let compact = parts.joined()
        return parts.contains(where: { ["solar", "h24", "apr", "heics"].contains($0) }) ||
            ["solar", "h24", "apr", "timeofday"].contains(compact) ||
            compact.contains("appledesktop") || compact.contains("dynamicwallpaper")
    }
}
