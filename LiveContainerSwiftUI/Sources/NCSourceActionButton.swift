//
//  NCSourceActionButton.swift
//  LiveContainerSwiftUI
//
//  The action control of a source card, update row and detail header, the
//  way the old LC #46 source page had one shared control:
//  - while this app downloads/waits/installs, a progress ring; its centre
//    pauses and resumes the download (install/signing has no pause);
//  - an update available: Update;
//  - installed and current: Open;
//  - otherwise: Get.
//
//  Parallel downloads are tracked per bundle id by the coordinator queue;
//  the legacy single-install `isBusy` path remains for file/plist installs.
//

import SwiftUI

struct NCSourceActionButton: View {
    let bundleID: String
    var isBusy: Bool
    var hasUpdate: Bool
    var isInstalled: Bool
    /// The card's dynamic color, when the list wears one: the
    /// capsule and ring take it at full strength, as vaeann's
    /// banner does. Nil — the detail page, the switch off —
    /// keeps the accent exactly as before.
    var tint: Color? = nil
    /// Readable text on `tint` (black on the luminous hues).
    var tintText: Color = .white
    let onGet: () -> Void
    let onUpdate: () -> Void
    let onOpen: () -> Void

    @Environment(AppLaunchCoordinator.self) private var coordinator

    private var job: NCDownloadJob? {
        coordinator.downloadJob(for: bundleID)
    }

    var body: some View {
        if let job {
            NCSourceProgressRing(
                download: job.download,
                installProgress: job.phase == .installing ? Double(coordinator.installProgress) : 0,
                isWaiting: job.phase == .waiting,
                includesDownload: true,
                tint: tint
            )
        } else if isBusy {
            NCSourceProgressRing(download: coordinator.downloadHelper,
                                 installProgress: Double(coordinator.installProgress),
                                 tint: tint)
        } else if hasUpdate {
            capsule(title: "lc.sources.action.update".loc, prominent: true, action: onUpdate)
        } else if isInstalled {
            capsule(title: "lc.sources.action.open".loc, prominent: false, action: onOpen)
        } else {
            capsule(title: "lc.sources.action.get".loc, prominent: true, action: onGet)
        }
    }

    private func capsule(title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .padding(.horizontal, 20)
                .frame(height: 38)
                .background(Capsule().fill(capsuleFill(prominent: prominent)))
                .foregroundStyle(capsuleText(prominent: prominent))
        }
        .buttonStyle(.plain)
    }

    /// On a colored card every state is the full-strength color
    /// (vaeann): a 15% wash of the card's own
    /// color, or that color as text on its half-strength self,
    /// would not read. Plain cards keep prominent and quiet.
    private func capsuleFill(prominent: Bool) -> Color {
        if let tint { return tint }
        return prominent ? AppAccent.color : AppAccent.color.opacity(0.15)
    }

    private func capsuleText(prominent: Bool) -> Color {
        tint != nil ? tintText : (prominent ? .white : AppAccent.color)
    }
}

/// The circular download/install indicator. It observes the DownloadHelper
/// directly (the coordinator holds it outside observation), so pause state
/// and byte progress redraw while the Sources page stays on screen.
struct NCSourceProgressRing: View {
    @ObservedObject var download: DownloadHelper
    let installProgress: Double
    /// Finished downloading but queued behind another install.
    var isWaiting: Bool = false
    /// A download stands before this install: the ring fills with the
    /// Home pie's one continuous fraction (HomeInstallProgress)
    /// instead of running full for the download and empty again for
    /// the install. Queue jobs always; the legacy path latches it.
    var includesDownload: Bool = false
    /// The card's dynamic color, as the capsule takes it.
    var tint: Color? = nil
    @State private var sawDownload = false

    private var accent: Color { tint ?? AppAccent.color }

    private var downloading: Bool { download.isDownloading }
    private var progress: Double {
        HomeInstallProgress.combined(
            isDownloading: downloading,
            download: Double(download.downloadProgress),
            isWaiting: isWaiting,
            install: installProgress,
            includesDownload: includesDownload || sawDownload
        )
    }

    var body: some View {
        Button {
            // Only a live download pauses; waiting/signing runs to the end.
            guard downloading else { return }
            if download.isPaused {
                download.resumeDownload()
            } else {
                download.pauseDownload()
            }
        } label: {
            ZStack {
                Circle()
                    .stroke(tint == nil ? accent.opacity(0.18) : Color.secondary.opacity(0.35), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: max(0.02, min(progress, 1)))
                    .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.2), value: progress)

                if downloading {
                    Image(systemName: download.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(accent)
                } else {
                    ProgressView().controlSize(.mini)
                }
            }
            .frame(width: 36, height: 36)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!downloading)
        .onAppear { if downloading { sawDownload = true } }
        .onChange(of: downloading) { _, now in if now { sawDownload = true } }
        .accessibilityLabel(downloading
                             ? (download.isPaused ? "nc.downloads.resume".loc : "nc.downloads.pause".loc)
                             : "nc.home.installing".loc)
    }
}
