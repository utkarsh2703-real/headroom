import AppKit
import SwiftUI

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

    public static func secondaryLabel(for contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? text : secondaryText
    }

    public static func outlineColor(for contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? secondaryText : separator
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return nsColor(hex: isDark ? dark : light)
        })
    }

    private static func sRGB(_ hex: UInt32) -> Color {
        Color(nsColor: nsColor(hex: hex))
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
            "Memory pressure, swap history, CPU, disk and top suggestions arrive in M2."
        case .memory:
            "Grouped app and helper physical footprint, history and polite Quit arrive in M2."
        case .startup:
            "Login and background item inspection arrives in M3."
        case .storage:
            "On-demand scans for caches, developer leftovers and large files arrive in M3."
        case .apps:
            "Installed app inventory and safe Trash removal arrive in M3."
        }
    }
}

public enum PlaceholderPressureState: String, Equatable, Sendable {
    case normal
    case elevated
    case high
    case unknown

    public var symbolName: String {
        switch self {
        case .normal: "checkmark.circle"
        case .elevated: "exclamationmark.triangle"
        case .high: "exclamationmark.octagon"
        case .unknown: "questionmark.circle"
        }
    }

    public var menuTitle: String {
        switch self {
        case .normal: "Normal"
        case .elevated: "Elevated"
        case .high: "High"
        case .unknown: "Unknown"
        }
    }

    public var heading: String {
        switch self {
        case .normal: "Normal memory pressure"
        case .elevated: "Memory pressure is elevated"
        case .high: "Memory pressure is high"
        case .unknown: "Memory pressure unavailable"
        }
    }

    public var statusColor: Color {
        switch self {
        case .normal: Theme.normalStatus
        case .elevated: Theme.warning
        case .high: Theme.errorText
        case .unknown: Theme.secondaryText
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
                with: .color(Color(red: 0x12 / 255.0, green: 0x6B / 255.0, blue: 0x9E / 255.0))
            )

            // Sun
            let sunRect = CGRect(x: 21 * sx, y: 6 * sy, width: 8 * sx, height: 8 * sy)
            context.fill(
                Path(ellipseIn: sunRect),
                with: .color(Color(red: 1.0, green: 0xE1 / 255.0, blue: 0x99 / 255.0))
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
            context.fill(
                mainRidge,
                with: .color(Color(red: 0x81 / 255.0, green: 0xD4 / 255.0, blue: 0xCF / 255.0))
            )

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
            context.fill(
                frontRidge,
                with: .color(Color(red: 0x15 / 255.0, green: 0x47 / 255.0, blue: 0x60 / 255.0))
            )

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
