package dev.hikaritenchi.suzu

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService

class SuzuWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory {
        return SuzuRemoteViewsFactory(applicationContext)
    }
}

private class SuzuRemoteViewsFactory(
    private val context: Context
) : RemoteViewsService.RemoteViewsFactory {
    private var rows: List<WidgetRow> = emptyList()

    override fun onCreate() {
        loadRows()
    }

    override fun onDataSetChanged() {
        loadRows()
    }

    private fun loadRows() {
        val prefs = context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
        val snapshotJson = prefs.getString(MainActivity.KEY_SNAPSHOT_JSON, null)
        rows = SuzuResetEvaluator.buildWidgetSummary(snapshotJson, System.currentTimeMillis()).rows
    }

    override fun onDestroy() {
        rows = emptyList()
    }

    override fun getCount(): Int = rows.size

    override fun getViewAt(position: Int): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.suzu_widget_item)
        if (position < 0 || position >= rows.size) return views
        val row = rows[position]

        views.setTextViewText(R.id.widget_item_title, row.title)
        views.setTextViewText(R.id.widget_item_badge, row.badgeText)

        val (bgRes, textColor, accentColor) = when (row.badgeStyle) {
            BadgeStyle.CRITICAL -> Triple(
                R.drawable.suzu_badge_critical,
                Color.parseColor("#FB7185"),
                Color.parseColor("#FB7185")
            )
            BadgeStyle.SOON -> Triple(
                R.drawable.suzu_badge_soon,
                Color.parseColor("#FBBF24"),
                Color.parseColor("#FBBF24")
            )
            BadgeStyle.EVENT -> Triple(
                R.drawable.suzu_badge_gold,
                Color.parseColor("#FDE68A"),
                Color.parseColor("#FDE68A")
            )
            BadgeStyle.ROUTINE -> Triple(
                R.drawable.suzu_badge_routine,
                Color.parseColor("#94A3B8"),
                Color.TRANSPARENT
            )
        }
        views.setInt(R.id.widget_item_badge, "setBackgroundResource", bgRes)
        views.setTextColor(R.id.widget_item_badge, textColor)

        if (row.isEvent || row.hasAutomationAlert) {
            views.setViewVisibility(R.id.widget_item_accent, View.VISIBLE)
            views.setInt(R.id.widget_item_accent, "setBackgroundColor", accentColor)
        } else {
            views.setViewVisibility(R.id.widget_item_accent, View.GONE)
        }

        val toggleFillIn = Intent().apply {
            putExtra(SuzuWidgetProvider.EXTRA_WIDGET_OP, SuzuWidgetProvider.OP_TOGGLE)
            putExtra(SuzuWidgetProvider.EXTRA_ITEM_ID, row.id)
        }
        views.setOnClickFillInIntent(R.id.widget_item_toggle, toggleFillIn)

        if (row.actionUrl != null) {
            views.setViewVisibility(R.id.widget_item_open, View.VISIBLE)
            val label = row.actionLabel ?: "Open ↗"
            views.setTextViewText(R.id.widget_item_open, label)
            val isRedeem = label.startsWith("Redeem")
            views.setInt(
                R.id.widget_item_open,
                "setBackgroundResource",
                if (isRedeem) R.drawable.suzu_badge_gold else R.drawable.suzu_badge_event
            )
            views.setTextColor(
                R.id.widget_item_open,
                Color.parseColor(if (isRedeem) "#FDE68A" else "#7DD3FC")
            )
            val openFillIn = Intent().apply {
                putExtra(SuzuWidgetProvider.EXTRA_WIDGET_OP, SuzuWidgetProvider.OP_OPEN_URL)
                putExtra(SuzuWidgetProvider.EXTRA_ITEM_ID, row.id)
                putExtra(SuzuWidgetProvider.EXTRA_ACTION_URL, row.actionUrl)
            }
            views.setOnClickFillInIntent(R.id.widget_item_open, openFillIn)
        } else {
            views.setViewVisibility(R.id.widget_item_open, View.GONE)
        }
        return views
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount(): Int = 1

    override fun getItemId(position: Int): Long = position.toLong()

    override fun hasStableIds(): Boolean = false
}
