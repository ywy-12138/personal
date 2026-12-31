//
//  HomeSourcesIcon.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The Sources icon with its name under it: the same frame as Settings', so
/// the pair sits alike in the dock and on a page.
struct HomeSourcesIcon: View {
    /// Where things go on this screen, for the icon's size.
    let metrics: HomeMetrics
    /// Whether the name shows under the icon. Icons in the dock have none.
    let showsLabel: Bool
    /// Marks the icon as the place Sources zooms out of.
    let zoomSource: HomeZoomSource

    /// Newer versions waiting in the sources, shown as the red count
    /// badge. Nil until the monitor stands: creating it here, in the
    /// first frame's view construction, used to pull the whole source
    /// catalogue's decode into that frame, around the root view's
    /// 600ms deferral -- the icon only ever reads the badge, so it
    /// adopts the monitor once the deferral has made it (below) and
    /// shows no badge until then, exactly as it showed none while
    /// the first check was still running.
    @State private var updateMonitor = NCSourceUpdateMonitor.sharedIfCreated

    private var badgeCount: Int { updateMonitor?.badgeCount ?? 0 }

    var body: some View {
        VStack(spacing: HomeDesign.labelSpacing) {
            HomeSourcesArtwork(size: metrics.iconSize, cornerRadius: metrics.iconCornerRadius)
                .homeIconStyleTreatment(cornerRadius: metrics.iconCornerRadius)
                // Clipped here as well as inside the artwork: the zoom's
                // snapshot takes the modifier's own shape.
                .clipShape(.rect(cornerRadius: metrics.iconCornerRadius))
                .modifier(HomeIconPointerLift(cornerRadius: metrics.iconCornerRadius))
                .modifier(zoomSource)
                // Keep the badge OUTSIDE matchedTransitionSource: that source
                // clips its content to the icon's bounds, which cut the badge
                // at the top-right corner. It shrinks/fades with the zoom in
                // its own overlay instead.
                .overlay(alignment: .topTrailing) {
                    if badgeCount > 0 {
                        // A UIKit badge registered by screen id, so the
                        // cover transition drives its alpha and scale
                        // in its alongside block -- the finger's own
                        // progress, reversed whole on a spring-back --
                        // instead of a spring of our own beside the zoom.
                        HomeIconBadgeView(text: badgeCount > 99 ? "99+" : "\(badgeCount)",
                                          iconSize: metrics.iconSize,
                                          screenID: HomeItem.sources.id)
                            .transition(.scale(scale: 0.45).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.36, dampingFraction: 0.7),
                           value: badgeCount)
                .task {
                    // Adopt the monitor without creating it ahead of
                    // the root view's deferral: where it already
                    // stands (a later appearance, the page visited
                    // meanwhile) the check is the fingerprint-guarded
                    // refresh the old onAppear made; where it does
                    // not, wait the same 600ms the root view waits,
                    // then stand it up here if the root view's own
                    // task was cancelled with its scene. Off, the
                    // monitor is never created from the icon.
                    if let standing = NCSourceUpdateMonitor.sharedIfCreated {
                        updateMonitor = standing
                        standing.refresh()
                        return
                    }
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    guard !Task.isCancelled, NCSourceStore.isBuiltInEnabled else {
                        return
                    }
                    if let standing = NCSourceUpdateMonitor.sharedIfCreated {
                        // The root view's deferral landed first and
                        // its check already ran; adopt, don't repeat.
                        updateMonitor = standing
                        return
                    }
                    let monitor = NCSourceUpdateMonitor.shared
                    updateMonitor = monitor
                    monitor.refresh()
                }
            if showsLabel {
                HomeIconLabel(title: "nc.sources.title".loc)
            }
        }
    }
}

/// The iOS-style red update count on the Sources icon's top-trailing corner.
struct HomeSourcesCountBadge: View {
    let count: Int
    let iconSize: Double

    /// iOS Home Screen notification badge: about 38% of the icon's width,
    /// at least 22pt across, bold digits inside.
    static func diameter(iconSize: Double) -> Double { max(iconSize * 0.38, 22) }

    /// The badge's laid-out size, so the long-press preview shape can include
    /// the whole badge instead of clipping half of it at the icon's corner.
    static func badgeSize(count: Int, iconSize: Double) -> CGSize {
        let d = diameter(iconSize: iconSize)
        guard count > 9 else { return CGSize(width: d, height: d) }
        let chars = count > 99 ? 3.0 : 2.0
        let width = max(d, chars * d * 0.60 + d * 0.44)
        return CGSize(width: width, height: d)
    }

    private var diameter: Double { Self.diameter(iconSize: iconSize) }

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: diameter * 0.60, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, count > 9 ? diameter * 0.22 : 0)
            .frame(minWidth: diameter, minHeight: diameter)
            .background(Color(red: 1.0, green: 0.23, blue: 0.19), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.18), radius: 1.2, y: 0.6)
            .offset(x: HomeSourcesCountBadge.outset(iconSize: iconSize),
                    y: -HomeSourcesCountBadge.outset(iconSize: iconSize))
            .accessibilityLabel("lc.sources.segment.updatesWithCount".localizeWithFormat(Int64(count)))
    }

    /// Outset matching the edit-mode minus badge's top-left placement,
    /// mirrored to the top-trailing corner. The badge center sits the same
    /// inset inside the icon corner, so its top/right overhang matches the
    /// 22pt minus circle.
    static func outset(iconSize: Double) -> Double {
        diameter(iconSize: iconSize) / 2 - HomeDesign.minusBadgeInset
    }
}

/// The iOS 27 App Store (Sources) icon, bundled as real artwork in light and
/// dark variants so it is present immediately and switches appearance with
/// zero cache delay.
struct HomeSourcesArtwork: View {
    /// The icon's width and height.
    let size: Double
    /// The icon's corner radius.
    let cornerRadius: Double

    @Environment(\.prefersDarkAppIcons) private var isDark

    var body: some View {
        Image(uiImage: Self.image(isDark: isDark))
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: cornerRadius))
            .accessibilityHidden(true)
    }

    /// The bundled iOS 27 App Store tile for the requested appearance,
    /// looked up once, as the Settings tile is.
    static func image(isDark: Bool) -> UIImage {
        isDark ? darkImage : lightImage
    }

    private static let lightImage = UIImage(named: "SystemAppStore27Light") ?? UIImage()
    private static let darkImage = UIImage(named: "SystemAppStore27Dark") ?? UIImage()
}

/// The red badge as a UIKit view, registered by the screen id
/// its icon zooms into, so the cover transition can write its
/// alpha and transform inside the coordinator's alongside
/// block: the badge shrinks and fades on the zoom's own
/// duration, curve and finger progress, and a spring-back
/// reverses it whole, where a SwiftUI spring beside the zoom
/// travelled on its own clock and never followed the finger.
/// Sources and AddOn pages share the one badge.
struct HomeIconBadgeView: UIViewRepresentable {
    let text: String
    let iconSize: Double
    let screenID: String

    func makeUIView(context: Context) -> HomeIconBadgeUIKitView {
        let view = HomeIconBadgeUIKitView()
        view.configure(text: text, iconSize: iconSize)
        HomeIconBadgeRegistry.register(view, screenID: screenID)
        return view
    }

    func updateUIView(_ view: HomeIconBadgeUIKitView, context: Context) {
        view.configure(text: text, iconSize: iconSize)
    }

    static func dismantleUIView(_ view: HomeIconBadgeUIKitView, coordinator: ()) {
        MainActor.assumeIsolated { HomeIconBadgeRegistry.unregister(view) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: HomeIconBadgeUIKitView,
                      context: Context) -> CGSize? {
        uiView.badgeSize
    }
}

final class HomeIconBadgeUIKitView: UIView {
    private let label = UILabel()
    private(set) var badgeSize: CGSize = .zero
    private var iconSize: Double = 0
    private var text: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = UIColor(red: 1.0, green: 0.23, blue: 0.19, alpha: 1)
        layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        layer.borderWidth = 0.5
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 1.2
        layer.shadowOffset = CGSize(width: 0, height: 0.6)
        label.textColor = .white
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(text: String, iconSize: Double) {
        // `updateUIView` runs on every redraw of the icon around the
        // badge; the same text at the same size needs no new font, no
        // text measure and no layout pass.
        guard text != self.text || iconSize != self.iconSize else { return }
        self.text = text
        self.iconSize = iconSize
        let diameter = HomeSourcesCountBadge.diameter(iconSize: iconSize)
        label.text = text
        label.font = .systemFont(ofSize: diameter * 0.60, weight: .bold)
        let textWidth = (text as NSString).size(withAttributes: [.font: label.font!]).width
        badgeSize = CGSize(width: max(diameter, textWidth + diameter * 0.44),
                           height: diameter)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Anchor at the top-trailing corner the badge hangs
        // from, offset out of the icon as the SwiftUI badge
        // stood, so the alongside scale shrinks it into that
        // corner instead of toward its own centre.
        let outset = HomeSourcesCountBadge.outset(iconSize: iconSize)
        layer.anchorPoint = CGPoint(x: 1, y: 0)
        layer.position = CGPoint(x: bounds.width + outset, y: -outset)
        layer.cornerRadius = bounds.height / 2
        label.frame = bounds
    }
}

/// Every standing icon badge by the screen id its icon zooms
/// into -- the page icon and the dock icon alike -- so one
/// cover transition drives them all in its alongside block.
@MainActor
enum HomeIconBadgeRegistry {
    private final class WeakView {
        weak var view: HomeIconBadgeUIKitView?
        init(_ view: HomeIconBadgeUIKitView) { self.view = view }
    }

    private static var views: [String: [WeakView]] = [:]
    private static var screenIDs: [ObjectIdentifier: String] = [:]
    /// The coordinator already driving a screen's badges, so a
    /// spring-back's reappearance on that same coordinator does
    /// not register a second alongside animation against the
    /// reversal the system is already flying.
    private static var drivingCoordinator: [String: AnyObject] = [:]

    static func register(_ view: HomeIconBadgeUIKitView, screenID: String) {
        views[screenID, default: []].append(WeakView(view))
        screenIDs[ObjectIdentifier(view)] = screenID
    }

    static func unregister(_ view: HomeIconBadgeUIKitView) {
        guard let screenID = screenIDs.removeValue(forKey: ObjectIdentifier(view)) else { return }
        views[screenID]?.removeAll { $0.view === view || $0.view == nil }
    }

    /// A cover opening or going home: its icon's badges shrink
    /// and fade, or stand back up, on the transition itself.
    static func drive(screenID: String, opening: Bool,
                      coordinator: UIViewControllerTransitionCoordinator?) {
        let badges = (views[screenID] ?? []).compactMap(\.view)
        guard !badges.isEmpty else { return }
        if let coordinator, let driving = drivingCoordinator[screenID],
           driving === coordinator as AnyObject {
            return
        }
        let apply = {
            for badge in badges {
                badge.alpha = opening ? 0 : 1
                badge.transform = opening
                    ? CGAffineTransform(scaleX: 0.25, y: 0.25) : .identity
            }
        }
        guard let coordinator, coordinator.isAnimated else {
            drivingCoordinator[screenID] = nil
            apply()
            return
        }
        drivingCoordinator[screenID] = coordinator as AnyObject
        let registered = coordinator.animate(alongsideTransition: { _ in
            apply()
        }) { context in
            MainActor.assumeIsolated { drivingCoordinator[screenID] = nil }
            guard context.isCancelled else { return }
            // The system reversed the alongside animation with
            // the transition; the badges already stand where
            // they started.
        }
        if !registered {
            drivingCoordinator[screenID] = nil
            apply()
        }
    }
}
