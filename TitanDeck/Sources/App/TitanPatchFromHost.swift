// App/TitanPatchFromHost.swift
import Foundation

// Where TitanDeck Host's patch meets the Showfile Starter's Patch Check. The
// Starter never sees the Host's types and the Host never sees the Starter's:
// they meet here and in StarterTitanPatch.swift, as the layers do everywhere
// else in the App layer.

extension TitanPatchReading {
    /// The Host's patch as the Starter's check takes it. The Host's
    /// `universe` is Titan's DMX line.
    init(_ patch: HostPatch) {
        self.init(fixtures: patch.fixtures.map {
                      TitanPatchCheck.Patched(user: $0.user, line: $0.universe, address: $0.address, channels: $0.channels,
                                              model: $0.model, mode: $0.mode)
                  },
                  source: patch.source, written: patch.written, problem: patch.problem)
    }
}
