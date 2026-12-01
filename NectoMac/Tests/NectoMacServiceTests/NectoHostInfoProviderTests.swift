//
//  Copyright (c) 2026 Viva Republica, Inc.
//

import NectoModel
import Testing

@testable import NectoMacService

@Suite("Host info bridge")
struct NectoHostInfoProviderTests {
    @Test("says which Necto is running and which installation it is")
    func output() async throws {
        let provider = NectoHostInfoProvider(
            nectoVersion: try #require(NectoSemanticVersion("1.2.3")),
            installationID: "installation"
        )
        let output = try await provider.invoke(input: [:], context: NectoInvocationContext(
            principal: NectoPluginPrincipal(pluginID: "test", sourceIdentity: "test"),
            target: nil
        ))

        #expect(output["nectoVersion"]?.stringValue == "1.2.3")
        #expect(output["installationID"]?.stringValue == "installation")
    }
}
