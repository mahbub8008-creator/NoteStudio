import SwiftUI
import UIKit

/// Studio Slate & Teal matte design system (zero stock glass materials).
enum StudioTheme {
    // MARK: - Dynamic UIKit Tokens (Light: Cool Alabaster, Dark: Midnight Graphite)

    private static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { trait in
            trait.userInterfaceStyle == .dark ? dark : light
        }
    }

    static let uiCanvas = dynamic(
        light: UIColor(hex: "#E6EBF2"),
        dark: UIColor(hex: "#0E1116")
    )

    static let uiSurfaceBase = dynamic(
        light: UIColor(hex: "#F2F5F9"),
        dark: UIColor(hex: "#151922")
    )

    static let uiSurfaceElevated = dynamic(
        light: UIColor(hex: "#FFFFFF"),
        dark: UIColor(hex: "#1C222E")
    )

    static let uiSurfaceWell = dynamic(
        light: UIColor(hex: "#E3E8F0"),
        dark: UIColor(hex: "#252D3D")
    )

    static let uiBorder = dynamic(
        light: UIColor(hex: "#CFD8E6"),
        dark: UIColor(hex: "#2C3649")
    )

    static let uiSheen = dynamic(
        light: UIColor.white.withAlphaComponent(0.85),
        dark: UIColor.white.withAlphaComponent(0.08)
    )

    static let uiTextPrimary = dynamic(
        light: UIColor(hex: "#121824"),
        dark: UIColor(hex: "#EEF2F7")
    )

    static let uiTextSecondary = dynamic(
        light: UIColor(hex: "#5B687D"),
        dark: UIColor(hex: "#8B97AD")
    )

    static let uiAccent = dynamic(
        light: UIColor(hex: "#0D9488"),
        dark: UIColor(hex: "#2DD4BF")
    )

    static let uiAccentOn = dynamic(
        light: UIColor(hex: "#FFFFFF"),
        dark: UIColor(hex: "#071B18")
    )

    static let uiAccentSoft = dynamic(
        light: UIColor(hex: "#0D9488").withAlphaComponent(0.12),
        dark: UIColor(hex: "#2DD4BF").withAlphaComponent(0.16)
    )

    static let uiAccentBorder = dynamic(
        light: UIColor(hex: "#0D9488").withAlphaComponent(0.48),
        dark: UIColor(hex: "#2DD4BF").withAlphaComponent(0.55)
    )

    static let uiShadow = dynamic(
        light: UIColor(hex: "#0F172A").withAlphaComponent(0.12),
        dark: UIColor.black.withAlphaComponent(0.45)
    )

    // MARK: - SwiftUI Color Tokens

    static let canvas = Color(uiColor: uiCanvas)
    static let surfaceBase = Color(uiColor: uiSurfaceBase)
    static let surfaceElevated = Color(uiColor: uiSurfaceElevated)
    static let surfaceWell = Color(uiColor: uiSurfaceWell)
    static let border = Color(uiColor: uiBorder)
    static let sheen = Color(uiColor: uiSheen)
    static let textPrimary = Color(uiColor: uiTextPrimary)
    static let textSecondary = Color(uiColor: uiTextSecondary)
    static let accent = Color(uiColor: uiAccent)
    static let accentOn = Color(uiColor: uiAccentOn)
    static let accentSoft = Color(uiColor: uiAccentSoft)
    static let accentBorder = Color(uiColor: uiAccentBorder)
    static let shadow = Color(uiColor: uiShadow)
}

// MARK: - Machined Matte View Modifiers

private struct StudioFloatingSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    let isHighlighted: Bool
    let shadowRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(StudioTheme.surfaceElevated, in: shape)
            .overlay(
                shape
                    .inset(by: 0.75)
                    .strokeBorder(
                        LinearGradient(
                            colors: [StudioTheme.sheen, .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            )
            .overlay(
                shape.strokeBorder(
                    isHighlighted ? StudioTheme.accentBorder : StudioTheme.border,
                    lineWidth: isHighlighted ? 1.5 : 1
                )
                .allowsHitTesting(false)
            )
            .shadow(color: StudioTheme.shadow, radius: shadowRadius, x: 0, y: 4)
    }
}

private struct StudioFloatingCapsuleModifier: ViewModifier {
    let isHighlighted: Bool
    let shadowRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(StudioTheme.surfaceElevated, in: Capsule())
            .overlay(
                Capsule()
                    .inset(by: 0.75)
                    .strokeBorder(
                        LinearGradient(
                            colors: [StudioTheme.sheen, .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            )
            .overlay(
                Capsule().strokeBorder(
                    isHighlighted ? StudioTheme.accentBorder : StudioTheme.border,
                    lineWidth: isHighlighted ? 1.5 : 1
                )
                .allowsHitTesting(false)
            )
            .shadow(color: StudioTheme.shadow, radius: shadowRadius, x: 0, y: 3)
    }
}

private struct StudioCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let isSelected: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(isSelected ? StudioTheme.accentSoft : StudioTheme.surfaceElevated, in: shape)
            .overlay(
                shape.strokeBorder(
                    isSelected ? StudioTheme.accent : StudioTheme.border,
                    lineWidth: isSelected ? 2 : 1
                )
            )
            .shadow(color: StudioTheme.shadow.opacity(0.65), radius: 5, x: 0, y: 2)
    }
}

extension View {
    func studioFloatingSurface(
        cornerRadius: CGFloat = 16,
        isHighlighted: Bool = false,
        shadowRadius: CGFloat = 10
    ) -> some View {
        modifier(StudioFloatingSurfaceModifier(cornerRadius: cornerRadius, isHighlighted: isHighlighted, shadowRadius: shadowRadius))
    }

    func studioFloatingCapsule(
        isHighlighted: Bool = false,
        shadowRadius: CGFloat = 8
    ) -> some View {
        modifier(StudioFloatingCapsuleModifier(isHighlighted: isHighlighted, shadowRadius: shadowRadius))
    }

    func studioCard(cornerRadius: CGFloat = 16, isSelected: Bool = false) -> some View {
        modifier(StudioCardModifier(cornerRadius: cornerRadius, isSelected: isSelected))
    }
}
