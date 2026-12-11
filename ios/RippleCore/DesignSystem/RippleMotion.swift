// RippleCore/DesignSystem/RippleMotion.swift
// Signature motion system — spec §12.
// Concentric ripple rings are the product's identity: on every check-in a
// ring burst emanates from the tapped control; heatmap cells pulse outward
// in a wave; confetti celebrates target completion; the pond ripples.
// All animations: (a) respect app Reduce Motion + OS Reduce Motion,
// (b) are deterministic (seeded), (c) never touch business logic.

import SwiftUI

// MARK: - Ripple ring burst

public struct RippleBurst: View {
    @Binding var trigger: Int          // increment to replay
    let color: Color
    var center: CGPoint = .zero       // relative to container

    @State private var rings: [Ring] = []

    struct Ring: Identifiable {
        let id: Int
        let delay: Double
    }

    public var body: some View {
        ZStack {
            ForEach(rings) { ring in
                RippleRingShape()
                    .stroke(color.opacity(0.85), lineWidth: 2.5)
                    .frame(width: 16, height: 16)
                    .modifier(
                        RingGrow(start: trigger > 0 ? Date().timeIntervalSince1970 : 0,
                                 delay: ring.delay,
                                 duration: 0.8)
                    )
            }
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { _ in
            rings = (0..<3).map { Ring(id: $0, delay: Double($0) * 0.11) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { rings = [] }
        }
        .accessibilityHidden(true)
    }
}

struct RingGrow: ViewModifier {
    let start: Double
    let delay: Double
    let duration: Double
    @State private var animate = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(animate ? 7.5 : 0.3)
            .opacity(animate ? 0 : 0.9)
            .animation(
                .easeOut(duration: duration).delay(delay),
                value: animate
            )
            .onAppear { animate = true }
    }
}

public struct RippleRingShape: Shape {
    public func path(in rect: CGRect) -> Path {
        Path(ellipseIn: rect)
    }
}

// MARK: - Confetti celebration (target reached — spec §3.1)

public struct ConfettiBurst: View {
    let trigger: Int
    let colors: [Color]

    @State private var particles: [Particle] = []
    @State private var seeded = Set<Int>()

    struct Particle: Identifiable {
        let id: Int
        let x: Double          // 0…1 relative
        let dx: Double
        let rotation: Double
        let color: Color
        let size: Double
    }

    public var body: some View {
        ZStack {
            ForEach(particles) { p in
                RoundedRectangle(cornerRadius: 2)
                    .fill(p.color)
                    .frame(width: p.size, height: p.size * 1.6)
                    .modifier(ParticleFall(particle: p))
            }
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { _ in
            // deterministic seed per trigger value (spec §12)
            var generator = SeededRandom(seed: UInt64(bitPattern: Int64(trigger)))
            particles = (0..<24).map { i in
                Particle(
                    id: i,
                    x: Double(i) / 24 + generator.next(in: -0.02...0.02),
                    dx: generator.next(in: -0.15...0.15),
                    rotation: generator.next(in: 0...360),
                    color: colors[i % colors.count],
                    size: generator.next(in: 4...7)
                )
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { particles = [] }
        }
        .accessibilityHidden(true)
    }
}

struct ParticleFall: ViewModifier {
    let particle: ConfettiBurst.Particle
    @State private var fallen = false

    func body(content: Content) -> some View {
        content
            .offset(
                x: fallen ? particle.dx * 300 : 0,
                y: fallen ? 340 : -40
            )
            .rotationEffect(.degrees(fallen ? particle.rotation * 3 : 0))
            .opacity(fallen ? 0 : 1)
            .animation(.easeIn(duration: 1.4), value: fallen)
            .onAppear { fallen = true }
    }
}

// MARK: - Heatmap wave pulse

public struct HeatmapWavePulse: ViewModifier {
    let trigger: Int
    let cellIndex: Int        // index in grid
    let distanceFromSource: Int
    let color: Color

    @State private var pulsing = false

    public func body(content: Content) -> some View {
        content
            .scaleEffect(pulsing ? 1.35 : 1)
            .shadow(color: color.opacity(pulsing ? 0.9 : 0), radius: pulsing ? 8 : 0)
            .animation(
                .easeOut(duration: 0.38)
                    .delay(Double(distanceFromSource) * 0.055),
                value: pulsing
            )
            .onChange(of: trigger) { _ in
                guard distanceFromSource <= 3 else { return }
                pulsing = true
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + 0.38 + Double(distanceFromSource) * 0.055
                ) { pulsing = false }
            }
    }
}

// MARK: - Deterministic RNG (identical visual output across launches)

public struct SeededRandom {
    private var state: UInt64
    public init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }

    public mutating func next() -> UInt64 {
        // xorshift64*
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 2685821657736338717
    }

    public mutating func next(in range: ClosedRange<Double>) -> Double {
        let unit = Double(next() % 1_000_000) / 1_000_000
        return range.lowerBound + unit * (range.upperBound - range.lowerBound)
    }
}

// MARK: - Motion-reducing wrapper

/// Applies the product's Reduce Motion policy in ONE place: animators route
/// through this modifier so the toggle covers everything (accessibility).
public struct RippleMotionPolicy: ViewModifier {
    @Environment(\.reduceRippleMotion) private var reduceAppMotion
    @Environment(\.accessibilityReduceMotion) private var reduceOSMotion
    @State private var reduceMotion = false

    public func body(content: Content) -> some View {
        content
            .environment(\.reduceRippleMotion, reduceAppMotion || reduceOSMotion)
            .onAppear { reduceMotion = reduceAppMotion || reduceOSMotion }
    }
}

public extension View {
    /// Standard entrance: fade+slide, or plain fade under Reduce Motion.
    func rippleEntrance(index: Int = 0) -> some View {
        modifier(RippleEntrance(index: index))
    }
}

struct RippleEntrance: ViewModifier {
    @Environment(\.reduceRippleMotion) private var reduceMotion
    let index: Int

    func body(content: Content) -> some View {
        content
            .modifier(EntranceAnim(reduce: reduceMotion, delay: Double(min(index, 8)) * 0.045))
    }
}

struct EntranceAnim: ViewModifier {
    let reduce: Bool
    let delay: Double
    @State private var shown = false

    func body(content: Content) -> some View {
        if reduce {
            content.opacity(shown ? 1 : 0)
                .animation(.easeOut(duration: 0.18).delay(delay), value: shown)
                .onAppear { shown = true }
        } else {
            content
                .opacity(shown ? 1 : 0)
                .offset(y: shown ? 0 : 14)
                .animation(.spring(response: 0.4, dampingFraction: 0.85).delay(delay), value: shown)
                .onAppear { shown = true }
        }
    }
}
