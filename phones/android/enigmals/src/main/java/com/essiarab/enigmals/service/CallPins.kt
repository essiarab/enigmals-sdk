package com.essiarab.enigmals.service

import android.content.Context
import android.util.AtomicFile
import com.essiarab.enigmals.Enigmals
import com.essiarab.enigmals.core.CallPinMarks
import com.essiarab.enigmals.core.KeyPins
import com.essiarab.enigmals.core.PinsAway
import com.essiarab.enigmals.place.PlaceBox
import com.essiarab.enigmals.place.keep
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.ProviderException
import javax.crypto.AEADBadTagException

/**
 * The account keys this phone saw of the people it had calls with (docs/design/e2ee.md 4.1.2), sealed by a Keystore key
 * in a file no backup has: who this person calls is nobody else's to read.
 */
internal object CallPins {
    /** The marks of the keys this phone relied on, for its page (core/CallPinMarks.kt); null: none, or they cannot be read now. */
    fun marks(context: Context, key: String): String? = try {
        CallPinMarks.text(key, of(context, Enigmals.config(context).ids.keyAlias).every(), System.currentTimeMillis() / TURN_MS)
    } catch (e: PinsAway) {
        null
    }

    /** Others of the older ones go along each hour. */
    private const val TURN_MS = 3_600_000L

    fun of(context: Context, keyAlias: String): KeyPins {
        val box = PlaceBox("$keyAlias-pins")
        val file = AtomicFile(File(context.noBackupFilesDir, "enigmals-call-pins"))
        return KeyPins(
            load = {
                try {
                    box.open(file.readFully())
                } catch (e: FileNotFoundException) {
                    // Also what a file that cannot be opened now says
                    if (file.baseFile.exists()) throw PinsAway(e) else null
                } catch (e: AEADBadTagException) {
                    // Sealed by a key this phone no longer has: gone for good
                    null
                } catch (e: IOException) {
                    throw PinsAway(e)
                } catch (e: GeneralSecurityException) {
                    throw PinsAway(e)
                } catch (e: ProviderException) {
                    throw PinsAway(e)
                }
            },
            save = { bytes ->
                try {
                    file.keep(box.seal(bytes))
                } catch (e: IOException) {
                    // Pinned again at the next call
                    android.util.Log.w("EnigmaLS", "the keys' pins were not kept: ${e.javaClass.simpleName}")
                } catch (e: GeneralSecurityException) {
                    android.util.Log.w("EnigmaLS", "the keys' pins were not kept: ${e.javaClass.simpleName}")
                } catch (e: ProviderException) {
                    android.util.Log.w("EnigmaLS", "the keys' pins were not kept: ${e.javaClass.simpleName}")
                }
            },
        )
    }
}
