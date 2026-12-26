//
//  HomeFolder.swift
//  LiveContainerSwiftUI
//

import Foundation

/// A folder on the Home Screen: its name and the icons in it, in order. Like
/// iOS, folders hold apps and Settings, never other folders, and fill their
/// pages of nine from the top left with no gaps.

/// The size a folder's tile takes on the Home Screen: an icon's own place, two
/// places across, two places down, or the four of a large folder. Its corner
/// handle drags it from one to another, so a folder pulled sideways becomes
/// wide, one pulled down becomes tall, and one pulled both ways grows into the
/// large folder, as the reference video's folders do.
enum HomeFolderShape: String, CaseIterable, Sendable {
    /// An icon's own place.
    case icon
    /// Two places across, one down.
    case wide
    /// One place across, two down.
    case tall
    /// Two places across and two down.
    case large

    /// The places the tile takes on its page.
    var span: (columns: Int, rows: Int) {
        switch self {
        case .icon:
            (columns: 1, rows: 1)
        case .wide:
            (columns: 2, rows: 1)
        case .tall:
            (columns: 1, rows: 2)
        case .large:
            (columns: 2, rows: 2)
        }
    }

    /// Whether the tile takes more than an icon's place.
    var isLarge: Bool {
        self != .icon
    }

    /// The places its icons take on the tile: one, two or four.
    var places: Int {
        let taken = span
        return taken.columns * taken.rows
    }
}

extension HomeFolderShape: Codable {
    /// Reads a shape, with the names earlier builds might have saved it under.
    init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = HomeFolderShape(rawValue: raw) ?? .icon
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// How a large folder lays its icons out on its tile, as the reference
/// video's folders switch between: four large icons, three large and a
/// cluster of small ones, or nine in three rows of three on a taller tile.
enum HomeFolderStyle: String, CaseIterable, Identifiable, Sendable {
    /// Four icons, one to a quadrant, the fourth taking the ones past the
    /// first three as a 2x2 cluster, as the old app draws them.
    case four
    /// Nine icons, three by three, inside the same four places.
    case nine

    var id: String {
        rawValue
    }

    /// A large folder takes four places, whichever of the two it lays out.
    var span: (columns: Int, rows: Int) {
        (columns: 2, rows: 2)
    }
}

extension HomeFolderStyle: Codable {
    /// Reads a style, with the names earlier builds saved it under.
    init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "nine", "grid":
            self = .nine
        default:
            self = .four
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

struct HomeFolder: Codable, Equatable, Sendable {
    /// How many icons fit on one of a folder's pages: three rows of three.
    static let iconsPerPage = 9
    /// How many icons a folder's tile draws: a nine's eight places, and the
    /// four of its cluster, so the icons past the ninth show gathered in the
    /// cluster rather than going missing.
    static let tileIcons = 12

    /// The name under the folder's icon and above it when it opens.
    var name: String
    /// The icons in the folder.
    var items: [HomeItem]
    /// Whether it's drawn large, taking four icons' places, as the old app's
    /// 2x2 folders do. Nil in layouts saved before large folders, which are
    /// icon-sized.
    var isLarge: Bool? = nil
    /// The size its tile takes: an icon's own place, two across, two down, or
    /// the four of a large folder. Nil in layouts saved before the shapes,
    /// which are an icon or a large folder by `isLarge`.
    var shape: HomeFolderShape? = nil
    /// How a large folder lays its icons out. Nil in layouts saved before the
    /// styles, which are the cluster the old app drew.
    var style: HomeFolderStyle? = nil

    /// The name a new folder gets, and one whose name was cleared.
    static var defaultName: String {
        "nc.home.folderName".loc
    }

    /// Whether the folder takes more than an icon's place.
    var takesLargeTile: Bool {
        if let shape {
            return shape.isLarge
        }
        return isLarge ?? false
    }

    /// The size the tile takes, with the shapes earlier layouts saved as a
    /// large folder or an icon read the way they were meant.
    var resolvedShape: HomeFolderShape {
        if let shape {
            return shape
        }
        return (isLarge ?? false) ? .large : .icon
    }

    /// The style a large folder draws in, the cluster unless it was set.
    var layoutStyle: HomeFolderStyle {
        style ?? .four
    }

    /// The places the folder's tile takes: one as an icon, two across or two
    /// down in the shapes beside it, and four for a large folder.
    var span: (columns: Int, rows: Int) {
        switch resolvedShape {
        case .large:
            layoutStyle.span
        case .wide:
            HomeFolderShape.wide.span
        case .tall:
            HomeFolderShape.tall.span
        case .icon:
            (columns: 1, rows: 1)
        }
    }

    /// How many pages the folder's icons take, at least one.
    var pageCount: Int {
        max((items.count + Self.iconsPerPage - 1) / Self.iconsPerPage, 1)
    }
}
