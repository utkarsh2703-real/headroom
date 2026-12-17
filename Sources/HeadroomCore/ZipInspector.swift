import Compression
import Foundation

/// Errors raised when pre-flight archive inspection rejects an unsafe or malformed ZIP.
public enum ZipInspectionError: Error, Equatable, Sendable {
    case invalidArchive
    case unsupportedMultiDisk
    case unsafeEntryPath(String)
    case unsafeSymlink(entry: String, target: String)
    case unsupportedSpecialFile(String)
    case unpackedSizeExceeded(limit: UInt64)
    case missingExpectedApp(String)
}

/// Pure path and symlink containment rules for archive entries.
public enum ArchivePathPolicy {
    /// Returns normalized relative components if `rawPath` stays strictly within its extraction root.
    public static func normalizedRelativeComponents(_ rawPath: String) -> [String]? {
        guard !rawPath.isEmpty,
              !rawPath.contains("\0"),
              !rawPath.hasPrefix("/")
        else { return nil }

        let segments = rawPath.split(separator: "/", omittingEmptySubsequences: false)
        var resolved: [String] = []
        for (index, segment) in segments.enumerated() {
            if segment.isEmpty {
                // Allow a single trailing slash for directory entries, reject empty interior segments.
                if index == segments.count - 1 { continue }
                return nil
            }
            if segment == "." { continue }
            if segment == ".." { return nil }
            resolved.append(String(segment))
        }
        return resolved.isEmpty ? nil : resolved
    }

    /// Returns true only when a symlink at `entryPath` pointing to `target` stays strictly inside the root.
    public static func isSafeSymlink(entryPath: String, target: String) -> Bool {
        guard let entryComponents = normalizedRelativeComponents(entryPath),
              !target.isEmpty,
              !target.contains("\0"),
              !target.hasPrefix("/")
        else { return false }

        var stack = Array(entryComponents.dropLast())
        for segment in target.split(separator: "/", omittingEmptySubsequences: true) {
            if segment == "." { continue }
            if segment == ".." {
                guard !stack.isEmpty else { return false }
                stack.removeLast()
            } else {
                stack.append(String(segment))
            }
        }
        return !stack.isEmpty
    }
}

/// Pre-flight ZIP inspector that validates paths, symlinks, special files, expected app bundle,
/// and cumulative uncompressed size before extraction runs.
public enum ZipInspector {
    public static let defaultMaxUnpackedBytes: UInt64 = 200_000_000
    private static let maxSymlinkTargetBytes: UInt64 = 4_096

    private static let eocdSignature: UInt32 = 0x0605_4b50
    private static let centralDirSignature: UInt32 = 0x0201_4b50
    private static let localHeaderSignature: UInt32 = 0x0403_4b50
    private static let zip64LocatorSignature: UInt32 = 0x0706_4b50

    public struct InspectionSummary: Equatable, Sendable {
        public let entryCount: Int
        public let totalUnpackedBytes: UInt64
    }

    public static func validate(
        archiveData data: Data,
        expectedAppName: String = UpdateURLPolicy.expectedAppName,
        maxUnpackedBytes: UInt64 = defaultMaxUnpackedBytes
    ) throws -> InspectionSummary {
        let bytes = Array(data)
        guard let eocdOffset = findEOCD(in: bytes) else {
            throw ZipInspectionError.invalidArchive
        }

        // Reject ZIP64 multi-disk or hidden 64-bit central directories we don't parse.
        if eocdOffset >= 20, readUInt32(bytes, at: eocdOffset - 20) == zip64LocatorSignature {
            throw ZipInspectionError.invalidArchive
        }

        let diskNumber = readUInt16(bytes, at: eocdOffset + 4)
        let cdDisk = readUInt16(bytes, at: eocdOffset + 6)
        guard diskNumber == 0, cdDisk == 0 else {
            throw ZipInspectionError.unsupportedMultiDisk
        }

        let entriesOnDisk = Int(readUInt16(bytes, at: eocdOffset + 8))
        let totalEntries = Int(readUInt16(bytes, at: eocdOffset + 10))
        let cdSize = Int(readUInt32(bytes, at: eocdOffset + 12))
        let cdOffset = Int(readUInt32(bytes, at: eocdOffset + 16))

        guard entriesOnDisk == totalEntries,
              cdOffset >= 0,
              cdSize >= 0,
              cdOffset <= eocdOffset,
              cdOffset + cdSize <= eocdOffset
        else { throw ZipInspectionError.invalidArchive }

        var cursor = cdOffset
        var totalUnpacked: UInt64 = 0
        var sawExpectedAppPlist = false
        let expectedPlistComponents = [expectedAppName, "Contents", "Info.plist"]

        for _ in 0..<totalEntries {
            guard cursor + 46 <= cdOffset + cdSize,
                  readUInt32(bytes, at: cursor) == centralDirSignature
            else { throw ZipInspectionError.invalidArchive }

            let versionMadeBy = readUInt16(bytes, at: cursor + 4)
            let method = readUInt16(bytes, at: cursor + 10)
            let compressedSize32 = UInt64(readUInt32(bytes, at: cursor + 20))
            let uncompressedSize32 = UInt64(readUInt32(bytes, at: cursor + 24))
            let nameLen = Int(readUInt16(bytes, at: cursor + 28))
            let extraLen = Int(readUInt16(bytes, at: cursor + 30))
            let commentLen = Int(readUInt16(bytes, at: cursor + 32))
            let externalAttr = readUInt32(bytes, at: cursor + 38)
            let localOffset32 = UInt64(readUInt32(bytes, at: cursor + 42))

            let nameStart = cursor + 46
            let extraStart = nameStart + nameLen
            let nextCursor = extraStart + extraLen + commentLen
            guard nextCursor <= cdOffset + cdSize else {
                throw ZipInspectionError.invalidArchive
            }

            let nameSlice = bytes[nameStart..<extraStart]
            guard let name = String(bytes: nameSlice, encoding: .utf8),
                  let components = ArchivePathPolicy.normalizedRelativeComponents(name)
            else {
                let display = String(decoding: nameSlice, as: UTF8.self)
                throw ZipInspectionError.unsafeEntryPath(display)
            }

            let (uncompressedSize, compressedSize, localOffset) = try resolveSizes(
                bytes: bytes,
                extraStart: extraStart,
                extraLen: extraLen,
                uncompressed32: uncompressedSize32,
                compressed32: compressedSize32,
                localOffset32: localOffset32
            )

            // Guard against Central Directory vs Local File Header differential attacks.
            try verifyLocalHeaderMatches(
                bytes: bytes,
                localOffset: localOffset,
                expectedName: Array(nameSlice)
            )

            let (sum, overflow) = totalUnpacked.addingReportingOverflow(uncompressedSize)
            guard !overflow, sum <= maxUnpackedBytes else {
                throw ZipInspectionError.unpackedSizeExceeded(limit: maxUnpackedBytes)
            }
            totalUnpacked = sum

            // Inspect UNIX mode when version-made-by host OS is UNIX (3).
            if (versionMadeBy >> 8) == 3 {
                let mode = (externalAttr >> 16) & 0o170000
                switch mode {
                case 0, 0o100000, 0o040000:
                    // Regular file, directory, or unspecified mode.
                    break
                case 0o120000:
                    // Symbolic link: read stored target from local header and verify containment.
                    guard uncompressedSize <= maxSymlinkTargetBytes else {
                        throw ZipInspectionError.unsafeSymlink(entry: name, target: "<oversized>")
                    }
                    let target = try readSymlinkTarget(
                        bytes: bytes,
                        localOffset: localOffset,
                        method: method,
                        compressedSize: compressedSize,
                        uncompressedSize: uncompressedSize
                    )
                    guard ArchivePathPolicy.isSafeSymlink(entryPath: name, target: target) else {
                        throw ZipInspectionError.unsafeSymlink(entry: name, target: target)
                    }
                default:
                    // FIFO, character device, block device, socket, etc.
                    throw ZipInspectionError.unsupportedSpecialFile(name)
                }
            }

            if components == expectedPlistComponents {
                sawExpectedAppPlist = true
            }

            cursor = nextCursor
        }

        guard sawExpectedAppPlist else {
            throw ZipInspectionError.missingExpectedApp(expectedAppName)
        }

        return InspectionSummary(entryCount: totalEntries, totalUnpackedBytes: totalUnpacked)
    }

    private static func findEOCD(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        let minOffset = max(0, bytes.count - 22 - 65_535)
        var offset = bytes.count - 22
        while offset >= minOffset {
            if readUInt32(bytes, at: offset) == eocdSignature {
                let commentLen = Int(readUInt16(bytes, at: offset + 20))
                if offset + 22 + commentLen == bytes.count {
                    return offset
                }
            }
            offset -= 1
        }
        return nil
    }

    private static func resolveSizes(
        bytes: [UInt8],
        extraStart: Int,
        extraLen: Int,
        uncompressed32: UInt64,
        compressed32: UInt64,
        localOffset32: UInt64
    ) throws -> (uncompressed: UInt64, compressed: UInt64, localOffset: UInt64) {
        let needsUncompressed = uncompressed32 == 0xFFFF_FFFF
        let needsCompressed = compressed32 == 0xFFFF_FFFF
        let needsOffset = localOffset32 == 0xFFFF_FFFF
        guard needsUncompressed || needsCompressed || needsOffset else {
            return (uncompressed32, compressed32, localOffset32)
        }

        var cursor = extraStart
        let end = extraStart + extraLen
        while cursor + 4 <= end {
            let headerID = readUInt16(bytes, at: cursor)
            let fieldSize = Int(readUInt16(bytes, at: cursor + 2))
            let payloadStart = cursor + 4
            guard payloadStart + fieldSize <= end else { throw ZipInspectionError.invalidArchive }
            if headerID == 0x0001 {
                var pos = payloadStart
                var uncompressed = uncompressed32
                var compressed = compressed32
                var offset = localOffset32
                if needsUncompressed {
                    guard pos + 8 <= payloadStart + fieldSize else { throw ZipInspectionError.invalidArchive }
                    uncompressed = readUInt64(bytes, at: pos)
                    pos += 8
                }
                if needsCompressed {
                    guard pos + 8 <= payloadStart + fieldSize else { throw ZipInspectionError.invalidArchive }
                    compressed = readUInt64(bytes, at: pos)
                    pos += 8
                }
                if needsOffset {
                    guard pos + 8 <= payloadStart + fieldSize else { throw ZipInspectionError.invalidArchive }
                    offset = readUInt64(bytes, at: pos)
                    pos += 8
                }
                return (uncompressed, compressed, offset)
            }
            cursor = payloadStart + fieldSize
        }
        throw ZipInspectionError.invalidArchive
    }

    private static func readSymlinkTarget(
        bytes: [UInt8],
        localOffset: UInt64,
        method: UInt16,
        compressedSize: UInt64,
        uncompressedSize: UInt64
    ) throws -> String {
        guard localOffset <= UInt64(bytes.count),
              Int(localOffset) + 30 <= bytes.count
        else { throw ZipInspectionError.invalidArchive }

        let base = Int(localOffset)
        guard readUInt32(bytes, at: base) == localHeaderSignature else {
            throw ZipInspectionError.invalidArchive
        }
        let localNameLen = Int(readUInt16(bytes, at: base + 26))
        let localExtraLen = Int(readUInt16(bytes, at: base + 28))
        let dataStart = base + 30 + localNameLen + localExtraLen
        guard compressedSize <= UInt64(bytes.count),
              dataStart <= bytes.count,
              dataStart + Int(compressedSize) <= bytes.count
        else { throw ZipInspectionError.invalidArchive }

        let payload = Array(bytes[dataStart..<(dataStart + Int(compressedSize))])
        let rawTarget: [UInt8]
        switch method {
        case 0:
            rawTarget = payload
        case 8:
            let cap = max(Int(uncompressedSize), 1)
            var out = [UInt8](repeating: 0, count: cap + 1)
            let decodedCount = payload.withUnsafeBufferPointer { src in
                out.withUnsafeMutableBufferPointer { dst in
                    compression_decode_buffer(
                        dst.baseAddress!,
                        dst.count,
                        src.baseAddress!,
                        src.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            guard decodedCount > 0, decodedCount <= Int(maxSymlinkTargetBytes) else {
                throw ZipInspectionError.invalidArchive
            }
            rawTarget = Array(out.prefix(decodedCount))
        default:
            throw ZipInspectionError.invalidArchive
        }

        guard let target = String(bytes: rawTarget, encoding: .utf8) else {
            throw ZipInspectionError.invalidArchive
        }
        return target
    }

    private static func verifyLocalHeaderMatches(
        bytes: [UInt8],
        localOffset: UInt64,
        expectedName: [UInt8]
    ) throws {
        guard localOffset <= UInt64(bytes.count),
              Int(localOffset) + 30 <= bytes.count
        else { throw ZipInspectionError.invalidArchive }

        let base = Int(localOffset)
        guard readUInt32(bytes, at: base) == localHeaderSignature else {
            throw ZipInspectionError.invalidArchive
        }
        let localNameLen = Int(readUInt16(bytes, at: base + 26))
        let nameStart = base + 30
        guard nameStart + localNameLen <= bytes.count else {
            throw ZipInspectionError.invalidArchive
        }
        guard bytes[nameStart..<(nameStart + localNameLen)].elementsEqual(expectedName) else {
            throw ZipInspectionError.invalidArchive
        }
    }

    private static func readUInt16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func readUInt64(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        UInt64(readUInt32(bytes, at: offset))
            | (UInt64(readUInt32(bytes, at: offset + 4)) << 32)
    }
}
