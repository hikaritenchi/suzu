package dev.hikaritenchi.suzu

import android.app.ActivityOptions
import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.widget.RemoteViews
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.Executors

class SuzuWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (widgetId in appWidgetIds) {
            renderWidget(context, appWidgetManager, widgetId)
        }
        appWidgetManager.notifyAppWidgetViewDataChanged(appWidgetIds, R.id.widget_list)
        scheduleNextBoundaryAlarm(context)

        val prefs = context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
        val token = prefs.getString(MainActivity.KEY_API_TOKEN, "")?.trim().orEmpty()
        if (token.isNotEmpty()) {
            val pendingResult = goAsync()
            executor.execute {
                try {
                    syncDirtyAndFetchBootstrap(context)
                } finally {
                    pendingResult.finish()
                }
            }
        }
    }

    override fun onDisabled(context: Context) {
        super.onDisabled(context)
        cancelBoundaryAlarm(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_TOGGLE_ITEM -> {
                val itemId = intent.getStringExtra(EXTRA_ITEM_ID) ?: return
                applyLocalToggle(context, itemId)
                updateAllWidgets(context)

                val prefs =
                    context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
                val token = prefs.getString(MainActivity.KEY_API_TOKEN, "")?.trim().orEmpty()
                if (token.isNotEmpty()) {
                    val pendingResult = goAsync()
                    executor.execute {
                        try {
                            postToggleAndRefresh(context, itemId)
                        } finally {
                            pendingResult.finish()
                        }
                    }
                }
            }

            ACTION_REFRESH -> {
                updateAllWidgets(context)
                val prefs =
                    context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
                val token = prefs.getString(MainActivity.KEY_API_TOKEN, "")?.trim().orEmpty()
                if (token.isNotEmpty()) {
                    val pendingResult = goAsync()
                    executor.execute {
                        try {
                            syncDirtyAndFetchBootstrap(context)
                        } finally {
                            pendingResult.finish()
                        }
                    }
                }
            }

            ACTION_BOUNDARY_TICK -> {
                updateAllWidgets(context)
            }
        }
    }

    companion object {
        const val ACTION_TOGGLE_ITEM = "dev.hikaritenchi.suzu.ACTION_TOGGLE_ITEM"
        const val ACTION_REFRESH = "dev.hikaritenchi.suzu.ACTION_REFRESH"
        const val ACTION_BOUNDARY_TICK = "dev.hikaritenchi.suzu.ACTION_BOUNDARY_TICK"

        const val EXTRA_ITEM_ID = "suzu_item_id"
        const val EXTRA_WIDGET_OP = "suzu_widget_op"
        const val EXTRA_ACTION_URL = "suzu_action_url"

        const val OP_TOGGLE = "toggle"
        const val OP_OPEN_URL = "open_url"

        private const val REQUEST_OPEN_APP = 0
        private const val REQUEST_REFRESH = 1
        private const val REQUEST_ROW_TEMPLATE = 2
        private const val REQUEST_BOUNDARY_ALARM = 3

        private val prefsLock = Any()
        private val executor = Executors.newSingleThreadExecutor()

        fun performLocalToggleAndSync(context: Context, itemId: String) {
            applyLocalToggle(context, itemId)
            updateAllWidgets(context)

            val prefs = context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
            val token = prefs.getString(MainActivity.KEY_API_TOKEN, "")?.trim().orEmpty()
            if (token.isNotEmpty()) {
                val appContext = context.applicationContext
                executor.execute {
                    postToggleAndRefresh(appContext, itemId)
                }
            }
        }

        private fun applyLocalToggle(context: Context, itemId: String) {
            synchronized(prefsLock) {
                val prefs =
                    context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
                val current = prefs.getString(MainActivity.KEY_SNAPSHOT_JSON, null)
                val updated = SuzuResetEvaluator.toggleItemInSnapshotJson(
                    current,
                    itemId,
                    System.currentTimeMillis()
                )
                val dirtyIds = SuzuResetEvaluator.parseDirtyIds(
                    prefs.getString(MainActivity.KEY_DIRTY_IDS_JSON, null)
                )
                dirtyIds.add(itemId)
                prefs.edit()
                    .putString(MainActivity.KEY_SNAPSHOT_JSON, updated)
                    .putString(
                        MainActivity.KEY_DIRTY_IDS_JSON,
                        SuzuResetEvaluator.encodeDirtyIds(dirtyIds)
                    )
                    .apply()
            }
        }

        fun updateAllWidgets(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, SuzuWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            if (ids.isEmpty()) {
                cancelBoundaryAlarm(context)
                return
            }
            for (id in ids) {
                renderWidget(context, manager, id)
            }
            manager.notifyAppWidgetViewDataChanged(ids, R.id.widget_list)
            scheduleNextBoundaryAlarm(context)
        }

        private fun boundaryAlarmPendingIntent(context: Context): PendingIntent {
            val intent = Intent(context, SuzuWidgetProvider::class.java).apply {
                action = ACTION_BOUNDARY_TICK
            }
            return PendingIntent.getBroadcast(
                context,
                REQUEST_BOUNDARY_ALARM,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        private fun scheduleNextBoundaryAlarm(context: Context) {
            val alarmManager =
                context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            val prefs = context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
            val snapshotJson = prefs.getString(MainActivity.KEY_SNAPSHOT_JSON, null)
            val nextBoundary = SuzuResetEvaluator.computeNextBoundaryUtcMillis(
                snapshotJson,
                System.currentTimeMillis()
            )
            val pending = boundaryAlarmPendingIntent(context)
            if (nextBoundary == null) {
                alarmManager.cancel(pending)
                return
            }
            alarmManager.setWindow(
                AlarmManager.RTC,
                nextBoundary,
                5L * 60_000L,
                pending
            )
        }

        private fun cancelBoundaryAlarm(context: Context) {
            val alarmManager =
                context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            alarmManager.cancel(boundaryAlarmPendingIntent(context))
        }

        private fun renderWidget(
            context: Context,
            manager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs =
                context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
            val snapshotJson = prefs.getString(MainActivity.KEY_SNAPSHOT_JSON, null)
            val summary =
                SuzuResetEvaluator.buildWidgetSummary(snapshotJson, System.currentTimeMillis())

            val views = RemoteViews(context.packageName, R.layout.suzu_widget)

            val summaryText = when {
                summary.alertCount > 0 ->
                    "⚠ ${summary.alertCount} check-in needs attention"

                summary.activeEventCount == 0 && summary.remainingRoutineCount == 0 ->
                    "All caught up"

                summary.activeEventCount > 0 ->
                    "${summary.activeEventCount} event${if (summary.activeEventCount == 1) "" else "s"} • ${summary.remainingRoutineCount} dailies"

                else ->
                    "${summary.remainingRoutineCount} dailies left"
            }
            views.setTextViewText(R.id.widget_summary, summaryText)
            views.setTextColor(
                R.id.widget_summary,
                Color.parseColor(if (summary.alertCount > 0) "#FB7185" else "#94A3B8")
            )

            val openAppIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val openAppPending = PendingIntent.getActivity(
                context,
                REQUEST_OPEN_APP,
                openAppIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_header, openAppPending)

            val refreshIntent = Intent(context, SuzuWidgetProvider::class.java).apply {
                action = ACTION_REFRESH
            }
            val refreshPending = PendingIntent.getBroadcast(
                context,
                REQUEST_REFRESH,
                refreshIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_refresh_btn, refreshPending)

            val serviceIntent = Intent(context, SuzuWidgetService::class.java).apply {
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
                data = Uri.parse(toUri(Intent.URI_INTENT_SCHEME))
            }
            @Suppress("DEPRECATION")
            views.setRemoteAdapter(R.id.widget_list, serviceIntent)
            views.setEmptyView(R.id.widget_list, R.id.widget_empty)

            // Explicit class Activity template + FLAG_MUTABLE required on Android 12+ for ListView fillInIntent
            val actionTemplateIntent = Intent(context, SuzuWidgetActionActivity::class.java)
            val mutableFlag = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                PendingIntent.FLAG_MUTABLE
            } else {
                0
            }
            val templateOptions = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
                ActivityOptions.makeBasic()
                    .setPendingIntentCreatorBackgroundActivityStartMode(
                        ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
                    )
                    .toBundle()
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                ActivityOptions.makeBasic()
                    .setPendingIntentBackgroundActivityStartMode(
                        ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
                    )
                    .toBundle()
            } else {
                null
            }
            val actionTemplatePending = if (templateOptions != null) {
                PendingIntent.getActivity(
                    context,
                    REQUEST_ROW_TEMPLATE,
                    actionTemplateIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or mutableFlag,
                    templateOptions
                )
            } else {
                PendingIntent.getActivity(
                    context,
                    REQUEST_ROW_TEMPLATE,
                    actionTemplateIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or mutableFlag
                )
            }
            views.setPendingIntentTemplate(R.id.widget_list, actionTemplatePending)

            manager.updateAppWidget(appWidgetId, views)
        }

        private fun normalizedBaseUrl(context: Context): String {
            val prefs =
                context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
            var url = prefs.getString(MainActivity.KEY_SERVER_URL, MainActivity.DEFAULT_SERVER_URL)
                ?.trim()
                .orEmpty()
            while (url.endsWith("/")) {
                url = url.dropLast(1)
            }
            return url
        }

        private fun syncDirtyAndFetchBootstrap(context: Context) {
            val prefs =
                context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
            val baseUrl = normalizedBaseUrl(context)
            val token = prefs.getString(MainActivity.KEY_API_TOKEN, "")?.trim().orEmpty()
            if (baseUrl.isEmpty() || token.isEmpty()) return

            val (snapshotBefore, dirtyBefore) = synchronized(prefsLock) {
                val snap = prefs.getString(MainActivity.KEY_SNAPSHOT_JSON, null)
                val dirty = SuzuResetEvaluator.parseDirtyIds(
                    prefs.getString(MainActivity.KEY_DIRTY_IDS_JSON, null)
                )
                snap to dirty
            }

            if (dirtyBefore.isNotEmpty()) {
                val payload = SuzuResetEvaluator.extractDirtyItemsPayload(snapshotBefore, dirtyBefore)
                if (payload != null) {
                    var conn: HttpURLConnection? = null
                    try {
                        conn = (URL("$baseUrl/api/import").openConnection() as HttpURLConnection)
                            .apply {
                                requestMethod = "POST"
                                doOutput = true
                                connectTimeout = 5000
                                readTimeout = 5000
                                setRequestProperty("Accept", "application/json")
                                setRequestProperty("Content-Type", "application/json")
                                setRequestProperty("Authorization", "Bearer $token")
                                setRequestProperty("X-Suzu-Token", token)
                            }
                        OutputStreamWriter(conn.outputStream).use { it.write(payload) }
                        if (conn.responseCode in 200..299) {
                            val body = conn.inputStream.bufferedReader().use { it.readText() }
                            if (body.isNotBlank()) {
                                saveMergedRemoteSnapshot(context, body, syncedIds = dirtyBefore)
                                updateAllWidgets(context)
                                return
                            }
                        } else {
                            return
                        }
                    } catch (_: Exception) {
                        // Still offline; preserve dirty items locally without clobbering.
                        return
                    } finally {
                        conn?.disconnect()
                    }
                }
            }

            var conn: HttpURLConnection? = null
            try {
                conn = (URL("$baseUrl/api/bootstrap").openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 5000
                    readTimeout = 5000
                    setRequestProperty("Accept", "application/json")
                    setRequestProperty("Authorization", "Bearer $token")
                    setRequestProperty("X-Suzu-Token", token)
                }
                if (conn.responseCode in 200..299) {
                    val body = conn.inputStream.bufferedReader().use { it.readText() }
                    if (body.isNotBlank()) {
                        saveMergedRemoteSnapshot(context, body, syncedIds = emptySet())
                        updateAllWidgets(context)
                    }
                }
            } catch (_: Exception) {
                // Keep cached local snapshot when offline.
            } finally {
                conn?.disconnect()
            }
        }

        private fun saveMergedRemoteSnapshot(
            context: Context,
            remoteBody: String,
            syncedIds: Set<String>
        ) {
            synchronized(prefsLock) {
                val prefs =
                    context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
                val currentLocal = prefs.getString(MainActivity.KEY_SNAPSHOT_JSON, null)
                val currentDirty = SuzuResetEvaluator.parseDirtyIds(
                    prefs.getString(MainActivity.KEY_DIRTY_IDS_JSON, null)
                )
                currentDirty.removeAll(syncedIds)
                val merged = SuzuResetEvaluator.mergeBootstrapPreservingDirty(
                    currentLocal,
                    remoteBody,
                    currentDirty
                )
                prefs.edit()
                    .putString(MainActivity.KEY_SNAPSHOT_JSON, merged)
                    .putString(
                        MainActivity.KEY_DIRTY_IDS_JSON,
                        SuzuResetEvaluator.encodeDirtyIds(currentDirty)
                    )
                    .apply()
            }
        }

        private fun postToggleAndRefresh(context: Context, itemId: String) {
            val prefs =
                context.getSharedPreferences(MainActivity.PREFS_NAME, Context.MODE_PRIVATE)
            val baseUrl = normalizedBaseUrl(context)
            val token = prefs.getString(MainActivity.KEY_API_TOKEN, "")?.trim().orEmpty()
            if (baseUrl.isEmpty() || token.isEmpty()) return

            var conn: HttpURLConnection? = null
            try {
                val encodedId = URLEncoder.encode(itemId, "UTF-8")
                conn = (URL("$baseUrl/api/items/$encodedId/action").openConnection() as HttpURLConnection)
                    .apply {
                        requestMethod = "POST"
                        doOutput = true
                        connectTimeout = 5000
                        readTimeout = 5000
                        setRequestProperty("Accept", "application/json")
                        setRequestProperty("Content-Type", "application/json")
                        setRequestProperty("Authorization", "Bearer $token")
                        setRequestProperty("X-Suzu-Token", token)
                    }
                OutputStreamWriter(conn.outputStream).use { it.write("""{"action":"toggle"}""") }
                if (conn.responseCode in 200..299) {
                    synchronized(prefsLock) {
                        val dirty = SuzuResetEvaluator.parseDirtyIds(
                            prefs.getString(MainActivity.KEY_DIRTY_IDS_JSON, null)
                        )
                        dirty.remove(itemId)
                        prefs.edit()
                            .putString(
                                MainActivity.KEY_DIRTY_IDS_JSON,
                                SuzuResetEvaluator.encodeDirtyIds(dirty)
                            )
                            .apply()
                    }
                    syncDirtyAndFetchBootstrap(context)
                }
            } catch (_: Exception) {
                // Optimistic local state + dirty flag stay preserved for the next sync.
            } finally {
                conn?.disconnect()
            }
        }
    }
}
