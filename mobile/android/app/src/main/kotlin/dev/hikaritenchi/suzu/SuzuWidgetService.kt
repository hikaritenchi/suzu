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

        val (bgRes, textColor) = when (row.badgeStyle) {
            BadgeStyle.CRITICAL -> R.drawable.suzu_badge_critical to Color.parseColor("#FB7185")
            BadgeStyle.SOON -> R.drawable.suzu_badge_soon to Color.parseColor("#FBBF24")
            BadgeStyle.EVENT -> R.drawable.suzu_badge_event to Color.parseColor("#7DD3FC")
            BadgeStyle.ROUTINE -> R.drawable.suzu_badge_routine to Color.parseColor("#94A3B8")
        }
        views.setInt(R.id.widget_item_badge, "setBackgroundResource", bgRes)
        views.setTextColor(R.id.widget_item_badge, textColor)

        val toggleFillIn = Intent().apply {
            putExtra(SuzuWidgetProvider.EXTRA_WIDGET_OP, SuzuWidgetProvider.OP_TOGGLE)
            putExtra(SuzuWidgetProvider.EXTRA_ITEM_ID, row.id)
        }
        views.setOnClickFillInIntent(R.id.widget_item_toggle, toggleFillIn)

        if (row.actionUrl != null) {
            views.setViewVisibility(R.id.widget_item_open, View.VISIBLE)
            views.setTextViewText(R.id.widget_item_open, row.actionLabel ?: "Open ↗")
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
