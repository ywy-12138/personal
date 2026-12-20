//
//  HomeProgressPie.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The progress iOS draws over an app that is downloading or installing: the
/// icon dims, and a clear ring in its middle fills with a clear wedge as the
/// work goes on, letting the icon show through.
struct HomeProgressPie: View {
    /// How far the work has come, from 0 to 1.
    let progress: Double
    /// The icon's corner radius, so the dimming follows its shape.
    let cornerRadius: Double

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            // A deep grey-black, as iOS dims an updating icon (the
            // reference screenshot: a bright orange icon gone dark
            // maroon, its shapes still plain to read). At 0.55 the
            // dimming read too light beside it, the unfinished part
            // barely set apart from the wedge already showing the
            // icon's own colours; 0.66 is that step deeper without
            // losing the icon under it.
            context.fill(Path(roundedRect: bounds, cornerRadius: cornerRadius), with: .color(.black.opacity(0.66)))

            // The ring and the wedge are cut out of the dimming.
            context.blendMode = .clear
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let ringRadius = size.width * 0.27
            let ringWidth = max(size.width * 0.035, 1.5)
            var ring = Path()
            ring.addArc(center: center, radius: ringRadius, startAngle: .zero, endAngle: .degrees(360), clockwise: false)
            context.stroke(ring, with: .color(.black), lineWidth: ringWidth)

            let wedgeRadius = ringRadius - ringWidth / 2 - size.width * 0.03
            let fraction = min(max(progress, 0), 1)
            if fraction > 0 {
                var wedge = Path()
                wedge.move(to: center)
                wedge.addArc(center: center, radius: wedgeRadius, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
                wedge.closeSubpath()
                context.fill(wedge, with: .color(.black))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One continuous fraction for a download and the install after it,
/// the way iOS fills one pie for the whole job. Downloading and
/// installing each used to run the pie from nothing to full, so the
/// wedge snapped back to empty the moment the IPA landed and the
/// queue between them showed nothing at all. Now the download owns
/// the first three quarters — it is the long half, and the half whose
/// length nobody can promise — waiting for the install turn stands
/// exactly there, and unpacking/signing fills the rest. An install
/// with no download before it (an IPA from Files) keeps the whole
/// pie, rather than starting three quarters done.
enum HomeInstallProgress {
    static let downloadShare = 0.75

    static func combined(isDownloading: Bool, download: Double,
                         isWaiting: Bool, install: Double,
                         includesDownload: Bool) -> Double {
        let clamp = { (value: Double) in min(max(value, 0), 1) }
        if isDownloading {
            return downloadShare * clamp(download)
        }
        if isWaiting {
            return downloadShare
        }
        guard includesDownload else { return clamp(install) }
        return downloadShare + (1 - downloadShare) * clamp(install)
    }
}
