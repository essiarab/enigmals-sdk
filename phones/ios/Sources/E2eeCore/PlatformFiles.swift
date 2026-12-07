#if canImport(CryptoKit)
import CryptoKit
import Foundation

/// Files on the iPhone's own AES-256-GCM and SHA-256 (the owner's decision of 2026-12-02; docs/design/
/// e2ee.md, "Files on the device's own AES"): the core gives the plan (the file's key, the segments'
/// key, the header, each segment's nonce and ranges), CryptoKit seals or opens each segment, every
/// answer's length is checked against the plan, and the sealed bytes are hashed here. The same bytes
/// as the core's own `sealFile`, Android's `PlatformFiles` and the browser's `sealFileOn`: the shared
/// vectors (file.json) pin them. The file's bytes never cross into the core.
///
/// Written beside the generated bindings (E2eeCore.swift), which core/bindings.sh rewrites alone.
/// Only where CryptoKit is (a Mac's build for iPhones); the Linux part of the package skips it.
public enum PlatformFiles {
    /// A sealed file: its key, its sealed bytes and their SHA-256 (carried in the entry: `fk`, `h`).
    public struct Sealed: Equatable, Sendable {
        public let fk: Data
        public let sealed: Data
        public let h: Data
    }

    static let tagBytes = 16
    static let headerBytes = 8
    static let nonceBytes = 12

    /// Seals a file under a fresh key; `fk` and `prefix` only as the shared vectors give them.
    public static func seal(_ file: Data, fk: Data? = nil, prefix: Data? = nil) throws -> Sealed {
        let plan = try sealFilePlan(length: UInt64(file.count), fk: fk, prefix: prefix)
        var out = Data(count: Int(plan.sealed[Int(plan.count)]))
        out.replaceSubrange(0..<plan.header.count, with: plan.header)
        let key = SymmetricKey(data: plan.key)
        for index in 0..<Int(plan.count) {
            let (from, to) = range(plan.plain, index)
            let part: Data
            do {
                let box = try AES.GCM.seal(bytes(file, from, to), using: key, nonce: nonce(plan, index), authenticating: plan.header)
                part = box.ciphertext + box.tag
            } catch {
                throw CoreError.Platform(detail: "the platform did not seal a segment")
            }
            let (at, end) = range(plan.sealed, index)
            guard part.count == end - at else { throw CoreError.Refused(detail: "the platform sealed a segment wrongly") }
            out.replaceSubrange(at..<end, with: part)
        }
        return Sealed(fk: plan.fk, sealed: out, h: sha256(out))
    }

    /// Opens a sealed file: its bytes, or `CoreError.Refused` when it was changed, cut or reordered.
    public static func open(fk: Data, sealed: Data) throws -> Data {
        let plan = try openFilePlan(fk: fk, length: UInt64(sealed.count), header: bytes(sealed, 0, min(headerBytes, sealed.count)))
        var out = Data(count: Int(plan.plain[Int(plan.count)]))
        let key = SymmetricKey(data: plan.key)
        for index in 0..<Int(plan.count) {
            let (at, end) = range(plan.sealed, index)
            // A last segment shorter than a tag never reaches the cipher
            guard end - at >= tagBytes else { throw changed() }
            let part: Data
            do {
                let box = try AES.GCM.SealedBox(nonce: nonce(plan, index), ciphertext: bytes(sealed, at, end - tagBytes),
                                                tag: bytes(sealed, end - tagBytes, end))
                part = try AES.GCM.open(box, using: key, authenticating: plan.header)
            } catch {
                throw changed()
            }
            let (from, to) = range(plan.plain, index)
            guard part.count == to - from else { throw changed() }
            out.replaceSubrange(from..<to, with: part)
        }
        return out
    }

    /// SHA-256, as the entry's `h` of a sealed file: the receiver checks it before it opens anything.
    public static func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    /// The platform's AES-256-GCM as the core's port, for `sealFileOn` and `openFileOn`.
    public static let aead: Aead = CryptoKitAead()

    final class CryptoKitAead: Aead {
        func seal(key: Data, nonce: Data, aad: Data, plain: Data) throws -> Data {
            do {
                let box = try AES.GCM.seal(plain, using: SymmetricKey(data: key), nonce: AES.GCM.Nonce(data: nonce), authenticating: aad)
                return box.ciphertext + box.tag
            } catch {
                throw CoreError.Platform(detail: "the platform did not seal a segment")
            }
        }

        func unseal(key: Data, nonce: Data, aad: Data, sealed: Data) throws -> Data {
            guard sealed.count >= PlatformFiles.tagBytes else { throw CoreError.Refused(detail: "the segment does not open") }
            do {
                let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce),
                                                ciphertext: bytes(sealed, 0, sealed.count - PlatformFiles.tagBytes),
                                                tag: bytes(sealed, sealed.count - PlatformFiles.tagBytes, sealed.count))
                return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad)
            } catch {
                throw CoreError.Refused(detail: "the segment does not open")
            }
        }
    }

    static func changed() -> CoreError { CoreError.Refused(detail: "the file does not open") }

    static func range(_ offsets: [UInt64], _ index: Int) -> (Int, Int) { (Int(offsets[index]), Int(offsets[index + 1])) }

    static func nonce(_ plan: FilePlan, _ index: Int) throws -> AES.GCM.Nonce {
        try AES.GCM.Nonce(data: bytes(plan.nonces, index * nonceBytes, (index + 1) * nonceBytes))
    }

    /// Bytes `from..<to` counted from the data's start, a slice's included, as data of their own
    static func bytes(_ data: Data, _ from: Int, _ to: Int) -> Data {
        data.subdata(in: (data.startIndex + from)..<(data.startIndex + to))
    }
}
#endif
