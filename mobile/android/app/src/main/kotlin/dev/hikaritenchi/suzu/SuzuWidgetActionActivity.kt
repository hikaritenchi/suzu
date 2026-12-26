package dev.hikaritenchi.suzu

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle

/**
 * Headless (Theme.NoDisplay) trampoline for Android home-screen widget list clicks.
 * Using PendingIntent.getActivity avoids Android 14/15/16 BAL blocks when launching
 * browser redemption/event URLs directly from the widget, while finishing synchronously
 * in onCreate() with zero UI flash for normal task toggles.
 */
class SuzuWidgetActionActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            val op = intent?.getStringExtra(SuzuWidgetProvider.EXTRA_WIDGET_OP)
                ?: SuzuWidgetProvider.OP_TOGGLE
            when (op) {
                SuzuWidgetProvider.OP_OPEN_URL -> {
                    val url = intent?.getStringExtra(SuzuWidgetProvider.EXTRA_ACTION_URL)?.trim()
                    if (!url.isNullOrEmpty()) {
                        val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(browserIntent)
                    }
                }

                else -> {
                    val itemId = intent?.getStringExtra(SuzuWidgetProvider.EXTRA_ITEM_ID)
                    if (!itemId.isNullOrBlank()) {
                        SuzuWidgetProvider.performLocalToggleAndSync(applicationContext, itemId)
                    }
                }
            }
        } catch (_: Exception) {
            // Never crash on malformed external URLs or missing browser handlers.
        } finally {
            finish()
        }
    }
}
