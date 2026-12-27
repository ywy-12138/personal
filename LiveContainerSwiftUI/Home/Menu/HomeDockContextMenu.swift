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
        view.attachInteractionIfNeeded()
    }

    /// The clear view filling the dock slot. It takes no touches
    /// itself; it hangs the context-menu interaction on its
    /// superview, the cell's container, whose gesture recognizers
    /// hear touches landing on the icon inside it, and it marks
    /// where the slot stands for the preview's anchor.
    final class AnchorView: UIView {
        weak var coordinator: Coordinator?
        private var interaction: UIContextMenuInteraction?
        private weak var host: UIView?

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            attachInteractionIfNeeded()
        }

        func attachInteractionIfNeeded() {
            guard let superview, let coordinator else { return }
            if host === superview, interaction != nil { return }
            if let interaction, let host {
                host.removeInteraction(interaction)
            }
            let interaction = UIContextMenuInteraction(delegate: coordinator)
            superview.addInteraction(interaction)
            self.interaction = interaction
            host = superview
            coordinator.anchorView = self
        }
    }

    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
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

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard let model, let anchorView, let host = anchorView.superview else { return nil }
            // The interaction hangs on the cell's container, which
            // can reach past the slot; only a press on the icon
            // itself opens its menu.
            guard anchorView.frame.contains(location) else { return nil }
            _ = host
            // In edit mode a long press picks the icon up instead,
            // as the page icons' empty menu leaves it to their drag.
            guard !model.isEditing || model.isMenuDragging || model.keepsClosingMenuActions else {
                return nil
            }
            guard !item.isBlank else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.makeMenu()
            }
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            targetedPreview()
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
        ) -> UITargetedPreview? {
            targetedPreview()
        }

        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willEndFor configuration: UIContextMenuConfiguration,
            animator: UIContextMenuInteractionAnimating?
        ) {
            animator?.addCompletion { [weak self] in
                self?.previewController = nil
            }
        }

        /// The icon as the system lifts it, anchored at the slot's
        /// center in the cell's container, so the menu grows from
        /// where the icon stands instead of where the safe area
        /// would clamp it.
        private func targetedPreview() -> UITargetedPreview? {
            guard let model, let metrics, let anchorView,
                  let host = anchorView.superview else { return nil }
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
            let center = CGPoint(x: anchorView.frame.midX, y: anchorView.frame.midY)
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
                children.append(action("nc.home.dissolveFolder".loc, "rectangle.split.2x2") {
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
                            handler: @escaping () -> Void) -> UIAction {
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
