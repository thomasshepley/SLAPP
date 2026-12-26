// App/StarterTitanPatch.swift
import Foundation

extension AppState {
    /// Titan's patch as TitanDeck Host has it, for the Showfile Starter's
    /// Patch Check. One GET to the Host. Nothing is sent to Titan, and never
    /// a Patch call.
    func titanPatchForStarter() async -> TitanPatchAnswer {
        guard let client = host.client else { return .noHost }
        do {
            return .patch(TitanPatchReading(try await client.patch()))
        } catch let error as HostError {
            if case .server(404, _) = error {
                return .failed("TitanDeck Host on the PC is too old to share Titan's patch. Update it.")
            }
            return .failed(error.errorDescription ?? "TitanDeck Host didn't answer.")
        } catch {
            return .failed("TitanDeck Host didn't answer.")
        }
    }
}
