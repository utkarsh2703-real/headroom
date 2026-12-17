import HeadroomCore
import SwiftUI

/// Fixed 0–100% scale sparkline / history chart matching Design/DESIGN.md and Design/mockup.html.
/// Draws dashed gridlines, 2 pt stroke, 10% fill, and leaves explicit gaps for missing samples.
public struct SparklineChartView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public let points: [ChartPoint]
    public let strokeColor: Color
    public let height: CGFloat
    public let accessibilityDescription: String

    public init(
        points: [ChartPoint],
        strokeColor: Color,
        height: CGFloat = 45,
        accessibilityDescription: String
    ) {
        self.points = points
        self.strokeColor = strokeColor
        self.height = height
        self.accessibilityDescription = accessibilityDescription
    }

    public var body: some View {
        let palette = Theme.ResolvedPalette(colorScheme: colorScheme, contrast: contrast)

        Canvas { context, size in
            guard size.width > 1, size.height > 1 else { return }
            let w = size.width
            let h = size.height

            // Dashed horizontal reference lines at top (100%), middle (50%), bottom (0%).
            var grid = Path()
            grid.move(to: CGPoint(x: 0, y: 0.5))
            grid.addLine(to: CGPoint(x: w, y: 0.5))
            grid.move(to: CGPoint(x: 0, y: h / 2.0))
            grid.addLine(to: CGPoint(x: w, y: h / 2.0))
            grid.move(to: CGPoint(x: 0, y: h - 0.5))
            grid.addLine(to: CGPoint(x: w, y: h - 0.5))
            context.stroke(
                grid,
                with: .color(palette.separator),
                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
            )

            guard !points.isEmpty else { return }

            let totalCount = points.count
            func xPosition(for index: Int) -> CGFloat {
                guard totalCount > 1 else { return w }
                return w * CGFloat(index) / CGFloat(totalCount - 1)
            }

            func yPosition(for value: Double) -> CGFloat {
                let clamped = min(max(value, 0), 100)
                return h * CGFloat(1.0 - clamped / 100.0)
            }

            // Split points into contiguous non-nil segments so missing samples leave honest gaps.
            var segments: [[CGPoint]] = []
            var currentSegment: [CGPoint] = []
            for (index, point) in points.enumerated() {
                if let value = point.value, value.isFinite {
                    currentSegment.append(CGPoint(x: xPosition(for: index), y: yPosition(for: value)))
                } else if !currentSegment.isEmpty {
                    segments.append(currentSegment)
                    currentSegment.removeAll(keepingCapacity: true)
                }
            }
            if !currentSegment.isEmpty {
                segments.append(currentSegment)
            }

            for segment in segments {
                if segment.count == 1, let only = segment.first {
                    let dot = CGRect(x: only.x - 2, y: only.y - 2, width: 4, height: 4)
                    context.fill(Path(ellipseIn: dot), with: .color(strokeColor))
                    continue
                }

                var linePath = Path()
                linePath.move(to: segment[0])
                for pt in segment.dropFirst() {
                    linePath.addLine(to: pt)
                }

                var fillPath = linePath
                if let last = segment.last, let first = segment.first {
                    fillPath.addLine(to: CGPoint(x: last.x, y: h))
                    fillPath.addLine(to: CGPoint(x: first.x, y: h))
                    fillPath.closeSubpath()
                }

                context.fill(fillPath, with: .color(strokeColor.opacity(0.10)))
                context.stroke(
                    linePath,
                    with: .color(strokeColor),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
    }

    /// Formats a VoiceOver summary containing period, min–max range, and current value.
    public static func summary(
        metric: String,
        periodLabel: String,
        points: [ChartPoint],
        currentValueText: String
    ) -> String {
        let valid = points.compactMap(\.value)
        guard let minVal = valid.min(), let maxVal = valid.max() else {
            return "\(metric), \(periodLabel), no samples yet"
        }
        let minInt = Int(minVal.rounded())
        let maxInt = Int(maxVal.rounded())
        if minInt == maxInt {
            return "\(metric), \(periodLabel), steady at \(minInt)%, currently \(currentValueText)"
        }
        return "\(metric), \(periodLabel), ranged from \(minInt)% to \(maxInt)%, currently \(currentValueText)"
    }
}
