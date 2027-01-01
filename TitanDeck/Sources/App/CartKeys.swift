// App/CartKeys.swift
import Foundation

/// This deck's keys as they're sent to the cart's touchscreen (a Raspberry Pi
/// running `TitanDeckPi`), through TitanDeck Host. The Pi reads these names in
/// `TitanDeckPi/src/engine.js` (`takeLayout`): change both together.
struct CartKeys: Codable {
    let profile: DeckProfile
    let groupSets: DeckGroups.Settings
    let flashFadeRules: [FlashFadeRule]
    let heldColour: String
}
