package com.essiarab.enigmals.callscreen

import android.content.Context
import android.content.Intent
import com.essiarab.enigmals.CallScreens

/**
 * EnigmaLS's default call screens, for an app's configuration (`screens = DefaultCallScreens`): the
 * call screen over the lock screen (CallActivity), the full-screen ring of a plain ring
 * (IncomingCallActivity) and the call setup (CallSetupActivity). Their manifest entries come with
 * this module.
 */
object DefaultCallScreens : CallScreens {
    override fun call(context: Context): Intent = Intent(context, CallActivity::class.java)
    override fun incoming(context: Context): Intent = Intent(context, IncomingCallActivity::class.java)
    override fun setup(context: Context): Intent = Intent(context, CallSetupActivity::class.java)
}
