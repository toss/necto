//
//  Copyright (c) 2026 Viva Republica, Inc.
//

import Foundation

/// State of one operation declared in the plugin manifest.
public struct NectoAvailableOperation: Sendable, Hashable, Codable {
    public let id: String
    public let kind: NectoOperationKind
    public let available: Bool
    /// Why the operation cannot be used. Safe to show to the user as-is.
    public let unavailableReason: String?

    public init(
        id: String,
        kind: NectoOperationKind,
        available: Bool,
        unavailableReason: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.available = available
        self.unavailableReason = unavailableReason
    }
}

/// The Necto a plugin is running in.
public struct NectoHostInfo: Sendable, Hashable, Codable {
    public let nectoVersion: String
    /// Tells one Necto installation from another. A random value that installation
    /// made for itself, never a hardware identifier.
    public let installationID: String

    public init(nectoVersion: String, installationID: String) {
        self.nectoVersion = nectoVersion
        self.installationID = installationID
    }
}

/// The value returned by `NectoBridge.context()`.
///
/// This is the only way a plugin learns its identity, its available operations, the
/// selected target and the host it runs in. It never carries an API base URL or an
/// authentication token.
public struct NectoPluginContext: Sendable, Hashable, Codable {
    public let protocolVersion: Int
    public let pluginID: String
    public let pluginVersion: String
    public let sourceIdentity: String
    public let operations: [NectoAvailableOperation]
    public let target: NectoTargetInfo?
    /// Absent from a host older than this field.
    public let host: NectoHostInfo?

    public init(
        protocolVersion: Int = NectoProtocol.currentVersion,
        pluginID: String,
        pluginVersion: String,
        sourceIdentity: String,
        operations: [NectoAvailableOperation],
        target: NectoTargetInfo?,
        host: NectoHostInfo? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.pluginID = pluginID
        self.pluginVersion = pluginVersion
        self.sourceIdentity = sourceIdentity
        self.operations = operations
        self.target = target
        self.host = host
    }
}
