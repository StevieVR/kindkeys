package com.kindkeys.app.guard

import android.content.Context
import android.telephony.TelephonyManager
import java.util.Locale

/**
 * Who a child who seems to be struggling can talk to, free and at any time, in the country the phone is in.
 * Never a number from another country, which wouldn't work: where there's none here, it just says a helpline.
 * The same numbers as the iPhone's Helpline.swift.
 */
object Helpline {
    /** Follows "Talk to someone you trust, ". */
    fun words(country: String?): String = when (country?.uppercase(Locale.ROOT)) {
        "GB", "GG", "JE", "IM" -> "or call Childline free on 0800 1111, any time."
        "IE" -> "or call Childline free on 1800 66 66 66, any time."
        "US", "CA" -> "or call or text 988, any time."
        "AU" -> "or call Kids Helpline free on 1800 55 1800, any time."
        "NZ" -> "or call or text 1737 free, any time."
        else -> "or to a helpline near you."
    }

    /** The country of the network the phone is on (no permission needed), or else its SIM's, or the one it's set to. */
    fun here(ctx: Context): String {
        val phone = ctx.getSystemService(TelephonyManager::class.java)
        return words(listOf(phone?.networkCountryIso, phone?.simCountryIso, Locale.getDefault().country).firstOrNull { !it.isNullOrBlank() })
    }
}
