// Features/RipplePond/PondScene.swift
// The living pond — spec §3.9. The signature gamification surface.
//
// DETERMINISM CONTRACT: the pond is a pure function of (PondSnapshot, time).
// Same activity data → identical pond layout. The only input that varies per
// launch is `Date()` for ambient water shimmer; layout placement uses the
// snapshot's visualSeed (see GamificationEngine.derivePond).
//
// Missed days reduce ripple intensity — never remove lily pads, never kill
// koi, never show dead imagery ("without shaming the user").

import SwiftUI

public struct PondSceneView: View {
    let snapshot: GamificationEngine.PondSnapshot
    @Environment(\.reduceRippleMotion) private var reduceMotion

    public var body: some View {
        GeometryReader { geo in
            let layout = PondLayout(snapshot: snapshot, size: geo.size)

            ZStack {
                // water base
                LinearGradient(
                    colors: [Color(hex: "#0B2733"), Color(hex: "#14424D")],
                    startPoint: .top, endPoint: .bottom
                )

                // ambient shimmer (paused under Reduce Motion)
                if !reduceMotion {
                    WaterShimmer(intensity: snapshot.ripples)
                }

                // lily pads — one per active habit
                ForEach(layout.lilyPads) { pad in
                    LilyPadView(pad: pad)
                }

                // lotus flowers — streak milestones
                ForEach(layout.lotus) { flower in
                    LotusFlowerView(flower: flower)
                }

                // koi — achievements (swim lazily)
                ForEach(layout.koi) { fish in
                    KoiFishView(fish: fish, animate: !reduceMotion)
                }

                // decorations — completed challenges
                ForEach(layout.decorations) { deco in
                    DecorationView(decoration: deco)
                }
            }
        }
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        "Ripple pond. Level \(snapshot.level) of 10. \(snapshot.lilyPads) lily pads, "
            + "\(snapshot.lotusFlowers) lotus flowers, \(snapshot.koiFish) koi fish, "
            + "\(snapshot.decorations) decorations."
    }
}

// MARK: - Layout (pure, deterministic)

struct PondLayout {
    let lilyPads: [Pad]
    let lotus: [Lotus]
    let koi: [Koi]
    let decorations: [Decoration]

    struct Pad: Identifiable {
        let id: Int
        let x: CGFloat      // 0…1
        let y: CGFloat      // 0…1
        let size: CGFloat
    }
    struct Lotus: Identifiable {
        let id: Int
        let x: CGFloat
        let y: CGFloat
        let bloom: Double   // 0…1
    }
    struct Koi: Identifiable {
        let id: Int
        let startX: CGFloat
        let amplitude: CGFloat
        let y: CGFloat
        let speed: Double
        let hue: Color
    }
    struct Decoration: Identifiable {
        let id: Int
        let x: CGFloat
        let y: CGFloat
        let kind: String
    }

    init(snapshot: GamificationEngine.PondSnapshot, size: CGSize) {
        var rng = SeededRandom(seed: UInt64(bitPattern: Int64(snapshot.seed)))

        // Poisson-ish scattered placement, deterministic from the seed.
        var used: [(CGFloat, CGFloat)] = []
        func place(_ margin: CGFloat) -> (CGFloat, CGFloat) {
            for _ in 0..<20 {
                let x = rng.next(in: 0.08...0.92)
                let y = rng.next(in: 0.12...0.9)
                if used.allSatisfy({ abs($0.0 - x) > margin || abs($0.1 - y) > margin }) {
                    used.append((x, y))
                    return (x, y)
                }
            }
            let x = rng.next(in: 0.08...0.92)
            let y = rng.next(in: 0.12...0.9)
            used.append((x, y))
            return (x, y)
        }

        lilyPads = (0..<snapshot.lilyPads).map { i in
            let (x, y) = place(0.18)
            return Pad(id: i, x: x, y: y, size: rng.next(in: 46...72))
        }
        lotus = (0..<snapshot.lotusFlowers).map { i in
            let (x, y) = place(0.14)
            return Lotus(id: i, x: x, y: y, bloom: rng.next(in: 0.55...1.0))
        }
        koi = (0..<snapshot.koiFish).map { i in
            let y = rng.next(in: 0.25...0.85)
            let hues: [Color] = [
                Color(hex: "#F97316"), Color(hex: "#E879F9"),
                Color(hex: "#FBBF24"), Color(hex: "#F2F4F8"),
            ]
            return Koi(
                id: i, startX: rng.next(in: 0...1),
                amplitude: rng.next(in: 0.03...0.09),
                y: y, speed: rng.next(in: 18...42),
                hue: hues[i % hues.count]
            )
        }
        decorations = (0..<snapshot.decorations).map { i in
            let (x, y) = place(0.22)
            let kinds = ["lantern", "stone", "reed", "bridge"]
            return Decoration(id: i, x: x, y: y, kind: kinds[i % kinds.count])
        }
    }
}

// MARK: - Elements

struct LilyPadView: View {
    let pad: PondLayout.Pad

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(hex: "#3E7C4F"), Color(hex: "#2C5E3C")],
                        center: .center, startRadius: 4, endRadius: pad.size / 2
                    )
                )
            Circle()
                .trim(from: 0.62, to: 0.68)       // the classic lily-pad notch
                .fill(Color(hex: "#14424D"))
                .frame(width: pad.size, height: pad.size)
        }
        .frame(width: pad.size, height: pad.size)
        .position(
            x: pad.x * UIScreen.main.bounds.width,
            y: pad.y * 400 // laid out inside the pond card height
        )
    }
}

struct LotusFlowerView: View {
    let flower: PondLayout.Lotus
    @State private var bloomProgress: CGFloat = 0

    var body: some View {
        ZStack {
            ForEach(0..<6) { i in
                PetalShape()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "#F9A8D4"), Color(hex: "#DB2777")],
                            startPoint: .bottom, endPoint: .top
                        )
                    )
                    .frame(width: 14, height: 22)
                    .rotationEffect(.degrees(Double(i) * 60))
                    .scaleEffect(0.4 + 0.6 * bloomProgress)
            }
            Circle().fill(Color(hex: "#FDE68A")).frame(width: 8, height: 8)
        }
        .onAppear {
            withAnimation(.spring(response: 1.0, dampingFraction: 0.7).delay(0.2)) {
                bloomProgress = flower.bloom
            }
        }
    }
}

struct PetalShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.midX, y: rect.minY),
            control: CGPoint(x: rect.maxX, y: rect.midY)
        )
        p.addQuadCurve(
            to: CGPoint(x: rect.midX, y: rect.maxY),
            control: CGPoint(x: rect.minX, y: rect.midY)
        )
        return p
    }
}

struct KoiFishView: View {
    let fish: PondLayout.Koi
    let animate: Bool
    @State private var phase: CGFloat = 0

    var body: some View {
        KoiShape()
            .fill(fish.hue)
            .frame(width: 26, height: 12)
            .position(
                x: (fish.startX + (animate ? sin(phase / fish.speed + Double(fish.id)) * 0.5 + 0.5 : 0)) * UIScreen.main.bounds.width,
                y: (fish.y + (animate ? sin(phase / 30 + Double(fish.id)) * fish.amplitude : 0)) * 400
            )
            .onAppear {
                if animate {
                    withAnimation(.linear(duration: 0.05).repeatForever(autoreverses: false)) {
                        phase = 2000
                    }
                }
            }
    }
}

struct KoiShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addEllipse(
            in: CGRect(x: rect.minX + rect.width * 0.15, y: rect.midY - rect.height * 0.3,
                       width: rect.width * 0.6, height: rect.height * 0.6)
        )
        // tail
        p.move(to: CGPoint(x: rect.minX + rect.width * 0.2, y: rect.midY))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.midY - rect.height * 0.45),
            control: CGPoint(x: rect.minX + rect.width * 0.1, y: rect.midY - rect.height * 0.1)
        )
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + rect.width * 0.2, y: rect.midY),
            control: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.45)
        )
        return p
    }
}

struct DecorationView: View {
    let decoration: PondLayout.Decoration

    var body: some View {
        Group {
            switch decoration.kind {
            case "lantern": Image(systemName: "lightbulb").foregroundColor(Color(hex: "#FDE68A"))
            case "stone": Image(systemName: "circle.fill").foregroundColor(Color(hex: "#94A3B8"))
            case "reed": Image(systemName: "leaf").foregroundColor(Color(hex: "#4ADE80"))
            default: Image(systemName: "water.waves").foregroundColor(Color(hex: "#67E8F9"))
            }
        }
        .position(x: decoration.x * UIScreen.main.bounds.width, y: decoration.y * 400)
    }
}

struct WaterShimmer: View {
    let intensity: Int
    @State private var shift: CGFloat = 0

    var body: some View {
        LinearGradient(
            colors: [
                .white.opacity(0.03), .white.opacity(0.07),
                .white.opacity(0.03),
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        .rotationEffect(.degrees(12))
        .offset(x: shift)
        .onAppear {
            withAnimation(.easeInOut(duration: Double(26 / max(intensity, 1))).repeatForever(autoreverses: true)) {
                shift = 60
            }
        }
        .accessibilityHidden(true)
    }
}
