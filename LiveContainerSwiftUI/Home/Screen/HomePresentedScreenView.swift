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

    init(screen: HomePresentedScreen) {
        self.screen = screen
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
                    HomeBuiltInKeptScreenView(isSettings: true)
                } else {
                    SettingsView()
                }
            case .sources:
                if SharedModel.isPhone {
                    HomeBuiltInKeptScreenView(isSettings: false)
                } else {
                    NCSourcesView()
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
                // presentation's settle poll landing after a
                // card tap already stood a fresh presentation
                // of this same screen found the same session
                // current, nil-ed the state here, and the cover
                // modifier's change then dismissed that fresh
                // screen whole -- card tapped, screen shown,
                // desktop. The poll carries the generation its
                // hold captured; a newer presentation advanced
                // it (`advancePresentationGeneration`), and a
                // generation that no longer stands is dropped
                // whole, whoever's closure this now is.
                guard let model, let session, session.isCurrent,
                      generation == session.presentationGeneration else {
                    // Stale, so the state is not this poll's to
                    // nil -- a newer ask owns it, and nil-ing it
                    // here was the flash that closed that ask.
                    // But the hosting this poll was armed over
                    // may still stand: the state can move from
                    // this screen to this same screen (an icon
                    // tap over the dismissing hosting) with no
                    // change for the cover modifier to answer,
                    // and while that hosting stands the cover
                    // stands aside and the newer ask opens
                    // nothing. So the superseded hosting is
                    // still dismissed, by generation, and only
                    // the nil-ing is skipped; its dismissal
                    // then clears ownership observably and the
                    // cover presents the newer ask.
                    LCCardLog.log("closeCover stale generation id=\(screen.id) poll=\(generation) current=\(session?.presentationGeneration ?? -1) sessionCurrent=\(session?.isCurrent == true) state=\(model?.presentedScreen?.id ?? "nil"): dismissing superseded hosting, state kept")
                    HomeCardScreenPresenter.dismissIfStanding(
                        supersededByGeneration: generation, id: screen.id)
                    return
                }
                LCCardLog.log("closeCover accepted: id=\(screen.id) generation=\(generation) state=\(model.presentedScreen?.id ?? "nil")")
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
    /// Handed the generation the poll's hold captured, so a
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
    /// already advanced the token (the card presenter's
    /// issue, the icon door's `present`), so a session born
    /// at the standing generation is that presentation's,
    /// and one born under an older generation is a previous
    /// presentation's, however late its appearance reports
    /// land. Re-stamped only where a kept session appears
    /// for a presentation no card ask owns (`screenDidAppear`).
    private var bornGeneration = 0
    /// The cards stand over this cover and it is being taken down
    /// under them. Never cleared on the way through — this session
    /// dies with its screen — only when the switcher refuses.
    private var switcherPending = false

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
        bornGeneration = Self.generationByID[id] ?? 0
    }

    /// The session now standing for each built-in id, weak:
    /// a fresh presentation's session replaces the previous
    /// one's here at its appearance, which is what makes a
    /// late poll from the old session recognisably stale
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
    /// the card presenter's ask and issue
    /// (`HomeCardScreenPresenter`) and the icon door's ask
    /// (`HomeScreenModel.present`) -- never by an appearance
    /// report. An appearance advancing it made a stale view
    /// re-appearing after a card tap look like the fresh
    /// presentation itself: it stole session currency,
    /// answered the grown card's waiter standing, and its
    /// disappearance then answered the next waiter NO, all
    /// under a generation it had just minted. A hold
    /// captures the generation standing when it arms its
    /// settle poll; the poll hands that capture to
    /// `closeCover`, which drops it where a newer ask has
    /// advanced the token since. Per id, so Settings' fresh
    /// presentation never invalidates Sources' poll, and
    /// monotonic, so no later presentation can ever re-stand
    /// an old poll's token. Main thread whole, like every
    /// door that touches it.
    private static var generationByID: [String: Int] = [:]
    var presentationGeneration: Int { Self.generationByID[id] ?? 0 }
    static func currentGeneration(id: String) -> Int {
        generationByID[id] ?? 0
    }
    static func advancePresentationGeneration(id: String, reason: String) {
        let generation = (generationByID[id] ?? 0) + 1
        generationByID[id] = generation
        LCCardLog.log("presentation generation id=\(id) advanced to \(generation): \(reason)")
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
    private func pollSuperseded(by generation: Int) -> Bool {
        generation != presentationGeneration
            && (Self.latestHoldGenerationByID[id] ?? generation) > generation
    }

    /// Every cover/hosting controller this screen has stood
    /// in, weak, by id — the source signal the card
    /// presenter's doomed-chain read asks for: a chain link
    /// that is one of these is a built-in screen's own
    /// presentation, named by id, where a sheet or alert
    /// over the desktop is nobody's here and keeps the old
    /// reading whole. Kept past the session that noted it:
    /// the link that matters is exactly a previous
    /// presentation's, whose session may already be replaced.
    private static var coverControllersByID: [String: [WeakController]] = [:]
    private final class WeakController {
        weak var controller: UIViewController?
        init(_ controller: UIViewController) { self.controller = controller }
    }
    static func screenID(forCoverController controller: UIViewController) -> String? {
        for (id, controllers) in coverControllersByID
        where controllers.contains(where: { $0.controller === controller }) {
            return id
        }
        return nil
    }

    /// Who was presented and where, from the zoom host each time it
    /// attaches. Weak, both: the cover's life is SwiftUI's.
    func note(controller: UIViewController?, window: UIWindow) {
        if let controller {
            self.controller = controller
            // One controller, one screen: SwiftUI can stand a
            // new screen in a hosting it already had, and a
            // stale registration under the old id would name
            // this link for a screen it no longer shows.
            for otherID in Self.coverControllersByID.keys where otherID != id {
                Self.coverControllersByID[otherID]?.removeAll {
                    $0.controller == nil || $0.controller === controller
                }
            }
            var controllers = (Self.coverControllersByID[id] ?? [])
                .filter { $0.controller != nil }
            if !controllers.contains(where: { $0.controller === controller }) {
                controllers.append(WeakController(controller))
            }
            Self.coverControllersByID[id] = controllers
        }
        hostWindow = window
    }

    func screenDidAppear() {
        // An appearance is a report, not an ask: it advances
        // nothing. A session born under the standing
        // generation is this presentation's and claims it
        // whole below. A session born under an older one is
        // either kept across presentations and appearing for
        // the icon door's fresh cover -- no card ask owns or
        // has chained this id, so it re-stamps and claims --
        // or a previous presentation's view re-appearing
        // after a card ask already owns or has chained this
        // id, in which case it claims nothing: not currency,
        // not the on-screen set, not the waiter. That stale
        // claim was a whole road back to the desktop, and
        // the generation it used to mint here hid it.
        if bornGeneration != presentationGeneration {
            let cardAskStands = MainActor.assumeIsolated {
                HomeCardScreenPresenter.presentedScreenID == id
                    || HomeCardScreenPresenter.isPending(id: id)
            }
            guard !cardAskStands else {
                LCCardLog.log("screen session didAppear IGNORED stale id=\(id) born=\(bornGeneration) generation=\(presentationGeneration) gone=\(isGone) pending=\(switcherPending)")
                return
            }
            LCCardLog.log("screen session didAppear re-stamped id=\(id) born=\(bornGeneration) generation=\(presentationGeneration)")
            bornGeneration = presentationGeneration
        }
        noteCurrent()
        LC35CDebugLog.log("screen session didAppear id=\(id) gone=\(isGone) pending=\(switcherPending) born=\(bornGeneration) generation=\(presentationGeneration)")
        // No teardown from an appearance report: appearing is
        // not proof a cancelled dismissal landed, and tearing
        // down here would arm the desktop shrink while the
        // system still holds its geometry. The settle poll is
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
        // Main thread whole, as this class stands; the
        // presenter is main-actor isolated and the read is
        // said so, as the card-ask read above says it.
        MainActor.assumeIsolated {
            HomeCardScreenPresenter.notePresentAppeared(id: id)
        }
        scheduleSettledCapture(attempt: 0, generation: bornGeneration)
    }

    func screenDidDisappear() {
        LC35CDebugLog.log("screen session didDisappear id=\(id) pending=\(switcherPending) born=\(bornGeneration) generation=\(presentationGeneration) current=\(isCurrent)")
        // Cards take touches only once the cover-gone poll
        // proves this cover out of its window (or its deadline
        // lands), never on this report alone.
        // The card stays noted — that is the point of it — and a
        // teardown under the cards keeps its own strong hold on
        // this session through its polls, so nothing here takes
        // the still-and-blur ground down early.
        isGone = true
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
            LCCardLog.log("screen session didDisappear IGNORED stale id=\(id) born=\(bornGeneration) generation=\(presentationGeneration) current=\(isCurrent)")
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
        let image = isSettings
            ? HomeSettingsArtwork.image(isDark: LCAppearance.isDarkIcon)
            : HomeSourcesArtwork.image(isDark: LCAppearance.isDarkIcon)
        return image.size.width > 0 && image.size.height > 0 ? image : nil
    }

    /// This screen in its own bounds, whatever the system has
    /// scaled its container to: a hierarchy draw, not a screen
    /// capture, at twice rather than the panel's three times — a
    /// card is 0.70 of the width, and the third scale is memory
    /// and draw time for pixels no card shows. The synchronous
    /// door, for the hold and the cross-page close, where the
    /// picture is owed in this breath; the settled capture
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
                   : SourcesNavigationStore.shared.isPushBusy),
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
        // Not `isSettled` besides: its bounded poll can run out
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
        // this screen from here advances it and this poll's
        // close is dropped, however long the poll outlives
        // the cards it was armed under.
        let generation = captureHoldGeneration()
        LCNavLog("[LCNav] built-in hold id=%@: cards up, cover quarantined; waiting for the spring-back generation=%d", id, generation)
        pollForSettle(deadline: Date().addingTimeInterval(0.9), generation: generation)
        return true
    }

    /// Home to a page this screen's icon is not on, the guest's
    /// close in this cover's terms: the screen pictured as the
    /// hand left it (and noted for its card in the same breath),
    /// shrunk to the middle of the glass a third down and faded
    /// (`HomeCrossPageClose`), the cover hidden in the same
    /// transaction and taken down by the pause's own settle poll
    /// underneath. False, nothing touched, when the icon is here
    /// or nobody can swear it is not, or with no picture: the
    /// system close then runs exactly as accepted.
    func crossPageClose(from rect: CGRect?) -> Bool {
        guard !switcherPending, !isGone, !HomeAppSwitcher.isShown,
              let rect, rect.width > 8, rect.height > 8,
              let controller,
              let window = controller.viewIfLoaded?.window ?? hostWindow,
              HomeCrossPageClose.isCrossPage(id),
              let image = capture("cross-page")
        else { return false }
        noteCard(picture: image)
        switcherPending = true
        controller.viewIfLoaded?.isHidden = true
        let picture = UIImageView(image: image)
        picture.contentMode = .scaleToFill
        HomeCrossPageClose.animate(picture: picture, from: rect, in: window,
                                   hidingCover: controller.viewIfLoaded)
        LCNavLog("[LCNav] built-in cross-page close id=%@: picture shrinking to the middle, cover hidden", id)
        pollForSettle(deadline: Date().addingTimeInterval(0.9),
                      generation: captureHoldGeneration())
        return true
    }

    /// The cancelled dismissal settling under the cards, the
    /// guest's poll in this cover's terms: no coordinator and
    /// nothing being dismissed is the spring-back landed, or no
    /// system interaction ever took the swipe. The deadline is the
    /// deadline either way — the shield must not stand over cards
    /// nobody can reach. This session held whole for the poll's
    /// life: its screen goes away under the cards, and a weak self
    /// gone with it would leave the shield up for good.
    private func pollForSettle(deadline: Date, generation: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            guard self.switcherPending else { return }
            // A newer hold of a newer presentation owns the
            // cards now: this poll drops whole, release and
            // all, rather than ending the newer cover's
            // quarantine on the old cover's clock. Stale by
            // presentation alone, with no newer hold, it
            // runs on below and only its close is dropped
            // (`closeCover`), so the stage release this
            // teardown owes is still paid.
            guard !self.pollSuperseded(by: generation) else {
                LCCardLog.log("settle poll dropped: superseded id=\(self.id) poll=\(generation) current=\(self.presentationGeneration)")
                return
            }
            let settled = self.controller == nil
                || (self.controller?.transitionCoordinator == nil
                    && self.controller?.isBeingDismissed != true)
            if settled || Date() >= deadline {
                LCNavLog("[LCNav] built-in hold settle id=%@ settled=%@ deadline=%@ generation=%d",
                         self.id, settled ? "yes" : "no",
                         Date() >= deadline ? "hit" : "no", generation)
                LCCardLog.log("settle poll landing id=\(self.id) poll=\(generation) current=\(self.presentationGeneration) born=\(self.bornGeneration) settled=\(settled) switcherShown=\(HomeAppSwitcher.isShown)")
                HomeAppSwitcher.coverTeardownStarting()
                self.closeCover?(generation)
                self.pollForCoverGone(deadline: Date().addingTimeInterval(0.6),
                                      generation: generation)
            } else {
                self.pollForSettle(deadline: deadline, generation: generation)
            }
        }
    }

    /// The shield comes off only once the cover is really out of
    /// its window — SwiftUI takes a turn over an unanimated
    /// dismissal, and a card tapped inside that turn would present
    /// into a presentation half gone — or at the deadline, when a
    /// cover still standing is one nobody here can move and the
    /// cards must answer anyway.
    private func pollForCoverGone(deadline: Date, generation: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            // As the settle poll: a newer hold's poll owns
            // the release, and this one must not end its
            // quarantine early on a deadline the old cover
            // set.
            guard !self.pollSuperseded(by: generation) else {
                LCCardLog.log("cover-gone poll dropped: superseded id=\(self.id) poll=\(generation) current=\(self.presentationGeneration)")
                return
            }
            let gone = self.controller?.viewIfLoaded?.window == nil
            if gone || Date() >= deadline {
                LCNavLog("[LCNav] built-in hold teardown id=%@ coverGone=%@; cards live",
                         self.id, gone ? "yes" : "no")
                LCCardLog.log("cover-gone poll landing id=\(self.id) poll=\(generation) current=\(self.presentationGeneration) gone=\(gone) switcherShown=\(HomeAppSwitcher.isShown); enableInteraction")
                HomeAppSwitcher.enableInteraction()
            } else {
                self.pollForCoverGone(deadline: deadline, generation: generation)
            }
        }
    }

}
