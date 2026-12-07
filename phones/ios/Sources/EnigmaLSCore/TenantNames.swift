import Foundation

/// The names a tenant's calls put on the wire, made from the host's tenant id (the configuration's
/// `service.tenant`) by fixed templates, so that a tenant's browsers and apps name them alike and two
/// tenants never share one. The first host's installed apps already send theirs: the templates give
/// them back byte for byte (contracts/fixtures/tenant-names, which the tests read).
public struct TenantNames: Equatable {
    /// The tenant's id.
    public let tenant: String

    /// nil for an id that is not 2 to 20 lower-case letters and digits, a letter first (the service's
    /// rule for a tenant id).
    public init?(tenant: String) {
        let scalars = tenant.unicodeScalars
        guard (2...20).contains(scalars.count), let first = scalars.first, ("a"..."z").contains(first),
              scalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) }) else { return nil }
        self.tenant = tenant
    }

    /// The pointer's negotiated data channel (call-protocol.md 5): `<tenant>-pointer`.
    public var pointer: String { "\(tenant)-pointer" }
    /// The id of the media stream both transceivers send in: `<tenant>`.
    public var streamId: String { tenant }
    /// The microphone's track: `<tenant>-mic`.
    public var mic: String { "\(tenant)-mic" }
    /// The camera's track: `<tenant>-camera`.
    public var camera: String { "\(tenant)-camera" }
    /// The shared screen's track: `<tenant>-screen`.
    public var screen: String { "\(tenant)-screen" }
}
