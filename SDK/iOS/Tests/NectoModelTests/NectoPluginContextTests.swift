//
//  Copyright (c) 2026 Viva Republica, Inc.
//

import Foundation
import Testing

@testable import NectoModel

@Test func contextRoundTripsItsHost() throws {
    let context = NectoPluginContext(
        pluginID: "example",
        pluginVersion: "1.0.0",
        sourceIdentity: "fixture",
        operations: [],
        target: nil,
        host: NectoHostInfo(nectoVersion: "1.2.3", installationID: "installation")
    )
    let decoded = try JSONDecoder().decode(NectoPluginContext.self, from: JSONEncoder().encode(context))

    #expect(decoded == context)
}

@Test func readsAContextFromAHostOlderThanTheHostField() throws {
    let context = try JSONDecoder().decode(
        NectoPluginContext.self,
        from: Data(#"""
        {"protocolVersion":1,"pluginID":"example","pluginVersion":"1.0.0","sourceIdentity":"fixture","operations":[]}
        """#.utf8)
    )

    #expect(context.pluginID == "example")
    #expect(context.host == nil)
}

@Test func leavesTheHostOutOfAContextThatHasNone() throws {
    let context = NectoPluginContext(
        pluginID: "example", pluginVersion: "1.0.0", sourceIdentity: "fixture", operations: [], target: nil
    )
    let encoded = try #require(String(data: JSONEncoder().encode(context), encoding: .utf8))

    #expect(!encoded.contains("host"))
}
