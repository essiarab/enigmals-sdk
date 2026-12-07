package com.essiarab.enigmals.e2ee

import e2ee.core.Aead
import e2ee.core.CoreException
import e2ee.core.FilePlan
import e2ee.core.openFilePlan
import e2ee.core.sealFilePlan
import java.security.GeneralSecurityException
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Files on the phone's own AES-256-GCM and SHA-256 (the owner's decision of 2026-12-02; docs/design/
 * e2ee.md, "Files on the device's own AES"): the core gives the plan (the file's key, the segments'
 * key, the header, each segment's nonce and ranges), javax.crypto seals or opens each segment, every
 * answer's length is checked against the plan, and the sealed bytes are hashed here. The same bytes as
 * the core's own `sealFile`, and the browser's `sealFileOn`: the shared vectors (file.json) pin them.
 * The file's bytes never cross into the core.
 */
object PlatformFiles {
    /** A sealed file: its key, its sealed bytes and their SHA-256 (carried in the entry: `fk`, `h`). */
    class Sealed(val fk: ByteArray, val sealed: ByteArray, val h: ByteArray)

    private const val TAG_BYTES = 16
    private const val HEADER_BYTES = 8

    /** Seals a file under a fresh key; [fk] and [prefix] only as the shared vectors give them. */
    fun seal(file: ByteArray, fk: ByteArray? = null, prefix: ByteArray? = null): Sealed {
        val plan = sealFilePlan(file.size.toULong(), fk, prefix)
        val out = ByteArray(plan.sealed.last().toInt())
        plan.header.copyInto(out)
        for (index in 0 until plan.count.toInt()) {
            val (from, to) = range(plan.plain, index)
            val part = try {
                cipher(Cipher.ENCRYPT_MODE, plan, index).doFinal(file, from, to - from)
            } catch (error: GeneralSecurityException) {
                throw CoreException.Platform("the platform did not seal a segment")
            }
            val (at, end) = range(plan.sealed, index)
            if (part.size != end - at) throw CoreException.Refused("the platform sealed a segment wrongly")
            part.copyInto(out, at)
        }
        return Sealed(plan.fk, out, sha256(out))
    }

    /** Opens a sealed file: its bytes, or [CoreException.Refused] when it was changed, cut or reordered. */
    fun open(fk: ByteArray, sealed: ByteArray): ByteArray {
        val plan = openFilePlan(fk, sealed.size.toULong(), sealed.copyOfRange(0, minOf(HEADER_BYTES, sealed.size)))
        val out = ByteArray(plan.plain.last().toInt())
        for (index in 0 until plan.count.toInt()) {
            val (at, end) = range(plan.sealed, index)
            // A last segment shorter than a tag never reaches the cipher
            if (end - at < TAG_BYTES) throw changed()
            val part = try {
                cipher(Cipher.DECRYPT_MODE, plan, index).doFinal(sealed, at, end - at)
            } catch (error: GeneralSecurityException) {
                throw changed()
            }
            val (from, to) = range(plan.plain, index)
            if (part.size != to - from) throw changed()
            part.copyInto(out, from)
        }
        return out
    }

    /** SHA-256, as the entry's `h` of a sealed file: the receiver checks it before it opens anything. */
    fun sha256(bytes: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(bytes)

    /** The platform's AES-256-GCM as the core's port, for `sealFileOn` and `openFileOn`. */
    object JavaxAead : Aead {
        override fun seal(key: ByteArray, nonce: ByteArray, aad: ByteArray, plain: ByteArray): ByteArray =
            gcm(Cipher.ENCRYPT_MODE, key, nonce, aad).doFinal(plain)

        override fun unseal(key: ByteArray, nonce: ByteArray, aad: ByteArray, sealed: ByteArray): ByteArray = try {
            gcm(Cipher.DECRYPT_MODE, key, nonce, aad).doFinal(sealed)
        } catch (error: GeneralSecurityException) {
            throw CoreException.Refused("the segment does not open")
        }
    }

    private fun changed() = CoreException.Refused("the file does not open")

    private fun range(offsets: List<ULong>, index: Int) = offsets[index].toInt() to offsets[index + 1].toInt()

    private fun cipher(mode: Int, plan: FilePlan, index: Int): Cipher =
        gcm(mode, plan.key, plan.nonces.copyOfRange(index * 12, index * 12 + 12), plan.header)

    private fun gcm(mode: Int, key: ByteArray, nonce: ByteArray, aad: ByteArray): Cipher =
        Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(TAG_BYTES * 8, nonce))
            updateAAD(aad)
        }
}
