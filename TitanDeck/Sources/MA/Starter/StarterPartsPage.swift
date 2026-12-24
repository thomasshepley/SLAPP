// MA/Starter/StarterPartsPage.swift
import SwiftUI

/// The show's name, and how it's built.
struct StarterShowPage: View {
    @Binding var recipe: ShowRecipe

    var body: some View {
        Form {
            Section {
                TextField("Show name", text: $recipe.name)
                    .font(.title3.weight(.medium))
                if !recipe.consoleName.isEmpty, recipe.consoleName != recipe.name {
                    LabeledContent("On the console", value: recipe.consoleName)
                }
            } header: {
                Text("New show's name")
            } footer: {
                Text(recipe.consoleName.isEmpty
                     ? "It needs a name to be saved under on the console."
                     : "grandMA3 takes up to \(ShowRecipe.longestName) characters and leaves some out, such as full stops and commas.")
            }
            Section {
                Label("Open your own template show on the console before you build. Everything in it stays: this adds to a copy with the new name. Only a DMX socket with no lights on its universe is ever pointed somewhere new.", systemImage: "doc.on.doc")
            } header: {
                Text("Your template")
            }
            Section {
                LabeledContent("Put in front of names") {
                    TextField("None", text: $recipe.prefix).multilineTextAlignment(.trailing)
                }
                Toggle("Leave out types it can't find", isOn: $recipe.leavesOutMissing)
            } footer: {
                Text("Up to 12 characters: \"LX1\" makes groups and presets \"LX1 Spots\", and so on. If the console hasn't got a fixture type it stops before changing anything and says which, unless you've said to leave those out.")
            }
        }
    }
}

/// Everything it can build, each on or off.
struct StarterPartsPage: View {
    @Binding var recipe: ShowRecipe

    var body: some View {
        let parts = recipe.parts
        Form {
            Section {
                part("Patch", "The fixtures, with IDs, names and addresses", $recipe.parts.patch)
                if parts.patch { part("Positions in 3D", "Each line spread across the stage", $recipe.parts.places) }
            } header: {
                Text("Patch")
            } footer: {
                if !parts.patch { Text("Uses the fixtures already in your show with these IDs.") }
            }
            Section {
                part("Each kind of light", "Spots, Wash, Tubes...", $recipe.parts.groupsByKind)
                part("All of them", "", $recipe.parts.groupOfAll)
                part("Each universe", "And the wired, the wireless, and each band", $recipe.parts.groupsByUniverse)
                if parts.groupsByKind || parts.groupOfAll {
                    part("Odd and even", "", $recipe.parts.oddEven)
                    part("Left and right", "", $recipe.parts.halves)
                    part("Thirds", "", $recipe.parts.thirds)
                }
            } header: {
                Text("Groups")
            }
            Section("Presets") {
                part("Dimmer", "0 to full", $recipe.parts.dimmerPresets)
                part("Colour", "17 to start with, plus whites from 2700 to 6500 K", $recipe.parts.colourPresets)
                part("Position", "Straight down, forward, back and fans, to aim yourself", $recipe.parts.positionPresets)
                part("Beam", "Zoom and frost", $recipe.parts.beamPresets)
            }
            Section {
                part("Effects", "19 phasers: chases, waves, circles, rainbows...", $recipe.parts.effects)
                part("Bitmaps", "16 patterns to run across the rig", $recipe.parts.bitmaps)
                part("MAtricks", "Blocks, wings, shuffles and spreads", $recipe.parts.matricks)
            } header: {
                Text("Movement")
            } footer: {
                if parts.bitmaps { Text("Bitmaps haven't been tried on a real console yet. Check them before you rely on them.") }
            }
            Section {
                part("Sequences", "A main cue list and one for each effect", $recipe.parts.sequences)
                part("Macros", "Rig check, all effects off, a colour picker", $recipe.parts.macros)
                part("Layouts", "The rig as it hangs, and a busking page", $recipe.parts.layouts)
                part("Executor page", "The main sequence on a fader, keys for effects", $recipe.parts.page)
                if parts.page { part("Masters", "A fader for All, each kind of light, Wired and Wireless", $recipe.parts.masters) }
                part("DMX output", "The console's DMX sockets, and sACN and Art-Net lines", $recipe.parts.output)
            } header: {
                Text("To run it with")
            } footer: {
                if parts.page && parts.masters {
                    Text("A master's key selects its group, and its fader holds that group's level down. A light under two masters takes both. Any that don't fit on the page carry on to a second one."
                         + (parts.macros ? " A Masters at Full macro puts every group master in the show back up, your own included." : ""))
                }
            }
            if !parts.needs.isEmpty {
                Section("Worth a look") {
                    ForEach(parts.needs, id: \.self) { text in
                        Label { Text(text).font(.callout) } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                }
            }
            Section {
                Button("Turn Everything On") { recipe.parts = StarterParts() }
            }
        }
    }

    private func part(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}
