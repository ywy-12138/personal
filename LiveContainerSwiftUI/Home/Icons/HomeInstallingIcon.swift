//
//  HomeInstallingIcon.swift
//  LiveContainerSwiftUI
//
//  The icon that holds a new app's place while it downloads and installs, as
//  iOS shows one: the app's own icon from its source, dimmed under one
//  continuous progress pie (HomeInstallProgress), named "Downloading..."
//  while the IPA downloads and "Installing..." while it waits its turn,
//  is unpacked and signed.
//
//  While downloading, tapping the pie pauses/resumes (the same DownloadHelper
//  the source page's ring uses), and pressing and holding asks whether to
//  cancel the download and remove the placeholder.
//

import SwiftUI
import UIKit

struct HomeInstallingIcon: View {
    /// Where things go on this screen, for the icon's size.
    let metrics: HomeMetrics
    /// The download, while there is one.
    @ObservedObject var download: DownloadHelper
    /// Serial-queue jobs that finished downloading but haven't started
    /// signing show an indeterminate wait instead of a frozen install ring.
    var isWaiting: Bool = false
    /// Install fraction for the job currently signing. Defaults to the shared
    /// coordinator progress for the legacy single-install path.
    var installProgressOverride: Double? = nil
    /// Cancel action for this specific job; nil cancels the active download.
    var onCancel: (() -> Void)? = nil
    /// The source's icon for the app coming, under the pie. Nil, or a
    /// fetch that fails, keeps the plain grey tile.
    var iconURL: URL? = nil
    /// A download stands before this install, so the pie is the
    /// continuous one. Queue jobs always; the legacy path latches it
    /// below if its download is seen, so an IPA from Files keeps the
    /// whole pie for the install alone.
    var includesDownload: Bool = false

    @Environment(AppLaunchCoordinator.self) private var coordinator

    @State private var askCancel = false
    @State private var sawDownload = false

    var body: some View {
        VStack(spacing: HomeDesign.labelSpacing) {
            RoundedRectangle(cornerRadius: metrics.iconCornerRadius)
                .fill(HomeDesign.iconPlaceholder)
                .frame(width: metrics.iconSize, height: metrics.iconSize)
                .overlay {
                    // What is coming, as its source draws it — ordinarily
                    // already in the URL cache from the card it was tapped
                    // on, so this costs no fetch of its own. Until it
                    // lands, and if it never does, the grey tile stands.
                    if let iconURL {
                        // Faded in over the grey tile, as an app icon
                        // crossfades over its placeholder: landed
                        // whole in one frame it popped.
                        AsyncImage(url: iconURL,
                                   transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                            if case .success(let image) = phase {
                                image.resizable().scaledToFill()
                                    .transition(.opacity)
                            }
                        }
                        .frame(width: metrics.iconSize, height: metrics.iconSize)
                        .clipShape(RoundedRectangle(cornerRadius: metrics.iconCornerRadius))
                    }
                }
                .overlay {
                    // The pie in every phase, waiting included: the queue
                    // used to drop the dimming and the wedge for a bare
                    // spinner on a bright tile, then start the install
                    // from empty. Now it stands dimmed where the download
                    // left it, spinner over it, as an updating icon does.
                    HomeProgressPie(progress: progress, cornerRadius: metrics.iconCornerRadius)
                }
                .overlay {
                    if isWaiting {
                        ProgressView().controlSize(.small).tint(.white)
                    } else if download.isDownloading {
                        Image(systemName: download.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: metrics.iconSize * 0.2, weight: .heavy))
                            .foregroundStyle(.white.opacity(0.92))
                            .shadow(radius: 2)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: metrics.iconCornerRadius))
                .onTapGesture {
                    guard download.isDownloading else { return }
                    if download.isPaused {
                        download.resumeDownload()
                    } else {
                        download.pauseDownload()
                    }
                }
                .onLongPressGesture(minimumDuration: 0.5) {
                    // A download or a queued install can be abandoned; signing
                    // already underway runs to its end.
                    guard download.isDownloading || isWaiting else { return }
                    askCancel = true
                }
                .sensoryFeedback(.impact(weight: .medium), trigger: askCancel) { _, asked in asked }
                .confirmationDialog(
                    "nc.install.cancelTitle".loc,
                    isPresented: $askCancel,
                    titleVisibility: .visible
                ) {
                    Button("nc.install.cancelDownload".loc, role: .destructive) {
                        if let onCancel { onCancel() } else { coordinator.cancelActiveDownload() }
                    }
                    Button("lc.common.cancel".loc, role: .cancel) {}
                }
            HomeIconLabel(title: title)
        }
        .frame(width: metrics.cellWidth, height: metrics.cellHeight, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
        .onAppear { if download.isDownloading { sawDownload = true } }
        .onChange(of: download.isDownloading) { _, downloading in
            if downloading { sawDownload = true }
        }
    }

    private var progress: Double {
        HomeInstallProgress.combined(
            isDownloading: download.isDownloading,
            download: Double(download.downloadProgress),
            isWaiting: isWaiting,
            install: installProgressOverride ?? Double(coordinator.installProgress),
            includesDownload: includesDownload || sawDownload
        )
    }

    private var title: String {
        if download.isDownloading {
            return download.isPaused ? "nc.downloads.paused".loc : "nc.home.downloading".loc
        }
        return "nc.home.installing".loc
    }
}
