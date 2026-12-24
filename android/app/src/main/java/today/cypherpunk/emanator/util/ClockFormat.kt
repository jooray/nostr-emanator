package today.cypherpunk.emanator.util

import android.app.LocaleManager
import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import android.os.Build
import android.text.format.DateFormat
import androidx.compose.runtime.staticCompositionLocalOf

/** Whether times read 14:30 (true) or 2:30 PM; provided once in EmanatorRoot. */
val LocalUse24Hour = staticCompositionLocalOf { true }

/** The user's time format setting: "12", "24", or null to follow the phone. */
object ClockFormat {
    fun use24Hour(setting: String?, phone: Boolean): Boolean = when (setting) {
        "12" -> false
        "24" -> true
        else -> phone
    }

    /**
     * What the phone's own clock shows. When its 24-hour switch is left on the
     * language's default, that means the phone's language: the app's may differ,
     * and the app's context reports only that one.
     */
    fun phoneUses24Hour(context: Context): Boolean {
        val phoneLocales = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.getSystemService(LocaleManager::class.java).systemLocales
        } else {
            Resources.getSystem().configuration.locales
        }
        val config = Configuration(context.resources.configuration).apply { setLocales(phoneLocales) }
        return DateFormat.is24HourFormat(context.createConfigurationContext(config))
    }
}
