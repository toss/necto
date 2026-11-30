//
//  Copyright (c) 2026 Viva Republica, Inc.
//

import Foundation
import Testing

@Suite("Installation identifier")
struct NectoInstallationIDTests {
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "necto-installation-id-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    @Test("is made once and stays the same afterwards")
    func stable() throws {
        try withDefaults { defaults in
            let first = NectoInstallationID.current(in: defaults)

            #expect(UUID(uuidString: first) != nil)
            #expect(NectoInstallationID.current(in: defaults) == first)
        }
    }

    @Test("differs between installations")
    func distinct() throws {
        try withDefaults { one in
            try withDefaults { other in
                #expect(NectoInstallationID.current(in: one) != NectoInstallationID.current(in: other))
            }
        }
    }

    @Test("replaces a stored value that is not an identifier")
    func repairs() throws {
        try withDefaults { defaults in
            defaults.set("not an identifier", forKey: NectoInstallationID.key)

            let made = NectoInstallationID.current(in: defaults)
            #expect(UUID(uuidString: made) != nil)
            #expect(defaults.string(forKey: NectoInstallationID.key) == made)
        }
    }
}
