package com.essiarab.enigmals

/**
 * The names a tenant's calls put on the wire, made from the host's tenant id ([Service.tenant]) by
 * fixed templates, so that a tenant's browsers and apps name things alike and two tenants never
 * share a name. The first host's apps already send theirs: the templates give them back byte for
 * byte (contracts/fixtures/tenant-names, which the JVM tests read).
 */
class TenantNames(val tenant: String) {
    init {
        require(TENANT_ID.matches(tenant)) { "a tenant id is 2 to 20 lower-case letters and digits, a letter first" }
    }

    /** The pointer's negotiated data channel (call-protocol.md 5): `<tenant>-pointer`. */
    val pointer: String get() = "$tenant-pointer"

    /** The call's data channel for AI's lines (on-device-ai.md 5.3, id 8): `<tenant>-data`. */
    val data: String get() = "$tenant-data"

    companion object {
        /** A tenant id, as the service takes it. */
        val TENANT_ID = Regex("^[a-z][a-z0-9]{1,19}$")
    }
}
