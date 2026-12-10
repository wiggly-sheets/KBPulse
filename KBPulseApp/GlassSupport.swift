//
//  GlassSupport.swift
//  KBPulseApp
//
//  Native Liquid Glass adoption for macOS 26 and later, with material
//  fallbacks so the app still runs on macOS 14–15.
//

import SwiftUI

extension View {
    @ViewBuilder
    private func kbGlass<S: Shape, F: ShapeStyle>(in shape: S, fallback: F) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(fallback, in: shape)
        }
    }

    /// Applies the system Liquid Glass effect on macOS 26+, falling back to a
    /// subtle material on earlier systems.
    @ViewBuilder
    func kbGlassSurface(cornerRadius: CGFloat) -> some View {
        kbGlass(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                fallback: .quaternary.opacity(0.35))
    }

    /// Applies the system Liquid Glass effect to a capsule on macOS 26+.
    @ViewBuilder
    func kbGlassCapsule() -> some View {
        kbGlass(in: Capsule(), fallback: .quaternary)
    }

    /// Uses the native glass button styles on macOS 26+, with bordered
    /// fallbacks on earlier systems.
    @ViewBuilder
    func kbGlassButtonStyle(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else {
            if prominent {
                buttonStyle(.borderedProminent)
            } else {
                buttonStyle(.bordered)
            }
        }
    }
}

/// Groups adjacent glass elements so the system can merge them into a single
/// glass shape on macOS 26+.
struct KBGlassContainer<Content: View>: View {
    private let spacing: CGFloat?
    private let content: () -> Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
    }
}
