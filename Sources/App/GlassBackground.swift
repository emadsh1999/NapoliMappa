import SwiftUI

/// Which Liquid Glass variant a floating surface asks for. `.clear` is only
/// used where the content behind the glass is already dark or highly legible.
enum GlassSurfaceKind {
    case regular
    case clear
}

#if DEBUG
/// Debug-only environment switches, evaluated once per process.
private enum GlassDemoFlags {
    static let reduceTransparency = ProcessInfo.processInfo.environment["DEMO_REDUCE_TRANSPARENCY"] == "1"
    static let forceFallback = ProcessInfo.processInfo.environment["DEMO_GLASS_FALLBACK"] == "1"
}
#else
private enum GlassDemoFlags {
    static let reduceTransparency = false
    static let forceFallback = false
}
#endif

/// Preview/test hook that forces the pre-iOS-26 material path even on a newer
/// simulator, so both code paths can be inspected side by side.
private struct GlassFallbackKey: EnvironmentKey {
    static let defaultValue = false
}

/// Preview hook standing in for the system Reduce Transparency setting, which
/// is read-only from SwiftUI. The real setting is read from
/// `accessibilityReduceTransparency`; either one turns glass opaque.
private struct GlassReduceTransparencyPreviewKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var glassFallbackForced: Bool {
        get { self[GlassFallbackKey.self] }
        set { self[GlassFallbackKey.self] = newValue }
    }

    var glassReduceTransparencyForced: Bool {
        get { self[GlassReduceTransparencyPreviewKey.self] }
        set { self[GlassReduceTransparencyPreviewKey.self] = newValue }
    }
}

/// The single place that draws a custom floating surface:
/// - iOS 26 and later: Liquid Glass through `glassEffect(_:in:)`.
/// - iOS 17–25: `.ultraThinMaterial` in the same shape, with the same outline.
/// - Reduce Transparency: an opaque system fill instead of any translucency.
/// - Increase Contrast: a stronger outline on every path.
struct GlassBackground<S: InsettableShape>: ViewModifier {
    let shape: S
    var kind: GlassSurfaceKind = .regular
    var interactive = false

    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.glassReduceTransparencyForced) private var previewReduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.glassFallbackForced) private var forceFallback

    private var reduceTransparency: Bool {
        systemReduceTransparency || previewReduceTransparency || Self.demoReduceTransparency
    }

    /// Debug-harness switches (same family as `DEMO_*` in `AppModel`) so the
    /// Reduce Transparency and pre-iOS-26 fallback paths can be screenshotted
    /// on a simulator whose Settings app does not expose them. Read once at
    /// launch and compiled out of release builds.
    private static var demoReduceTransparency: Bool {
        GlassDemoFlags.reduceTransparency
    }

    private static var demoForceFallback: Bool {
        GlassDemoFlags.forceFallback
    }

    private var outlineColor: Color {
        if reduceTransparency {
            return .primary.opacity(contrast == .increased ? 0.5 : 0.15)
        }
        return .primary.opacity(contrast == .increased ? 0.45 : 0.12)
    }

    private var outlineWidth: CGFloat {
        contrast == .increased ? 1.5 : 1
    }

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(.systemBackground), in: shape)
                .overlay(shape.strokeBorder(outlineColor, lineWidth: outlineWidth))
        } else if #available(iOS 26.0, *), !forceFallback, !Self.demoForceFallback {
            content
                .glassEffect(glass, in: shape)
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(outlineColor, lineWidth: outlineWidth)
                    }
                }
        } else {
            content
                .background {
                    shape
                        .fill(.ultraThinMaterial)
                        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
                }
                .overlay(shape.strokeBorder(outlineColor, lineWidth: outlineWidth))
        }
    }

    @available(iOS 26.0, *)
    private var glass: Glass {
        var glass: Glass = kind == .clear ? .clear : .regular
        if interactive {
            glass = glass.interactive(true)
        }
        return glass
    }
}

extension View {
    /// Applies the shared floating-surface treatment. This is the only entry
    /// point custom surfaces use; native sheets and toolbars keep their own
    /// system chrome.
    func glassBackground<S: InsettableShape>(
        _ shape: S,
        kind: GlassSurfaceKind = .regular,
        interactive: Bool = false
    ) -> some View {
        modifier(GlassBackground(shape: shape, kind: kind, interactive: interactive))
    }

    /// Lets Liquid Glass morph a surface that changes identity in place (for
    /// example the 2D/3D toggle) when its state changes inside an animation.
    @ViewBuilder
    func glassSurfaceID(_ id: some Hashable & Sendable, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, *) {
            glassEffectID(id, in: namespace)
        } else {
            self
        }
    }

    /// A round `.glass` button on iOS 26+. Pass `enabled: false` on a surface
    /// that is already glass so glass is never layered on glass. Before iOS 26
    /// the caller's `.plain` button style is used unchanged.
    @ViewBuilder
    func glassCircleButtonStyle(enabled: Bool = true) -> some View {
        if #available(iOS 26.0, *), enabled {
            self.buttonStyle(.glass).buttonBorderShape(.circle)
        } else {
            self.buttonStyle(.plain)
        }
    }

    /// A prominent `.glassProminent` action on iOS 26+. Pass `enabled: false`
    /// on a surface that is already glass, or before iOS 26, to keep the
    /// existing `.borderedProminent` look.
    @ViewBuilder
    func glassProminentButtonStyle(enabled: Bool = true) -> some View {
        if #available(iOS 26.0, *), enabled {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
    }
}

/// Sizing for a round `.glass` button. The glass style adds its own padding
/// around the label, so the glyph frame shrinks on iOS 26 while the outer
/// 44 pt minimum tap target is preserved by the caller.
enum GlassButtonMetrics {
    static var circleIconSize: CGFloat {
        if #available(iOS 26.0, *) { return 24 } else { return 44 }
    }
}

/// Groups nearby Liquid Glass surfaces so they sample the background together
/// and can morph. On earlier systems it is a transparent passthrough.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat?
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
    }
}

// MARK: - Previews

private struct GlassPreviewBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [.teal, .blue, .purple, .orange],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(.yellow.opacity(0.7))
                .frame(width: 180, height: 180)
                .offset(x: -70, y: -120)
            Circle()
                .fill(.pink.opacity(0.6))
                .frame(width: 220, height: 220)
                .offset(x: 90, y: 140)
        }
        .ignoresSafeArea()
    }
}

private struct GlassPreviewSample: View {
    @Namespace private var namespace
    @State private var is3D = false

    var body: some View {
        ZStack {
            GlassPreviewBackdrop()

            GlassGroup(spacing: 10) {
                VStack(spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "bookmark.fill")
                            .frame(width: 44, height: 44)
                            .glassBackground(Circle(), interactive: true)
                            .glassSurfaceID("saved", in: namespace)
                        Text(is3D ? "3D" : "2D")
                            .font(.caption.weight(.bold))
                            .frame(width: 44, height: 44)
                            .glassBackground(Circle(), interactive: true)
                            .glassSurfaceID("mode", in: namespace)
                        Image(systemName: "location.fill")
                            .frame(width: 44, height: 44)
                            .glassBackground(Circle(), interactive: true)
                            .glassSurfaceID("location", in: namespace)
                    }

                    Button {
                        withAnimation(.snappy) { is3D.toggle() }
                    } label: {
                        Label("Toggle 2D/3D", systemImage: "map")
                    }
                    .glassProminentButtonStyle()

                    Button {
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .frame(width: 44, height: 44)
                    }
                    .glassCircleButtonStyle()

                    Text("Glass on Reduce Transparency is an opaque fill")
                        .font(.caption)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .glassBackground(Capsule())
                }
            }
        }
    }
}

#Preview("Glass surfaces – light") {
    GlassPreviewSample()
        .preferredColorScheme(.light)
}

#Preview("Glass surfaces – dark") {
    GlassPreviewSample()
        .preferredColorScheme(.dark)
}

#Preview("Glass surfaces – large text") {
    GlassPreviewSample()
        .dynamicTypeSize(.accessibility2)
}

#Preview("Glass surfaces – Reduce Transparency") {
    GlassPreviewSample()
        .environment(\.glassReduceTransparencyForced, true)
}

#Preview("Glass surfaces – iOS 17 material fallback") {
    GlassPreviewSample()
        .environment(\.glassFallbackForced, true)
}
