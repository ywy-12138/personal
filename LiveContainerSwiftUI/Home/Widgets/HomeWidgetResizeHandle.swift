//
//  HomeWidgetResizeHandle.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The handle on a widget's bottom right corner in edit mode, as iOS 26.5's
/// SpringBoard draws it: a quarter circle of clear Liquid Glass hugging the
/// corner, with round ends. It grows out of the corner when edit mode starts
/// and shrinks back into it when edit mode ends. While a finger is on it, it
/// is a little bigger and brighter, and it springs back when let go.
/// Dragging it pulls the corner with the finger.
///
/// Drawn directly in the tile's own tree, so it tilts as one
/// with the widget as it jiggles, like the minus badge.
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

        HomeWidgetHandleGlass(shape: HomeWidgetHandleShape(edge: metrics.edge), isHighlighted: isTouched, isDark: system?.isDark ?? true)
            .frame(width: metrics.side, height: metrics.side)
            .scaleEffect(isTouched ? HomeWidgetDesign.resizeHandlePressedScale : 1)
            .animation(isTouched ? HomeWidgetDesign.resizeHandlePress : HomeWidgetDesign.resizeHandleRelease, value: isTouched)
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

/// The handle's glass: iOS 26's clear Liquid Glass in the handle's shape,
/// in the Home Screen's appearance, brightened while touched as SpringBoard
/// lights it, or before iOS 26, a light gray curve with a glossy edge.
private struct HomeWidgetHandleGlass: View {
    let shape: HomeWidgetHandleShape
    let isHighlighted: Bool
    let isDark: Bool

    var body: some View {
        glass
            .brightness(isHighlighted ? HomeWidgetDesign.resizeHandleHighlightBrightness : 0)
            .saturation(isHighlighted && isDark ? HomeWidgetDesign.resizeHandleHighlightSaturation : 1)
            .animation(isHighlighted ? HomeWidgetDesign.resizeHandlePress : HomeWidgetDesign.resizeHandleRelease, value: isHighlighted)
            .environment(\.colorScheme, isDark ? .dark : .light)
    }

    @ViewBuilder
    private var glass: some View {
        if #available(iOS 26.0, *), SharedModel.isLiquidGlassEnabled {
            // UIKit's clear glass, masked to the arc, in the
            // tile's own tree: a real view tilts as one with
            // the folder or widget as it jiggles, like the
            // minus badge. SwiftUI's glassEffect is drawn in
            // screen space and stays upright against the
            // tile's wobble, so the handle jiggled on its own.
            HomeWidgetHandleGlassView(edge: shape.edge, isHighlighted: isHighlighted)
                .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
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

/// The handle's arc in UIKit's clear Liquid Glass: a visual
/// effect view masked to the arc's stroked outline, with the
/// same white edge the SwiftUI drawing had. As a real view in
/// the tile's tree it takes the tile's jiggle transform whole,
/// so it follows the folder or widget instead of standing
/// upright against it.
@available(iOS 26.0, *)
private struct HomeWidgetHandleGlassView: UIViewRepresentable {
    let edge: Double
    let isHighlighted: Bool

    func makeUIView(context: Context) -> UIView {
        // The mask stands on the container, not on the glass
        // view itself: a mask on the effect view does not
        // clip its backdrop, and the whole square of glass
        // showed. Clipped by its ancestor, the backdrop is
        // cut to the arc with everything else. The container
        // is a real view in the tile's tree, so the handle
        // still tilts as one with the folder or widget as
        // it jiggles, like the minus badge -- SpringBoard's
        // handle is part of the icon, and so is this.
        let container = UIView()
        container.isUserInteractionEnabled = false
        let effect = UIGlassEffect(style: .clear)
        effect.isInteractive = true
        let glass = UIVisualEffectView(effect: effect)
        glass.isUserInteractionEnabled = false
        glass.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(glass)
        let mask = CAShapeLayer()
        mask.fillColor = UIColor.clear.cgColor
        mask.strokeColor = UIColor.black.cgColor
        mask.lineWidth = HomeWidgetDesign.resizeHandleLineWidth
        mask.lineCap = .round
        container.layer.mask = mask
        let edgeLayer = CAShapeLayer()
        edgeLayer.fillColor = UIColor.clear.cgColor
        edgeLayer.strokeColor = UIColor.white.withAlphaComponent(0.55).cgColor
        edgeLayer.lineWidth = 1
        edgeLayer.lineCap = .round
        container.layer.addSublayer(edgeLayer)
        context.coordinator.mask = mask
        context.coordinator.edgeLayer = edgeLayer
        context.coordinator.glass = glass
        return container
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.glass?.frame = view.bounds
        let inset = HomeWidgetDesign.resizeHandleArcRadius + HomeWidgetDesign.resizeHandleInset
        let center = CGPoint(x: view.bounds.maxX - edge - inset,
                             y: view.bounds.maxY - edge - inset)
        let arc = UIBezierPath(arcCenter: center,
                               radius: HomeWidgetDesign.resizeHandleArcRadius,
                               startAngle: 0,
                               endAngle: .pi / 2,
                               clockwise: true)
        context.coordinator.mask?.path = arc.cgPath
        context.coordinator.edgeLayer?.path = arc.cgPath
        if let effect = context.coordinator.glass?.effect as? UIGlassEffect {
            effect.tintColor = isHighlighted ? UIColor.white.withAlphaComponent(0.25) : nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var mask: CAShapeLayer?
        var edgeLayer: CAShapeLayer?
        var glass: UIVisualEffectView?
    }
}
