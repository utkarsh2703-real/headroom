import CryptoKit
import Foundation

/// A three-part semantic version such as "1.2.3" or "v1.2.3".
public struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init?(_ text: String) {
        guard !text.isEmpty else { return nil }
        let body = text.hasPrefix("v") ? text.dropFirst() : text[...]
        let fields = body.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3 else { return nil }

        var parsed: [Int] = []
        parsed.reserveCapacity(3)
        for field in fields {
            guard !field.isEmpty,
                  field.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(field),
                  value >= 0
            else { return nil }
            parsed.append(value)
        }
        self.major = parsed[0]
        self.minor = parsed[1]
        self.patch = parsed[2]
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

/// Enforces GitHub-only HTTPS endpoints for update feeds, assets, and redirects.
public enum UpdateURLPolicy {
    public static let defaultFeedURL = URL(string: "https://api.github.com/repos/utkarsh2703-real/headroom/releases/latest")!
    public static let expectedBundleIdentifier = "io.github.utkarsh2703-real.headroom"
    public static let expectedAppName = "Headroom.app"

    private static let allowedFeedHosts: Set<String> = ["api.github.com"]
    private static let allowedAssetInitialHosts: Set<String> = ["github.com"]
    private static let allowedAssetRedirectHosts: Set<String> = [
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    ]

    public static func isAllowedFeedURL(_ url: URL) -> Bool {
        isValidHTTPS(url, allowedHosts: allowedFeedHosts)
    }

    public static func isAllowedFeedRedirect(_ url: URL) -> Bool {
        isValidHTTPS(url, allowedHosts: allowedFeedHosts)
    }

    public static func isAllowedAssetURL(_ url: URL) -> Bool {
        isValidHTTPS(url, allowedHosts: allowedAssetInitialHosts)
    }

    public static func isAllowedAssetRedirect(_ url: URL) -> Bool {
        isValidHTTPS(url, allowedHosts: allowedAssetRedirectHosts)
    }

    public static func releasePageURL(for version: AppVersion) -> URL {
        URL(string: "https://github.com/utkarsh2703-real/headroom/releases/tag/v\(version)")!
    }

    private static func isValidHTTPS(_ url: URL, allowedHosts: Set<String>) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              let host = components.host?.lowercased(),
              !host.isEmpty,
              allowedHosts.contains(host)
        else { return false }
        return true
    }
}

/// A published Headroom release with verified asset URLs.
public struct Release: Equatable, Sendable {
    public let version: AppVersion
    public let archive: URL
    public let signature: URL

    public init(version: AppVersion, archive: URL, signature: URL) {
        self.version = version
        self.archive = archive
        self.signature = signature
    }

    /// Decodes GitHub's `/releases/latest` JSON payload. Returns nil if the release cannot be installed.
    public init?(github data: Data) {
        struct Reply: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: String
            }
            let tag_name: String
            let draft: Bool?
            let prerelease: Bool?
            let assets: [Asset]
        }

        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              reply.draft != true,
              reply.prerelease != true,
              let version = AppVersion(reply.tag_name)
        else { return nil }

        func assetURL(named expectedName: String) -> URL? {
            let matches = reply.assets.filter { $0.name == expectedName }
            guard matches.count == 1,
                  let raw = matches.first?.browser_download_url,
                  let url = URL(string: raw),
                  UpdateURLPolicy.isAllowedAssetURL(url),
                  // Only this repo's own download for this exact tag and file.
                  // Compare the raw path, so an encoded slash (%2f) can't pass as a real one.
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  components.percentEncodedPath == "/utkarsh2703-real/headroom/releases/download/\(reply.tag_name)/\(expectedName)",
                  components.query == nil, components.fragment == nil
            else { return nil }
            return url
        }

        guard let archive = assetURL(named: "Headroom-\(version).zip"),
              let signature = assetURL(named: "Headroom-\(version).zip.sig")
        else { return nil }

        self.init(version: version, archive: archive, signature: signature)
    }

    /// Returns the decoded release only when it is strictly newer than `installed`.
    public static func installable(from data: Data, installed: AppVersion) -> Release? {
        guard let release = Release(github: data), release.version > installed else { return nil }
        return release
    }
}

/// Ed25519 signature verification over raw update archive bytes.
public enum UpdateSignature {
    /// Returns true only if `signature` is a valid base64-encoded Ed25519 signature
    /// (with optional trailing newline) for `archive` under the base64-encoded raw `publicKey`.
    public static func isValid(_ signature: Data, for archive: Data, publicKey: String) -> Bool {
        guard let keyData = Data(base64Encoded: publicKey),
              keyData.count == 32,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              var signatureText = String(data: signature, encoding: .utf8)
        else { return false }

        if signatureText.hasSuffix("\r\n") || signatureText.hasSuffix("\n") {
            // In Swift, "\r\n" is a single extended grapheme cluster.
            signatureText.removeLast()
        }

        guard !signatureText.isEmpty,
              let rawSignature = Data(base64Encoded: signatureText),
              rawSignature.count == 64
        else { return false }

        return key.isValidSignature(rawSignature, for: archive)
    }
}
