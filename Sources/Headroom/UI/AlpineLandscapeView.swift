import SwiftUI

/// Purely decorative alpine landscape drawn in SwiftUI Canvas matching the exact paths
/// and light/dark palette in Design/DESIGN.md and Design/mockup.html.
/// Changes only with light/dark appearance, never with system readings.
public struct AlpineLandscapeView: View {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        let palette = Theme.ResolvedPalette(colorScheme: colorScheme)

        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let sx = size.width / 890.0
            let sy = size.height / 222.0

            func pt(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: x * sx, y: y * sy)
            }

            func polygon(_ coords: [(Double, Double)]) -> Path {
                var path = Path()
                guard let first = coords.first else { return path }
                path.move(to: pt(first.0, first.1))
                for (x, y) in coords.dropFirst() {
                    path.addLine(to: pt(x, y))
                }
                path.closeSubpath()
                return path
            }

            // 1. Sky vertical gradient
            let skyRect = CGRect(origin: .zero, size: size)
            context.fill(
                Path(skyRect),
                with: .linearGradient(
                    Gradient(colors: [palette.sky, palette.skyHorizon]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )

            // 2. Sun or moon: 68 pt diameter at (691, 70)
            let sunRect = CGRect(
                x: (691 - 34) * sx,
                y: (70 - 34) * sy,
                width: 68 * sx,
                height: 68 * sy
            )
            context.fill(Path(ellipseIn: sunRect), with: .color(palette.sun))

            // 3. Mist clouds (opacity 0.65)
            context.drawLayer { layer in
                layer.opacity = 0.65
                // Cloud 1: M428 83 q22-7 45-5 q13-12 38-7 q21-23 52-2 q19-4 25 7 l37 7 Z
                var cloud1 = Path()
                cloud1.move(to: pt(428, 83))
                cloud1.addQuadCurve(to: pt(473, 78), control: pt(450, 76))
                cloud1.addQuadCurve(to: pt(511, 71), control: pt(486, 66))
                cloud1.addQuadCurve(to: pt(563, 69), control: pt(532, 48))
                cloud1.addQuadCurve(to: pt(588, 76), control: pt(582, 65))
                cloud1.addLine(to: pt(625, 83))
                cloud1.closeSubpath()
                layer.fill(cloud1, with: .color(palette.mist))

                // Cloud 2: M746 45 q17-5 33-4 q19-17 46-6 q22-3 31 4 l28 6 Z
                var cloud2 = Path()
                cloud2.move(to: pt(746, 45))
                cloud2.addQuadCurve(to: pt(779, 41), control: pt(763, 40))
                cloud2.addQuadCurve(to: pt(825, 35), control: pt(798, 24))
                cloud2.addQuadCurve(to: pt(856, 39), control: pt(847, 32))
                cloud2.addLine(to: pt(884, 45))
                cloud2.closeSubpath()
                layer.fill(cloud2, with: .color(palette.mist))

                // Cloud 3: M609 87 h127 q-16-6 -44-5 q-28-13 -40-1 Z
                var cloud3 = Path()
                cloud3.move(to: pt(609, 87))
                cloud3.addLine(to: pt(736, 87))
                cloud3.addQuadCurve(to: pt(692, 82), control: pt(720, 81))
                cloud3.addQuadCurve(to: pt(652, 81), control: pt(664, 69))
                cloud3.closeSubpath()
                layer.fill(cloud3, with: .color(palette.mist))
            }

            // 4. Distant haze ridge
            context.fill(
                polygon([
                    (247, 197), (388, 126), (410, 132), (452, 108), (471, 118),
                    (500, 105), (531, 126), (570, 111), (610, 130), (660, 99),
                    (696, 123), (762, 76), (849, 128), (890, 97), (890, 222), (247, 222),
                ]),
                with: .color(palette.haze)
            )

            // 5. Left mountain peak
            context.fill(
                polygon([
                    (302, 222), (437, 168), (470, 145), (507, 136), (541, 109),
                    (559, 105), (588, 77), (606, 93), (621, 99), (651, 125),
                    (675, 136), (696, 153), (760, 180), (760, 222),
                ]),
                with: .color(palette.peak)
            )

            // 6. Left peak snow cap
            context.fill(
                polygon([
                    (528, 120), (541, 109), (559, 105), (588, 77), (606, 93),
                    (621, 99), (644, 120), (620, 109), (609, 110), (583, 92),
                    (568, 114), (564, 108),
                ]),
                with: .color(palette.snow)
            )

            // 7. Left peak shaded face (opacity 0.68)
            context.drawLayer { layer in
                layer.opacity = 0.68
                layer.fill(
                    polygon([
                        (588, 77), (606, 93), (621, 99), (651, 125), (675, 136),
                        (696, 153), (663, 154), (617, 135), (609, 123), (599, 121),
                        (609, 117), (585, 96),
                    ]),
                    with: .color(palette.ridge)
                )
            }

            // 8. Right tall mountain peak
            context.fill(
                polygon([
                    (564, 203), (688, 131), (730, 111), (751, 86), (774, 74),
                    (797, 52), (814, 61), (829, 78), (846, 86), (890, 117), (890, 222),
                ]),
                with: .color(palette.peak)
            )

            // 9. Right tall peak snow cap
            context.fill(
                polygon([
                    (711, 120), (730, 111), (751, 86), (774, 74), (797, 52),
                    (814, 61), (829, 78), (846, 86), (863, 98), (827, 90),
                    (804, 76), (782, 98), (789, 76), (770, 92), (762, 89),
                    (741, 114), (746, 101),
                ]),
                with: .color(palette.snow)
            )

            // 10. Right tall peak shaded ridge
            context.fill(
                polygon([
                    (797, 52), (814, 61), (829, 78), (846, 86), (890, 117),
                    (890, 194), (824, 145), (831, 142), (806, 117), (812, 117),
                    (792, 99), (804, 99), (797, 81), (810, 86),
                ]),
                with: .color(palette.ridge)
            )

            // 11. Mid-ground ridge: M282 222 Q428 180 502 148 L526 138 ...
            var midRidge = Path()
            midRidge.move(to: pt(282, 222))
            midRidge.addQuadCurve(to: pt(502, 148), control: pt(428, 180))
            for (x, y) in [
                (526.0, 138.0), (568, 151), (598, 157), (623, 169), (670, 164),
                (750, 128), (768, 126), (806, 112), (829, 118), (890, 84), (890, 222),
            ] {
                midRidge.addLine(to: pt(x, y))
            }
            midRidge.closeSubpath()
            context.fill(midRidge, with: .color(palette.ridge))

            // 12. Alpine lake plane
            context.fill(
                polygon([
                    (345, 222), (514, 186), (576, 174), (689, 174),
                    (678, 179), (756, 186), (890, 222),
                ]),
                with: .color(palette.haze)
            )

            // 13. Water reflections (opacity 0.60)
            context.drawLayer { layer in
                layer.opacity = 0.60
                layer.fill(
                    polygon([
                        (572, 184), (671, 184), (624, 186), (657, 188), (551, 188), (607, 186),
                    ]),
                    with: .color(palette.mist)
                )
                layer.fill(
                    polygon([(516, 199), (630, 199), (561, 201)]),
                    with: .color(palette.mist)
                )
            }

            // 14. Forest slopes
            context.fill(
                polygon([
                    (337, 222), (402, 196), (447, 181), (475, 170), (513, 173),
                    (556, 189), (601, 197), (648, 211), (697, 222),
                ]),
                with: .color(palette.forest)
            )
            context.fill(
                polygon([
                    (634, 191), (696, 172), (742, 157), (775, 153),
                    (807, 133), (890, 121), (890, 222),
                ]),
                with: .color(palette.forest)
            )

            // 15. Pine trees & foreground bank
            func drawFir(at tx: Double, _ ty: Double, scale: Double) {
                let firCoords: [(Double, Double)] = [
                    (0, -23), (-3, -13), (-1.5, -14), (-5, -6), (-3, -7), (-7, 1),
                    (7, 1), (3, -7), (5, -6), (1.5, -14), (3, -13),
                ]
                var path = Path()
                for (idx, (fx, fy)) in firCoords.enumerated() {
                    let point = pt(tx + fx * scale, ty + fy * scale)
                    if idx == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
                context.fill(path, with: .color(palette.pine))
            }

            for i in 0..<145 {
                let offset = Double((i * 127) % 410)
                let x = 490.0 + offset
                let y = 240.0 - (x - 490.0) * 0.17 + 9.0 * sin(offset / 37.0) + cos(Double(i)) * 4.0
                let h = (6.0 + Double((i * 11) % 21)) * (x - 440.0) / 380.0
                drawFir(at: x, y, scale: h / 22.0)
            }

            context.fill(
                polygon([
                    (496, 222), (583, 216), (617, 213), (685, 195),
                    (721, 187), (778, 183), (842, 171), (890, 161), (890, 222),
                ]),
                with: .color(palette.pine)
            )

            drawFir(at: 843, 188, scale: 3.2)
            drawFir(at: 816, 188, scale: 2.1)
            drawFir(at: 875, 184, scale: 4.0)

            // 16. Sky veil fading from opaque at 29% to clear at 68% so left hero copy stays crisp
            context.fill(
                Path(skyRect),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: palette.sky, location: 0.0),
                        .init(color: palette.sky, location: 0.29),
                        .init(color: palette.sky.opacity(0.0), location: 0.68),
                        .init(color: palette.sky.opacity(0.0), location: 1.0),
                    ]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: size.width, y: 0)
                )
            )

            // 17. Distant birds
            var birds = Path()
            // M476 52 q6-1 9 4 q3-6 10-7
            birds.move(to: pt(476, 52))
            birds.addQuadCurve(to: pt(485, 56), control: pt(482, 51))
            birds.addQuadCurve(to: pt(495, 49), control: pt(488, 50))
            // m12 -12 -> (507, 37), q5 0 7 3 q3-5 8-5
            birds.move(to: pt(507, 37))
            birds.addQuadCurve(to: pt(514, 40), control: pt(512, 37))
            birds.addQuadCurve(to: pt(522, 35), control: pt(517, 35))
            // m-9 23 -> (513, 58), q4 0 6 3 q2-4 6-4
            birds.move(to: pt(513, 58))
            birds.addQuadCurve(to: pt(519, 61), control: pt(517, 58))
            birds.addQuadCurve(to: pt(525, 57), control: pt(521, 57))

            context.stroke(
                birds,
                with: .color(palette.forest),
                style: StrokeStyle(lineWidth: max(1.2, 1.6 * min(sx, sy)), lineCap: .round, lineJoin: .round)
            )
        }
        .accessibilityHidden(true)
    }
}
