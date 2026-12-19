//
//  HomePresentedScreenView.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The screen open over the Home Screen: zContainer's Settings, or an app's
/// settings. The Home button at the bottom goes back to the Home Screen from
/// any of its pages, or on an iPad, beside the edge the iPad's own Home
/// button is on as it's turned. Settings on an iPad wide enough for its
/// sidebar shows the button at the bottom of the sidebar instead, while that
/// edge is the bottom.
struct HomePresentedScreenView: View {
    /// Which screen to show.
    let screen: HomePresentedScreen

    @Environment(HomeScreenModel.self) private var model
    @Environment(SystemAppearance.self) private var systemAppearance
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.homeButtonEdge) private var homeButtonEdge
    /// This screen's whole size, measured on iPad only and handed down as
    /// `presentedScreenSize`. It stays nil on iPhone.
    @State private var size: CGSize?
    /// This screen's app-switcher card, for Settings/Sources on a
    /// phone; nil for an app's settings and on iPad, which get no
    /// card and no edge pause.
    @State private var cardSession: HomeBuiltInCardSession?
    /// Whether this screen took the quick bar's desktop edge away
    /// (see `MultitaskDockManager.presentedScreenCount`), so it
    /// gives back exactly what it took.
    @State private var countedForDock = false

    init(screen: HomePresentedScreen) {
        self.screen = screen
        _cardSession = State(initialValue: HomeBuiltInCardSession(screen: screen))
    }
    var body: some View {
        Group {
            switch screen {
            case .settings:
                SettingsView()
            case .sources:
                NCSourcesView()
            case .appSettings(let app):
                HomeAppSettingsScreen(app: app)
            }
        }
        // No Home button bar over Settings, Sources or App Settings: each
        // has its own in-page back/done control, as asked.
        .homeButtonBar(isShown: false, action: model.goHome)
        .background {
            if !SharedModel.isPhone {
                Color.clear
                    .ignoresSafeArea()
                    .onGeometryChange(for: CGSize.self, of: { $0.size }, action: sizeChanged)
            }
        }
        // Opaque, in the appearance the chosen theme resolves to. The hosting
        // view itself is also given an opaque system background by
        // HomeNativeZoomHost, so no safe-area strip is ever transparent.
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .preferredColorScheme(systemAppearance.isDark ? .dark : .light)
        .environment(\.presentedScreenSize, size)
        // A screen presented over the Home Screen doesn't keep the tint given
        // the window's root, so it's given again for buttons and links.
        .tint(AppAccent.color)
        .background {
            HomeNativeZoomHost(enabled: true, diagnosticLabel: diagnosticLabel,
                               onHold: holdHandler, onInstall: installHandler)
                .frame(width: 0, height: 0)
        }
        .onAppear {
            // The edges in here are this screen's — its driver's,
            // its back swipe's, and at a pause the cards' — never
            // the quick bar's desktop pan on the same window. The
            // ear is a view and is not touched.
            if !countedForDock, MultitaskDockManager.hasWindows {
                countedForDock = true
                MultitaskDockManager.shared.presentedScreenCount += 1
            }
            let model = model
            let screen = screen
            cardSession?.closeCover = { [weak model] in
                guard let model else { return }
                // Only this screen, and only while it still stands:
                // a teardown landing after the person already left
                // must not close whatever opened next.
                switch (screen, model.presentedScreen) {
                case (.settings, .settings?), (.sources, .sources?):
                    break
                default:
                    return
                }
                // Unanimated, under the cards: the zoom back into
                // the icon is for a hand going home, and this cover
                // is already covered whole.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { model.presentedScreen = nil }
            }
            cardSession?.screenDidAppear()
        }
        .onDisappear {
            HomeNativeZoomMirror.tearDownActive()
            if countedForDock {
                countedForDock = false
                MultitaskDockManager.shared.presentedScreenCount =
                    max(0, MultitaskDockManager.shared.presentedScreenCount - 1)
            }
            cardSession?.screenDidDisappear()
        }

    }

    /// The edge pause, when this screen has a card; nil is what
    /// leaves the driver never dwelling.
    private var holdHandler: (() -> Bool)? {
        guard let cardSession else { return nil }
        return { cardSession.hold() }
    }

    private var installHandler: ((UIViewController?, UIWindow) -> Void)? {
        guard let cardSession else { return nil }
        return { controller, window in
            cardSession.note(controller: controller, window: window)
        }
    }

    private func sizeChanged(_ newSize: CGSize) {
        size = newSize
    }

    /// Every screen over the Home Screen closes with the same two
    /// edges and the same driver, an app's settings included: it was
    /// the one cover left to the system's own left pan alone, with no
    /// right edge at all. The driver's own navigation check keeps a
    /// pushed page's left edge for going back, exactly as in Settings.
    private var diagnosticLabel: String {
        switch screen {
        case .settings: "settings"
        case .sources: "sources"
        case .appSettings: "appSettings"
        }
    }

}

/// Settings' or Sources' place in the app switcher, and the edge
/// pause that reaches it from inside. They ride the guest's own
/// driver already — same edges, same mathematics, a pushed page's
/// left edge left to the back swipe — so the pause is the driver's
/// and only the answer differs: there is no window to name in
/// front and no shielded, frozen entrance to ask the switcher for
/// (`HomeAppSwitcher.show()` is the desktop's), so this stands the
/// frozen screen under the cards and a touch shield over them
/// itself, for exactly as long as the guest's teardown needs its
/// own. Said plainly, what that cannot give: the front card takes
/// the desktop's entrance, not a shrink from where the hand held
/// this screen — no source rect reaches `show()` — and which card
/// stands in front is the switcher's ordering, with this screen
/// noted freshest the instant before. A `show(frontBuiltIn:)`
/// beside the guest's is the way to both, and this class is where
/// it would be called from.
///
/// The picture is taken once the opening has really landed — no
/// coordinator standing, not being presented or dismissed — never
/// mid-zoom, where it would card a half-transparent screen, and
/// again at the pause itself, in the cover's own bounds, so the
/// card is the page the hand paused on rather than the root it
/// opened at. A normal swipe home is not re-pictured: a hierarchy
/// draw at touch-down or in the began the system anchors on is a
/// hitch in the accepted swipe, so a screen left from a subpage
/// can card the page it settled on until it is next opened or
/// paused in. Main thread whole, like the driver that calls it.
final class HomeBuiltInCardSession {
    // Set whole in the initializer, which refuses an app's
    // settings and an iPad; defaulted so that refusal never has
    // to stand on uninitialized storage.
    private(set) var id = ""
    private var title = ""
    private var isSettings = false
    /// Takes this cover down unanimated, if it is still this
    /// screen standing. The view's, because the model is.
    var closeCover: (() -> Void)?

    private weak var controller: UIViewController?
    private weak var hostWindow: UIWindow?
    /// The opening landed and the card was noted. A pause before
    /// that is refused whole and the swipe goes on: a cover still
    /// growing has no settled picture, and its coordinator is the
    /// entrance's, not a dismissal's to wait on.
    private var isSettled = false
    private var isGone = false
    /// The cards stand over this cover and it is being taken down
    /// under them. Never cleared on the way through — this session
    /// dies with its screen — only when the switcher refuses.
    private var switcherPending = false
    private var frozenWindow: UIWindow?
    private var shieldWindow: UIWindow?

    init?(screen: HomePresentedScreen) {
        guard SharedModel.isPhone else { return nil }
        switch screen {
        case .settings:
            id = "settings"
            title = "lc.tabView.settings".loc
            isSettings = true
        case .sources:
            id = "sources"
            title = "nc.sources.title".loc
            isSettings = false
        case .appSettings:
            return nil
        }
    }

    /// Who was presented and where, from the zoom host each time it
    /// attaches. Weak, both: the cover's life is SwiftUI's.
    func note(controller: UIViewController?, window: UIWindow) {
        if let controller { self.controller = controller }
        hostWindow = window
    }

    func screenDidAppear() {
        isGone = false
        scheduleSettledCapture(attempt: 0)
    }

    func screenDidDisappear() {
        // The card stays noted — that is the point of it — and a
        // teardown under the cards keeps its own strong hold on
        // this session through its polls, so nothing here takes
        // the frozen screen or the shield down early.
        isGone = true
    }

    // MARK: The card's picture

    /// The desktop icon's own artwork, in the appearance the icons
    /// are in now — read at note time, so a theme changed inside
    /// Settings cards the icon the desktop then shows.
    private var icon: UIImage? {
        let image = isSettings
            ? HomeSettingsArtwork.image(isDark: LCAppearance.isDarkIcon)
            : HomeSourcesArtwork.image(isDark: LCAppearance.isDarkIcon)
        return image.size.width > 0 && image.size.height > 0 ? image : nil
    }

    /// This screen in its own bounds, whatever the system has
    /// scaled its container to: a hierarchy draw, not a screen
    /// capture, at twice rather than the panel's three times — a
    /// card is 0.70 of the width, and the third scale is memory
    /// and draw time for pixels no card shows.
    private func capture() -> UIImage? {
        guard let view = controller?.viewIfLoaded,
              view.bounds.width >= 8, view.bounds.height >= 8 else { return nil }
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = min(2, format.scale)
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: view.bounds, format: format)
        return renderer.image { _ in
            _ = view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
    }

    private func noteCard(picture: UIImage?) {
        HomeAppSwitcher.noteBuiltIn(id: id, title: title, icon: icon, picture: picture)
    }

    /// Asked until the opening has landed, then pictured once.
    /// The first ask is past the zoom; the rest cover a slow
    /// entrance, a swipe already under a finger, and a controller
    /// the host had not named yet. Bounded: a screen whose
    /// coordinator never clears keeps no card rather than a timer
    /// for its whole life, and its edges simply never pause.
    private func scheduleSettledCapture(attempt: Int) {
        let delay: TimeInterval = attempt == 0 ? 0.75 : 0.25
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, !self.isGone, !self.isSettled, !self.switcherPending
            else { return }
            if let controller = self.controller,
               controller.viewIfLoaded?.window != nil,
               controller.transitionCoordinator == nil,
               !controller.isBeingPresented, !controller.isBeingDismissed {
                self.isSettled = true
                let picture = self.capture()
                self.noteCard(picture: picture)
                LCNavLog("[LCNav] built-in card noted id=%@ picture=%@ attempt=%d",
                         self.id, picture != nil ? "yes" : "MISSING", attempt)
                return
            }
            if attempt < 16 { self.scheduleSettledCapture(attempt: attempt + 1) }
        }
    }

    // MARK: The pause, from inside

    /// The hand stopped, well in, on either edge — the left only
    /// ever at level 1, the right at any level, both by who
    /// claimed the touch. The order is the guest's: the screen as
    /// this instant has it, frozen whole under where the cards
    /// will stand; a shield over them, so no card answers over a
    /// cover still springing back; the cards; and only a switcher
    /// really standing answers true, which is what cancels the
    /// driver at rest under them. A refusal takes both windows
    /// back down and the swipe goes on under the same finger,
    /// exactly the accepted one.
    func hold() -> Bool {
        guard isSettled, !switcherPending, !isGone, !HomeAppSwitcher.isShown,
              let controller, let window = controller.viewIfLoaded?.window ?? hostWindow,
              let scene = window.windowScene else {
            LCNavLog("[LCNav] built-in hold refused id=%@ settled=%@ pending=%@ gone=%@ shown=%@",
                     id, isSettled ? "yes" : "no", switcherPending ? "yes" : "no",
                     isGone ? "yes" : "no", HomeAppSwitcher.isShown ? "yes" : "no")
            return false
        }
        // The page paused on, noted freshest, before anything
        // covers it. A draw that came back nothing keeps the card
        // already noted rather than blanking it.
        if let picture = capture() { noteCard(picture: picture) }
        let frozen = window.snapshotView(afterScreenUpdates: false)
        switcherPending = true
        if let frozen {
            let standing = makeWindow(scene: scene, level: 0.5)
            frozen.frame = window.bounds
            frozen.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            frozen.isUserInteractionEnabled = false
            standing.rootViewController?.view.addSubview(frozen)
            frozenWindow = standing
        }
        // Over the cards' own level, clear and whole: a disabled
        // window would hand its touches down, this swallows them.
        // The finger that paused was routed long before and simply
        // has to lift, as in a guest.
        shieldWindow = makeWindow(scene: scene, level: 2)
        guard HomeAppSwitcher.show() else {
            switcherPending = false
            takeDown(&shieldWindow)
            takeDown(&frozenWindow)
            LCNavLog("[LCNav] built-in hold refused id=%@: switcher would not show", id)
            return false
        }
        LCNavLog("[LCNav] built-in hold id=%@: cards up frozen=%@; waiting for the spring-back",
                 id, frozenWindow != nil ? "yes" : "no")
        pollForSettle(deadline: Date().addingTimeInterval(0.9))
        watchSwitcherGone()
        return true
    }

    /// The cards' own status bar, so a window standing over or
    /// under them for a second does not restyle it twice.
    private final class StandingController: UIViewController {
        override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    }

    private func makeWindow(scene: UIWindowScene, level: CGFloat) -> UIWindow {
        let window = UIWindow(windowScene: scene)
        window.windowLevel = UIWindow.Level(
            rawValue: UIWindow.Level.normal.rawValue + level)
        window.backgroundColor = .clear
        window.rootViewController = StandingController()
        window.isHidden = false
        return window
    }

    private func takeDown(_ window: inout UIWindow?) {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }

    /// The cancelled dismissal settling under the cards, the
    /// guest's poll in this cover's terms: no coordinator and
    /// nothing being dismissed is the spring-back landed, or no
    /// system interaction ever took the swipe. The deadline is the
    /// deadline either way — the shield must not stand over cards
    /// nobody can reach. This session held whole for the poll's
    /// life: its screen goes away under the cards, and a weak self
    /// gone with it would leave the shield up for good.
    private func pollForSettle(deadline: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            guard self.switcherPending else { return }
            let settled = self.controller == nil
                || (self.controller?.transitionCoordinator == nil
                    && self.controller?.isBeingDismissed != true)
            if settled || Date() >= deadline {
                LCNavLog("[LCNav] built-in hold settle id=%@ settled=%@ deadline=%@",
                         self.id, settled ? "yes" : "no",
                         Date() >= deadline ? "hit" : "no")
                self.closeCover?()
                self.pollForCoverGone(deadline: Date().addingTimeInterval(0.6))
            } else {
                self.pollForSettle(deadline: deadline)
            }
        }
    }

    /// The shield comes off only once the cover is really out of
    /// its window — SwiftUI takes a turn over an unanimated
    /// dismissal, and a card tapped inside that turn would present
    /// into a presentation half gone — or at the deadline, when a
    /// cover still standing is one nobody here can move and the
    /// cards must answer anyway.
    private func pollForCoverGone(deadline: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let gone = self.controller?.viewIfLoaded?.window == nil
            if gone || Date() >= deadline {
                LCNavLog("[LCNav] built-in hold teardown id=%@ coverGone=%@; cards live",
                         self.id, gone ? "yes" : "no")
                self.takeDown(&self.shieldWindow)
            } else {
                self.pollForCoverGone(deadline: deadline)
            }
        }
    }

    /// The frozen screen stands under the cards for exactly their
    /// life: the switcher clears its window as its dismissal
    /// starts, so this takes the frozen picture down under the
    /// fade and the desktop — or the app a card opened — is what
    /// the fade reveals. Asked at the guest poll's cadence, so a
    /// switcher put up again cannot inherit a stale backdrop.
    private func watchSwitcherGone() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            if HomeAppSwitcher.isShown {
                self.watchSwitcherGone()
            } else {
                self.takeDown(&self.frozenWindow)
                self.takeDown(&self.shieldWindow)
            }
        }
    }
}
