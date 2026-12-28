//
//  HomeWidgetView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// What a widget shows, at its size, in Customize's style as the icons
/// take it -- Default in colour, Dark on its dark ground, Clear ghosted
/// over clear glass, Tinted in the one tint over tinted glass -- with
/// its corners rounded as iOS rounds widgets. The glass stands under
/// Clear and Tinted content only, sized by the content's own frame, so
/// the tile neither grows nor shrinks for it; Default and Dark have no
/// glass background and no glass edge, and no style lays glass over
/// the content, so nothing refracts, crops or swells it at its edges.
/// A stack's widgets sit one
/// above the next and swipe up and down, a page at a time, with dots at
/// the side while they move, as iOS's Smart Stack does.
struct HomeWidgetView: View {
    let widget: HomeWidget
    /// The widget's size on screen.
    let size: CGSize
    let cornerRadius: Double
    /// The widget showing at the top of a stack.
    @Binding var shownKind: HomeWidgetKind?
    /// How much smaller than an iPhone's the widget's content is drawn, as
    /// iPadOS draws a widget laid out at an iPhone's size, made smaller to
    /// fit its smaller places. 1 on iPhone.
    var contentScale = 1.0
    /// Whether the widget is in sight. One that isn't -- on a neighbouring
    /// page, or under a screen over the Home Screen -- keeps the picture it
    /// last drew instead of ticking (see `HomeWidgetTimelineSchedule`).
    /// Edit mode still counts as in sight: a clock there keeps ticking.
    var isVisible = true

    @Environment(\.homeIconStyle) private var style
    @State private var isScrolling = false

    var body: some View {
        let laidOut = CGSize(width: size.width / contentScale, height: size.height / contentScale)

        Group {
            if widget.isStack {
                stack(laidOut: laidOut)
            } else if let kind = widget.kinds.first {
                HomeWidgetContent(kind: kind, size: widget.size, frameSize: laidOut, isVisible: isVisible)
            }
        }
        .frame(width: laidOut.width, height: laidOut.height)
        // The content is laid out at exactly this size and clipped to
        // it before the style treatment or any scaling touches it, so
        // nothing in a widget -- a dial, a line of text -- can draw
        // past the tile and be cropped by the tile's own clip further
        // out. The treatment's glass is a background of this same
        // frame, at this same radius, so it takes the tile's size
        // exactly and adds nothing to it.
        .clipShape(.rect(cornerRadius: cornerRadius / contentScale, style: .continuous))
        .homeWidgetStyleTreatment(cornerRadius: cornerRadius / contentScale)
        .scaleEffect(contentScale)
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
        // The Home Screen's window stays dark for the status bar; a
        // widget draws in the scheme Customize's style resolved to --
        // Default light and Dark dark even against the phone's mode on
        // Always, Clear in the appearance showing, Tinted on its dark
        // ground -- the one answer AppIconAppearance resolved for the
        // icons, so widget and icons never disagree about the style.
        .environment(\.colorScheme, style.widgetColorScheme)
    }

    private func stack(laidOut size: CGSize) -> some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(widget.kinds) { kind in
                    HomeWidgetContent(kind: kind, size: widget.size, frameSize: size, isVisible: isVisible)
                        .frame(width: size.width, height: size.height)
                        .id(kind)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $shownKind)
        .modifier(StackScrollTracking(isScrolling: $isScrolling))
        .overlay(alignment: .trailing) {
            stackDots
                .opacity(isScrolling ? 1 : 0)
        }
    }

    /// One dot for each of a stack's widgets, the one showing brighter.
    private var stackDots: some View {
        let shown = shownKind ?? widget.kinds.first
        return VStack(spacing: HomeWidgetDesign.stackDotSpacing) {
            ForEach(widget.kinds) { kind in
                Circle()
                    .fill(.secondary)
                    .opacity(kind == shown ? 1 : 0.4)
                    .frame(width: HomeWidgetDesign.stackDotSize, height: HomeWidgetDesign.stackDotSize)
            }
        }
        .padding(.trailing, HomeWidgetDesign.stackDotsInset)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One widget's content, by its kind and size.
struct HomeWidgetContent: View {
    let kind: HomeWidgetKind
    let size: HomeWidgetSize
    /// The widget's size on screen.
    let frameSize: CGSize
    /// Whether the widget is in sight; see `HomeWidgetView.isVisible`.
    var isVisible = true

    var body: some View {
        switch kind {
        case .calendar:
            HomeCalendarWidget(size: size, frameSize: frameSize, isVisible: isVisible)
        case .clock:
            HomeClockWidget(size: size, frameSize: frameSize, isVisible: isVisible)
        case .maps:
            HomeMapsWidget(frameSize: frameSize)
        case .news:
            HomeNewsWidget(size: size, frameSize: frameSize, isVisible: isVisible)
        case .photos:
            HomePhotosWidget(frameSize: frameSize, isVisible: isVisible)
        case .reminders:
            HomeRemindersWidget(size: size, frameSize: frameSize)
        }
    }
}

/// Tells a stack when its widgets are moving, on iOS 18 and later, which show
/// its dots meanwhile; iOS 17 shows none.
private struct StackScrollTracking: ViewModifier {
    @Binding var isScrolling: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                withAnimation(.easeInOut(duration: 0.25)) {
                    isScrolling = phase.isScrolling
                }
            }
        } else {
            content
        }
    }
}

/// A widget's ticking: every `interval` seconds (on the minute when
/// `alignsToMinute`, as `.everyMinute` does), but only while the widget is
/// in sight. Out of sight it yields the moment it went out of sight once
/// and then nothing, so the tile keeps its last picture -- a neighbouring
/// page sliding in during a swipe still shows a whole widget, just not a
/// ticking one -- and no timer wakes for it. Coming back in sight changes
/// the schedule's value, which makes `TimelineView` ask again from now, so
/// the first picture back is the current time, never a stale one. The view
/// itself is never swapped, so nothing about its identity changes.
struct HomeWidgetTimelineSchedule: TimelineSchedule, Equatable {
    /// Seconds between ticks.
    let interval: TimeInterval
    /// Whether ticks land on minute boundaries rather than `interval`
    /// after the widget showed.
    var alignsToMinute = false
    /// Whether the widget is in sight.
    let isVisible: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(start: startDate, interval: interval,
                alignsToMinute: alignsToMinute, isVisible: isVisible)
    }

    struct Entries: Sequence, IteratorProtocol {
        private var upcoming: Date?
        private let interval: TimeInterval
        private let alignsToMinute: Bool
        private let isVisible: Bool

        init(start: Date, interval: TimeInterval, alignsToMinute: Bool, isVisible: Bool) {
            upcoming = start
            self.interval = interval
            self.alignsToMinute = alignsToMinute
            self.isVisible = isVisible
        }

        mutating func next() -> Date? {
            guard let date = upcoming else {
                return nil
            }
            if isVisible {
                if alignsToMinute {
                    // The next minute boundary after `date`.
                    let calendar = Calendar.current
                    let minute = calendar.dateInterval(of: .minute, for: date)?.start ?? date
                    upcoming = minute.addingTimeInterval(interval)
                    if upcoming! <= date {
                        upcoming = upcoming!.addingTimeInterval(interval)
                    }
                } else {
                    upcoming = date.addingTimeInterval(interval)
                }
            } else {
                upcoming = nil
            }
            return date
        }
    }
}
