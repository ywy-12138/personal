//
//  NCSourceLoader.swift
//  LiveContainerSwiftUI
//
//  Reads an AltStore-style source: the JSON arrives, these decode it into
//  AltStoreSource. Taken from the LiveContainer side's loader, without its
//  view model and download store, so the source page can borrow only what it
//  needs to show a catalogue.
//

import Foundation
import SwiftUI
//
//  AltStoreSourcesViewModel.swift
//  LiveContainerSwiftUI
//
//  Split out of LCAltStoreSourcesView.swift (2026-11-26 refactor,
//  stage 1: pure move, no code changes).
//

import Foundation
import SwiftUI
import UIKit
import CryptoKit

private struct AltStoreSourceResponse: Decodable {
    let name: String?
    let identifier: String?
    let subtitle: String?
    let description: String?
    let iconURL: String?
    let headerURL: String?
    let tintColor: String?
    let website: String?
    let apps: [AltStoreSourceAppResponse]?
}

/// A byte count that arrives as a JSON number in most
/// sources but as a string in a few: decode either, and
/// never let one odd size value fail the whole source.
private struct FlexibleInt64: Decodable {
    let value: Int64?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Int64.self) {
            value = number
        } else if let string = try? container.decode(String.self) {
            value = Int64(string)
        } else {
            value = nil
        }
    }
}

/// A build number that arrives as a JSON string in well-formed
/// sources but as a bare number in a few; decode either as text,
/// and never let one odd build value fail the whole source.
private struct FlexibleString: Decodable {
    let value: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            value = string
        } else if let number = try? container.decode(Int64.self) {
            value = String(number)
        } else {
            value = nil
        }
    }
}

private struct AltStoreSourceAppResponse: Decodable {
    let beta: Bool?
    let name: String?
    let bundleIdentifier: String?
    let developerName: String?
    let subtitle: String?
    let version: String?
    // A legacy source's build, beside its version, under either
    // spelling (see the version response below).
    let buildVersion: FlexibleString?
    let buildNumber: FlexibleString?
    let versionDate: String?
    let versionDescription: String?
    let downloadURL: String?
    let localizedDescription: String?
    let iconURL: String?
    let tintColor: String?
    let size: FlexibleInt64?
    let screenshotURLs: [String]?
    let versions: [AltStoreSourceAppVersionResponse]?
    let releaseChannels: [AltStoreSourceReleaseChannelResponse]?

    enum CodingKeys: String, CodingKey {
        case beta
        case name
        case bundleIdentifier
        case developerName
        case subtitle
        case version
        case buildVersion
        case buildNumber
        case versionDate
        case versionDescription
        case downloadURL
        case localizedDescription
        case iconURL
        case tintColor
        case size
        case screenshotURLs
        case versions
        case releaseChannels
    }
}

private struct AltStoreSourceReleaseChannelResponse: Decodable {
    let track: String?
    let releases: [AltStoreSourceAppVersionResponse]?
}

private struct AltStoreSourceAppVersionResponse: Decodable {
    let version: String?
    /// The AltStore spelling is "buildVersion" (the app's
    /// CFBundleVersion); some generators write "buildNumber"
    /// instead. Only the second was read before, so most sources'
    /// builds arrived as nil and a same-version re-ship could
    /// never be seen.
    let buildVersion: FlexibleString?
    let buildNumber: FlexibleString?
    let date: String?
    let localizedDescription: String?
    let downloadURL: String?
    let size: FlexibleInt64?

    var build: String? { buildVersion?.value ?? buildNumber?.value }
}


enum AltStoreSourceLoader {
    /// Fetches one source's JSON fresh: the local URL cache is bypassed
    /// and caches in between are asked not to serve a stored copy, so a
    /// refresh cannot hand back the very JSON it was meant to replace
    /// (the plain shared-session fetch could, for as long as the
    /// server's headers allowed). `timeout` bounds a source that hangs,
    /// so one dead address cannot hold a parallel refresh open.
    static func load(from url: URL, timeout: TimeInterval = 30) async throws -> (AltStoreSource, Data) {
        var request = URLRequest(url: url,
                                 cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: timeout)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let httpResponse = response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            throw NSError(domain: "AltStoreSource", code: httpResponse.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(httpResponse.statusCode)"])
        }
        let source = try decode(from: data, baseURL: url)
        return (source, data)
    }
    
    static func decode(from data: Data, baseURL: URL) throws -> AltStoreSource {
        try decodeSource(from: data, baseURL: baseURL)
    }
    
    private static func decodeSource(from data: Data, baseURL: URL) throws -> AltStoreSource {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom({ decoder in
            let container = try decoder.singleValueContainer()
            let rawValue = try container.decode(String.self)
            if let date = parseDateValue(rawValue) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid date format: \(rawValue)")
        })
        
        let response = try decoder.decode(AltStoreSourceResponse.self, from: data)
        guard let name = response.name else {
            throw NSError(domain: "AltStoreSource", code: 0, userInfo: [NSLocalizedDescriptionKey: "lc.sources.error.malformed".loc])
        }
        let apps = (response.apps ?? []).compactMap { appResponse in
            buildApp(from: appResponse, baseURL: baseURL, fallbackTint: response.tintColor)
        }
        return AltStoreSource(
            name: name,
            identifier: response.identifier,
            subtitle: response.subtitle,
            description: response.description,
            iconURL: url(for: response.iconURL, baseURL: baseURL),
            headerURL: url(for: response.headerURL, baseURL: baseURL),
            tintColor: color(from: response.tintColor),
            website: url(for: response.website, baseURL: baseURL),
            apps: apps
        )
    }
    
    private static func buildApp(from response: AltStoreSourceAppResponse, baseURL: URL, fallbackTint: String?) -> AltStoreSourceApp? {
        guard let name = response.name,
              let bundleIdentifier = response.bundleIdentifier else {
            return nil
        }
        
        let versions = buildVersions(from: response, baseURL: baseURL)
        let latest = versions.first ?? buildLegacyVersion(from: response, baseURL: baseURL)
        
        return AltStoreSourceApp(
            name: name,
            bundleIdentifier: bundleIdentifier,
            developerName: response.developerName,
            subtitle: response.subtitle,
            description: response.localizedDescription ?? response.versionDescription,
            iconURL: url(for: response.iconURL, baseURL: baseURL),
            tintColor: color(from: response.tintColor ?? fallbackTint),
            screenshots: (response.screenshotURLs ?? []).compactMap { url(for: $0, baseURL: baseURL) },
            versions: versions,
            releaseChannels: buildReleaseChannels(from: response, baseURL: baseURL),
            latestVersion: latest,
            isBeta: response.beta ?? false
        )
    }
    
    private static func buildVersions(from response: AltStoreSourceAppResponse, baseURL: URL) -> [AltStoreSourceAppVersion] {
        buildVersions(from: response.versions ?? [], baseURL: baseURL)
    }

    private static func buildReleaseChannels(from response: AltStoreSourceAppResponse, baseURL: URL) -> [AltStoreSourceReleaseChannel] {
        (response.releaseChannels ?? []).compactMap { channel in
            guard let track = channel.track, !track.isEmpty else { return nil }
            let releases = buildVersions(from: channel.releases ?? [], baseURL: baseURL)
            guard !releases.isEmpty else { return nil }
            return AltStoreSourceReleaseChannel(track: track, releases: releases)
        }
    }

    private static func buildVersions(from versions: [AltStoreSourceAppVersionResponse], baseURL: URL) -> [AltStoreSourceAppVersion] {
        return versions.compactMap { version in
            guard let versionString = version.version,
                  let downloadURLString = version.downloadURL,
                  let downloadURL = url(for: downloadURLString, baseURL: baseURL) else {
                return nil
            }
            return AltStoreSourceAppVersion(
                version: versionString,
                buildVersion: version.build,
                releaseDate: parseDate(version.date),
                localizedDescription: version.localizedDescription,
                downloadURL: downloadURL,
                size: version.size?.value
            )
        }
    }
    
    private static func buildLegacyVersion(from response: AltStoreSourceAppResponse, baseURL: URL) -> AltStoreSourceAppVersion? {
        guard let versionString = response.version,
              let downloadURLString = response.downloadURL,
              let downloadURL = url(for: downloadURLString, baseURL: baseURL) else {
            return nil
        }
        return AltStoreSourceAppVersion(
            version: versionString,
            buildVersion: response.buildVersion?.value ?? response.buildNumber?.value,
            releaseDate: parseDate(response.versionDate),
            localizedDescription: response.versionDescription ?? response.localizedDescription,
            downloadURL: downloadURL,
            // Legacy sources carry the size at the app
            // level, beside the version — it used to be
            // dropped here, so legacy cards and detail
            // pages showed no size at all (Ann 2026-11-26
            // audit; CyPwn is a legacy source).
            size: response.size?.value
        )
    }
    
    private static func parseDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        return parseDateValue(value)
    }

    /// The date formatters, built once and shared under a
    /// lock: a catalogue asks this for every version of every
    /// app (thousands in a large source), and each ask used to
    /// stand up two or three formatters of its own. Sources
    /// decode side by side, so the shared set is locked; a
    /// parse is short beside a formatter's construction.
    private static let dateFormattersLock = NSLock()
    private static let isoFormatter = ISO8601DateFormatter()
    private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let plainFormatters: [DateFormatter] = [
        "yyyy-MM-dd", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss",
    ].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    /// The date spellings sources actually use: plain
    /// dates, ISO timestamps, ISO timestamps with
    /// fractional seconds (the plain ISO8601 formatter
    /// rejects those, and the date — and with it the
    /// recently-updated sort — used to just vanish),
    /// and space-separated datetimes.
    private static func parseDateValue(_ rawValue: String) -> Date? {
        dateFormattersLock.lock()
        defer { dateFormattersLock.unlock() }
        if let isoDate = isoFormatter.date(from: rawValue) {
            return isoDate
        }
        if let isoDate = fractionalFormatter.date(from: rawValue) {
            return isoDate
        }
        for formatter in plainFormatters {
            if let date = formatter.date(from: rawValue) {
                return date
            }
        }
        return nil
    }
    
    private static func url(for string: String?, baseURL: URL) -> URL? {
        guard let string = string, !string.isEmpty else { return nil }
        if let absoluteURL = URL(string: string), absoluteURL.scheme != nil {
            return absoluteURL
        }
        return URL(string: string, relativeTo: baseURL)?.absoluteURL
    }
    
    private static func color(from hex: String?) -> Color? {
        guard let hex = hex else { return nil }
        return Color(hexString: hex)
    }
}

private extension Color {
    init?(hexString: String) {
        var cleaned = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(of: "#", with: "")
        
        if cleaned.count == 3 {
            var expanded = ""
            for character in cleaned {
                expanded.append(character)
                expanded.append(character)
            }
            cleaned = expanded
        }
        
        if cleaned.count == 6 {
            cleaned.append("FF")
        }
        
        guard cleaned.count == 8,
              let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        
        let red = Double((value & 0xFF00_0000) >> 24) / 255.0
        let green = Double((value & 0x00FF_0000) >> 16) / 255.0
        let blue = Double((value & 0x0000_FF00) >> 8) / 255.0
        let alpha = Double(value & 0x0000_00FF) / 255.0
        
        self = Color(red: red, green: green, blue: blue, opacity: alpha)
    }
}
