//
//  HomeDockContextMenu.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The dock menu's diagnostics, gathered in this one place so
/// they can be taken out in one place: every line this file
/// writes goes through here, under the one `[LCDockMenu]`
/// prefix, into the same Documents/LCNav.log the rest of the
/// Home Screen's diagnostics use. To silence them, turn
/// `isEnabled` off; to remove them once the dock's lift is
/// settled on device, delete this enum and its call sites in
/// this file -- nothing outside this file logs for the dock
/// menu, and nothing else reads these lines.
private enum HomeDockMenuLog {
    /// The single switch for every `[LCDockMenu]` line.
    static let isEnabled = true

    static func log(_ message: String) {
        guard isEnabled else { return }
        LCNavLog("[LCDockMenu] %@", message)
    }
}

/// A dock icon's long-press interaction, in UIKit's own terms, as
/// SpringBoard's dock has it: one `UIContextMenuInteraction` on the
/// icon's own view and a menu anchored to that icon's slot. The
/// preview the system lifts is the icon itself, raised and grown
/// by the system exactly as a page icon's SwiftUI `contextMenu`
/// preview is, with the icon in the slot hidden under it while it
/// stands and handed back as the dismissal lands.
///
/// Why the dock does not share the page icons' SwiftUI
/// `contextMenu`: with every icon on the screen -- pages and dock
/// alike -- carrying the same SwiftUI menu, a dock press could be
/// answered with another icon's menu (an app in the dock opening
/// Settings' or Sources' menu). Here the identity is the
/// mechanism, not a hint:
///
/// - HomeDock gives every dock icon a namespaced identity
///   (`dock:` / `dock-recent:` plus the item's id), distinct from
///   the same item's page or folder cell and from every other dock
///   icon, so SwiftUI never reuses one icon's view -- or its
///   interaction -- for another.
/// - Each icon's anchor view owns its own interaction and its own
///   coordinator; nothing is shared between icons.
/// - The configuration carries that same identity as its
///   `identifier`, and the menu is built from a snapshot of the
///   item taken when the configuration is asked for, so a later
///   reconfiguration of the slot cannot change a menu already on
///   its way, and a preview or dismissal naming a different
///   identity is refused rather than answered with this icon's.
///
/// The preview the system is handed is the icon itself -- the
/// same HomeIconContent the slot draws, and the same content a
/// page icon's `contextMenu` preview is taken from -- targeted at
/// the slot's center with an identity transform and cut to the
/// page icons' own preview shape, so the system's own lift and
/// growth are the page icons' lift and growth. The slot's icon
/// hides the moment that preview lifts and returns when the
/// dismissal animation lands it back on the slot, as the system
/// hides and hands back a page icon under its platter; without
/// the hiding, the grown preview would stand over a second,
/// ungrown icon in the glass. (Handing the system a clear view
/// cut to the icon's shape instead lifted only that shape's
/// shadow -- a ghost rising and growing over an icon that never
/// moved -- which is why the preview carries the icon now.)
///
/// The menu's actions mirror HomeIconMenu's, calling the same model
/// methods, so a dock icon offers exactly what a page icon does.
/// The page icons' SwiftUI menu is untouched.
///
/// The anchor view is the slot's hit view, as a page icon's
/// modifiers own its presses: the context menu, the drag out of
/// that menu (the same item provider the page icons' `onDrag`
/// hands over, on the same view as the menu so UIKit coordinates
/// the two instead of letting them compete), the tap that opens
/// the icon, and edit mode's pick-up drag, forwarded to the cell's
/// own handlers. Nothing is left on the button underneath to take
/// a press first.
struct HomeDockMenuAnchor: UIViewRepresentable {
    /// This icon's identity, namespaced to the dock by HomeDock:
    /// `dock:<item id>`, or `dock-recent:<item id>` among the iPad
    /// dock's recent apps. It is the configuration's identifier.
    let identity: String
    let item: HomeItem
    let app: LCAppModel?
    let metrics: HomeMetrics
    let darkModeIcon: Bool
    let isRecent: Bool
    /// Whether this cell's icon is hidden under its lifted
    /// preview. The coordinator sets it as the preview lifts
    /// and clears it as the dismissal lands, on this cell's
    /// state alone, so no other icon -- the same item's page
    /// cell included -- ever hides or returns with this menu.
    let previewLifted: Binding<Bool>
    /// A tap on the slot, as the cell's button would have taken it.
    let onTap: @MainActor () -> Void
    /// Edit mode's pick-up drag, in the Home Screen's coordinate
    /// space: the finger now, and where it started.
    let onEditDragChanged: @MainActor (CGPoint, CGPoint) -> Void
    /// That drag let go.
    let onEditDragEnded: @MainActor () -> Void
    /// The item a drag out of the menu carries, the page icons' own.
    let dragProvider: @MainActor () -> NSItemProvider

    @Environment(HomeScreenModel.self) private var model

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isAccessibilityElement = false
        view.coordinator = context.coordinator
        // Both interactions on the slot's own hit view, so a long
        // press is the menu's and a drag out of the menu is the
        // drag's, coordinated by UIKit on the one view.
        view.addInteraction(UIContextMenuInteraction(delegate: context.coordinator))
        let drag = UIDragInteraction(delegate: context.coordinator)
        view.addInteraction(drag)
        view.dragInteraction = drag
        let pan = UIPanGestureRecognizer(
            target: view, action: #selector(AnchorView.editPanChanged(_:)))
        pan.delegate = view
        view.editPanGesture = pan
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        context.coordinator.configure(identity: identity, item: item, app: app,
                                      metrics: metrics, darkModeIcon: darkModeIcon,
                                      isRecent: isRecent, model: model,
                                      previewLifted: previewLifted, onTap: onTap,
                                      onEditDragChanged: onEditDragChanged,
                                      onEditDragEnded: onEditDragEnded,
                                      dragProvider: dragProvider)
        context.coordinator.anchorView = view
        // A recent app's icon is never picked up or moved, as its
        // page icon's drag is disabled the same way.
        view.dragInteraction?.isEnabled = !isRecent
        // The pressed darkening is cut to the icon's own corners,
        // never the slot's square ones.
        view.layer.cornerRadius = metrics.iconCornerRadius
        view.layer.cornerCurve = .continuous
        view.layer.masksToBounds = true
        view.clipsToBounds = true
    }

    /// The clear view filling the dock slot, over the icon it
    /// belongs to. It is the slot's hit view: a tap opens the
    /// icon, a long press is its menu's interaction, and edit
    /// mode's drag is its pan, each forwarded to the coordinator.
    /// The button under it draws the icon and keeps its
    /// accessibility; no press reaches it past this view.
    final class AnchorView: UIView, UIGestureRecognizerDelegate {
        weak var coordinator: Coordinator?
        weak var dragInteraction: UIDragInteraction?
        /// Edit mode's pick-up pan, the one recognizer this view
        /// gates in `gestureRecognizerShouldBegin` below.
        weak var editPanGesture: UIPanGestureRecognizer?

        /// Where the finger landed, in the window, and whether
        /// edit mode's drag has been handed a move from this
        /// touch, so letting go after it is never read as a tap.
        private var touchStart: CGPoint?
        private var editDragForwarded = false

        func setHighlighted(_ highlighted: Bool) {
            // HomeDockIconButtonStyle's darkening, by the same
            // amount, drawn over the icon and cut to its corners
            // by this view's own clipping.
            backgroundColor = highlighted ? UIColor.black.withAlphaComponent(0.3) : .clear
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesBegan(touches, with: event)
            guard let touch = touches.first else { return }
            touchStart = touch.location(in: nil)
            editDragForwarded = false
            setHighlighted(true)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesMoved(touches, with: event)
            guard let touch = touches.first, let touchStart else { return }
            if hypot(touch.location(in: nil).x - touchStart.x,
                     touch.location(in: nil).y - touchStart.y) > HomeDesign.tapSlop {
                setHighlighted(false)
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesEnded(touches, with: event)
            setHighlighted(false)
            defer {
                touchStart = nil
                editDragForwarded = false
            }
            // A press the menu or a drag took over is cancelled,
            // never ended here, so an ended touch that stayed
            // within a tap's slop and never became edit mode's
            // drag is the icon's tap.
            guard let touch = touches.first, let touchStart, !editDragForwarded else { return }
            let end = touch.location(in: nil)
            guard hypot(end.x - touchStart.x, end.y - touchStart.y) <= HomeDesign.tapSlop else {
                return
            }
            coordinator?.anchorTapped()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesCancelled(touches, with: event)
            setHighlighted(false)
            touchStart = nil
            editDragForwarded = false
        }

        /// Edit mode's pick-up pan may begin only where the cell's
        /// own drag would have: in edit mode, on an icon that can
        /// be moved. Outside edit mode the press is the menu's
        /// and the drag out of it, never this pan's.
        ///
        /// The gate names that pan alone. This is UIView's own
        /// method, not only the pan's delegate hook: UIKit asks
        /// the view under the touches about every recognizer
        /// about to begin on it or on an ancestor, whoever the
        /// recognizer's delegate is -- the context-menu and drag
        /// interactions' internal long-press recognizers on this
        /// very view included. Answering `canBeginEditPan` for
        /// all of them would veto the menu's recognizer everywhere
        /// outside edit mode. Every other recognizer keeps
        /// UIView's own answer.
        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === editPanGesture else {
                return super.gestureRecognizerShouldBegin(gestureRecognizer)
            }
            return coordinator?.canBeginEditPan ?? false
        }

        @objc func editPanChanged(_ pan: UIPanGestureRecognizer) {
            guard let coordinator else { return }
            switch pan.state {
            case .began, .changed:
                // The Home Screen fills its window ignoring the
                // safe area, so the window's coordinates are the
                // named space the cell's drag gesture measured
                // the finger in.
                let finger = pan.location(in: nil)
                let moved = pan.translation(in: nil)
                guard hypot(moved.x, moved.y) >= HomeDesign.tapSlop else { return }
                editDragForwarded = true
                setHighlighted(false)
                coordinator.onEditDragChanged?(
                    finger, CGPoint(x: finger.x - moved.x, y: finger.y - moved.y))
            case .ended, .cancelled, .failed:
                if editDragForwarded {
                    coordinator.onEditDragEnded?()
                }
                setHighlighted(false)
            default:
                break
            }
        }
    }

    /// One dock icon's menu state, and only that icon's. The page
    /// icons' menu is a SwiftUI view and so already on the main
    /// actor; this coordinator mirrors it in UIKit, calling the
    /// same main-actor model, and is the main actor's for the
    /// same reason.
    @MainActor
    final class Coordinator: NSObject, UIContextMenuInteractionDelegate, UIDragInteractionDelegate {
        weak var anchorView: AnchorView?
        private var identity = ""
        private var item: HomeItem = .blank("")
        private var app: LCAppModel?
        private var metrics: HomeMetrics?
        private var darkModeIcon = false
        private var isRecent = false
        private var model: HomeScreenModel?
        /// This cell's hidden-under-preview state, as the anchor
        /// was handed it; set only through `setPreviewLifted`.
        private var previewLifted: Binding<Bool>?
        /// Whether the preview is standing lifted over the slot
        /// and the slot's icon is hidden under it, so the icon
        /// is hidden once and handed back once, whatever order
        /// the system's callbacks arrive in.
        private var previewIsLifted = false
        private(set) var onTap: (@MainActor () -> Void)?
        private(set) var onEditDragChanged: (@MainActor (CGPoint, CGPoint) -> Void)?
        private(set) var onEditDragEnded: (@MainActor () -> Void)?
        private var dragProvider: (@MainActor () -> NSItemProvider)?
        /// Whether the menu is up, so the press that opened it is
        /// never also read as the icon's tap when it lets go.
        private var menuIsUp = false

        func configure(identity: String, item: HomeItem, app: LCAppModel?,
                       metrics: HomeMetrics, darkModeIcon: Bool, isRecent: Bool,
                       model: HomeScreenModel,
                       previewLifted: Binding<Bool>,
                       onTap: @escaping @MainActor () -> Void,
                       onEditDragChanged: @escaping @MainActor (CGPoint, CGPoint) -> Void,
                       onEditDragEnded: @escaping @MainActor () -> Void,
                       dragProvider: @escaping @MainActor () -> NSItemProvider) {
            self.identity = identity
            self.item = item
            self.app = app
            self.metrics = metrics
            self.darkModeIcon = darkModeIcon
            self.isRecent = isRecent
            self.model = model
            self.previewLifted = previewLifted
            self.onTap = onTap
            self.onEditDragChanged = onEditDragChanged
            self.onEditDragEnded = onEditDragEnded
            self.dragProvider = dragProvider
        }

        func anchorTapped() {
            guard !menuIsUp else { return }
            // A tap is a press no menu took: if a preview was
            // somehow left standing over the slot, the icon
            // under it comes back before the tap opens anything.
            if previewIsLifted {
                setPreviewLifted(false, reason: "tap")
            }
            onTap?()
        }

        /// Hides the slot's icon under its lifted preview, or
        /// hands it back, once each way. The preview stands in
        /// the icon's exact place when it lifts and lands back
        /// on it when it returns, so the swap is instant, as
        /// the system's own hand-back of a page icon is.
        private func setPreviewLifted(_ lifted: Bool, reason: String) {
            guard previewIsLifted != lifted else {
                HomeDockMenuLog.log("preview \(lifted ? "lift" : "hand-back") already \(lifted ? "standing" : "landed") identity=\(identity) reason=\(reason)")
                return
            }
            previewIsLifted = lifted
            previewLifted?.wrappedValue = lifted
            HomeDockMenuLog.log("preview \(lifted ? "lifted, slot icon hidden" : "landed, slot icon handed back") identity=\(identity) reason=\(reason)")
        }

        /// Whether a long press on this slot opens its menu: the
        /// dock itself showing, and not edit mode, where a long
        /// press picks the icon up instead, as the page icons'
        /// empty menu leaves it to their drag.
        private var canOpenMenu: Bool {
            guard let model, !item.isBlank else { return false }
            guard !model.isFolderShown, !model.isSearching else { return false }
            return !model.isEditing || model.isMenuDragging || model.keepsClosingMenuActions
        }

        var canBeginEditPan: Bool {
            guard let model, !item.isBlank, !isRecent else { return false }
            guard !model.isFolderShown, !model.isSearching else { return false }
            return model.isEditing
        }

        /// Whether a configuration is this icon's own. A menu,
        /// preview or dismissal naming another icon's identity is
        /// never answered from here.
        private func isOwn(_ configuration: UIContextMenuConfiguration) -> Bool {
            (configuration.identifier as? String) == identity
        }

        /// A callback naming another icon's identity, refused:
        /// this icon's menu, preview and hand-back are never
        /// answered for another, and another's never for this.
        private func refuse(_ configuration: UIContextMenuConfiguration, _ what: String) {
            HomeDockMenuLog.log("refused \(what) for \(String(describing: configuration.identifier)) at identity=\(identity)")
        }

        // MARK: - The menu interaction, on the slot's own view

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard canOpenMenu, let model else {
                HomeDockMenuLog.log("configuration refused identity=\(identity) canOpenMenu=\(canOpenMenu) hasModel=\(model != nil)")
                return nil
            }
            anchorView?.setHighlighted(false)
            // A new press on this slot means no preview of an
            // earlier press is standing over it any more: hand
            // the icon back before this menu lifts it again, so
            // a dismissal that never reported its landing cannot
            // leave the slot empty.
            if previewIsLifted {
                setPreviewLifted(false, reason: "new configuration")
            }
            // The menu is built from this snapshot of the icon,
            // taken now: whatever the slot is reconfigured to
            // while the menu is on its way, this menu stays the
            // pressed icon's.
            let snapshot = Snapshot(identity: identity, item: item, app: app,
                                    darkModeIcon: darkModeIcon, isRecent: isRecent)
            HomeDockMenuLog.log("configuration identity=\(identity) item=\(item.id) isRecent=\(isRecent)")
            return UIContextMenuConfiguration(identifier: identity as NSString,
                                              previewProvider: nil) { _ in
                Self.makeMenu(snapshot, model: model)
            }
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            guard isOwn(configuration) else {
                refuse(configuration, "highlight preview")
                return nil
            }
            guard let preview = targetedPreview(reason: "highlight") else { return nil }
            // The preview stands in the slot icon's exact place
            // and the system is about to raise and grow it, as
            // it raises a page icon's preview: the icon under
            // it hides now, or the grown preview would stand
            // over a second, ungrown icon in the glass.
            setPreviewLifted(true, reason: "highlight preview")
            return preview
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            guard isOwn(configuration) else {
                refuse(configuration, "dismiss preview")
                return nil
            }
            // The same icon, targeted back at the slot: the
            // system shrinks the preview onto the place the
            // slot's icon will reappear in. The icon stays
            // hidden until that landing finishes (`willEnd`),
            // or it would show twice while the preview descends.
            return targetedPreview(reason: "dismiss")
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willDisplayMenuFor configuration: UIContextMenuConfiguration,
            animator: UIContextMenuInteractionAnimating?
        ) {
            guard isOwn(configuration) else {
                refuse(configuration, "willDisplay")
                return
            }
            menuIsUp = true
            anchorView?.setHighlighted(false)
            // The highlight preview already hid the slot's icon;
            // if the menu somehow stands without one, the icon
            // hides now rather than doubling under the platter.
            if !previewIsLifted {
                setPreviewLifted(true, reason: "willDisplay")
            }
            HomeDockMenuLog.log("willDisplay identity=\(identity) animator=\(animator != nil)")
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willEndFor configuration: UIContextMenuConfiguration,
            animator: UIContextMenuInteractionAnimating?
        ) {
            guard isOwn(configuration) else {
                refuse(configuration, "willEnd")
                return
            }
            menuIsUp = false
            anchorView?.setHighlighted(false)
            HomeDockMenuLog.log("willEnd identity=\(identity) animator=\(animator != nil) previewIsLifted=\(previewIsLifted)")
            // The slot's icon returns when the dismissal lands
            // the preview back on it, not when the landing
            // starts. With no animator there is no landing to
            // wait for, so it returns at once. A drag out of
            // the menu ends here too: the hand-back then stands
            // under the drag's own lifted copy, which keeps the
            // cell hidden until the drop, as a page icon's does.
            if let animator {
                animator.addCompletion { [weak self] _ in
                    // The animator completes on the main thread,
                    // as every UIKit animation does.
                    MainActor.assumeIsolated {
                        self?.setPreviewLifted(false, reason: "willEnd completion")
                    }
                }
            } else {
                setPreviewLifted(false, reason: "willEnd without animator")
            }
        }

        // MARK: - The drag out of the menu, on the same view

        func dragInteraction(
            _ interaction: UIDragInteraction,
            itemsForBeginning session: UIDragSession
        ) -> [UIDragItem] {
            // The page icons' drag, in UIKit: the same provider,
            // offered only where their `onDrag` would offer it --
            // never a recent app, never in edit mode, where the
            // pan above picks the icon up instead. The provider
            // is the cell's, bound to this icon alone.
            guard canOpenMenu, !isRecent, let dragProvider else { return [] }
            anchorView?.setHighlighted(false)
            HomeDockMenuLog.log("drag items identity=\(identity)")
            return [UIDragItem(itemProvider: dragProvider())]
        }

        func dragInteraction(
            _ interaction: UIDragInteraction,
            previewForLifting item: UIDragItem,
            session: UIDragSession
        ) -> UITargetedPreview? {
            // Nothing under the finger, as the page icons' drag
            // preview is a clear point: the Home Screen's own
            // lifted icon follows it, through HomeIconDropDelegate.
            guard let anchorView else { return nil }
            let clear = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            clear.backgroundColor = .clear
            clear.isOpaque = false
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = UIBezierPath(rect: clear.bounds)
            let target = UIPreviewTarget(
                container: anchorView,
                center: CGPoint(x: anchorView.bounds.midX, y: anchorView.bounds.midY))
            return UITargetedPreview(view: clear, parameters: parameters, target: target)
        }

        func dragInteraction(
            _ interaction: UIDragInteraction,
            previewForCancelling item: UIDragItem,
            withDefault defaultPreview: UITargetedPreview
        ) -> UITargetedPreview? {
            // A drag let go nowhere puts the icon back in its
            // slot: the same icon preview, targeted at the slot,
            // as the menu's dismissal lands.
            targetedPreview(reason: "drag cancel") ?? defaultPreview
        }

        func dragInteraction(
            _ interaction: UIDragInteraction,
            sessionWillBegin session: UIDragSession
        ) {
            anchorView?.setHighlighted(false)
            HomeDockMenuLog.log("drag session will begin identity=\(identity) previewIsLifted=\(previewIsLifted)")
        }

        func dragInteraction(
            _ interaction: UIDragInteraction,
            sessionDidEnd session: UIDragSession
        ) {
            menuIsUp = false
            anchorView?.setHighlighted(false)
            HomeDockMenuLog.log("drag session did end identity=\(identity) previewIsLifted=\(previewIsLifted)")
            // The drag is over and its lifted copy is gone: if
            // the menu's dismissal never reported its landing,
            // the slot's icon comes back here rather than
            // staying hidden behind a preview that has left.
            if previewIsLifted {
                setPreviewLifted(false, reason: "drag session ended")
            }
        }

        /// The preview the system lifts: the icon itself, as
        /// the slot draws it and as a page icon's `contextMenu`
        /// preview is taken from the same content, targeted at
        /// the slot's center with no transform and cut to the
        /// page icons' own preview shape (the Sources badge's
        /// overhang included, so the platter outlines the badge
        /// whole). The lift and the growth are the system's,
        /// exactly as they are for a page icon; nothing here
        /// scales or moves the icon by hand, and the target
        /// names the slot itself, so dismissal lands back on
        /// the place the slot's icon reappears in. A clear view
        /// in the icon's shape would lift only its shadow over
        /// an icon that never moved -- the ghost this replaces.
        private func targetedPreview(reason: String) -> UITargetedPreview? {
            guard let metrics, let anchorView, let model else {
                HomeDockMenuLog.log("preview refused reason=\(reason) identity=\(identity) hasMetrics=\(metrics != nil) hasAnchor=\(anchorView != nil) hasModel=\(model != nil)")
                return nil
            }
            let size = metrics.iconSize
            // Read without creating the monitor, as the cell's
            // preview shape does.
            let badgeCount = item == .sources
                ? (NCSourceUpdateMonitor.sharedIfCreated?.badgeCount ?? 0) : 0
            let outset = badgeCount > 0
                ? HomeSourcesCountBadge.outset(iconSize: size) : 0
            let canvas = CGSize(width: size + outset, height: size + outset)
            // The icon as the slot draws it: no name, the
            // desktop's dark environment the cell keeps, and no
            // zoom source -- the slot's icon stays the place
            // screens zoom out of, the preview zooms nowhere.
            // The canvas carries the badge's overhang above and
            // beside the icon, so the icon stands that much
            // down it for the badge to stand whole.
            let content = HomeIconContent(item: item, app: app, metrics: metrics,
                                          showsLabel: false, darkModeIcon: darkModeIcon)
                .environment(model)
                .environment(\.colorScheme, .dark)
                .environment(\.prefersDarkAppIcons, darkModeIcon)
            let root = ZStack(alignment: .topLeading) {
                Color.clear
                content.offset(y: outset)
            }
            .frame(width: canvas.width, height: canvas.height)
            let hosting = UIHostingController(rootView: AnyView(root))
            hosting.view.backgroundColor = .clear
            hosting.view.isOpaque = false
            hosting.view.clipsToBounds = false
            // The preview is the icon at the slot's size, never
            // inset by wherever the platter stands on screen.
            if #available(iOS 16.4, *) {
                hosting.safeAreaRegions = []
            }
            let previewView = PreviewView(
                frame: CGRect(origin: .zero, size: canvas),
                hostingController: hosting)
            previewView.layoutIfNeeded()
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = UIBezierPath(cgPath: HomeIconPreviewShape(
                iconSize: size, cornerRadius: metrics.iconCornerRadius,
                badgeCount: badgeCount
            ).path(in: CGRect(x: 0, y: outset, width: size, height: size)).cgPath)
            // The canvas carries the badge's overhang above and
            // beside the icon, so its center sits that much off
            // the slot's center for the icon itself to stand on
            // its slot.
            let center = CGPoint(x: anchorView.bounds.midX + outset / 2,
                                 y: anchorView.bounds.midY - outset / 2)
            let target = UIPreviewTarget(
                container: anchorView, center: center, transform: .identity)
            let anchorInWindow = anchorView.convert(anchorView.bounds, to: nil)
            HomeDockMenuLog.log("preview reason=\(reason) identity=\(identity) item=\(item.id) canvas=\(canvas.width)x\(canvas.height) outset=\(outset) badge=\(badgeCount) anchorBounds=\(anchorView.bounds) anchorInWindow=\(anchorInWindow) targetCenter=\(center)")
            return UITargetedPreview(view: previewView, parameters: parameters, target: target)
        }

        /// The preview's view, holding its hosting controller
        /// for as long as the system holds the view: the icon
        /// inside it is live SwiftUI, as the slot's is, so a
        /// folder's glass, a signing pie or an icon still being
        /// drawn shows in the preview as it shows in the slot,
        /// and nothing is left to blank when the coordinator
        /// lets go of it.
        private final class PreviewView: UIView {
            private let hostingController: UIHostingController<AnyView>

            init(frame: CGRect, hostingController: UIHostingController<AnyView>) {
                self.hostingController = hostingController
                super.init(frame: frame)
                backgroundColor = .clear
                isOpaque = false
                clipsToBounds = false
                hostingController.view.frame = bounds
                hostingController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                addSubview(hostingController.view)
            }

            required init?(coder: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }
        }

        // MARK: - The menu, mirroring HomeIconMenu

        /// The pressed icon, as it stood when its menu was asked
        /// for. The menu is built from this and only this.
        private struct Snapshot {
            let identity: String
            let item: HomeItem
            let app: LCAppModel?
            let darkModeIcon: Bool
            let isRecent: Bool
        }

        private static func makeMenu(_ snapshot: Snapshot, model: HomeScreenModel) -> UIMenu? {
            let item = snapshot.item
            switch item {
            case .app:
                guard let app = snapshot.app else { return nil }
                return appMenu(snapshot, app: app, model: model)
            case .folder(let id):
                var children: [UIMenuElement] = []
                if model.isFourPlaceFolder(item) {
                    children.append(action("nc.home.styleFour".loc, "square.grid.2x2") {
                        model.setFolderStyle(.four, for: item)
                    })
                    children.append(action("nc.home.styleNine".loc, "square.grid.3x3") {
                        model.setFolderStyle(.nine, for: item)
                    })
                }
                children.append(action("nc.home.renameFolder".loc, "pencil") {
                    model.renameFolderFromMenu(id)
                })
                children.append(editHomeScreenAction(snapshot, model: model))
                // Last, with Remove App's own symbol and red, as
                // the folder menu on the pages orders it.
                children.append(action("nc.home.dissolveFolder".loc, "minus.circle",
                                       attributes: .destructive) {
                    model.requestRemoval(of: item)
                })
                return UIMenu(children: children)
            case .settings:
                return UIMenu(children: [
                    section([
                        action(SettingsPage.addOns.title, "puzzlepiece.extension.fill") {
                            model.openSettings(page: .addOns)
                        },
                        action(SettingsPage.sourceManagement.title, "sparkles") {
                            model.openSettings(page: .sourceManagement)
                        },
                        action(SettingsPage.advanced.title, "hammer.fill") {
                            model.openSettings(page: .advanced)
                        },
                    ]),
                    editHomeScreenAction(snapshot, model: model),
                ])
            case .sources:
                return UIMenu(children: [
                    section([
                        action("nc.sources.title".loc, "sparkles") {
                            _ = model.open(.sources)
                        },
                        action("lc.sources.refreshAll".loc, "arrow.clockwise",
                               attributes: NCSourceStore.shared.entries.contains(where: \.isEnabled) ? [] : .disabled) {
                            model.refreshSources()
                        },
                    ]),
                    editHomeScreenAction(snapshot, model: model),
                ])
            case .widget:
                return UIMenu(children: [
                    editHomeScreenAction(snapshot, model: model),
                    action("nc.widget.remove".loc, "minus.circle", attributes: .destructive) {
                        model.requestRemoval(of: item)
                    },
                ])
            case .blank:
                return nil
            }
        }

        private static func appMenu(_ snapshot: Snapshot, app: LCAppModel,
                                    model: HomeScreenModel) -> UIMenu {
            var children: [UIMenuElement] = []
            if app.uiContainers.count > 1 {
                let containers = app.uiContainers.map { container in
                    action(container.name, nil,
                           state: app.uiSelectedContainer?.folderName == container.folderName ? .on : .off) {
                        app.uiSelectedContainer = container
                    }
                }
                children.append(UIMenu(title: "lc.common.container".loc,
                                       image: menuImage("shippingbox"),
                                       children: containers))
            }
            children.append(section([
                action("nc.home.openInWindow".loc, "macwindow",
                       state: app.opensInWindow ? .on : .off) {
                    app.opensInWindow.toggle()
                },
                action("lc.appBanner.runSmallWindow".loc, "macwindow",
                       attributes: model.canRunWithMultitasking(app) ? [] : .disabled) {
                    model.openAsSmallWindow(app)
                },
            ]))
            children.append(section([
                moreOptionsMenu(snapshot, app: app, model: model),
                action("nc.home.appSettings".loc, "gearshape") {
                    model.showSettings(for: app, fromRecent: snapshot.isRecent)
                },
            ]))
            var last: [UIMenuElement] = [editHomeScreenAction(snapshot, model: model)]
            if !app.uiIsShared {
                last.append(action("nc.home.removeApp".loc, "minus.circle",
                                   attributes: .destructive) {
                    model.requestRemoval(of: app)
                })
            }
            children.append(section(last))
            return UIMenu(children: children)
        }

        private static func moreOptionsMenu(_ snapshot: Snapshot, app: LCAppModel,
                                            model: HomeScreenModel) -> UIMenu {
            var children: [UIMenuElement] = []
            if SharedModel.isPhone {
                children.append(action("nc.home.openInSplitScreen".loc, "rectangle.split.1x2",
                                       attributes: model.canOpenInSplitScreen(app) ? [] : .disabled) {
                    model.openInSplitScreen(app)
                })
            }
            children.append(action("nc.home.openWithJIT".loc, "bolt") {
                model.openWithJIT(app)
            })
            children.append(action("nc.home.alwaysOpenWithJIT".loc, "bolt.badge.automatic",
                                   attributes: app.uiIs32bit ? .disabled : [],
                                   state: app.uiIsJITNeeded ? .on : .off) {
                app.uiIsJITNeeded.toggle()
            })
            children.append(section([
                action("nc.home.openInNewContainer".loc, "plus.square.on.square") {
                    model.openInNewContainer(app)
                },
                action("lc.appBanner.addToHomeScreen".loc, "plus.app") {
                    model.addToHomeScreen(app, style: snapshot.darkModeIcon ? .Dark : .Light)
                },
            ]))
            children.append(section(lockActions(app: app, model: model)))
            return UIMenu(title: "nc.home.moreOptions".loc,
                          image: menuImage("slider.horizontal.3"),
                          children: children)
        }

        private static func lockActions(app: LCAppModel, model: HomeScreenModel) -> [UIMenuElement] {
            let biometry = HomeBiometry.current
            if app.uiIsLocked {
                var actions: [UIMenuElement] = [
                    action(biometry.dontRequireTitle, biometry.systemImage) {
                        model.stopRequiringAuthentication(for: app)
                    },
                ]
                if !app.uiIsHidden {
                    actions.append(action(biometry.hideTitle, "eye.slash") {
                        model.requireAuthentication(for: app, hiding: true)
                    })
                }
                return actions
            }
            return [UIMenu(title: biometry.requireTitle,
                           image: menuImage(biometry.systemImage),
                           children: [
                               action(biometry.requireTitle, biometry.systemImage) {
                                   model.requireAuthentication(for: app, hiding: false)
                               },
                               action(biometry.hideTitle, "eye.slash") {
                                   model.requireAuthentication(for: app, hiding: true)
                               },
                           ])]
        }

        private static func editHomeScreenAction(_ snapshot: Snapshot,
                                                 model: HomeScreenModel) -> UIAction {
            action("nc.home.editHomeScreen".loc, .homeScreenSymbol) {
                model.beginEditingAfterMenu(item: snapshot.item, isRecent: snapshot.isRecent)
            }
        }

        private static func section(_ children: [UIMenuElement]) -> UIMenu {
            UIMenu(title: "", options: .displayInline, children: children)
        }

        /// Every item's symbol takes its title's color -- the
        /// primary label color, following Light and Dark Mode as
        /// the menu does, and red for the destructive ones -- as
        /// HomeIconMenu's items do.
        private static func menuImage(_ systemImage: String,
                                      destructive: Bool = false) -> UIImage? {
            UIImage(systemName: systemImage)?.withTintColor(
                destructive ? .systemRed : .label, renderingMode: .alwaysOriginal)
        }

        private static func action(_ title: String, _ systemImage: String?,
                                   attributes: UIMenuElement.Attributes = [],
                                   state: UIMenuElement.State = .off,
                                   handler: @escaping @MainActor () -> Void) -> UIAction {
            UIAction(title: title,
                     image: systemImage.flatMap {
                         menuImage($0, destructive: attributes.contains(.destructive))
                     },
                     attributes: attributes, state: state) { _ in
                handler()
            }
        }
    }
}

/// A dock icon's button style: HomeIconButtonStyle's darkening, by
/// the same amount, which the anchor view over the button draws
/// for a press it takes. The menu itself is HomeDockMenuAnchor's.
struct HomeDockIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.3 : 0)
    }
}
