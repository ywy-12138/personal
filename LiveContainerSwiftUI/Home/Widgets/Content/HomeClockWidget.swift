//
//  HomeClockWidget.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Clock's widget, as nc 2.0 and the old app draw it: a black tile with a
/// white dial, black hands and the orange second hand, ticking once a second
/// like the Clock app's own icon. The medium size sets the dial beside the
/// digital time and the date; the large one is the dial alone, filling the
/// tile, as the large clock stands.
struct HomeClockWidget: View {
    let size: HomeWidgetSize
    /// The widget's size on screen.
    let frameSize: CGSize
    /// Whether the widget is in sight; out of sight it doesn't tick.
    var isVisible = true

    var body: some View {
        // One tick a second: the second hand steps, as the Clock app's icon
        // does.
        TimelineView(HomeWidgetTimelineSchedule(interval: 1, isVisible: isVisible)) { timeline in
            content(date: timeline.date)
        }
        .frame(width: frameSize.width, height: frameSize.height)
        .background(Color.black)
    }

    @ViewBuilder
    private func content(date: Date) -> some View {
        if size == .medium || frameSize.width > frameSize.height * 1.4 {
            // Medium: the dial on the left, the digital time on the right.
            HStack(spacing: 0) {
                dial(date: date)
                    .frame(width: frameSize.height, height: frameSize.height)
                digital(date: date)
                    .frame(maxWidth: .infinity)
            }
        } else {
            // Small and large: the dial alone, filling the tile.
            dial(date: date)
        }
    }

    /// The medium clock's formatters, made once and remade only when the
    /// locale or time zone they were made for is no longer the current
    /// one: making two every second was the tick's whole cost beside the
    /// drawing. Only ever read on the main thread, as views draw.
    @MainActor private static var formatters: (locale: Locale, timeZone: TimeZone,
                                    time: DateFormatter, day: DateFormatter)?

    @MainActor private static func digitalFormatters() -> (time: DateFormatter, day: DateFormatter) {
        let locale = Locale.current
        let timeZone = TimeZone.current
        if let held = formatters, held.locale == locale, held.timeZone == timeZone {
            return (held.time, held.day)
        }
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        let day = DateFormatter()
        day.dateFormat = "M月d日 EEEE"
        formatters = (locale, timeZone, time, day)
        return (time, day)
    }

    private func digital(date: Date) -> some View {
        let (time, day) = Self.digitalFormatters()
        let height = min(frameSize.height, 180)
        return VStack(spacing: 4) {
            Text(time.string(from: date))
                .font(.system(size: height * 0.3, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            Text(day.string(from: date))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color(white: 0.75))
        }
    }

    private func dial(date: Date) -> some View {
        let calendar = Calendar.current
        let second = Double(calendar.component(.second, from: date))
        let minute = Double(calendar.component(.minute, from: date)) + second / 60
        let hour = Double(calendar.component(.hour, from: date) % 12) + minute / 60
        return Canvas { context, canvasSize in
            let side = min(canvasSize.width, canvasSize.height)
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            let dialRadius = side * 0.44
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - dialRadius, y: center.y - dialRadius,
                                       width: dialRadius * 2, height: dialRadius * 2)),
                with: .color(.white))
            // Minute ticks, the hour ones heavier, and the hour numerals once
            // the dial is big enough to carry them.
            for tick in 0..<60 {
                let angle = Double(tick) / 60 * 2 * .pi
                let outer = dialRadius * 0.97
                let inner = dialRadius * (tick % 5 == 0 ? 0.88 : 0.92)
                var path = Path()
                path.move(to: CGPoint(x: center.x + CGFloat(sin(angle)) * inner,
                                      y: center.y - CGFloat(cos(angle)) * inner))
                path.addLine(to: CGPoint(x: center.x + CGFloat(sin(angle)) * outer,
                                         y: center.y - CGFloat(cos(angle)) * outer))
                context.stroke(path, with: .color(.black),
                               lineWidth: tick % 5 == 0 ? 1.6 : 0.8)
            }
            if side > 90 {
                for numeral in 1...12 {
                    let angle = Double(numeral) / 12 * 2 * .pi
                    let radius = dialRadius * 0.74
                    let text = Text("\(numeral)")
                        .font(.system(size: side * 0.11, weight: .semibold))
                        .foregroundColor(.black)
                    context.draw(text, at: CGPoint(x: center.x + CGFloat(sin(angle)) * radius,
                                                   y: center.y - CGFloat(cos(angle)) * radius))
                }
            }
            func hand(fraction: Double, length: CGFloat, width: CGFloat, color: Color) {
                let angle = fraction * 2 * .pi
                var path = Path()
                path.move(to: center)
                path.addLine(to: CGPoint(x: center.x + CGFloat(sin(angle)) * length,
                                         y: center.y - CGFloat(cos(angle)) * length))
                context.stroke(path, with: .color(color),
                               style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            hand(fraction: hour / 12, length: dialRadius * 0.52,
                 width: max(side * 0.035, 2.5), color: .black)
            hand(fraction: minute / 60, length: dialRadius * 0.78,
                 width: max(side * 0.028, 2), color: .black)
            hand(fraction: second / 60, length: dialRadius * 0.86,
                 width: max(side * 0.012, 1.2),
                 color: Color(red: 0.98, green: 0.55, blue: 0.1))
            let hub = max(side * 0.035, 3)
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - hub / 2, y: center.y - hub / 2,
                                       width: hub, height: hub)),
                with: .color(Color(red: 0.98, green: 0.55, blue: 0.1)))
        }
    }
}
