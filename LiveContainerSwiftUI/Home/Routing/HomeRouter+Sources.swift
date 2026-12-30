//
//  HomeRouter+Sources.swift
//  LiveContainerSwiftUI
//

import Foundation

/// A source a `livecontainer://source?url=...` link asked to add,
/// while the person is asked whether to add it. Official
/// LiveContainer's built-in source manager adds the address as soon
/// as the link arrives; here the link only offers it, since any
/// page or message can open one and a source decides what the
/// catalogue offers to install.
struct SourceOffer: Equatable {
    /// The source address the link named, as it arrived.
    let address: String
    /// Whether App Sources itself is switched off, so confirming
    /// has to turn the built-in add-on back on before the address
    /// can be added, rather than adding nothing in silence.
    let needsEnabling: Bool
    /// Whether the add-ons master switch over App Sources is off,
    /// which confirming cannot lift from here: the offer then only
    /// says where the switch stands.
    let masterIsOff: Bool
}

extension HomeRouter {
    /// Holds a source link's address up for confirmation. A link
    /// naming no address only brings App Sources up, which the
    /// root view does with the route itself, so nothing is held.
    func offerSource(_ address: String?) {
        guard let address else {
            sourceOffer = nil
            return
        }
        sourceOffer = SourceOffer(
            address: address,
            needsEnabling: !NCSourceStore.isBuiltInEnabled && NCSourceStore.isMasterEnabled,
            masterIsOff: !NCSourceStore.isMasterEnabled
        )
    }

    /// Adds the offered source, turning the built-in App Sources
    /// add-on back on first where the offer said confirming would.
    /// What goes wrong -- an address already added, a source that
    /// does not load -- is said over the Home Screen, as a launch
    /// problem is; the address itself stays in Manage Sources
    /// either way once the store has taken it, for retry or
    /// removal there.
    @discardableResult
    func confirm(_ offer: SourceOffer) async -> Bool {
        if sourceOffer == offer {
            sourceOffer = nil
        }
        guard !offer.masterIsOff else { return false }
        if offer.needsEnabling {
            UserDefaults.standard.set(true, forKey: NCSourceStore.builtInSettingKey)
        }
        do {
            try await NCSourceStore.shared.add(address: offer.address)
            return true
        } catch {
            launchProblem = error.localizedDescription
            return false
        }
    }

    /// Lets the offered source go, adding nothing.
    func decline(_ offer: SourceOffer) {
        if sourceOffer == offer {
            sourceOffer = nil
        }
    }
}
