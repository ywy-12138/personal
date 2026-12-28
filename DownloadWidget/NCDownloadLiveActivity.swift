//
//  NCDownloadLiveActivity.swift
//  DownloadWidget
//
//  How a source download looks on the Lock Screen and in the Dynamic
//  Island. The system owns the surfaces and their glass; this only lays
//  out the app's name, the phase and the progress inside them.
//

import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

struct NCDownloadLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NCDownloadActivityAttributes.self) { context in
            // Lock Screen (and the banner iOS shows where there is no
            // Dynamic Island).
            NCDownloadLockScreenView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.55))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    NCDownloadAppIcon(context: context, size: 28)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    NCDownloadProgressRing(state: context.state, size: 28)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.appName)
                        .font(.headline)
                        .lineLimit(1)
                        .foregroundStyle(.white)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 4) {
                        NCDownloadProgressBar(state: context.state)
                        HStack {
                            Text(context.state.phaseText)
                            Spacer()
                            Text(context.state.bytesText)
                                .monospacedDigit()
                        }
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                NCDownloadAppIcon(context: context, size: 20)
            } compactTrailing: {
                NCDownloadProgressRing(state: context.state, size: 20)
            } minimal: {
                NCDownloadProgressRing(state: context.state, size: 20)
            }
            .keylineTint(.white)
        }
    }
}

/// The Lock Screen card: name and percent on one line, the bar under it,
/// phase and bytes under that.
private struct NCDownloadLockScreenView: View {
    let context: ActivityViewContext<NCDownloadActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                NCDownloadAppIcon(context: context, size: 28)
                Text(context.attributes.appName)
                    .font(.headline)
                    .lineLimit(1)
                if let version = context.attributes.version {
                    Text(version)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                Spacer()
                NCDownloadProgressRing(state: context.state, size: 28)
            }
            NCDownloadProgressBar(state: context.state)
            HStack {
                Text(context.state.phaseText)
                Spacer()
                Text(context.state.bytesText)
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.75))
        }
        .foregroundStyle(.white)
        .padding(14)
    }
}

/// The downloading app's own icon, from the shared container file the
/// app wrote for this activity; the phase symbol stands in until it
/// lands (or when the source offered no icon at all).
private struct NCDownloadAppIcon: View {
    let context: ActivityViewContext<NCDownloadActivityAttributes>
    let size: CGFloat

    var body: some View {
        if context.state.iconReady,
           let fileName = context.attributes.iconFileName,
           let container = FileManager.default.containerURL(
               forSecurityApplicationGroupIdentifier: "group.com.kdt.ncontainer.shared"),
           let image = UIImage(contentsOfFile: container
               .appending(path: "DownloadIcons/\(fileName)").path) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
        } else {
            Image(systemName: context.state.phase.symbolName)
                .font(.system(size: size * 0.85))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
        }
    }
}

/// The progress ring on the island's trailing side: the download
/// fraction as an arc, a check once installed, a cross on failure.
private struct NCDownloadProgressRing: View {
    let state: NCDownloadActivityAttributes.ContentState
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.25), lineWidth: 3)
            Circle()
                .trim(from: 0, to: min(max(state.progress, 0), 1))
                .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if state.phase == .done {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(.white)
            } else if state.phase == .failed || state.phase == .cancelled {
                Image(systemName: "xmark")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The bar itself. While installing there is no fraction worth showing
/// (signing reports its own progress only inside the app), so the bar
/// stands full and the phase text says what is happening.
private struct NCDownloadProgressBar: View {
    let state: NCDownloadActivityAttributes.ContentState

    var body: some View {
        ProgressView(value: min(max(state.progress, 0), 1))
            .progressViewStyle(.linear)
            .tint(.white)
    }
}

private extension NCDownloadActivityAttributes.ContentState {
    var percentText: String {
        switch phase {
        case .downloading, .waiting:
            "\(Int((min(max(progress, 0), 1) * 100).rounded()))%"
        case .installing:
            "…"
        case .done:
            "100%"
        case .failed, .cancelled:
            "—"
        }
    }

    var phaseText: String {
        if isPaused, phase == .downloading {
            return "已暂停"
        }
        switch phase {
        case .downloading: return "正在下载"
        case .waiting: return "等待安装"
        case .installing: return "正在安装"
        case .done: return "已安装"
        case .failed: return "下载失败"
        case .cancelled: return "已取消"
        }
    }

    var bytesText: String {
        guard totalBytes > 0 else {
            return downloadedBytes > 0 ? Self.format(downloadedBytes) : ""
        }
        return "\(Self.format(downloadedBytes)) / \(Self.format(totalBytes))"
    }

    static func format(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

private extension NCDownloadActivityAttributes.ContentState.Phase {
    var symbolName: String {
        switch self {
        case .downloading: return "arrow.down.circle.fill"
        case .waiting: return "clock.fill"
        case .installing: return "shippingbox.fill"
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .cancelled: return "xmark.circle.fill"
        }
    }
}
