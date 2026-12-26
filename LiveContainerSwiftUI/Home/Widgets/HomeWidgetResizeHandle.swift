//
//  HomeWidgetResizeHandle.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The handle on a widget's bottom right corner in edit mode, as iOS 26.5's
/// SpringBoard draws it: a quarter circle of clear Liquid Glass hugging the
/// corner, with round ends. It stands in the cell's own layer, under the
/// same jiggle as the tile and its minus badge (every cell puts the badge
/// and this handle in an overlay the jiggle wraps), and it has no motion
/// of its own: no appearance transition, no press scale, no spring back --
/// those ran on their own clock and read as the glass shaking apart from
/// the tile. A finger on it only brightens it, at once, as the touch
/// feedback. Dragging it pulls the corner with the finger.
///
/// Its glass is drawn in a hosting view of its own, as SpringBoard's is, so
/// it tilts as one with the widget as it jiggles: SwiftUI draws the glass of
/// a tilted view as the upright box around it, which grows and shrinks.
struct HomeWidgetResizeHandle: View {
    /// The widget's size on screen and its corner radius.
    let size: CGSize
    let cornerRadius: Double
    /// Called as the handle moves, with where the finger is and where it
    /// first touched, on the Home Screen, and when it's let go.
    let onChange: (_ finger: CGPoint, _ start: CGPoint) -> Void
    let onEnd: () -> Void

    @GestureState private var isTouched = false
    @Environment(\.displayScale) private var displayScale
    @Environment(SystemAppearance.self) private var system: SystemAppearance?

    var body: some View {
        let metrics = HomeWidgetHandleMetrics(cornerRadius: cornerRadius, displayScale: displayScale)
        // Keep the handle's touch target hugging its corner. A fixed 15pt
        // outset makes the target nearly half of a small folder icon and
        // steals drags aimed at the folder itself, leaving it stuck.
        let shortestSide = min(size.width, size.height)
        let hitOutset = min(HomeWidgetDesign.resizeHandleHitOutset,
                            max(shortestSide * 0.09, 4.0))

        HomeWidgetHandleGlassHost(metrics: metrics, isHighlighted: isTouched, isDark: system?.isDark ?? true)
            .frame(width: metrics.side, height: metrics.side)
            // A small folder's / icon's handle gets only a small corner
            // target; a wide one keeps the full square around the corner.
            // The old expanded target covered a large part of a 68pt folder
            // and stole the first drag aimed at the folder itself.
            .contentShape(HomeWidgetHandleHitShape(metrics: metrics,
                                                   isCompact: shortestSide <= 100,
                                                   hitOutset: hitOutset))
            .gesture(drag)
            .position(metrics.center(in: size))
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            // In and out with edit mode exactly as the badge
            // beside it stands, on the cell's jiggle alone:
            // no transition of its own, and no ambient
            // animation rides the touch highlight either.
            .transition(.identity)
            .animation(nil, value: isTouched)
            .accessibilityHidden(true)
    }

    /// A finger on the handle lights it up at once; moving it resizes the
    /// widget.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(HomeDesign.coordinateSpace))
            .updating($isTouched) { _, isTouched, _ in
                isTouched = true
            }
            .onChanged { value in
                if value.translation != .zero {
                    onChange(value.location, value.startLocation)
                }
            }
            .onEnded { _ in
                onEnd()
            }
    }

}

/// Where the handle goes and how big it is, as SpringBoard measures it from
/// its settings: its view is the square of the widget's corner radius
/// centered on that corner's rounding, grown on each side by half the line
/// width, rounded up to whole pixels.
struct HomeWidgetHandleMetrics {
    let cornerRadius: Double
    /// How far the view reaches past the corner's square on each side.
    let edge: Double

    init(cornerRadius: Double, displayScale: Double) {
        self.cornerRadius = cornerRadius
        let scale = max(displayScale, 1)
        edge = (HomeWidgetDesign.resizeHandleLineWidth / 2 * scale).rounded(.up) / scale
    }

    /// The side of the handle's view.
    var side: Double {
        cornerRadius + 2 * edge
    }

    /// The handle's center in a widget of `size`.
    func center(in size: CGSize) -> CGPoint {
        Self.center(in: size, cornerRadius: cornerRadius)
    }

    static func center(in size: CGSize, cornerRadius: Double) -> CGPoint {
        CGPoint(x: size.width - cornerRadius / 2, y: size.height - cornerRadius / 2)
    }
}

/// Touch target of the resize handle. On small icons/folders only the very
/// corner answers the resize gesture, leaving the rest of the icon free for
/// dragging the folder.
private struct HomeWidgetHandleHitShape: Shape {
    let metrics: HomeWidgetHandleMetrics
    let isCompact: Bool
    let hitOutset: Double

    func path(in rect: CGRect) -> Path {
        if isCompact {
            let side = min(rect.width, rect.height)
            let cornerSide = min(20.0, side)
            let corner = CGRect(x: rect.maxX - cornerSide, y: rect.maxY - cornerSide,
                                width: cornerSide, height: cornerSide)
            return Path(corner)
        }
        return Path(rect.insetBy(dx: metrics.edge - hitOutset, dy: metrics.edge - hitOutset))
    }
}

/// The handle's glass in a hosting view of its own, which the handle tilts
/// and scales as a whole.
private struct HomeWidgetHandleGlassHost: UIViewControllerRepresentable {
    let metrics: HomeWidgetHandleMetrics
    let isHighlighted: Bool
    let isDark: Bool

    /// The inputs the hosted glass actually reads. SwiftUI
    /// calls update on every parent pass; rebuilding the root
    /// view each time re-made the glass under the jiggle.
    struct Inputs: Equatable {
        var edge: Double
        var isHighlighted: Bool
        var isDark: Bool
    }

    final class Coordinator {
        var lastInputs: Inputs?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private var inputs: Inputs {
        Inputs(edge: metrics.edge, isHighlighted: isHighlighted, isDark: isDark)
    }

    func makeUIViewController(context: Context) -> HomeWidgetHandleGlassController {
        let controller = HomeWidgetHandleGlassController(rootView: glass)
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        controller.sizingOptions = []
        controller.safeAreaRegions = []
        context.coordinator.lastInputs = inputs
        return controller
    }

    func updateUIViewController(_ controller: HomeWidgetHandleGlassController,
                                context: Context) {
        guard context.coordinator.lastInputs != inputs else { return }
        context.coordinator.lastInputs = inputs
        controller.rootView = glass
        // The new root view may re-make the glass layer; the
        // layout pass that follows re-tunes it (below), in
        // the same turn, never on a later clock.
        controller.view.setNeedsLayout()
    }

    private var glass: HomeWidgetHandleGlass {
        HomeWidgetHandleGlass(shape: HomeWidgetHandleShape(edge: metrics.edge), isHighlighted: isHighlighted, isDark: isDark)
    }
}

/// Hosts the handle's glass and keeps it SpringBoard's small
/// handle glass, as it stood before 3ca3d4a ("System glass
/// arc", 2026-12-26) deleted the tuning and left SwiftUI's
/// button-size clear glass in its place. Button glass bends
/// what is behind it like a lens, about four times the small
/// size's refraction, with a larger shadow; the glass is a
/// backdrop filter the system re-solves in screen space as
/// the cell's jiggle tilts it, so at button size the arc's
/// highlight and shadow swam against the tile and read as
/// the glass shaking on its own, however the cell's layers
/// were ordered -- which is why removing the appearance
/// transition (9bca16c) never cured it. The small size is
/// made for handles and badges and moves with the tile.
/// Tuning is applied in layout only: the old code also
/// re-applied it from a dispatched block after every SwiftUI
/// update, and the jiggle updates every frame.
private final class HomeWidgetHandleGlassController: UIHostingController<HomeWidgetHandleGlass> {
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        HomeWidgetHandleGlassTuning.apply(to: view.layer)
    }
}

/// The settings of SpringBoard's resize handle glass that differ from
/// SwiftUI's clear glass, as iOS 26.5 sets them on the glass filter: the
/// refraction and shadow of its small size, a quarter of a button's, and the
/// flatter face of its "homescreenResizeHandle" kind.
private enum HomeWidgetHandleGlassTuning {
    static let filterName = "glassBackground"
    static let settings: [String: Double] = [
        "inputInnerRefractionAmount": -8,
        "inputInnerRefractionHeight": 2.88,
        "inputOuterRefractionAmount": 1.6,
        "inputOuterRefractionHeight": 1,
        "inputShadowAmount": 5,
        "inputShadowHeight": 3.2,
        "inputFaceColorMatrixBlack": 0.15,
        "inputFaceColorMatrixWhite": 0.96,
        "inputClamp": 1,
    ]

    /// Sets the settings on every glass filter in `layer`'s tree, leaving
    /// it alone where there's none, as before iOS 26. Only a value that
    /// differs is written, so a layout pass under the jiggle that finds
    /// the glass already tuned touches nothing.
    static func apply(to layer: CALayer) {
        if layer.filters?.contains(where: { ($0 as AnyObject).value(forKey: "name") as? String == filterName }) == true {
            for (key, value) in settings where (layer.value(forKeyPath: "filters.\(filterName).\(key)") as? Double) != value {
                layer.setValue(value, forKeyPath: "filters.\(filterName).\(key)")
            }
        }
        for sublayer in layer.sublayers ?? [] {
            apply(to: sublayer)
        }
    }
}

/// The handle's glass: iOS 26's clear Liquid Glass in the handle's shape,
/// in the Home Screen's appearance, brightened while touched as SpringBoard
/// lights it -- at once, with no animation of its own, so the glass never
/// moves on a clock apart from the cell's jiggle -- or before iOS 26, a
/// light gray curve with a glossy edge.
private struct HomeWidgetHandleGlass: View {
    let shape: HomeWidgetHandleShape
    let isHighlighted: Bool
    let isDark: Bool

    var body: some View {
        glass
            .brightness(isHighlighted ? HomeWidgetDesign.resizeHandleHighlightBrightness : 0)
            .saturation(isHighlighted && isDark ? HomeWidgetDesign.resizeHandleHighlightSaturation : 1)
            .environment(\.colorScheme, isDark ? .dark : .light)
    }

    @ViewBuilder
    private var glass: some View {
        if #available(iOS 26.0, *), SharedModel.isLiquidGlassEnabled {
            Color.clear
                .glassEffect(.clear, in: shape)
        } else {
            shape
                .fill(LinearGradient(colors: [Color(white: 0.84), Color(white: 0.5)], startPoint: .top, endPoint: .bottom))
                .overlay {
                    shape.stroke(.white.opacity(0.8), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
        }
    }
}

/// The handle's outline, as SpringBoard draws it: a quarter circle of 18
/// points' radius around the widget's corner, its middle line 1 point inside
/// the widget's edges, stroked 13 points thick with round ends. `rect` is
/// the handle's view, which reaches `edge` past the corner on each side.
struct HomeWidgetHandleShape: Shape {
    let edge: Double

    func path(in rect: CGRect) -> Path {
        let inset = HomeWidgetDesign.resizeHandleArcRadius + HomeWidgetDesign.resizeHandleInset
        var arc = Path()
        arc.addArc(
            center: CGPoint(x: rect.maxX - edge - inset, y: rect.maxY - edge - inset),
            radius: HomeWidgetDesign.resizeHandleArcRadius,
            startAngle: .zero,
            endAngle: .degrees(90),
            clockwise: false
        )
        return arc.strokedPath(StrokeStyle(lineWidth: HomeWidgetDesign.resizeHandleLineWidth, lineCap: .round))
    }
}
