//
//  HomePresentedScreenView.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The screen open over the Home Screen: Ncontainer's Settings, or an app's
/// settings. The Home button at the bottom goes back to the Home Screen from
/// any of its pages, or on an iPad, beside the edge the iPad's own Home
/// button is on as it's turned. Settings on an iPad wide enough for its
/// sidebar shows the button at the bottom of the sidebar instead, while that
/// edge is the bottom.
struct HomePresentedScreenView: View {
    /// Which screen to show.
    let screen: HomePresentedScreen
    /// Whether the door this screen rose from had the status bar
    /// hidden (a folder open, edit mode): the bar stays hidden
    /// until the cover settles, then fades in once, as a guest
    /// cover's does, instead of flashing back over the folder
    /// the moment the zoom begins.
    var startsWithStatusBarHidden = false

    @Environment(HomeScreenModel.self) private var model
    @Environment(SystemAppearance.self) private var systemAppearance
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
    /// The cover has settled and the bar it kept hidden may show.
    /// Reset whenever a hidden-bar door raises the screen again,
    /// since SwiftUI can keep this view's state across
    /// presentations (as `cardSession`'s keeping shows).
    @State private var statusBarRevealed = false

    init(screen: HomePresentedScreen, startsWithStatusBarHidden: Bool = false) {
        self.screen = screen
        self.startsWithStatusBarHidden = startsWithStatusBarHidden
        // This cover is the note's consumer, guest or built-in
        // alike: taken here, it cannot stand over to hide the bar
        // under a later guest. What it said already stands in
        // `startsWithStatusBarHidden`, read by the presentation
        // before this init, so taking it loses nothing even where
        // SwiftUI builds this value and does not install it.
        LCZoomCoverState.shared.consumeNextCoverStatusBarHidden()
        _cardSession = State(initialValue: HomeBuiltInCardSession(screen: screen))
    }
    var body: some View {
        Group {
            // On a phone, Settings and Sources are the kept
            // screens (HomeBuiltInScreenKeepAlive): the cover
            // borrows the one hierarchy each lives in, so an edge
            // swipe home or a pause into the cards leaves the page
            // standing where it was, and only the card swiped away
            // starts it over. An iPad has no card to say that with
            // and keeps the plain screen; an app's settings is a
            // different app every time and is never kept.
            switch screen {
            case .settings:
                if SharedModel.isPhone {
                    HomeBuiltInKeptScreenView(screen: screen)
                } else {
                    SettingsView()
                }
            case .sources:
                if SharedModel.isPhone {
                    HomeBuiltInKeptScreenView(screen: screen)
                } else {
                    NCSourcesView()
                }
            case .addOn(let id):
                if SharedModel.isPhone {
                    HomeBuiltInKeptScreenView(screen: screen)
                } else {
                    // No card on an iPad, so no keeping either,
                    // as Settings and Sources stand plain there:
                    // the builder is called for this cover, and
                    // the page it makes lives and goes with it.
                    HomeAddOnPageView(pageID: id)
                }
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
        .homeStatusBarHidden(startsWithStatusBarHidden && !statusBarRevealed)
        .onChange(of: startsWithStatusBarHidden, initial: true) { _, startsHidden in
            if startsHidden {
                statusBarRevealed = false
            }
        }
        .environment(\.presentedScreenSize, size)
        // A screen presented over the Home Screen doesn't keep the tint given
        // the window's root, so it's given again for buttons and links.
        .tint(AppAccent.color)
        .background {
            HomeNativeZoomHost(enabled: true, diagnosticLabel: diagnosticLabel,
                               onHold: holdHandler,
                               onHoldArmedMoved: holdMovedHandler,
                               onCrossPageClose: crossPageHandler,
                               onInstall: installHandler)
                .frame(width: 0, height: 0)
            // Notes this cover's transition to the wallpaper layer,
            // so the wallpaper enlarges and settles back on the
            // system zoom's own progress, kept and plain screens
            // alike.
            HomeCoverTransitionProbe(screenID: screen.id)
                .frame(width: 0, height: 0)
            // The settled signal for the bar above: a controller
            // of no size whose `viewDidAppear` is the entrance
            // landed, where SwiftUI's `onAppear` is only it
            // beginning. Only standing where a bar is being kept.
            if startsWithStatusBarHidden {
                HomePresentedStatusBarProbe {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        statusBarRevealed = true
                    }
                }
                .frame(width: 0, height: 0)
            }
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
            let session = cardSession
            // Currency is the session's to claim in
            // `screenDidAppear`, where it can tell its own
            // presentation from a stale view re-appearing
            // after a card ask; claimed here, unconditionally,
            // a stale appearance stole currency from the
            // presentation actually standing.
            cardSession?.closeCover = { [weak model, weak session] generation in
                // Only the presentation that armed the poll may
                // close the screen, by generation, not by
                // session identity alone: `cardSession` is
                // `@State` and SwiftUI can keep the one session
                // across presentations, so a previous
                // presentation's teardown landing after a
                // card tap already stood a fresh presentation
                // of this same screen found the same session
                // current, nil-ed the state here, and the cover
                // modifier's change then dismissed that fresh
                // screen whole -- card tapped, screen shown,
                // desktop. The teardown carries the generation its
                // hold captured; a newer presentation advanced
                // it (`advancePresentationGeneration`), and a
                // generation that no longer stands is dropped
                // whole, whoever's closure this now is.
                guard let model, let session, session.isCurrent,
                      generation == session.presentationGeneration else {
                    // Stale, so the state is not this teardown's to
                    // nil -- a newer ask owns it, and nil-ing it
                    // here was the flash that closed that ask.
                    // One cover slot stands for every door, so
                    // there is no superseded hosting beside the
                    // newer ask to take down: the teardown simply
                    // drops, and the cover the state names is
                    // the newer ask's own.
                    return
                }
                // Only this screen, and only while it still stands:
                // a teardown landing after the person already left
                // must not close whatever opened next. The id is
                // the screen's own -- Settings', Sources', an
                // AddOn page's -- and a session stands only for
                // those, never an app's settings.
                guard model.presentedScreen?.id == screen.id else {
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
            HomeNativeZoomMirror.tearDownActive(
                label: diagnosticLabel,
                controller: cardSession?.coverController)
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
    private var holdHandler: ((CGFloat, LCEdgeSide?) -> Bool)? {
        guard let cardSession else { return nil }
        return { scale, edge in cardSession.hold(driverScale: scale, edge: edge) }
    }

    private var holdMovedHandler: ((CGFloat, CGRect?) -> Void)? {
        guard let cardSession else { return nil }
        return { _, rect in cardSession.noteHeldRect(rect) }
    }

    /// The cross-page close, for a screen with a session to
    /// picture and take itself down; an app's settings has
    /// neither and keeps the system zoom whole.
    private var crossPageHandler: ((CGRect?) -> Bool)? {
        guard let cardSession else { return nil }
        return { rect in cardSession.crossPageClose(from: rect) }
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
        case .addOn: screen.id
        case .appSettings: "appSettings"
        }
    }

}

/// Says when a built-in cover's entrance has landed, for the status
/// bar it kept hidden on the way in. A controller of no size in the
/// cover's background, as `HomeCoverTransitionProbe` stands there:
/// its `viewDidAppear` is the presentation finished -- an unanimated
/// card door's at once, a zoom's when it lands, a spring-back's when
/// it is back -- where the SwiftUI view's `onAppear` fires as the
/// entrance begins and would hand the bar back over the folder
/// mid-zoom. Reappearing from under a sheet says it again, to a bar
/// already showing. No timer stands behind it.
private struct HomePresentedStatusBarProbe: UIViewControllerRepresentable {
    var onSettled: () -> Void

    func makeUIViewController(context: Context) -> ProbeViewController {
        let controller = ProbeViewController()
        controller.onSettled = onSettled
        return controller
    }

    func updateUIViewController(_ controller: ProbeViewController, context: Context) {
        controller.onSettled = onSettled
    }

    final class ProbeViewController: UIViewController {
        var onSettled: (() -> Void)?

        override func loadView() {
            let view = UIView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            self.view = view
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onSettled?()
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
    /// Which screen this session stands for, for its card's
    /// icon: the two built-ins' artwork follows the icons'
    /// appearance at note time, an AddOn page's is the
    /// artwork it registered with.
    private enum Kind {
        case settings
        case sources
        case addOn(UIImage?)
    }
    private var kind = Kind.settings
    /// Takes this cover down unanimated, if it is still this
    /// screen standing. The view's, because the model is.
    /// Handed the generation the teardown's hold captured, so a
    /// poll armed by a previous presentation of this screen
    /// is recognisably stale even where SwiftUI kept this
    /// very session (and this very closure's screen) across
    /// the two presentations.
    var closeCover: ((Int) -> Void)?

    private weak var controller: UIViewController?
    /// Which cover this session stands for, so its disappear can
    /// tear down its own mirror and never the same-label screen
    /// reopened from its card in the meantime.
    var coverController: UIViewController? { controller }
    private weak var hostWindow: UIWindow?
    /// The opening landed and the card was noted. A pause before
    /// that is refused whole and the swipe goes on: a cover still
    /// growing has no settled picture, and its coordinator is the
    /// entrance's, not a dismissal's to wait on.
    private var isSettled = false
    private var isGone = false
    /// The presentation generation this session was born
    /// under: the ask that raised its presentation had
    /// already advanced the token (the card door's
    /// `presentFromCard`, the icon door's `present`), so a session born
    /// at the standing generation is that presentation's,
    /// and one born under an older generation is a previous
    /// presentation's, however late its appearance reports
    /// land. Re-stamped where a kept session appears for a
    /// fresh presentation (`screenDidAppear`).
    private var bornGeneration = 0
    /// The cards stand over this cover and it is being taken down
    /// under them. Never cleared on the way through — this session
    /// dies with its screen — only when the switcher refuses.
    private var switcherPending = false
    /// The teardown armed under the cards, by generation:
    /// settled once by the transition coordinator's
    /// completion (or the one bounded fallback), released
    /// once by the cover's disappearance report (or the
    /// same fallback). No poll stands between.
    private var teardownGeneration: Int?
    private var teardownSettled = false
    /// The last picture noted for this screen's card -- the
    /// settled capture, or the slow slide's. A cross-page
    /// close shrinks this standing picture; it captures
    /// nothing of its own.
    private var standingPicture: UIImage?

    init?(screen: HomePresentedScreen) {
        guard SharedModel.isPhone else { return nil }
        switch screen {
        case .settings:
            id = "settings"
            title = "lc.tabView.settings".loc
            kind = .settings
        case .sources:
            id = "sources"
            title = "nc.sources.title".loc
            kind = .sources
        case .addOn(let pageID):
            id = screen.id
            title = LCAddOnPages.title(id: pageID)
            kind = .addOn(LCAddOnPages.icon(id: pageID))
        case .appSettings:
            return nil
        }
        bornGeneration = Self.generationByID[id] ?? 0
    }

    /// The session now standing for each built-in id, weak:
    /// a fresh presentation's session replaces the previous
    /// one's here at its appearance, which is what makes a
    /// late teardown from the old session recognisably stale
    /// (`closeCover` above).
    private static var currentByID: [String: WeakSession] = [:]
    private final class WeakSession {
        weak var session: HomeBuiltInCardSession?
        init(_ session: HomeBuiltInCardSession) { self.session = session }
    }
    var isCurrent: Bool { Self.currentByID[id]?.session === self }
    func noteCurrent() { Self.currentByID[id] = WeakSession(self) }

    /// The presentation generation standing for each built-in
    /// id: a token advanced by presentation asks alone —
    /// the card door's ask (`presentFromCard`) and the icon
    /// door's ask (`HomeScreenModel.present`) -- never by an appearance
    /// report. An appearance advancing it made a stale view
    /// re-appearing after a card tap look like the fresh
    /// presentation itself: it stole session currency,
    /// answered the grown card's waiter standing, and its
    /// disappearance then answered the next waiter NO, all
    /// under a generation it had just minted. A hold
    /// captures the generation standing when it arms its
    /// teardown; the poll hands that capture to
    /// `closeCover`, which drops it where a newer ask has
    /// advanced the token since. Per id, so Settings' fresh
    /// presentation never invalidates Sources' poll, and
    /// monotonic, so no later presentation can ever re-stand
    /// an old teardown's token. Main thread whole, like every
    /// door that touches it.
    private static var generationByID: [String: Int] = [:]
    var presentationGeneration: Int { Self.generationByID[id] ?? 0 }
    static func currentGeneration(id: String) -> Int {
        generationByID[id] ?? 0
    }
    static func advancePresentationGeneration(id: String) {
        let generation = (generationByID[id] ?? 0) + 1
        generationByID[id] = generation
    }

    /// The newest hold armed for each id, by the generation
    /// it captured. A stale poll whose generation a newer
    /// hold has superseded drops whole — the newer hold's
    /// own poll owns the cards' teardown release — where a
    /// stale poll with no newer hold behind it still runs
    /// its release (only its `closeCover` is dropped), so
    /// stage work queued behind the old cover's teardown is
    /// never stranded by the token that protects the screen.
    private static var latestHoldGenerationByID: [String: Int] = [:]
    private func captureHoldGeneration() -> Int {
        let generation = presentationGeneration
        Self.latestHoldGenerationByID[id] = generation
        return generation
    }
    private func teardownSuperseded(by generation: Int) -> Bool {
        generation != presentationGeneration
            && (Self.latestHoldGenerationByID[id] ?? generation) > generation
    }

    /// Who was presented and where, from the zoom host each time it
    /// attaches. Weak, both: the cover's life is SwiftUI's.
    func note(controller: UIViewController?, window: UIWindow) {
        if let controller {
            self.controller = controller
        }
        hostWindow = window
    }

    func screenDidAppear() {
        // An appearance is a report, not an ask: it advances
        // nothing. One cover slot stands for every door, so
        // an appearance is this presentation's own, whichever
        // door asked: a session kept across presentations
        // re-stamps to the generation that ask advanced to
        // and claims it whole. (The stale re-appearance this
        // once refused was the card presenter's second
        // presentation beside the cover; with one slot there
        // is no second presentation to steal currency from.)
        if bornGeneration != presentationGeneration {
            bornGeneration = presentationGeneration
        }
        noteCurrent()
        // No teardown from an appearance report: appearing is
        // not proof a cancelled dismissal landed, and tearing
        // down here would arm the desktop shrink while the
        // system still holds its geometry. The teardown is
        // the only road under the cards; the reset below is
        // #97's, for a session kept across presentations.
        isGone = false
        // A session SwiftUI kept across presentations must not
        // carry a finished teardown into the next one: a stuck
        // `switcherPending` refused every later pause whole,
        // and the release sprang back to full screen.
        switcherPending = false
        lastHeldRect = nil
        HomeAppSwitcher.noteBuiltInOnScreen(id: id, source: "session appear")
        scheduleSettledCapture(attempt: 0, generation: bornGeneration)
    }

    func screenDidDisappear() {
        // Cards take touches only once the disappearance report
        // proves this cover out of its window (or its deadline
        // lands), never on this report alone.
        // The card stays noted — that is the point of it — and a
        // teardown under the cards keeps its own strong hold on
        // this session through its teardown, so nothing here takes
        // the still-and-blur ground down early.
        isGone = true
        // The cover is out of its window: the cards'
        // shield comes off on this report, not on a poll
        // asking after it.
        releaseCardsIfTeardownArmed()
        // Only this presentation's own disappearance is said
        // through the switcher's door. A previous
        // presentation's report landing after a card ask --
        // born under an older generation, or no longer the
        // current session -- must not clear the on-screen
        // set or answer the grown card's waiter NO over a
        // screen already arriving; it carried no identity
        // before, and that was the other half of the road
        // back to the desktop.
        guard bornGeneration == presentationGeneration, isCurrent else {
            return
        }
        // Off the glass, said through the switcher's own door:
        // a grown card still waiting on this screen's open is
        // told standing NO in this breath (see
        // `noteBuiltInOffScreen`), never left for a deadline.
        HomeAppSwitcher.noteBuiltInOffScreen(id: id, source: "session disappear")
    }

    // MARK: The card's picture

    /// The desktop icon's own artwork, in the appearance the icons
    /// are in now — read at note time, so a theme changed inside
    /// Settings cards the icon the desktop then shows.
    private var icon: UIImage? {
        let image: UIImage? = switch kind {
        case .settings:
            HomeSettingsArtwork.image(isDark: LCAppearance.isDarkIcon)
        case .sources:
            HomeSourcesArtwork.image(isDark: LCAppearance.isDarkIcon)
        case .addOn(let artwork):
            artwork
        }
        guard let image, image.size.width > 0, image.size.height > 0 else {
            return nil
        }
        return image
    }

    /// This screen in its own bounds, whatever the system has
    /// scaled its container to: a hierarchy draw, not a screen
    /// capture, at twice rather than the panel's three times — a
    /// card is 0.70 of the width, and the third scale is memory
    /// and draw time for pixels no card shows. The synchronous
    /// door, for the hold alone, where the picture is owed
    /// in this breath; the settled capture
    /// below takes the cheaper road. Timed in the log either
    /// way: this draw on the main thread is the hitch a fast
    /// second-level tap used to meet.
    private func capture(_ label: String) -> UIImage? {
        guard let view = controller?.viewIfLoaded,
              view.bounds.width >= 8, view.bounds.height >= 8 else { return nil }
        let started = CACurrentMediaTime()
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = min(2, format.scale)
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: view.bounds, format: format)
        let image = renderer.image { _ in
            _ = view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
        LCNavLog("[LCNav] built-in capture id=%@ kind=%@ ms=%.1f picture=%@",
                 id, label, (CACurrentMediaTime() - started) * 1000,
                 image.size.width >= 8 ? "yes" : "MISSING")
        return image
    }

    /// The settled capture, off the hierarchy draw: the
    /// compositor's own replica (`snapshotView`) pictured
    /// into the image instead of the whole SwiftUI graph
    /// redrawn on the main thread at twice scale -- that
    /// draw, landing 0.4s after appear, was main-thread work
    /// a fast tap into a second-level page queued behind.
    /// The replica is what is already on the glass, so the
    /// card shows the screen as it stands; where no replica
    /// can be had, the hierarchy draw answers as before.
    private func captureSettled() -> UIImage? {
        guard let view = controller?.viewIfLoaded,
              view.bounds.width >= 8, view.bounds.height >= 8 else { return nil }
        guard let replica = view.snapshotView(afterScreenUpdates: false) else {
            return capture("settled-fallback")
        }
        let started = CACurrentMediaTime()
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = min(2, format.scale)
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: view.bounds, format: format)
        let image = renderer.image { _ in
            _ = replica.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
        LCNavLog("[LCNav] built-in capture id=%@ kind=settled-snapshot ms=%.1f picture=%@",
                 id, (CACurrentMediaTime() - started) * 1000,
                 image.size.width >= 8 ? "yes" : "MISSING")
        return image
    }

    private func noteCard(picture: UIImage?) {
        if let picture { standingPicture = picture }
        HomeAppSwitcher.noteBuiltIn(id: id, title: title, icon: icon, picture: picture)
    }

    /// Asked until the opening has landed, then pictured once.
    /// The first ask is past the zoom; the rest cover a slow
    /// entrance, a swipe already under a finger, and a controller
    /// the host had not named yet. Bounded: a screen whose
    /// coordinator never clears keeps no card rather than a timer
    /// for its whole life, and its edges simply never pause.
    private func scheduleSettledCapture(attempt: Int, generation: Int) {
        // The first ask past the zoom AND past the fast
        // tap: at 0.40s it fell where a hand already
        // reaching for a second-level row met it. 0.8s,
        // with the push-busy and transition guards below
        // still deferring it whole; a hand that pauses or
        // crosses pages before then captures synchronously
        // at that door, and a plain edge home before then
        // keeps the picture already noted.
        let delay: TimeInterval = attempt == 0 ? 0.80 : 0.12
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            // This presentation's capture alone: a previous
            // presentation's retry landing in this one could
            // picture (and mark settled) a screen it never
            // opened, and the fresh capture scheduled at this
            // appearance is the one that stands.
            guard let self, generation == self.presentationGeneration,
                  !self.isGone, !self.isSettled, !self.switcherPending
            else { return }
            if let controller = self.controller,
               controller.viewIfLoaded?.window != nil,
               controller.transitionCoordinator == nil,
               // Never inside a page's slide either: this picture
               // is a whole hierarchy drawn at twice scale, and
               // landing it in the first push's animation is main-thread
               // work the slide has to share its frames
               // with -- a fast tap's page, above all, whose push
               // now replays the instant the cover settles, right
               // where this capture was scheduled to fall. The
               // bounded retry below takes it once the page stands
               // (and cards that page, the better picture anyway).
               !Self.navigationTransitionRunning(in: controller),
               // And never on the store's word either: a push
               // queued for the first arrival's ready instant,
               // or run inside the last beat, is a slide this
               // draw must not share frames with -- the
               // coordinator check above is UIKit's answer
               // about a SwiftUI push, which is exactly the
               // answer that could not be trusted to have
               // stood up yet when this attempt fell.
               !(self.id == "settings"
                   ? SettingsNavigationStore.shared.isPushBusy
                   : self.id == "sources"
                       ? SourcesNavigationStore.shared.isPushBusy
                       : false),
               !controller.isBeingPresented, !controller.isBeingDismissed,
               // And never inside an edge swipe: a hand that
               // opens the screen and immediately swipes it home
               // met this capture mid-
               // gesture -- the hitch in the first edge home
               // after opening. The cover standing shrunk or
               // shifted in its window is that swipe; the retry
               // takes the picture once it stands whole again.
               Self.coverIsAtRest(controller) {
                self.isSettled = true
                let picture = self.captureSettled()
                self.noteCard(picture: picture)
                LCNavLog("[LCNav] built-in card noted id=%@ picture=%@ attempt=%d",
                         self.id, picture != nil ? "yes" : "MISSING", attempt)
                return
            }
            if attempt < 48 { self.scheduleSettledCapture(attempt: attempt + 1, generation: generation) }
        }
    }

    /// The cover fills its window whole: no edge dismissal is
    /// shrinking or shifting it right now.
    private static func coverIsAtRest(_ controller: UIViewController) -> Bool {
        guard let view = controller.viewIfLoaded,
              let window = view.window else { return false }
        let frame = view.convert(view.bounds, to: window)
        return frame.width >= window.bounds.width - 1
            && abs(frame.origin.x) <= 1 && abs(frame.origin.y) <= 1
    }

    /// Whether any navigation stack under this cover is mid-transition,
    /// asked once per capture attempt -- a walk of
    /// a handful of controllers, no observer standing.
    private static func navigationTransitionRunning(in controller: UIViewController) -> Bool {
        // Any controller's coordinator, not the navigation
        // controller's alone: a push's coordinator stands on
        // the pages being moved whether or not it stands on
        // the stack moving them.
        if controller.transitionCoordinator != nil { return true }
        return controller.children.contains { navigationTransitionRunning(in: $0) }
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
    /// The hand's last held geometry, as the guest's: the card
    /// starts here, never from a spring-back already running.
    private var lastHeldRect: CGRect?

    func noteHeldRect(_ rect: CGRect?) {
        // The driver's own geometry, as the guest's: the
        // presentation layers answered the full screen.
        // Nil clears, as the guest's: this pause has no
        // geometry, and the previous pause's rect -- perhaps
        // from the opposite edge -- must not start this card.
        if let rect, rect.width > 8, rect.height > 8 {
            lastHeldRect = rect
        } else {
            lastHeldRect = nil
        }
    }

    func hold(driverScale: CGFloat, edge: LCEdgeSide?) -> Bool {
        // Not `isSettled` besides: its bounded fallback can run out
        // (a coordinator that never clears, a controller named
        // late), and then every pause this screen ever offered
        // was refused and the release sprang back — Settings
        // hard to pause in, where a guest was not. The picture
        // is captured and the card noted right here either way,
        // so a screen standing in a window is enough.
        guard !switcherPending, !isGone, !HomeAppSwitcher.isShown,
              let controller, let window = controller.viewIfLoaded?.window ?? hostWindow else {
            LCNavLog("[LCNav] built-in hold refused id=%@ settled=%@ pending=%@ gone=%@ shown=%@",
                     id, isSettled ? "yes" : "no", switcherPending ? "yes" : "no",
                     isGone ? "yes" : "no", HomeAppSwitcher.isShown ? "yes" : "no")
            return false
        }
        // The page paused on, noted freshest, before anything
        // covers it. A draw that came back nothing keeps the card
        // already noted rather than blanking it.
        if let picture = capture("hold") { noteCard(picture: picture) }
        // Where the hand holds the shrunken screen, presentation
        // layers first and never the full-screen model, so the
        // front card starts there and travels into its place —
        // the guest's entrance, not the desktop's in-from-the-left
        // one over a screen already held, which read as the pause
        // not answering the hand at all.
        var sourceRect: CGRect? = lastHeldRect
        lastHeldRect = nil
        var rectOrigin = "driver-math"
        if sourceRect == nil {
            rectOrigin = "driver-scale-centred"
            let scale = min(max(driverScale, 0.15), 1)
            let size = CGSize(width: window.bounds.width * scale,
                              height: window.bounds.height * scale)
            sourceRect = CGRect(x: window.bounds.midX - size.width / 2,
                                y: window.bounds.midY - size.height / 2,
                                width: size.width, height: size.height)
        }
        let shownRect = sourceRect ?? .zero
        LCNavLog("[LCNav] built-in hold source rect=%.0f,%.0f %.0fx%.0f driverScale=%.3f from=%@",
                 shownRect.origin.x, shownRect.origin.y, shownRect.width,
                 shownRect.height, driverScale, rectOrigin)
        switcherPending = true
        guard HomeAppSwitcher.show(frontBuiltInID: id,
                                   sourceRect: sourceRect, edge: edge) else {
            switcherPending = false
            LCNavLog("[LCNav] built-in hold refused id=%@: switcher would not show", id)
            return false
        }
        // Hidden in the cards' own transaction, as the guest's
        // cover: the spring-back runs on a hidden view.
        HomeAppSwitcher.quarantineCover(controller.viewIfLoaded)
        // The token this hold's poll may close under, captured
        // where the poll is armed: any fresh presentation of
        // this screen from here advances it and this teardown's
        // close is dropped, however long the poll outlives
        // the cards it was armed under.
        let generation = captureHoldGeneration()
        LCNavLog("[LCNav] built-in hold id=%@: cards up, cover quarantined; waiting for the spring-back generation=%d", id, generation)
        armTeardown(generation: generation)
        return true
    }

    /// Home to a page this screen's icon is not on, the guest's
    /// close in this cover's terms: the standing picture
    /// shrunk to the middle of the glass a third down and faded
    /// (`HomeCrossPageClose`), the cover hidden in the same
    /// transaction and taken down by the pause's own teardown
    /// underneath. Nothing is captured for it. False, nothing
    /// touched, when the icon is here or nobody can swear it
    /// is not, or with no standing picture: the system close
    /// then runs exactly as accepted.
    func crossPageClose(from rect: CGRect?) -> Bool {
        guard !switcherPending, !isGone, !HomeAppSwitcher.isShown,
              let rect, rect.width > 8, rect.height > 8,
              let controller,
              let window = controller.viewIfLoaded?.window ?? hostWindow,
              HomeCrossPageClose.isCrossPage(id),
              let image = standingPicture
        else { return false }
        switcherPending = true
        controller.viewIfLoaded?.isHidden = true
        let picture = UIImageView(image: image)
        picture.contentMode = .scaleToFill
        HomeCrossPageClose.animate(picture: picture, from: rect, in: window,
                                   hidingCover: controller.viewIfLoaded)
        LCNavLog("[LCNav] built-in cross-page close id=%@: standing picture shrinking to the middle, cover hidden", id)
        armTeardown(generation: captureHoldGeneration())
        return true
    }

    /// The cancelled dismissal settling under the cards:
    /// the transition coordinator's completion is the
    /// spring-back landed, said by the system itself; no
    /// coordinator and nothing being dismissed is no
    /// system interaction ever took the swipe, settled in
    /// the next breath. One bounded fallback covers a
    /// coordinator that never completes, so the shield
    /// never stands over cards nobody can reach. This
    /// session held whole until release: its screen goes
    /// away under the cards, and a weak self gone with it
    /// would leave the shield up for good.
    private func armTeardown(generation: Int) {
        teardownGeneration = generation
        teardownSettled = false
        if let coordinator = controller?.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { _ in
                self.settleTeardown(generation: generation)
            }
        } else if controller?.isBeingDismissed != true {
            DispatchQueue.main.async {
                self.settleTeardown(generation: generation)
            }
        }
        // The one bounded fallback, for a coordinator
        // that never completes or a dismissal with no
        // coordinator to ask.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            self.settleTeardown(generation: generation)
        }
    }

    private func settleTeardown(generation: Int) {
        guard switcherPending, teardownGeneration == generation,
              !teardownSettled else { return }
        // A newer hold owns the cards now: this teardown
        // drops whole rather than ending the newer cover's
        // quarantine on the old cover's clock.
        guard !teardownSuperseded(by: generation) else { return }
        teardownSettled = true
        LCNavLog("[LCNav] built-in hold settle id=%@ generation=%d", id, generation)
        HomeAppSwitcher.coverTeardownStarting()
        closeCover?(generation)
        // The shield comes off on the cover's
        // disappearance report; this bound only answers
        // a report that never lands.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            self.releaseCardsIfTeardownArmed()
        }
        if controller?.viewIfLoaded?.window == nil {
            releaseCardsIfTeardownArmed()
        }
    }

    private func releaseCardsIfTeardownArmed() {
        guard teardownSettled, let generation = teardownGeneration else { return }
        guard !teardownSuperseded(by: generation) else { return }
        teardownGeneration = nil
        teardownSettled = false
        LCNavLog("[LCNav] built-in hold teardown id=%@; cards live", id)
        HomeAppSwitcher.enableInteraction()
    }

}
