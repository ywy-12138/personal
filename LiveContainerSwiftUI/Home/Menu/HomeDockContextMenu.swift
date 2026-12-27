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
/// from where the preview says it stands. The menu's actions mirror
/// HomeIconMenu's, calling the same model methods, so a dock icon
/// offers exactly what a page icon does; only the anchoring differs,
/// because only the dock sits against the safe area's edge.
///
/// The interaction itself belongs to the view SwiftUI puts the
/// anchors in -- one interaction for that host, shared by every
/// dock icon in it, dispatching a press to the anchor whose slot
/// it landed in. An interaction per icon on that same host left
/// the icons' long presses competing with each other (and with
/// the stale interactions of icons already gone, which nothing
/// removed), so no dock menu opened at all; the page icons were
/// unaffected because SwiftUI owns their interaction. The slot
/// a press is tested against, and the preview's center, are the
/// anchor's bounds converted into the host's coordinates: the
/// cell is placed by offset, so the anchor's own frame does not
/// say where on screen the slot stands.
struct HomeDockMenuAnchor: UIViewRepresentable {
    let item: HomeItem
    let app: LCAppModel?
    let metrics: HomeMetrics
    let darkModeIcon: Bool
    let isRecent: Bool

    @Environment(HomeScreenModel.self) private var model

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        context.coordinator.configure(item: item, app: app, metrics: metrics,
                                      darkModeIcon: darkModeIcon, isRecent: isRecent,
                                      model: model)
        view.registerWithHost()
    }

    static func dismantleUIView(_ uiView: AnchorView, coordinator: Coordinator) {
        uiView.unregisterFromHost()
    }

    /// The clear view filling the dock slot. It takes no touches
    /// itself; it registers with the shared interaction on its
    /// superview -- the host SwiftUI puts it in, whose gesture
    /// recognizers hear touches landing on the icon -- and it
    /// marks where the slot stands for the preview's anchor.
    /// Leaving that host, or being dismantled, unregisters it,
    /// so a gone icon leaves no interaction behind.
    final class AnchorView: UIView {
        weak var coordinator: Coordinator?
        private var host: DockMenuHost?

        override func willMove(toSuperview newSuperview: UIView?) {
            super.willMove(toSuperview: newSuperview)
            if newSuperview !== superview {
                unregisterFromHost()
            }
        }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            registerWithHost()
        }

        deinit {
            // A view is torn down on the main thread, and the host
            // it unregisters from is the main actor's; deinit is
            // the one entry the compiler cannot see that from.
            MainActor.assumeIsolated {
                host?.unregister(self)
            }
        }

        func registerWithHost() {
            guard let superview else { return }
            coordinator?.anchorView = self
            if let host, host.view === superview { return }
            unregisterFromHost()
            host = DockMenuHost.register(self, in: superview)
        }

        func unregisterFromHost() {
            host?.unregister(self)
            host = nil
        }
    }

    /// The one context-menu interaction on a host view, and the
    /// dock anchors registered in that host. A press is handed
    /// to the anchor whose slot it landed in; a press anywhere
    /// else in the host is no dock icon's and opens nothing.
    /// The last anchor leaving takes the interaction with it.
    /// UIKit calls the delegate on the main actor and every
    /// anchor registers from its view's life there, so the host
    /// and its registry are the main actor's, like the model
    /// the menus act on.
    @MainActor
    final class DockMenuHost: NSObject, UIContextMenuInteractionDelegate {
        private static var hosts: [ObjectIdentifier: DockMenuHost] = [:]

        private let key: ObjectIdentifier
        private(set) weak var view: UIView?
        private var interaction: UIContextMenuInteraction?
        private var anchors: [WeakAnchor] = []
        /// The icon whose menu is opening or open, kept until it
        /// ends so its preview and actions stay alive with it.
        private var active: Coordinator?

        private struct WeakAnchor {
            weak var anchor: AnchorView?
        }

        private init(view: UIView) {
            key = ObjectIdentifier(view)
            self.view = view
            super.init()
            let interaction = UIContextMenuInteraction(delegate: self)
            view.addInteraction(interaction)
            self.interaction = interaction
        }

        static func register(_ anchor: AnchorView, in view: UIView) -> DockMenuHost {
            let key = ObjectIdentifier(view)
            let host = hosts[key] ?? DockMenuHost(view: view)
            hosts[key] = host
            host.anchors.removeAll { $0.anchor == nil || $0.anchor === anchor }
            host.anchors.append(WeakAnchor(anchor: anchor))
            return host
        }

        func unregister(_ anchor: AnchorView) {
            anchors.removeAll { $0.anchor == nil || $0.anchor === anchor }
            guard anchors.isEmpty else { return }
            if let interaction {
                view?.removeInteraction(interaction)
            }
            interaction = nil
            Self.hosts[key] = nil
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard let view = interaction.view else { return nil }
            anchors.removeAll { $0.anchor == nil }
            active = anchors.lazy
                .compactMap { $0.anchor?.coordinator }
                .first { $0.canOpen(at: location, in: view) }
            return active?.makeConfiguration()
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            interaction.view.flatMap { active?.targetedPreview(in: $0) }
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            interaction.view.flatMap { active?.targetedPreview(in: $0) }
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willEndFor configuration: UIContextMenuConfiguration,
            animator: UIContextMenuInteractionAnimating?
        ) {
            active?.menuWillEnd(animator: animator)
            active = nil
        }
    }

    /// One dock icon's menu state. The page icons' menu is a
    /// SwiftUI view and so already on the main actor; this
    /// coordinator mirrors it in UIKit, calling the same
    /// main-actor model, and is the main actor's for the
    /// same reason.
    @MainActor
    final class Coordinator: NSObject {
        weak var anchorView: AnchorView?
        private var item: HomeItem = .blank("")
        private var app: LCAppModel?
        private var metrics: HomeMetrics?
        private var darkModeIcon = false
        private var isRecent = false
        private var model: HomeScreenModel?
        /// The hosting controller behind the preview the system is
        /// lifting, kept until the menu is done with it.
        private var previewController: UIHostingController<AnyView>?

        func configure(item: HomeItem, app: LCAppModel?, metrics: HomeMetrics,
                       darkModeIcon: Bool, isRecent: Bool, model: HomeScreenModel) {
            self.item = item
            self.app = app
            self.metrics = metrics
            self.darkModeIcon = darkModeIcon
            self.isRecent = isRecent
            self.model = model
        }

        /// Whether a press at `location` in the host is this
        /// icon's menu opening: on its slot -- the anchor's
        /// bounds converted into the host's coordinates, since
        /// the cell's offset placement is not in the anchor's
        /// frame -- with the dock itself showing. In edit mode
        /// a long press picks the icon up instead, as the page
        /// icons' empty menu leaves it to their drag.
        func canOpen(at location: CGPoint, in host: UIView) -> Bool {
            guard let model, let anchorView, !item.isBlank else { return false }
            guard anchorView.convert(anchorView.bounds, to: host).contains(location) else {
                return false
            }
            guard !model.isFolderShown, !model.isSearching else { return false }
            return !model.isEditing || model.isMenuDragging || model.keepsClosingMenuActions
        }

        func makeConfiguration() -> UIContextMenuConfiguration {
            UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.makeMenu()
            }
        }

        func menuWillEnd(animator: UIContextMenuInteractionAnimating?) {
            animator?.addCompletion { [weak self] in
                self?.previewController = nil
            }
        }

        /// The icon as the system lifts it, anchored at the slot's
        /// center in the host, so the menu grows from where the
        /// icon stands instead of where the safe area would
        /// clamp it.
        func targetedPreview(in host: UIView) -> UITargetedPreview? {
            guard let model, let metrics, let anchorView else { return nil }
            let size = metrics.iconSize
            let content = HomeIconContent(item: item, app: app, metrics: metrics,
                                          showsLabel: false, darkModeIcon: darkModeIcon,
                                          zoomNamespace: nil)
                .environment(model)
                .environment(\.colorScheme, .dark)
            let controller = UIHostingController(rootView: AnyView(content))
            controller.view.backgroundColor = .clear
            controller.view.frame = CGRect(x: 0, y: 0, width: size, height: size)
            previewController = controller
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = UIBezierPath(
                roundedRect: CGRect(x: 0, y: 0, width: size, height: size),
                cornerRadius: metrics.iconCornerRadius)
            let center = anchorView.convert(
                CGPoint(x: anchorView.bounds.midX, y: anchorView.bounds.midY), to: host)
            let target = UIPreviewTarget(container: host, center: center)
            return UITargetedPreview(view: controller.view, parameters: parameters, target: target)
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
                children.append(action("nc.home.dissolveFolder".loc, "rectangle.split.2x2",
                                       attributes: .destructive) {
                    model.requestRemoval(of: self.item)
                })
                children.append(editHomeScreenAction(model: model))
                return UIMenu(children: children)
            case .settings, .sources:
                return UIMenu(children: [editHomeScreenAction(model: model)])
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
/// the same amount. The menu itself is HomeDockMenuAnchor's.
struct HomeDockIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.3 : 0)
    }
}
