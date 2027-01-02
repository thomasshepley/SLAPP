// Companion/Views/ExposureToolView.swift
import SwiftUI

/// The aperture for a light level, and the ND to shoot at the one you want
/// (0.53: back from the Camera tool of 0.3 to 0.5).
struct ExposureToolView: View {
    @State private var lux: Double = 2000
    @State private var iso: Double = 800
    @State private var fps: Double = 25
    @State private var shutterAngle: Double = 180
    /// Filters in front of the lens, by density. The same one can be in twice.
    @State private var filters: [Double] = []
    @State private var wanted: Double = 2.8
    @State private var stopsToConvert: Double = 3
    @AppStorage(CompanionSettings.unitsKey) private var unitSystem: UnitSystem = .metric

    private static let isos: [Double] = [100, 200, 400, 500, 640, 800, 1000, 1280, 1600, 2500, 3200, 5000, 6400, 12800]

    private var units: CompanionUnits { CompanionUnits(system: unitSystem) }
    /// Shutter speed as the x of 1/x s.
    private var shutter: Double { 1 / Flicker.Camera(fps: fps, shutterAngle: shutterAngle).exposure }
    private var stack: (density: Double, stops: Double) { Exposure.stack(densities: filters) }

    var body: some View {
        Form {
            lightSection
            cameraSection
            filterSection
            wantedSection
            converterSection
        }
        .navigationTitle(CompanionSection.exposure.title)
    }

    private var lightSection: some View {
        Section {
            NumberField(title: "Meter reading",
                        value: Binding(get: { units.illuminance.display(lux) },
                                       set: { lux = max(0, units.illuminance.canonical($0)) }),
                        unit: units.illuminance.unit, places: 0)
            apertureRow("Aperture", lux: lux)
            if !filters.isEmpty {
                apertureRow("With ND \(Self.number(stack.density))", lux: Exposure.lux(lux, behindStops: stack.stops))
            }
        } header: {
            Text("Light on the subject")
        } footer: {
            Text("An incident reading, dome towards the camera. A starting point, not a light meter: lenses lose a little, so go by T-stops where you have them.")
        }
    }

    @ViewBuilder
    private func apertureRow(_ title: String, lux: Double) -> some View {
        if lux > 0 {
            let aperture = Exposure.aperture(lux: lux, iso: iso, shutter: shutter)
            ResultRow(title: title, value: "f/\(aperture.exact.formatted(.number.precision(.fractionLength(0 ... 1))))",
                      detail: "nearest full stop f/\(aperture.nearestStop.formatted())")
        } else {
            ResultRow(title: title, value: "-")
        }
    }

    private var cameraSection: some View {
        Section {
            Picker("ISO", selection: $iso) {
                ForEach(Self.isos, id: \.self) { Text(verbatim: "\(Int($0))").tag($0) }
            }
            Picker("Frame rate", selection: $fps) {
                ForEach(Flicker.commonFrameRates, id: \.self) { rate in
                    Text("\(rate.formatted(.number.precision(.fractionLength(0 ... 3)))) fps").tag(rate)
                }
            }
            Picker("Shutter angle", selection: $shutterAngle) {
                ForEach(Flicker.commonShutterAngles, id: \.self) { Text("\($0.formatted())°").tag($0) }
            }
            LabeledContent("Shutter speed", value: "1/\(Int(shutter.rounded())) s")
        } header: {
            Text("The camera")
        }
    }

    private var filterSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(Exposure.ndFilters, id: \.self) { density in
                        Button(Self.number(density)) { withAnimation { filters.append(density) } }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .accessibilityLabel("Add ND \(Self.number(density))")
                    }
                }
            }
            if !filters.isEmpty {
                ResultRow(title: filters.map(Self.number).joined(separator: " + "),
                          value: Self.stops(stack.stops), detail: "ND \(Self.number(stack.density))")
                Button("Take the last one off") { withAnimation { _ = filters.popLast() } }
                Button("Clear", role: .destructive) { withAnimation { filters = [] } }
            }
        } header: {
            Text("ND on the lens")
        } footer: {
            Text("Tap to add a filter. 0.3 is a stop, and stacked filters add up.")
        }
    }

    private var wantedSection: some View {
        Section {
            Picker("Shoot at", selection: $wanted) {
                ForEach(Exposure.fStops, id: \.self) { Text("f/\($0.formatted())").tag($0) }
            }
            if lux > 0 {
                let over = Exposure.stopsToLose(lux: lux, iso: iso, shutter: shutter, aperture: wanted)
                let use = Exposure.filters(forStops: over)
                if over >= 0.5 {
                    ResultRow(title: "Use ND", value: use.map(Self.number).joined(separator: " + "),
                              detail: "\(Self.stops(over)) too bright")
                } else if over <= -0.5 {
                    ResultRow(title: "Light needed",
                              value: units.illuminance.text(Exposure.lux(forAperture: wanted, iso: iso, shutter: shutter)),
                              detail: "\(Self.stops(-over)) too dark", tint: .orange)
                } else {
                    ResultRow(title: "No ND needed", value: "f/\(wanted.formatted())", detail: "within half a stop")
                }
            }
        } header: {
            Text("The stop you want")
        } footer: {
            Text("From the bare light, leaving out the ND above. Filters come in whole stops, so trim the last bit on the iris or the dimmer.")
        }
    }

    private var converterSection: some View {
        Section {
            Stepper("Lose \(Self.stops(stopsToConvert))", value: $stopsToConvert, in: 0.5 ... 10, step: 0.5)
            ResultRow(title: "Use", value: "ND \(Self.number(Exposure.ndDensity(stops: stopsToConvert)))",
                      detail: "lets 1/\(pow(2, stopsToConvert).formatted(.number.precision(.fractionLength(0 ... 1)))) of the light through")
        } header: {
            Text("Stops to ND")
        }
    }

    /// Densities the way they're written on the filter: "0.9", "1.2".
    private static func number(_ density: Double) -> String {
        density.formatted(.number.precision(.fractionLength(1 ... 1)))
    }

    private static func stops(_ stops: Double) -> String {
        let text = stops.formatted(.number.precision(.fractionLength(0 ... 1)))
        return "\(text) \(text == "1" ? "stop" : "stops")"
    }
}
