import CryptoKit
import Foundation
import Testing
@testable import HeadroomCore

@Suite("HeadroomCore Update Tests (U01-U06)")
struct UpdateTests {
    // U01: Parse, sort, compare with unprefixed equivalents, render three fields without v.
    @Test func u01VersionParsingSortingAndFormatting() throws {
        let raw = ["2.0.0", "1.10.1", "v1.10.0", "1.9.0"]
        let parsed = try raw.map { try #require(AppVersion($0)) }
        let sorted = parsed.sorted()

        #expect(sorted.map(\.description) == ["1.9.0", "1.10.0", "1.10.1", "2.0.0"])
        #expect(try #require(AppVersion("v1.10.0")) == #require(AppVersion("1.10.0")))
        #expect(try #require(AppVersion("v1.10.0")).description == "1.10.0")
        #expect(try #require(AppVersion("v2.0.0")) == #require(AppVersion("2.0.0")))
        #expect(try !(#require(AppVersion("1.9.0")) < #require(AppVersion("1.9.0"))))
    }

    // U02: Reject invalid, negative, alphabetic, beta, and overflowing versions without trapping.
    @Test(arguments: [
        "",
        "v",
        "1",
        "1.2",
        "1..3",
        "1.2.3.4",
        "-1.0.0",
        "1.2.-3",
        "1.2.x",
        "a.b.c",
        "1.2.3-beta",
        "1.2.3+build",
        "vv1.2.3",
        "V1.2.3",
        " 1.2.3",
        "1.2.3 ",
        "١.2.3",
        "99999999999999999999.0.0",
        "0.99999999999999999999.0",
        "0.0.99999999999999999999",
    ])
    func u02RejectsInvalidVersions(_ input: String) {
        #expect(AppVersion(input) == nil)
    }

    private func releaseJSON(
        tag: String = "v1.1.0",
        assets: [(name: String, url: String)] = [
            ("Headroom-1.1.0.zip", "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip"),
            ("Headroom-1.1.0.zip.sig", "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip.sig"),
            ("checksums.txt", "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/checksums.txt"),
        ],
        draft: Bool? = false,
        prerelease: Bool? = false
    ) -> Data {
        let assetList = assets.map { item in
            #"{"name":"\#(item.name)","browser_download_url":"\#(item.url)"}"#
        }.joined(separator: ",")
        let draftField = draft.map { #","draft":\#($0)"# } ?? ""
        let preField = prerelease.map { #","prerelease":\#($0)"# } ?? ""
        return Data(#"{"tag_name":"\#(tag)"\#(draftField)\#(preField),"assets":[\#(assetList)]}"#.utf8)
    }

    // U03: Exact pair offered only to strictly older installed version.
    @Test func u03DecodesExactAssetPairOnlyForOlderInstalledVersion() throws {
        let data = releaseJSON()
        let v100 = try #require(AppVersion("1.0.0"))
        let v110 = try #require(AppVersion("1.1.0"))
        let v120 = try #require(AppVersion("1.2.0"))

        let offered = try #require(Release.installable(from: data, installed: v100))
        #expect(offered.version == v110)
        #expect(offered.archive.lastPathComponent == "Headroom-1.1.0.zip")
        #expect(offered.signature.lastPathComponent == "Headroom-1.1.0.zip.sig")

        #expect(Release.installable(from: data, installed: v110) == nil)
        #expect(Release.installable(from: data, installed: v120) == nil)
    }

    // U04: Reject malformed JSON, non-semver tags, missing assets, mismatched versions, or PixelCap names.
    @Test func u04RejectsUninstallableReleases() {
        #expect(Release(github: Data("not-json".utf8)) == nil)
        #expect(Release(github: releaseJSON(tag: "nightly")) == nil)
        #expect(Release(github: releaseJSON(draft: true)) == nil)
        #expect(Release(github: releaseJSON(prerelease: true)) == nil)

        // Missing signature
        #expect(Release(github: releaseJSON(assets: [
            ("Headroom-1.1.0.zip", "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip"),
        ])) == nil)

        // Missing archive
        #expect(Release(github: releaseJSON(assets: [
            ("Headroom-1.1.0.zip.sig", "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip.sig"),
        ])) == nil)

        // Mismatched version in asset names
        #expect(Release(github: releaseJSON(tag: "v1.1.0", assets: [
            ("Headroom-1.0.0.zip", "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.0.0.zip"),
            ("Headroom-1.0.0.zip.sig", "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.0.0.zip.sig"),
        ])) == nil)

        // PixelCap asset names must not be accepted
        #expect(Release(github: releaseJSON(tag: "v1.1.0", assets: [
            ("PixelCap-1.1.0.zip", "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/PixelCap-1.1.0.zip"),
            ("PixelCap-1.1.0.zip.sig", "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/PixelCap-1.1.0.zip.sig"),
        ])) == nil)

        // Duplicate matching assets are ambiguous and rejected
        #expect(Release(github: releaseJSON(tag: "v1.1.0", assets: [
            ("Headroom-1.1.0.zip", "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip"),
            ("Headroom-1.1.0.zip", "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip"),
            ("Headroom-1.1.0.zip.sig", "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip.sig"),
        ])) == nil)
    }

    // U05: Reject HTTP, relative URLs, and deceptive or off-host domains on either asset.
    @Test(arguments: [
        "http://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip",
        "/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip",
        "https://github.com.invalid/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip",
        "https://notgithub.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip",
        "https://github.com@example.invalid/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip",
        "https://github.com:8443/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip",
        // Right host, wrong place: another repo, another tag, or extra parts.
        "https://github.com/someone-else/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip",
        "https://github.com/utkarsh2703-real/headroom/releases/download/v1.0.9/Headroom-1.1.0.zip",
        "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/../v1.1.0/Headroom-1.1.0.zip",
        "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip?x=1",
        "https://github.com/utkarsh2703-real%2fheadroom/releases/download/v1.1.0/Headroom-1.1.0.zip",
    ])
    func u05RejectsUnsafeAssetURLs(_ badURL: String) {
        let goodZip = "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip"
        let goodSig = "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip.sig"

        // Bad archive URL rejects entire pair
        #expect(Release(github: releaseJSON(assets: [
            ("Headroom-1.1.0.zip", badURL),
            ("Headroom-1.1.0.zip.sig", goodSig),
        ])) == nil)

        // Bad signature URL rejects entire pair
        #expect(Release(github: releaseJSON(assets: [
            ("Headroom-1.1.0.zip", goodZip),
            ("Headroom-1.1.0.zip.sig", badURL),
        ])) == nil)
    }

    @Test func urlPolicyChecksFeedAndRedirects() throws {
        #expect(UpdateURLPolicy.isAllowedFeedURL(UpdateURLPolicy.defaultFeedURL))
        #expect(UpdateURLPolicy.isAllowedFeedRedirect(URL(string: "https://api.github.com/repos/a/b")!))
        #expect(!UpdateURLPolicy.isAllowedFeedURL(URL(string: "http://api.github.com/repos/a/b")!))
        #expect(!UpdateURLPolicy.isAllowedFeedURL(URL(string: "https://github.com/repos/a/b")!))
        #expect(!UpdateURLPolicy.isAllowedFeedRedirect(URL(string: "https://objects.githubusercontent.com/x")!))

        #expect(UpdateURLPolicy.isAllowedAssetRedirect(URL(string: "https://github.com/x")!))
        #expect(UpdateURLPolicy.isAllowedAssetRedirect(URL(string: "https://objects.githubusercontent.com/x")!))
        #expect(UpdateURLPolicy.isAllowedAssetRedirect(URL(string: "https://release-assets.githubusercontent.com/x")!))
        #expect(!UpdateURLPolicy.isAllowedAssetRedirect(URL(string: "http://objects.githubusercontent.com/x")!))
        #expect(!UpdateURLPolicy.isAllowedAssetRedirect(URL(string: "https://objects.githubusercontent.com.invalid/x")!))
        #expect(!UpdateURLPolicy.isAllowedAssetRedirect(URL(string: "https://github.com@example.invalid/x")!))

        let v = try #require(AppVersion("1.2.3"))
        #expect(UpdateURLPolicy.releasePageURL(for: v).absoluteString == "https://github.com/utkarsh2703-real/headroom/releases/tag/v1.2.3")
    }

    // U06: Ephemeral Ed25519 signature verification and tampering rejections.
    @Test func u06Ed25519SignatureVerification() throws {
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        let archive = Data("Headroom synthetic archive payload".utf8)
        let rawSig = try key.signature(for: archive)
        let b64Sig = Data(rawSig.base64EncodedString().utf8)

        // Original two encodings pass
        #expect(UpdateSignature.isValid(b64Sig, for: archive, publicKey: publicKey))
        #expect(UpdateSignature.isValid(b64Sig + Data("\n".utf8), for: archive, publicKey: publicKey))
        #expect(UpdateSignature.isValid(b64Sig + Data("\r\n".utf8), for: archive, publicKey: publicKey))

        // Flip a bit in archive
        var tamperedArchive = archive
        tamperedArchive[0] ^= 0x01
        #expect(!UpdateSignature.isValid(b64Sig, for: tamperedArchive, publicKey: publicKey))

        // Flip a bit in signature
        var tamperedRawSig = rawSig
        tamperedRawSig[0] ^= 0x01
        let tamperedB64Sig = Data(tamperedRawSig.base64EncodedString().utf8)
        #expect(!UpdateSignature.isValid(tamperedB64Sig, for: archive, publicKey: publicKey))

        // Substitute key
        let otherKey = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        #expect(!UpdateSignature.isValid(b64Sig, for: archive, publicKey: otherKey))

        // Truncate signature
        let truncatedSig = Data(rawSig.prefix(32).base64EncodedString().utf8)
        #expect(!UpdateSignature.isValid(truncatedSig, for: archive, publicKey: publicKey))
        #expect(!UpdateSignature.isValid(Data(), for: archive, publicKey: publicKey))

        // Corrupt key or non-base64 garbage in signature
        #expect(!UpdateSignature.isValid(b64Sig, for: archive, publicKey: "not-valid-key"))
        #expect(!UpdateSignature.isValid(b64Sig, for: archive, publicKey: Data(repeating: 0, count: 16).base64EncodedString()))
        #expect(!UpdateSignature.isValid(b64Sig + Data("!".utf8), for: archive, publicKey: publicKey))
        #expect(!UpdateSignature.isValid(Data([0xFF, 0xFE]), for: archive, publicKey: publicKey))
    }
}
