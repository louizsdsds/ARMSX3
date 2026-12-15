// SPDX-License-Identifier: GPL-2.0-only
// The on-screen DualShock 2 for PS2 games: each control is its own view, so several can be held at once.

import SwiftUI
import UIKit

struct Ps2VirtualPad: View {
    var body: some View {
        GeometryReader { proxy in
            let unit = min(proxy.size.width, proxy.size.height) / 9
            ZStack {
                // Shoulders.
                VStack {
                    HStack {
                        VStack(spacing: unit * 0.2) {
                            PadButton(label: "L2", button: .l2, size: CGSize(width: unit * 1.8, height: unit * 0.8))
                            PadButton(label: "L1", button: .l1, size: CGSize(width: unit * 1.8, height: unit * 0.8))
                        }
                        Spacer()
                        VStack(spacing: unit * 0.2) {
                            PadButton(label: "R2", button: .r2, size: CGSize(width: unit * 1.8, height: unit * 0.8))
                            PadButton(label: "R1", button: .r1, size: CGSize(width: unit * 1.8, height: unit * 0.8))
                        }
                    }
                    Spacer()
                }
                .padding(.top, unit * 0.9)

                // D-pad and left stick, face buttons and right stick.
                VStack {
                    Spacer()
                    HStack(alignment: .bottom) {
                        VStack(spacing: unit * 0.4) {
                            DPad(unit: unit)
                            PadStick(horizontal: .leftX, vertical: .leftY, click: .l3, diameter: unit * 2.2)
                                .offset(x: unit * 1.6)
                        }
                        Spacer()
                        VStack(spacing: unit * 0.3) {
                            HStack(spacing: unit * 0.6) {
                                PadButton(label: "SELECT", button: .select, size: CGSize(width: unit * 1.3, height: unit * 0.55))
                                PadButton(label: "START", button: .start, size: CGSize(width: unit * 1.3, height: unit * 0.55))
                            }
                        }
                        .padding(.bottom, unit * 0.2)
                        Spacer()
                        VStack(spacing: unit * 0.4) {
                            FaceButtons(unit: unit)
                            PadStick(horizontal: .rightX, vertical: .rightY, click: .r3, diameter: unit * 2.2)
                                .offset(x: -unit * 1.6)
                        }
                    }
                }
                .padding(.bottom, unit * 0.3)
            }
            .padding(.horizontal, unit * 0.5)
        }
        .ignoresSafeArea(edges: .bottom)
    }
}

/// Holds a button down for as long as a finger stays on it.
private struct PadButton: View {
    let label: String
    let button: Ps2Button
    let size: CGSize
    let round: Bool
    @State private var pressed = false

    init(label: String, button: Ps2Button, size: CGSize, round: Bool = false) {
        self.label = label
        self.button = button
        self.size = size
        self.round = round
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: round ? size.width / 2 : 8)
        Text(label)
            .font(.system(size: min(size.height * 0.45, 22), weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size.width, height: size.height)
            .background(shape.fill(.white.opacity(pressed ? 0.45 : 0.18)))
            .overlay(shape.stroke(.white.opacity(0.5), lineWidth: 1.5))
            .contentShape(shape)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in set(true) }
                    .onEnded { _ in set(false) }
            )
            .accessibilityLabel(label)
    }

    private func set(_ down: Bool) {
        guard down != pressed else { return }
        pressed = down
        Ps2Bridge.setButton(button, pressed: down)
        if down { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }
}

private struct FaceButtons: View {
    let unit: CGFloat

    var body: some View {
        let side = CGSize(width: unit, height: unit)
        VStack(spacing: unit * 0.05) {
            PadButton(label: "△", button: .triangle, size: side, round: true)
            HStack(spacing: unit * 1.0) {
                PadButton(label: "□", button: .square, size: side, round: true)
                PadButton(label: "○", button: .circle, size: side, round: true)
            }
            PadButton(label: "✕", button: .cross, size: side, round: true)
        }
    }
}

/// One touch area for the four directions, so sliding a thumb from up to right works as on a real pad.
private struct DPad: View {
    let unit: CGFloat
    @State private var held: Set<Ps2Button> = []

    init(unit: CGFloat) {
        self.unit = unit
    }

    var body: some View {
        let size = unit * 3
        ZStack {
            Image(systemName: "dpad")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.white.opacity(0.35))
            Image(systemName: "dpad.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(.white.opacity(held.isEmpty ? 0 : 0.25))
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in update(value.location, in: size) }
                .onEnded { _ in apply([]) }
        )
        .accessibilityLabel("Directional pad")
    }

    private func update(_ point: CGPoint, in size: CGFloat) {
        let dx = point.x - size / 2
        let dy = point.y - size / 2
        let dead = size * 0.12
        var next: Set<Ps2Button> = []
        // Diagonals count when the thumb is clearly off both axes.
        if dx < -dead && abs(dx) > abs(dy) * 0.45 { next.insert(.left) }
        if dx > dead && abs(dx) > abs(dy) * 0.45 { next.insert(.right) }
        if dy < -dead && abs(dy) > abs(dx) * 0.45 { next.insert(.up) }
        if dy > dead && abs(dy) > abs(dx) * 0.45 { next.insert(.down) }
        apply(next)
    }

    private func apply(_ next: Set<Ps2Button>) {
        guard next != held else { return }
        for button in held.subtracting(next) { Ps2Bridge.setButton(button, pressed: false) }
        for button in next.subtracting(held) { Ps2Bridge.setButton(button, pressed: true) }
        if !next.subtracting(held).isEmpty { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        held = next
    }
}

/// An analog stick; a quick tap without moving clicks it (L3 or R3).
private struct PadStick: View {
    let horizontal: Ps2Button
    let vertical: Ps2Button
    let click: Ps2Button
    let diameter: CGFloat
    @State private var knob: CGSize = .zero
    @State private var touchStart: Date?

    init(horizontal: Ps2Button, vertical: Ps2Button, click: Ps2Button, diameter: CGFloat) {
        self.horizontal = horizontal
        self.vertical = vertical
        self.click = click
        self.diameter = diameter
    }

    var body: some View {
        ZStack {
            Circle().fill(.white.opacity(0.12))
            Circle().stroke(.white.opacity(0.45), lineWidth: 1.5)
            Circle()
                .fill(.white.opacity(0.4))
                .frame(width: diameter * 0.45, height: diameter * 0.45)
                .offset(knob)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if touchStart == nil { touchStart = Date() }
                    move(value.translation)
                }
                .onEnded { value in
                    let quick = Date().timeIntervalSince(touchStart ?? Date()) < 0.2
                    let still = hypot(value.translation.width, value.translation.height) < diameter * 0.08
                    touchStart = nil
                    move(.zero)
                    if quick && still { tapClick() }
                }
        )
        .accessibilityLabel(click == .l3 ? "Left stick" : "Right stick")
    }

    private func move(_ translation: CGSize) {
        let radius = diameter / 2
        var dx = translation.width
        var dy = translation.height
        let length = hypot(dx, dy)
        if length > radius {
            dx = dx / length * radius
            dy = dy / length * radius
        }
        knob = CGSize(width: dx * 0.6, height: dy * 0.6)
        Ps2Bridge.setAxis(horizontal, value: Float(dx / radius))
        Ps2Bridge.setAxis(vertical, value: Float(dy / radius))
    }

    private func tapClick() {
        Ps2Bridge.setButton(click, pressed: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            Ps2Bridge.setButton(click, pressed: false)
        }
    }
}
