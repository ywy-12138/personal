//
//  HomeDockContextMenu.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// A dock icon's long-press menu, anchored by the system itself.
///
/// A dock icon ends just inside the bottom safe area, so a menu the
/// system places from the icon's own bounds is clamped back inside
/// that area and the lifted icon lands above its slot. Rather than
/// watching the presented menu and shifting it back, the dock icon
/// carries a UIKit context-menu interaction whose targeted preview
/// names the slot's center as its anchor: the system lifts the icon
/// from where the preview says it stands.
///
/// The preview itself is the page icons' preview, reached the
/// other way round. SwiftUI's context menu lifts a snapshot of the
/// icon view, cut to HomeIconPreviewShape, and the system scales
/// that picture as one around the icon's center, hiding the icon
/// in its place as it goes. A live hosting view of the icon is
/// none of that: handed the platter's grown bounds, it lays its
/// fixed-size icon out again inside them -- the icon standing at
/// its own size in the middle of a larger, shadowed box, its
/// center wherever that box's layout put it -- which is the dock
/// icon raising and growing unlike a page icon. So the preview
/// here is a snapshot of the slot as it stands, cut to the same
/// HomeIconPreviewShape the page icons name (badge overhang and
/// all), in an image view that scales with its bounds: one
/// picture, one visible path, one shadow. The system has nothing
/// of the slot's to hide, though, so the highlight names the
/// icon in the model (dockMenuLiftedItem) as the snapshot is
/// taken and its cell draws nothing in the slot until the
/// dismissal lands -- the page icons' arrangement, reached by
/// naming the state instead of shifting anything after the fact.
/// The menu's actions mirror HomeIconMenu's, calling the same
/// model methods, so a dock icon offers exactly what a page icon
/// does; only the anchoring differs, because only the dock sits
/// against the safe area's edge.
///
/// The interaction lives on the icon's own view, laid over the slot
/// as the cell's overlay, and that view is the slot's hit view.
/// Hanging the interaction on the anchor's superview instead -- a
/// container SwiftUI chose, behind the button, which the anchor
/// itself never took touches in -- left the long press to the
/// SwiftUI drag interaction on the button: its lift preview, a
/// square snapshot of the cell with the wallpaper showing at the
/// icon's four corners, won the press and no menu opened. So the
/// one view over the slot owns every press the slot takes, as a
/// page icon's SwiftUI modifiers own its: the context menu, the
/// drag out of that menu (the same item provider the page icons'
/// `onDrag` hands over, on the same view as the menu so UIKit
/// coordinates the two instead of letting them compete), the tap
/// that opens the icon, and edit mode's pick-up drag, forwarded
/// to the cell's own handlers. Nothing is left on the button
/// underneath to take a press first.
struct HomeDockMenuAnchor: UIViewRepresentable {
    let item: HomeItem
    let app: LCAppModel?
    let metrics: HomeMetrics
    let darkModeIcon: Bool
    let isRecent: Bool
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
        context.coordinator.configure(item: item, app: app, metrics: metrics,
                                      darkModeIcon: darkModeIcon, isRecent: isRecent,
                                      model: model, onTap: onTap,
                                      onEditDragChanged: onEditDragChanged,
                                      onEditDragEnded: onEditDragEnded,
                                      dragProvider: dragProvider)
        context.coordinator.anchorView = view
        // A recent app's icon is never picked up or moved, as its
        // page icon's drag is disabled the same way.
        view.dragInteraction?.isEnabled = !isRecent
        // The pressed darkening and the lifted preview are cut to
        // the icon's own corners, never the slot's square ones.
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
        /// all of them vetoed the menu's recognizer everywhere
        /// outside edit mode: the interaction had already asked
        /// for its configuration and played its haptic, then its
        /// recognizer failed on this answer and no menu ever
        /// presented, while in edit mode the configuration is
        /// nil to begin with, so the menu could open nowhere.
        /// Every other recognizer keeps UIView's own answer.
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

    /// One dock icon's menu state. The page icons' menu is a
    /// SwiftUI view and so already on the main actor; this
    /// coordinator mirrors it in UIKit, calling the same
    /// main-actor model, and is the main actor's for the
    /// same reason.
    @MainActor
    final class Coordinator: NSObject, UIContextMenuInteractionDelegate, UIDragInteractionDelegate {
        weak var anchorView: AnchorView?
        private var item: HomeItem = .blank("")
        private var app: LCAppModel?
        private var metrics: HomeMetrics?
        private var darkModeIcon = false
        private var isRecent = false
        private var model: HomeScreenModel?
        private(set) var onTap: (@MainActor () -> Void)?
        private(set) var onEditDragChanged: (@MainActor (CGPoint, CGPoint) -> Void)?
        private(set) var onEditDragEnded: (@MainActor () -> Void)?
        private var dragProvider: (@MainActor () -> NSItemProvider)?
        /// The snapshot the system is lifting, kept until the menu
        /// is done with it: the dismissal and a cancelled drag land
        /// the same picture the highlight lifted, and by then the
        /// slot it was taken from stands empty.
        private var previewSnapshot: (item: HomeItem, isRecent: Bool,
                                      size: Double, badgeCount: Int,
                                      image: UIImage)?
        /// Whether the menu is up, so the press that opened it is
        /// never also read as the icon's tap when it lets go.
        private var menuIsUp = false

        func configure(item: HomeItem, app: LCAppModel?, metrics: HomeMetrics,
                       darkModeIcon: Bool, isRecent: Bool, model: HomeScreenModel,
                       onTap: @escaping @MainActor () -> Void,
                       onEditDragChanged: @escaping @MainActor (CGPoint, CGPoint) -> Void,
                       onEditDragEnded: @escaping @MainActor () -> Void,
                       dragProvider: @escaping @MainActor () -> NSItemProvider) {
            self.item = item
            self.app = app
            self.metrics = metrics
            self.darkModeIcon = darkModeIcon
            self.isRecent = isRecent
            self.model = model
            self.onTap = onTap
            self.onEditDragChanged = onEditDragChanged
            self.onEditDragEnded = onEditDragEnded
            self.dragProvider = dragProvider
        }

        func anchorTapped() {
            guard !menuIsUp else { return }
            onTap?()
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

        // MARK: - The menu interaction, on the slot's own view

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            LCNavLog("[LCNav] dock menu configuration item=%@ canOpen=%@ editing=%@ folder=%@ searching=%@ menuDragging=%@ keepsClosing=%@",
                     item.id, canOpenMenu ? "yes" : "no",
                     model?.isEditing == true ? "yes" : "no",
                     model?.isFolderShown == true ? "yes" : "no",
                     model?.isSearching == true ? "yes" : "no",
                     model?.isMenuDragging == true ? "yes" : "no",
                     model?.keepsClosingMenuActions == true ? "yes" : "no")
            guard canOpenMenu else { return nil }
            anchorView?.setHighlighted(false)
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let menu = self?.makeMenu()
                LCNavLog("[LCNav] dock menu actions item=%@ menu=%@ children=%d",
                         self?.item.id ?? "gone", menu == nil ? "nil" : "built",
                         menu?.children.count ?? 0)
                return menu
            }
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            targetedPreview(hidingSlot: true)
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            targetedPreview()
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willDisplayMenuFor configuration: UIContextMenuConfiguration,
            animator: UIContextMenuInteractionAnimating?
        ) {
            LCNavLog("[LCNav] dock menu willDisplay item=%@", item.id)
            menuIsUp = true
            anchorView?.setHighlighted(false)
            // The lifted preview is a snapshot; the icon in its
            // slot hid as the highlight took it, and stays hidden
            // for as long as the menu stands, so the picture above
            // the dock is the only icon showing.
            model?.dockMenuLiftedItem = item
            model?.dockMenuLiftedIsRecent = isRecent
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willEndFor configuration: UIContextMenuConfiguration,
            animator: UIContextMenuInteractionAnimating?
        ) {
            LCNavLog("[LCNav] dock menu willEnd item=%@ wasUp=%@",
                     item.id, menuIsUp ? "yes" : "no")
            menuIsUp = false
            // The icon in its slot comes back as the preview
            // lands on it, not as the dismissal starts, so the
            // two never show together on the way down either.
            // No animator, no landing to wait for.
            guard let animator else {
                clearDockMenuLifted()
                previewSnapshot = nil
                return
            }
            animator.addCompletion { [weak self] in
                self?.clearDockMenuLifted()
                self?.previewSnapshot = nil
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
            // pan above picks the icon up instead.
            guard canOpenMenu, !isRecent, let dragProvider else { return [] }
            anchorView?.setHighlighted(false)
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
            // A drag let go nowhere puts the icon back in its slot.
            targetedPreview() ?? defaultPreview
        }

        func dragInteraction(
            _ interaction: UIDragInteraction,
            sessionWillBegin session: UIDragSession
        ) {
            anchorView?.setHighlighted(false)
        }

        func dragInteraction(
            _ interaction: UIDragInteraction,
            sessionDidEnd session: UIDragSession
        ) {
            menuIsUp = false
            anchorView?.setHighlighted(false)
            // A drag out of the menu ends the menu with it; if
            // that ending never reached willEnd, the slot's icon
            // still comes back when the drag is let go. While
            // the drag runs the cell is hidden by the drag's own
            // lifted state, so clearing here shows nothing early.
            clearDockMenuLifted()
            previewSnapshot = nil
        }

        /// The slot's icon back, where this menu is the one that
        /// hid it: a newer menu on another icon owns the state
        /// by then and is not cleared from under itself.
        private func clearDockMenuLifted() {
            guard model?.dockMenuLiftedItem == item,
                  model?.dockMenuLiftedIsRecent == isRecent else { return }
            model?.dockMenuLiftedItem = nil
        }

        /// The icon as the system lifts it: a snapshot of the slot
        /// as it stands, anchored at the slot's center, cut to the
        /// page icons' own preview shape. The canvas carries the
        /// Sources badge's overhang above and beside the icon, as
        /// that shape does, so the badge lifts whole instead of
        /// being cut at the icon's corner; the target center is
        /// then the canvas's center, offset from the slot's by the
        /// overhang, so the icon itself lands on its slot. Nothing
        /// clips or shadows the picture but the parameters'
        /// visible path -- the image view carries no corner radius
        /// or mask of its own -- so the lifted icon wears the one
        /// shadow a page icon's preview does.
        ///
        /// `hidingSlot` is the highlight's: the snapshot is taken
        /// first, then the slot's icon hides, in the same breath
        /// the system starts lifting the picture from exactly
        /// where the icon stood, so the two never show together
        /// and no second shadow stands under the first. The
        /// dismissal and a cancelled drag reuse the snapshot and
        /// leave the slot hidden until they land.
        private func targetedPreview(hidingSlot: Bool = false) -> UITargetedPreview? {
            guard let model, let metrics, let anchorView, let window = anchorView.window else {
                LCNavLog("[LCNav] dock menu preview nil item=%@ model=%@ metrics=%@ anchor=%@ window=%@",
                         item.id, model == nil ? "nil" : "set",
                         metrics == nil ? "nil" : "set",
                         anchorView == nil ? "nil" : "set",
                         anchorView?.window == nil ? "nil" : "set")
                return nil
            }
            let size = metrics.iconSize
            let badgeCount = item == .sources ? NCSourceUpdateMonitor.shared.badgeCount : 0
            let outset = badgeCount > 0
                ? HomeSourcesCountBadge.outset(iconSize: size) : 0
            let canvas = CGSize(width: size + outset, height: size + outset)
            let anchorFrame = anchorView.convert(anchorView.bounds, to: window)

            let image: UIImage
            if let previewSnapshot, previewSnapshot.item == item,
               previewSnapshot.isRecent == isRecent,
               previewSnapshot.size == size,
               previewSnapshot.badgeCount == badgeCount {
                image = previewSnapshot.image
            } else {
                anchorView.setHighlighted(false)
                // The icon in the canvas's lower leading corner,
                // its badge in the overhang above and beside it:
                // the window drawn shifted by the canvas's place
                // over the slot, clipped to the canvas.
                let capture = CGRect(x: anchorFrame.minX,
                                     y: anchorFrame.minY - outset,
                                     width: canvas.width, height: canvas.height)
                let format = UIGraphicsImageRendererFormat()
                format.scale = window.screen.scale
                format.opaque = false
                image = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
                    context.cgContext.translateBy(x: -capture.minX, y: -capture.minY)
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
                }
                previewSnapshot = (item, isRecent, size, badgeCount, image)
            }

            if hidingSlot {
                model.dockMenuLiftedItem = item
                model.dockMenuLiftedIsRecent = isRecent
            }

            let picture = UIImageView(image: image)
            picture.frame = CGRect(origin: .zero, size: canvas)
            picture.contentMode = .scaleToFill
            picture.backgroundColor = .clear
            picture.isOpaque = false
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = UIBezierPath(cgPath: HomeIconPreviewShape(
                iconSize: size, cornerRadius: metrics.iconCornerRadius,
                badgeCount: badgeCount
            ).path(in: CGRect(x: 0, y: outset, width: size, height: size)).cgPath)
            let center = CGPoint(x: anchorView.bounds.midX + outset / 2,
                                 y: anchorView.bounds.midY - outset / 2)
            LCNavLog("[LCNav] dock menu preview item=%@ anchor=%@ size=%.1f outset=%.1f targetWindow=(%.1f,%.1f)",
                     item.id, NSStringFromCGRect(anchorFrame), size, outset,
                     anchorFrame.midX + outset / 2, anchorFrame.midY - outset / 2)
            let target = UIPreviewTarget(container: anchorView, center: center)
            return UITargetedPreview(view: picture, parameters: parameters, target: target)
        }

        // MARK: - The menu, mirroring HomeIconMenu

        private func makeMenu() -> UIMenu? {
            guard let model else { return nil }
            switch item {
            case .app:
                guard let app else { return nil }
                return appMenu(app: app, model: model)
            case .folder(let id):
                var children: [UIMenuElement] = []
                if model.isFourPlaceFolder(item) {
                    children.append(action("nc.home.styleFour".loc, "square.grid.2x2") {
                        model.setFolderStyle(.four, for: self.item)
                    })
                    children.append(action("nc.home.styleNine".loc, "square.grid.3x3") {
                        model.setFolderStyle(.nine, for: self.item)
                    })
                }
                children.append(action("nc.home.renameFolder".loc, "pencil") {
                    model.renameFolderFromMenu(id)
                })
                children.append(editHomeScreenAction(model: model))
                // Last, with Remove App's own symbol and red, as
                // the folder menu on the pages orders it.
                children.append(action("nc.home.dissolveFolder".loc, "minus.circle",
                                       attributes: .destructive) {
                    model.requestRemoval(of: self.item)
                })
                return UIMenu(children: children)
            case .settings:
                // The page icon's menu, in UIKit: its pages worth
                // reaching in one press, then Edit Home Screen.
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
                    editHomeScreenAction(model: model),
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
                    editHomeScreenAction(model: model),
                ])
            case .widget:
                return UIMenu(children: [
                    editHomeScreenAction(model: model),
                    action("nc.widget.remove".loc, "minus.circle", attributes: .destructive) {
                        model.requestRemoval(of: self.item)
                    },
                ])
            case .blank:
                return nil
            }
        }

        private func appMenu(app: LCAppModel, model: HomeScreenModel) -> UIMenu {
            var children: [UIMenuElement] = []
            if app.uiContainers.count > 1 {
                let containers = app.uiContainers.map { container in
                    action(container.name, nil,
                           state: app.uiSelectedContainer?.folderName == container.folderName ? .on : .off) {
                        app.uiSelectedContainer = container
                    }
                }
                children.append(UIMenu(title: "lc.common.container".loc,
                                       image: UIImage(systemName: "shippingbox")?.withTintColor(.label, renderingMode: .alwaysOriginal),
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
                moreOptionsMenu(app: app, model: model),
                action("nc.home.appSettings".loc, "gearshape") {
                    model.showSettings(for: app, fromRecent: self.isRecent)
                },
            ]))
            var last: [UIMenuElement] = [editHomeScreenAction(model: model)]
            if !app.uiIsShared {
                last.append(action("nc.home.removeApp".loc, "minus.circle",
                                   attributes: .destructive) {
                    model.requestRemoval(of: app)
                })
            }
            children.append(section(last))
            return UIMenu(children: children)
        }

        private func moreOptionsMenu(app: LCAppModel, model: HomeScreenModel) -> UIMenu {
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
                    model.addToHomeScreen(app, style: self.darkModeIcon ? .Dark : .Light)
                },
            ]))
            children.append(section(lockActions(app: app, model: model)))
            return UIMenu(title: "nc.home.moreOptions".loc,
                          image: UIImage(systemName: "slider.horizontal.3")?.withTintColor(.label, renderingMode: .alwaysOriginal),
                          children: children)
        }

        private func lockActions(app: LCAppModel, model: HomeScreenModel) -> [UIMenuElement] {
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
                           image: UIImage(systemName: biometry.systemImage)?.withTintColor(.label, renderingMode: .alwaysOriginal),
                           children: [
                               action(biometry.requireTitle, biometry.systemImage) {
                                   model.requireAuthentication(for: app, hiding: false)
                               },
                               action(biometry.hideTitle, "eye.slash") {
                                   model.requireAuthentication(for: app, hiding: true)
                               },
                           ])]
        }

        private func editHomeScreenAction(model: HomeScreenModel) -> UIAction {
            action("nc.home.editHomeScreen".loc, .homeScreenSymbol) {
                model.beginEditingAfterMenu(item: self.item, isRecent: self.isRecent)
            }
        }

        private func section(_ children: [UIMenuElement]) -> UIMenu {
            UIMenu(title: "", options: .displayInline, children: children)
        }

        private func action(_ title: String, _ systemImage: String?,
                            attributes: UIMenuElement.Attributes = [],
                            state: UIMenuElement.State = .off,
                            handler: @escaping @MainActor () -> Void) -> UIAction {
            UIAction(title: title,
                     image: systemImage.flatMap {
                         UIImage(systemName: $0)?.withTintColor(
                             attributes.contains(.destructive) ? .systemRed : .label,
                             renderingMode: .alwaysOriginal)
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
