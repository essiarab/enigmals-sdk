package com.essiarab.enigmals.place

import android.util.AtomicFile
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException

/**
 * What the phone keeps between two wakes ([PlaceState]): the newest base of each conversation alone, sealed by a Keystore
 * key, in the folder no backup takes (docs/design/away-places.md 3). What cannot be read any more is nothing: the
 * app's next opening hands it over anew.
 */
internal class PlaceStore(name: String, folder: File) : PlaceBook {
    private val box = PlaceBox("$name-box")
    private val file = AtomicFile(File(folder, "$name-held"))

    @Synchronized
    override fun read(): PlaceState = try {
        PlaceState.of(JSONObject(box.open(file.readFully()).toString(Charsets.UTF_8)))
    } catch (e: IOException) {
        PlaceState()
    } catch (e: GeneralSecurityException) {
        PlaceState()
    } catch (e: JSONException) {
        PlaceState()
    } catch (e: IllegalArgumentException) {
        PlaceState()
    }

    @Synchronized
    override fun change(how: (PlaceState) -> PlaceState): PlaceState {
        val before = read()
        val after = how(before)
        if (after != before) file.keep(box.seal(after.toJson().toString().toByteArray(Charsets.UTF_8)))
        return after
    }
}
