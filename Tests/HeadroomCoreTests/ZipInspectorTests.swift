import Compression
import Foundation
import Testing
@testable import HeadroomCore

/// Minimal in-memory ZIP builder for unit testing every ZipInspector security path.
private struct SyntheticZipBuilder {
    struct Entry {
        let name: String
        let localName: String?
        let payload: Data
        let unixMode: UInt16
        let method: UInt16
        let declaredUncompressedSize: UInt64?
        let useZip64Extra: Bool

        init(
            name: String,
            localName: String? = nil,
            payload: Data = Data(),
            unixMode: UInt16 = 0o100644,
            method: UInt16 = 0,
            declaredUncompressedSize: UInt64? = nil,
            useZip64Extra: Bool = false
        ) {
            self.name = name
            self.localName = localName
            self.payload = payload
            self.unixMode = unixMode
            self.method = method
            self.declaredUncompressedSize = declaredUncompressedSize
            self.useZip64Extra = useZip64Extra
        }
    }

    static func build(
        entries: [Entry],
        diskNumber: UInt16 = 0,
        appendZip64Locator: Bool = false
    ) -> Data {
        var out = Data()
        var centralDir = Data()

        for entry in entries {
            let localOffset = UInt32(out.count)
            let localNameBytes = Array((entry.localName ?? entry.name).utf8)
            let cdNameBytes = Array(entry.name.utf8)

            let compressedPayload: Data
            if entry.method == 8 {
                var dst = [UInt8](repeating: 0, count: max(entry.payload.count * 2 + 64, 128))
                let encodedCount = Array(entry.payload).withUnsafeBufferPointer { src in
                    dst.withUnsafeMutableBufferPointer { buf in
                        compression_encode_buffer(
                            buf.baseAddress!,
                            buf.count,
                            src.baseAddress!,
                            src.count,
                            nil,
                            COMPRESSION_ZLIB
                        )
                    }
                }
                compressedPayload = Data(dst.prefix(encodedCount))
            } else {
                compressedPayload = entry.payload
            }

            let uncompressed64 = entry.declaredUncompressedSize ?? UInt64(entry.payload.count)
            let compressed32 = UInt32(compressedPayload.count)
            let uncompressed32: UInt32 = entry.useZip64Extra ? 0xFFFF_FFFF : UInt32(min(uncompressed64, UInt64(UInt32.max)))

            // Local file header
            appendUInt32(&out, 0x0403_4b50)
            appendUInt16(&out, 20)
            appendUInt16(&out, 0)
            appendUInt16(&out, entry.method)
            appendUInt16(&out, 0)
            appendUInt16(&out, 0)
            appendUInt32(&out, 0)
            appendUInt32(&out, compressed32)
            appendUInt32(&out, uncompressed32)
            appendUInt16(&out, UInt16(localNameBytes.count))
            appendUInt16(&out, 0)
            out.append(contentsOf: localNameBytes)
            out.append(compressedPayload)

            var extra = Data()
            if entry.useZip64Extra {
                appendUInt16(&extra, 0x0001)
                appendUInt16(&extra, 8)
                appendUInt64(&extra, uncompressed64)
            }

            // Central directory header
            appendUInt32(&centralDir, 0x0201_4b50)
            appendUInt16(&centralDir, (3 << 8) | 20) // UNIX
            appendUInt16(&centralDir, 20)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, entry.method)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt32(&centralDir, 0)
            appendUInt32(&centralDir, compressed32)
            appendUInt32(&centralDir, uncompressed32)
            appendUInt16(&centralDir, UInt16(cdNameBytes.count))
            appendUInt16(&centralDir, UInt16(extra.count))
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt32(&centralDir, UInt32(entry.unixMode) << 16)
            appendUInt32(&centralDir, localOffset)
            centralDir.append(contentsOf: cdNameBytes)
            centralDir.append(extra)
        }

        let cdOffset = UInt32(out.count)
        out.append(centralDir)

        if appendZip64Locator {
            appendUInt32(&out, 0x0706_4b50)
            appendUInt32(&out, 0)
            appendUInt64(&out, 0)
            appendUInt32(&out, 1)
        }

        // EOCD
        appendUInt32(&out, 0x0605_4b50)
        appendUInt16(&out, diskNumber)
        appendUInt16(&out, diskNumber)
        appendUInt16(&out, UInt16(entries.count))
        appendUInt16(&out, UInt16(entries.count))
        appendUInt32(&out, UInt32(centralDir.count))
        appendUInt32(&out, cdOffset)
        appendUInt16(&out, 0)

        return out
    }

    private static func appendUInt16(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendUInt32(_ data: inout Data, _ value: UInt32) {
        for shift in stride(from: 0, through: 24, by: 8) {
            data.append(UInt8((value >> shift) & 0xFF))
        }
    }

    private static func appendUInt64(_ data: inout Data, _ value: UInt64) {
        for shift in stride(from: 0, through: 56, by: 8) {
            data.append(UInt8((value >> shift) & 0xFF))
        }
    }
}

@Suite("HeadroomCore ZipInspector & ArchivePathPolicy Tests")
struct ZipInspectorTests {
    @Test func archivePathPolicyValidatesPathsAndSymlinks() {
        #expect(ArchivePathPolicy.normalizedRelativeComponents("Headroom.app/Contents/Info.plist") == ["Headroom.app", "Contents", "Info.plist"])
        #expect(ArchivePathPolicy.normalizedRelativeComponents("Headroom.app/") == ["Headroom.app"])
        #expect(ArchivePathPolicy.normalizedRelativeComponents("./Headroom.app/a") == ["Headroom.app", "a"])

        #expect(ArchivePathPolicy.normalizedRelativeComponents("") == nil)
        #expect(ArchivePathPolicy.normalizedRelativeComponents("/etc/passwd") == nil)
        #expect(ArchivePathPolicy.normalizedRelativeComponents("../escape") == nil)
        #expect(ArchivePathPolicy.normalizedRelativeComponents("Headroom.app/../../escape") == nil)
        #expect(ArchivePathPolicy.normalizedRelativeComponents("Headroom.app//Info.plist") == nil)
        #expect(ArchivePathPolicy.normalizedRelativeComponents("Headroom.app/\0bad") == nil)

        // Symlink containment
        #expect(ArchivePathPolicy.isSafeSymlink(entryPath: "Headroom.app/Contents/Link", target: "Info.plist"))
        #expect(ArchivePathPolicy.isSafeSymlink(entryPath: "Headroom.app/Contents/Resources/Link", target: "../Info.plist"))
        #expect(!ArchivePathPolicy.isSafeSymlink(entryPath: "Headroom.app/Contents/Link", target: "/etc/passwd"))
        #expect(!ArchivePathPolicy.isSafeSymlink(entryPath: "Headroom.app/Contents/Link", target: "../../../escape"))
        #expect(!ArchivePathPolicy.isSafeSymlink(entryPath: "Headroom.app/Link", target: ".."))
        #expect(!ArchivePathPolicy.isSafeSymlink(entryPath: "Headroom.app/Link", target: ""))
        #expect(!ArchivePathPolicy.isSafeSymlink(entryPath: "Headroom.app/Link", target: "a\0b"))
    }

    @Test func acceptsValidArchiveAndInternalSymlink() throws {
        let zip = SyntheticZipBuilder.build(entries: [
            .init(name: "Headroom.app/", unixMode: 0o040755),
            .init(name: "Headroom.app/Contents/Info.plist", payload: Data("<plist/>".utf8)),
            .init(name: "Headroom.app/Contents/SafeLink", payload: Data("Info.plist".utf8), unixMode: 0o120777, method: 0),
            .init(name: "Headroom.app/Contents/DeflatedLink", payload: Data("Info.plist".utf8), unixMode: 0o120777, method: 8),
        ])
        let summary = try ZipInspector.validate(archiveData: zip, maxUnpackedBytes: 10_000)
        #expect(summary.entryCount == 4)
        #expect(summary.totalUnpackedBytes == 28)
    }

    @Test func rejectsTraversalEscapingSymlinkSpecialFilesAndSizeCap() {
        // Traversal entry
        let traversal = SyntheticZipBuilder.build(entries: [
            .init(name: "Headroom.app/Contents/Info.plist", payload: Data("x".utf8)),
            .init(name: "../evil.txt", payload: Data("bad".utf8)),
        ])
        #expect(throws: ZipInspectionError.unsafeEntryPath("../evil.txt")) {
            _ = try ZipInspector.validate(archiveData: traversal)
        }

        // Absolute path
        let absolute = SyntheticZipBuilder.build(entries: [
            .init(name: "/tmp/evil.txt", payload: Data("bad".utf8)),
        ])
        #expect(throws: ZipInspectionError.unsafeEntryPath("/tmp/evil.txt")) {
            _ = try ZipInspector.validate(archiveData: absolute)
        }

        // Escaping symlink
        let escapingLink = SyntheticZipBuilder.build(entries: [
            .init(name: "Headroom.app/Contents/Info.plist", payload: Data("x".utf8)),
            .init(name: "Headroom.app/Contents/Escape", payload: Data("../../../outside".utf8), unixMode: 0o120777),
        ])
        #expect(throws: ZipInspectionError.unsafeSymlink(entry: "Headroom.app/Contents/Escape", target: "../../../outside")) {
            _ = try ZipInspector.validate(archiveData: escapingLink)
        }

        // Oversized symlink target
        let hugeLink = SyntheticZipBuilder.build(entries: [
            .init(name: "Headroom.app/Contents/Info.plist", payload: Data("x".utf8)),
            .init(name: "Headroom.app/Contents/BigLink", payload: Data(repeating: 0x61, count: 5_000), unixMode: 0o120777),
        ])
        #expect(throws: ZipInspectionError.unsafeSymlink(entry: "Headroom.app/Contents/BigLink", target: "<oversized>")) {
            _ = try ZipInspector.validate(archiveData: hugeLink)
        }

        // FIFO special file
        let fifo = SyntheticZipBuilder.build(entries: [
            .init(name: "Headroom.app/Contents/Info.plist", payload: Data("x".utf8)),
            .init(name: "Headroom.app/Contents/pipe", unixMode: 0o010600),
        ])
        #expect(throws: ZipInspectionError.unsupportedSpecialFile("Headroom.app/Contents/pipe")) {
            _ = try ZipInspector.validate(archiveData: fifo)
        }

        // Expanded size exceeds cap
        let oversized = SyntheticZipBuilder.build(entries: [
            .init(name: "Headroom.app/Contents/Info.plist", payload: Data(repeating: 0x41, count: 1_024)),
        ])
        #expect(throws: ZipInspectionError.unpackedSizeExceeded(limit: 512)) {
            _ = try ZipInspector.validate(archiveData: oversized, maxUnpackedBytes: 512)
        }

        // ZIP64 extra field reporting huge size
        let zip64Oversized = SyntheticZipBuilder.build(entries: [
            .init(
                name: "Headroom.app/Contents/Info.plist",
                payload: Data("x".utf8),
                declaredUncompressedSize: 500_000_000,
                useZip64Extra: true
            ),
        ])
        #expect(throws: ZipInspectionError.unpackedSizeExceeded(limit: 10_000)) {
            _ = try ZipInspector.validate(archiveData: zip64Oversized, maxUnpackedBytes: 10_000)
        }

        // Missing expected app bundle
        let wrongApp = SyntheticZipBuilder.build(entries: [
            .init(name: "Other.app/Contents/Info.plist", payload: Data("x".utf8)),
        ])
        #expect(throws: ZipInspectionError.missingExpectedApp("Headroom.app")) {
            _ = try ZipInspector.validate(archiveData: wrongApp)
        }

        // Central Directory vs Local File Header differential mismatch
        let mismatch = SyntheticZipBuilder.build(entries: [
            .init(
                name: "Headroom.app/Contents/Info.plist",
                localName: "../../escape.plist",
                payload: Data("x".utf8)
            ),
        ])
        #expect(throws: ZipInspectionError.invalidArchive) {
            _ = try ZipInspector.validate(archiveData: mismatch)
        }

        // Multi-disk, ZIP64 locator, and garbage
        let multiDisk = SyntheticZipBuilder.build(
            entries: [.init(name: "Headroom.app/Contents/Info.plist", payload: Data("x".utf8))],
            diskNumber: 1
        )
        #expect(throws: ZipInspectionError.unsupportedMultiDisk) {
            _ = try ZipInspector.validate(archiveData: multiDisk)
        }

        let zip64Locator = SyntheticZipBuilder.build(
            entries: [.init(name: "Headroom.app/Contents/Info.plist", payload: Data("x".utf8))],
            appendZip64Locator: true
        )
        #expect(throws: ZipInspectionError.invalidArchive) {
            _ = try ZipInspector.validate(archiveData: zip64Locator)
        }

        #expect(throws: ZipInspectionError.invalidArchive) {
            _ = try ZipInspector.validate(archiveData: Data("not a zip".utf8))
        }
    }
}
