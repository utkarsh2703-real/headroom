import AppKit
import HeadroomCore
import SwiftUI

private struct ReduceTransparencyOverrideKey: EnvironmentKey {
    static let defaultValue: Bool? = nil
}

extension EnvironmentValues {
    /// Test-only override for rendering Reduce Transparency snapshots; nil defers to system accessibility setting.
    public var headroomReduceTransparencyOverride: Bool? {
        get { self[ReduceTransparencyOverrideKey.self] }
        set { self[ReduceTransparencyOverrideKey.self] = newValue }
    }
}

/// Dynamic sRGB palette matching Design/DESIGN.md.
public enum Theme {
    public static let window = dynamic(light: 0xFFFFFF, dark: 0x192229)
    public static let sidebar = dynamic(light: 0xE9EFF3, dark: 0x202C36)
    public static let groupFill = dynamic(light: 0xF5F7F9, dark: 0x222E37)
    public static let text = dynamic(light: 0x182631, dark: 0xF1F6FA)
    public static let secondaryText = dynamic(light: 0x506170, dark: 0xB1C3CF)
    public static let separator = dynamic(light: 0xDCE3E8, dark: 0x384652)
    public static let accent = dynamic(light: 0x0663C1, dark: 0x7BBBFF)
    public static let selectedRow = dynamic(light: 0xD1E3F5, dark: 0x264868)
    public static let normalStatus = dynamic(light: 0x146548, dark: 0x79DCB4)
    public static let warning = dynamic(light: 0x895000, dark: 0xF4BF69)
    public static let errorText = dynamic(light: 0xB3312C, dark: 0xFF928D)
    public static let buttonFill = dynamic(light: 0xFFFFFF, dark: 0x35434F)
    public static let buttonOutline = dynamic(light: 0xC6CDD2, dark: 0x53616C)
    public static let focusRing = dynamic(light: 0x0072DB, dark: 0x8AC9FF)
    public static let primaryFill = sRGB(0x0966C5)
    public static let destructiveFill = sRGB(0xB32E29)

    /// Concrete sRGB colors resolved explicitly by `ColorScheme` for Canvas and ImageRenderer parity.
    public struct ResolvedPalette: Sendable {
        public let window: Color
        public let sidebar: Color
        public let groupFill: Color
        public let text: Color
        public let secondaryText: Color
        public let separator: Color
        public let accent: Color
        public let selectedRow: Color
        public let normalStatus: Color
        public let warning: Color
        public let errorText: Color
        public let buttonFill: Color
        public let buttonOutline: Color
        public let sky: Color
        public let skyHorizon: Color
        public let sun: Color
        public let snow: Color
        public let haze: Color
        public let peak: Color
        public let ridge: Color
        public let forest: Color
        public let pine: Color
        public let mist: Color

        public init(colorScheme: ColorScheme, contrast: ColorSchemeContrast = .standard) {
            let dark = (colorScheme == .dark)
            self.window = Theme.sRGB(dark ? 0x192229 : 0xFFFFFF)
            self.sidebar = Theme.sRGB(dark ? 0x202C36 : 0xE9EFF3)
            self.groupFill = Theme.sRGB(dark ? 0x222E37 : 0xF5F7F9)
            self.text = Theme.sRGB(dark ? 0xF1F6FA : 0x182631)
            let baseSecondary = Theme.sRGB(dark ? 0xB1C3CF : 0x506170)
            let baseSeparator = Theme.sRGB(dark ? 0x384652 : 0xDCE3E8)
            self.secondaryText = contrast == .increased ? self.text : baseSecondary
            self.separator = contrast == .increased ? baseSecondary : baseSeparator
            self.accent = Theme.sRGB(dark ? 0x7BBBFF : 0x0663C1)
            self.selectedRow = Theme.sRGB(dark ? 0x264868 : 0xD1E3F5)
            self.normalStatus = Theme.sRGB(dark ? 0x79DCB4 : 0x146548)
            self.warning = Theme.sRGB(dark ? 0xF4BF69 : 0x895000)
            self.errorText = Theme.sRGB(dark ? 0xFF928D : 0xB3312C)
            self.buttonFill = Theme.sRGB(dark ? 0x35434F : 0xFFFFFF)
            self.buttonOutline = Theme.sRGB(dark ? 0x53616C : 0xC6CDD2)

            self.sky = Theme.sRGB(dark ? 0x1C3040 : 0xE9F5F8)
            self.skyHorizon = Theme.sRGB(dark ? 0x525D6F : 0xFBF4DF)
            self.sun = Theme.sRGB(dark ? 0xEDF5FB : 0xFFE09D)
            self.snow = Theme.sRGB(dark ? 0xA7BDCE : 0xF9FCFD)
            self.haze = Theme.sRGB(dark ? 0x526A81 : 0xAECFD5)
            self.peak = Theme.sRGB(dark ? 0x405971 : 0x79AAB6)
            self.ridge = Theme.sRGB(dark ? 0x2B465A : 0x458896)
            self.forest = Theme.sRGB(dark ? 0x1A3344 : 0x255F6A)
            self.pine = Theme.sRGB(dark ? 0x102534 : 0x164651)
            self.mist = Theme.sRGB(dark ? 0x839CB3 : 0xFFFFFF)
        }

        public func statusColor(for pressure: MemoryPressureLevel) -> Color {
            switch pressure {
            case .normal: normalStatus
            case .elevated: warning
            case .high: errorText
            case .unknown: secondaryText
            }
        }
    }

    public static func secondaryLabel(for contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? text : secondaryText
    }

    public static func outlineColor(for contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? secondaryText : separator
    }

    public static func statusColor(for pressure: MemoryPressureLevel) -> Color {
        switch pressure {
        case .normal: normalStatus
        case .elevated: warning
        case .high: errorText
        case .unknown: secondaryText
        }
    }

    public static func sRGB(_ hex: UInt32) -> Color {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return nsColor(hex: isDark ? dark : light)
        })
    }

    private static func nsColor(hex: UInt32) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}

public enum SidebarSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case overview
    case memory
    case startup
    case storage
    case apps

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: "Overview"
        case .memory: "Memory"
        case .startup: "Startup"
        case .storage: "Storage"
        case .apps: "Apps"
        }
    }

    public var symbolName: String {
        switch self {
        case .overview: "rectangle.grid.2x2"
        case .memory: "memorychip"
        case .startup: "power"
        case .storage: "internaldrive"
        case .apps: "square.grid.2x2"
        }
    }

    public var placeholderSummary: String {
        switch self {
        case .overview:
            "Live memory pressure, swap history, CPU, disk and memory suggestions."
        case .memory:
            "Grouped app and helper physical footprint and history."
        case .startup:
            "Login and background item inspection arrives in M3."
        case .storage:
            "On-demand scans for caches, developer leftovers and large files arrive in M3."
        case .apps:
            "Installed app inventory and safe Trash removal arrive in M3."
        }
    }
}

/// Decorative alpine brand mark shared by the sidebar and menu bar popover.
public struct MountainMark: View {
    public let size: CGFloat

    public init(size: CGFloat = 34) {
        self.size = size
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let sx = canvasSize.width / 36.0
            let sy = canvasSize.height / 36.0
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x * sx, y: y * sy)
            }

            // Sky background
            context.fill(
                Path(CGRect(origin: .zero, size: canvasSize)),
                with: .color(Theme.sRGB(0x126B9E))
            )

            // Sun
            let sunRect = CGRect(x: 21 * sx, y: 6 * sy, width: 8 * sx, height: 8 * sy)
            context.fill(
                Path(ellipseIn: sunRect),
                with: .color(Theme.sRGB(0xFFE199))
            )

            // Main ridge
            var mainRidge = Path()
            mainRidge.move(to: pt(0, 30))
            mainRidge.addLine(to: pt(13, 10))
            mainRidge.addLine(to: pt(21, 21))
            mainRidge.addLine(to: pt(26, 15))
            mainRidge.addLine(to: pt(36, 30))
            mainRidge.addLine(to: pt(36, 36))
            mainRidge.addLine(to: pt(0, 36))
            mainRidge.closeSubpath()
            context.fill(mainRidge, with: .color(Theme.sRGB(0x81D4CF)))

            // Foreground foothills
            var frontRidge = Path()
            frontRidge.move(to: pt(0, 34))
            frontRidge.addLine(to: pt(12, 24))
            frontRidge.addLine(to: pt(20, 29))
            frontRidge.addLine(to: pt(29, 21))
            frontRidge.addLine(to: pt(36, 29))
            frontRidge.addLine(to: pt(36, 36))
            frontRidge.addLine(to: pt(0, 36))
            frontRidge.closeSubpath()
            context.fill(frontRidge, with: .color(Theme.sRGB(0x154760)))

            // Snow cap
            var snow = Path()
            snow.move(to: pt(6, 21))
            snow.addLine(to: pt(13, 10))
            snow.addLine(to: pt(21, 21))
            snow.addLine(to: pt(13, 16))
            snow.closeSubpath()
            context.fill(snow, with: .color(.white))
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Colored rounded-square symbol badge matching Design/mockup.html for synthetic apps,
/// system processes, and suggestion rows.
public struct SymbolBadge: View {
    public let symbolName: String
    public let background: Color
    public let size: CGFloat

    public init(symbolName: String, background: Color, size: CGFloat = 33) {
        self.symbolName = symbolName
        self.background = background
        self.size = size
    }

    public var body: some View {
        let radius: CGFloat = size >= 40 ? 11 : 8
        let iconSize: CGFloat = size >= 40 ? 22 : 16
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(background)
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(Color.black.opacity(0.08), lineWidth: 1)
                )
            Image(systemName: symbolName)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(Color.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Resolves real `NSWorkspace` icons for installed `.app` bundles on disk, falling back to a crisp
/// deterministic symbol badge for synthetic fixtures or non-bundle processes.
public struct AppIconView: View {
    public let displayName: String
    public let bundlePath: String?
    public let isSystem: Bool
    public let size: CGFloat

    public init(displayName: String, bundlePath: String?, isSystem: Bool, size: CGFloat = 33) {
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.isSystem = isSystem
        self.size = size
    }

    public var body: some View {
        if isSystem {
            SymbolBadge(symbolName: "desktopcomputer", background: Theme.sRGB(0x546977), size: size)
        } else if let bundlePath, FileManager.default.fileExists(atPath: bundlePath) {
            let nsImage = NSWorkspace.shared.icon(forFile: bundlePath)
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            let style = Self.fallbackBadgeStyle(for: displayName)
            SymbolBadge(symbolName: style.symbol, background: style.color, size: size)
        }
    }

    private static func fallbackBadgeStyle(for name: String) -> (symbol: String, color: Color) {
        switch name.lowercased() {
        case "lumenleaf": return ("leaf", Theme.sRGB(0x16785F))
        case "inkwake": return ("pencil", Theme.sRGB(0x4858A3))
        case "timbrel bay": return ("waveform", Theme.sRGB(0xB55322))
        case "dayferry": return ("play.fill", Theme.sRGB(0xA53856))
        case "slateforge": return ("chevron.left.forwardslash.chevron.right", Theme.sRGB(0x276DC2))
        case "orbital loom": return ("star", Theme.sRGB(0xAD4062))
        case "unreadable processes": return ("lock", Theme.sRGB(0x546977))
        default:
            let palette: [(String, UInt32)] = [
                ("app", 0x276DC2),
                ("leaf", 0x16785F),
                ("waveform", 0xB55322),
                ("pencil", 0x4858A3),
                ("folder", 0x277CA5),
                ("shippingbox", 0x9B6121),
                ("play.fill", 0xA53856),
            ]
            let hash = name.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
            let chosen = palette[abs(hash) % palette.count]
            return (chosen.0, Theme.sRGB(chosen.1))
        }
    }
}
