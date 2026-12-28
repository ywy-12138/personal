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
                    Image(systemName: context.state.phase.symbolName)
                        .font(.title3)
                        .foregroundStyle(.white)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.percentText)
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.white)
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
                Image(systemName: context.state.phase.symbolName)
                    .foregroundStyle(.white)
            } compactTrailing: {
                Text(context.state.percentText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white)
            } minimal: {
                Image(systemName: context.state.phase.symbolName)
                    .foregroundStyle(.white)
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
                Image(systemName: context.state.phase.symbolName)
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
                Text(context.state.percentText)
                    .font(.headline.monospacedDigit())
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
