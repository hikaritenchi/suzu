package dev.hikaritenchi.suzu

import android.content.Context
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NAME
        ).setMethodCallHandler { call, result ->
            val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            when (call.method) {
                "readState" -> {
                    val map = mapOf(
                        "serverUrl" to prefs.getString(KEY_SERVER_URL, null),
                        "apiToken" to prefs.getString(KEY_API_TOKEN, null),
                        "snapshotJson" to prefs.getString(KEY_SNAPSHOT_JSON, null),
                        "dirtyIdsJson" to prefs.getString(KEY_DIRTY_IDS_JSON, "[]")
                    )
                    result.success(map)
                }

                "writeState" -> {
                    val args = call.arguments as? Map<*, *>
                    val serverUrl = args?.get("serverUrl") as? String ?: DEFAULT_SERVER_URL
                    val apiToken = args?.get("apiToken") as? String ?: ""
                    val snapshotJson = args?.get("snapshotJson") as? String ?: ""
                    val dirtyIdsJson = args?.get("dirtyIdsJson") as? String
                    val editor = prefs.edit()
                        .putString(KEY_SERVER_URL, serverUrl)
                        .putString(KEY_API_TOKEN, apiToken)
                        .putString(KEY_SNAPSHOT_JSON, snapshotJson)
                    if (dirtyIdsJson != null) {
                        editor.putString(KEY_DIRTY_IDS_JSON, dirtyIdsJson)
                    }
                    editor.apply()
                    SuzuWidgetProvider.updateAllWidgets(applicationContext)
                    result.success(null)
                }

                "refreshWidget" -> {
                    SuzuWidgetProvider.updateAllWidgets(applicationContext)
                    result.success(null)
                }

                "openUrl" -> {
                    val rawUrl = when (val args = call.arguments) {
                        is Map<*, *> -> args["url"] as? String
                        is String -> args
                        else -> null
                    }?.trim()
                    if (rawUrl.isNullOrEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(rawUrl)).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    companion object {
        const val CHANNEL_NAME = "dev.hikaritenchi.suzu/bridge"
        const val PREFS_NAME = "suzu_prefs"
        const val KEY_SERVER_URL = "server_url"
        const val KEY_API_TOKEN = "api_token"
        const val KEY_SNAPSHOT_JSON = "snapshot_json"
        const val KEY_DIRTY_IDS_JSON = "dirty_ids_json"
        const val DEFAULT_SERVER_URL = ""
    }
}
