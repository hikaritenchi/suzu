package dev.hikaritenchi.suzu

import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone

data class WidgetRow(
    val id: String,
    val title: String,
    val badgeText: String,
    val badgeStyle: BadgeStyle,
    val isEvent: Boolean,
    val actionUrl: String? = null,
    val actionLabel: String? = null,
    val hasAutomationAlert: Boolean = false
)

enum class BadgeStyle { CRITICAL, SOON, EVENT, ROUTINE }

data class WidgetRenderSummary(
    val activeEventCount: Int,
    val remainingRoutineCount: Int,
    val rows: List<WidgetRow>,
    val alertCount: Int = 0
)

object SuzuResetEvaluator {
    private val utcTz: TimeZone = TimeZone.getTimeZone("UTC")
    private val isoUtcRegex =
        Regex("""^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}:\d{2})(?:\.(\d+))?(Z|z|([+-])(\d{2}):?(\d{2}))$""")

    private const val DAY_MS = 86_400_000L
    private const val WEEK_MS = 7L * DAY_MS

    fun parseUtcMillis(raw: String?): Long? {
        if (raw.isNullOrBlank()) return null
        val cleaned = raw.trim()
        val match = isoUtcRegex.matchEntire(cleaned) ?: return null
        val datePart = match.groupValues[1]
        val timePart = match.groupValues[2]
        val fracPart = match.groupValues[3]
        val tzSign = match.groupValues[5]
        val tzHour = match.groupValues[6]
        val tzMin = match.groupValues[7]

        return try {
            val fmt = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).apply {
                timeZone = utcTz
                isLenient = false
            }
            val baseMs = fmt.parse("$datePart $timePart")?.time ?: return null
            val millis = if (fracPart.isEmpty()) {
                0L
            } else {
                fracPart.padEnd(3, '0').take(3).toLongOrNull() ?: 0L
            }
            val offsetMs = if (tzSign.isNotEmpty()) {
                val hours = tzHour.toLongOrNull() ?: return null
                val mins = tzMin.toLongOrNull() ?: return null
                val sign = if (tzSign == "-") -1L else 1L
                sign * (hours * 60L + mins) * 60_000L
            } else {
                0L
            }
            baseMs + millis - offsetMs
        } catch (_: Exception) {
            null
        }
    }

    fun formatUtcMillis(epochMs: Long): String {
        val fmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply {
            timeZone = utcTz
        }
        return fmt.format(Date(epochMs))
    }

    fun resolveActionUrl(item: JSONObject): String? {
        val explicit =
            if (item.isNull("externalUrl")) null else item.optString("externalUrl", "").trim()
        if (!explicit.isNullOrEmpty()) return explicit

        val code =
            if (item.isNull("promoCode")) null else item.optString("promoCode", "").trim()
        if (code.isNullOrEmpty()) return null

        val encoded = URLEncoder.encode(code, "UTF-8").replace("+", "%20")
        return when (item.optString("gameId", "").lowercase(Locale.US)) {
            "petit-planet" -> "https://planet.hoyoverse.com/en-us/redeem?code=$encoded"
            "genshin-impact", "genshin" -> "https://genshin.hoyoverse.com/en/gift?code=$encoded"
            "honkai-star-rail", "hsr" -> "https://hsr.hoyoverse.com/gift?code=$encoded"
            "zenless-zone-zero", "zzz" -> "https://zenless.hoyoverse.com/redemption?code=$encoded"
            else -> null
        }
    }

    fun computeWindowStartUtc(rule: JSONObject, nowUtcMs: Long): Long {
        val offsetMs = rule.optInt("utcOffsetMinutes", 0) * 60_000L
        val cadence = rule.optString("cadence", "daily")
        val resetHour = rule.optInt("resetHour", 0)
        val resetMinute = rule.optInt("resetMinute", 0)
        val shiftedMs = nowUtcMs + offsetMs

        val cal = Calendar.getInstance(utcTz).apply { timeInMillis = shiftedMs }

        val windowStartShiftedMs: Long = if (cadence == "weekly") {
            val targetIsoWeekday = rule.optInt("resetWeekday", 1).coerceIn(1, 7)
            val calDow = cal.get(Calendar.DAY_OF_WEEK) // Sun=1, Mon=2 .. Sat=7
            val isoWeekday = if (calDow == Calendar.SUNDAY) 7 else calDow - 1
            val daysSince = (isoWeekday - targetIsoWeekday + 7) % 7

            val anchorCal = Calendar.getInstance(utcTz).apply {
                timeInMillis = shiftedMs
                set(Calendar.HOUR_OF_DAY, 0)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
                add(Calendar.DAY_OF_YEAR, -daysSince)
                set(Calendar.HOUR_OF_DAY, resetHour)
                set(Calendar.MINUTE, resetMinute)
            }
            val anchorMs = anchorCal.timeInMillis
            if (shiftedMs < anchorMs) anchorMs - WEEK_MS else anchorMs
        } else {
            val anchorCal = Calendar.getInstance(utcTz).apply {
                timeInMillis = shiftedMs
                set(Calendar.HOUR_OF_DAY, resetHour)
                set(Calendar.MINUTE, resetMinute)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            val anchorMs = anchorCal.timeInMillis
            if (shiftedMs < anchorMs) anchorMs - DAY_MS else anchorMs
        }

        return windowStartShiftedMs - offsetMs
    }

    fun computeNextResetUtc(rule: JSONObject, nowUtcMs: Long): Long {
        val windowStart = computeWindowStartUtc(rule, nowUtcMs)
        val cadence = rule.optString("cadence", "daily")
        return windowStart + if (cadence == "weekly") WEEK_MS else DAY_MS
    }

    fun effectiveCount(
        item: JSONObject,
        rulesById: Map<String, JSONObject>,
        nowUtcMs: Long
    ): Int {
        val target = item.optInt("targetCount", 1).coerceAtLeast(1)
        val progress = item.optInt("progressCount", 0).coerceIn(0, target)
        val kind = item.optString("kind", "routine")
        val eventMode = item.optString("eventMode", "")

        if (kind == "event" && eventMode == "one_time") {
            return progress
        }
        val ruleId = if (item.isNull("resetRuleId")) null else item.optString("resetRuleId", "")
        if (ruleId.isNullOrBlank()) return progress
        val rule = rulesById[ruleId] ?: return progress

        val updatedRaw =
            if (item.isNull("progressUpdatedAtUtc")) null else item.optString("progressUpdatedAtUtc", "")
        val updatedMs = parseUtcMillis(updatedRaw) ?: return 0
        val windowStartMs = computeWindowStartUtc(rule, nowUtcMs)
        return if (updatedMs < windowStartMs) 0 else progress
    }

    fun buildWidgetSummary(snapshotJson: String?, nowUtcMs: Long): WidgetRenderSummary {
        val root = parseRootOrDefault(snapshotJson, nowUtcMs)
        val rulesById = indexById(root.optJSONArray("resetRules"))
        val gamesById = indexById(root.optJSONArray("games"))

        val itemsArr = root.optJSONArray("items") ?: JSONArray()
        val eventEntries = mutableListOf<Triple<Long, Int, WidgetRow>>()
        val alertRoutineEntries = mutableListOf<Pair<Int, WidgetRow>>()
        val routineEntries = mutableListOf<Pair<Int, WidgetRow>>()
        var alertCount = 0

        for (i in 0 until itemsArr.length()) {
            val item = itemsArr.optJSONObject(i) ?: continue
            if (item.optBoolean("archived", false)) continue

            val id = item.optString("id", "")
            val title = item.optString("title", "")
            if (id.isBlank() || title.isBlank()) continue

            val autoObj = if (item.isNull("automationStatus")) null else item.optJSONObject("automationStatus")
            val autoState = autoObj?.optString("state", "")?.trim().orEmpty()
            val isAlert = autoState.isNotEmpty() && autoState != "idle" && autoState != "ok"

            val target = item.optInt("targetCount", 1).coerceAtLeast(1)
            val eff = effectiveCount(item, rulesById, nowUtcMs)
            if (eff >= target && !isAlert) continue

            if (isAlert) alertCount++

            val kind = item.optString("kind", "routine")
            val game = gamesById[item.optString("gameId", "")]
            val shortGame = game?.optString("shortName", "Game") ?: "Suzu"
            val sortOrder = item.optInt("sortOrder", 0)
            val actionUrl = resolveActionUrl(item)
            val hasPromoCode =
                !item.isNull("promoCode") && item.optString("promoCode", "").isNotBlank()
            val actionLabel = when {
                actionUrl == null -> null
                hasPromoCode -> "Redeem ↗"
                else -> "Open ↗"
            }

            if (kind == "event") {
                val startsRaw =
                    if (item.isNull("startsAtUtc")) null else item.optString("startsAtUtc", "")
                val startsMs = parseUtcMillis(startsRaw)
                if (startsMs != null && nowUtcMs < startsMs) continue

                val endsRaw = if (item.isNull("endsAtUtc")) null else item.optString("endsAtUtc", "")
                val endsMs = parseUtcMillis(endsRaw)
                if (endsMs != null && nowUtcMs >= endsMs) continue

                val remainingMs = if (endsMs != null) (endsMs - nowUtcMs).coerceAtLeast(0L) else null
                val style = when {
                    isAlert -> BadgeStyle.CRITICAL
                    remainingMs != null && remainingMs < 24L * 3_600_000L -> BadgeStyle.CRITICAL
                    remainingMs != null && remainingMs < 72L * 3_600_000L -> BadgeStyle.SOON
                    else -> BadgeStyle.EVENT
                }
                val countdown = if (remainingMs != null) {
                    "EVENT • ${formatDurationShort(remainingMs)} left"
                } else {
                    "EVENT • $shortGame"
                }
                val badge = if (target > 1) "$countdown ($eff/$target)" else countdown
                eventEntries.add(
                    Triple(
                        endsMs ?: Long.MAX_VALUE,
                        sortOrder,
                        WidgetRow(id, title, badge, style, true, actionUrl, actionLabel, isAlert)
                    )
                )
            } else if (isAlert) {
                val alertPrefix = when (autoState) {
                    "needs_reauth" -> "⚠ RE-AUTH"
                    "captcha_blocked" -> "⚠ CAPTCHA"
                    else -> "⚠ CHECK-IN"
                }
                val badge = "$alertPrefix • $shortGame"
                alertRoutineEntries.add(
                    sortOrder to WidgetRow(
                        id,
                        title,
                        badge,
                        BadgeStyle.CRITICAL,
                        false,
                        actionUrl,
                        actionLabel,
                        true
                    )
                )
            } else {
                val badge = if (target > 1) "$shortGame • $eff/$target" else shortGame
                routineEntries.add(
                    sortOrder to WidgetRow(id, title, badge, BadgeStyle.ROUTINE, false, actionUrl, actionLabel, false)
                )
            }
        }

        eventEntries.sortWith(compareBy<Triple<Long, Int, WidgetRow>> { it.first }.thenBy { it.second })
        alertRoutineEntries.sortBy { it.first }
        routineEntries.sortBy { it.first }

        val rows = ArrayList<WidgetRow>(
            eventEntries.size + alertRoutineEntries.size + routineEntries.size
        )
        eventEntries.forEach { rows.add(it.third) }
        alertRoutineEntries.forEach { rows.add(it.second) }
        routineEntries.forEach { rows.add(it.second) }

        return WidgetRenderSummary(
            activeEventCount = eventEntries.size,
            remainingRoutineCount = alertRoutineEntries.size + routineEntries.size,
            rows = rows,
            alertCount = alertCount
        )
    }

    fun computeNextBoundaryUtcMillis(snapshotJson: String?, nowUtcMs: Long): Long? {
        val root = parseRootOrDefault(snapshotJson, nowUtcMs)
        val rulesById = indexById(root.optJSONArray("resetRules"))
        val itemsArr = root.optJSONArray("items") ?: JSONArray()

        var earliest: Long? = null
        fun consider(ts: Long?) {
            if (ts == null || ts <= nowUtcMs) return
            if (earliest == null || ts < earliest!!) {
                earliest = ts
            }
        }

        for (i in 0 until itemsArr.length()) {
            val item = itemsArr.optJSONObject(i) ?: continue
            if (item.optBoolean("archived", false)) continue

            val kind = item.optString("kind", "routine")
            if (kind == "event") {
                val startsRaw =
                    if (item.isNull("startsAtUtc")) null else item.optString("startsAtUtc", "")
                val endsRaw =
                    if (item.isNull("endsAtUtc")) null else item.optString("endsAtUtc", "")
                val startsMs = parseUtcMillis(startsRaw)
                val endsMs = parseUtcMillis(endsRaw)
                consider(startsMs)
                if (endsMs != null) {
                    consider(endsMs)
                    consider(endsMs - 24L * 3_600_000L)
                    consider(endsMs - 72L * 3_600_000L)
                }
            }

            val ruleId = if (item.isNull("resetRuleId")) null else item.optString("resetRuleId", "")
            if (!ruleId.isNullOrBlank()) {
                val rule = rulesById[ruleId]
                if (rule != null) {
                    consider(computeNextResetUtc(rule, nowUtcMs))
                }
            }
        }

        return earliest?.coerceAtLeast(nowUtcMs + 5_000L)
    }

    fun toggleItemInSnapshotJson(snapshotJson: String?, itemId: String, nowUtcMs: Long): String {
        val root = parseRootOrDefault(snapshotJson, nowUtcMs)
        val rulesById = indexById(root.optJSONArray("resetRules"))

        val itemsArr = root.optJSONArray("items") ?: JSONArray()
        val nowIso = formatUtcMillis(nowUtcMs)
        for (i in 0 until itemsArr.length()) {
            val item = itemsArr.optJSONObject(i) ?: continue
            if (item.optString("id") != itemId) continue

            val target = item.optInt("targetCount", 1).coerceAtLeast(1)
            val eff = effectiveCount(item, rulesById, nowUtcMs)
            val nextCount = if (target <= 1) {
                if (eff >= 1) 0 else 1
            } else {
                if (eff >= target) 0 else eff + 1
            }
            item.put("progressCount", nextCount)
            item.put("progressUpdatedAtUtc", nowIso)
            item.put("updatedAtUtc", nowIso)
            break
        }
        root.put("serverTimeUtc", nowIso)
        return root.toString()
    }

    fun parseDirtyIds(rawJson: String?): MutableSet<String> {
        val result = linkedSetOf<String>()
        if (rawJson.isNullOrBlank()) return result
        try {
            val arr = JSONArray(rawJson)
            for (i in 0 until arr.length()) {
                val id = arr.optString(i, "").trim()
                if (id.isNotEmpty()) result.add(id)
            }
        } catch (_: Exception) {
            // Ignore malformed JSON.
        }
        return result
    }

    fun encodeDirtyIds(ids: Set<String>): String {
        val arr = JSONArray()
        ids.forEach { if (it.isNotBlank()) arr.put(it) }
        return arr.toString()
    }

    fun extractDirtyItemsPayload(snapshotJson: String?, dirtyIds: Set<String>): String? {
        if (snapshotJson.isNullOrBlank() || dirtyIds.isEmpty()) return null
        val root = try {
            JSONObject(snapshotJson)
        } catch (_: Exception) {
            return null
        }
        val itemsArr = root.optJSONArray("items") ?: return null
        val dirtyItems = JSONArray()
        for (i in 0 until itemsArr.length()) {
            val item = itemsArr.optJSONObject(i) ?: continue
            if (dirtyIds.contains(item.optString("id"))) {
                dirtyItems.put(item)
            }
        }
        if (dirtyItems.length() == 0) return null

        val payload = JSONObject().apply {
            put("games", JSONArray())
            put("resetRules", JSONArray())
            put("items", dirtyItems)
        }
        return payload.toString()
    }

    fun mergeBootstrapPreservingDirty(
        localJson: String?,
        remoteJson: String,
        dirtyIds: Set<String>
    ): String {
        if (dirtyIds.isEmpty() || localJson.isNullOrBlank()) return remoteJson
        val localRoot = try {
            JSONObject(localJson)
        } catch (_: Exception) {
            return remoteJson
        }
        val remoteRoot = try {
            JSONObject(remoteJson)
        } catch (_: Exception) {
            return localJson
        }

        val localById = indexById(localRoot.optJSONArray("items"))
        val remoteItems = remoteRoot.optJSONArray("items") ?: JSONArray()
        val seenIds = mutableSetOf<String>()
        val mergedItems = JSONArray()

        for (i in 0 until remoteItems.length()) {
            val remoteItem = remoteItems.optJSONObject(i) ?: continue
            val id = remoteItem.optString("id", "")
            seenIds.add(id)
            val localItem = localById[id]
            if (dirtyIds.contains(id) && localItem != null) {
                val localTs = parseUtcMillis(localItem.optString("updatedAtUtc", "")) ?: 0L
                val remoteTs = parseUtcMillis(remoteItem.optString("updatedAtUtc", "")) ?: 0L
                mergedItems.put(if (remoteTs > localTs) remoteItem else localItem)
            } else {
                mergedItems.put(remoteItem)
            }
        }

        for (dirtyId in dirtyIds) {
            if (!seenIds.contains(dirtyId)) {
                localById[dirtyId]?.let { mergedItems.put(it) }
            }
        }

        remoteRoot.put("items", mergedItems)
        return remoteRoot.toString()
    }

    private fun parseRootOrDefault(snapshotJson: String?, nowUtcMs: Long): JSONObject {
        val raw = if (snapshotJson.isNullOrBlank()) defaultSeedSnapshotJson(nowUtcMs) else snapshotJson
        return try {
            JSONObject(raw)
        } catch (_: Exception) {
            JSONObject(defaultSeedSnapshotJson(nowUtcMs))
        }
    }

    private fun indexById(arr: JSONArray?): Map<String, JSONObject> {
        val map = mutableMapOf<String, JSONObject>()
        if (arr == null) return map
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            val id = obj.optString("id", "")
            if (id.isNotEmpty()) map[id] = obj
        }
        return map
    }

    private fun formatDurationShort(ms: Long): String {
        val totalMinutes = ms / 60_000L
        if (totalMinutes < 1L) return "<1m"
        val days = totalMinutes / (60L * 24L)
        val hours = (totalMinutes / 60L) % 24L
        val mins = totalMinutes % 60L
        return when {
            days >= 1L && hours > 0L -> "${days}d ${hours}h"
            days >= 1L -> "${days}d"
            hours >= 1L && mins > 0L -> "${hours}h ${mins}m"
            hours >= 1L -> "${hours}h"
            else -> "${mins}m"
        }
    }

    fun defaultSeedSnapshotJson(nowUtcMs: Long = System.currentTimeMillis()): String {
        val nowIso = formatUtcMillis(nowUtcMs)
        return """
        {
          "version": 1,
          "serverTimeUtc": "$nowIso",
          "resetRules": [
            {"id":"petit-na-daily","name":"Petit Planet NA (06:00 UTC-5)","cadence":"daily","utcOffsetMinutes":-300,"resetHour":6,"resetMinute":0,"resetWeekday":null},
            {"id":"hoyolab-daily","name":"HoYoLAB Web (00:00 UTC+8)","cadence":"daily","utcOffsetMinutes":480,"resetHour":0,"resetMinute":0,"resetWeekday":null},
            {"id":"hoyo-na-daily","name":"HoYo NA Daily (04:00 UTC-5)","cadence":"daily","utcOffsetMinutes":-300,"resetHour":4,"resetMinute":0,"resetWeekday":null},
            {"id":"hoyo-na-weekly","name":"HoYo NA Weekly (Mon 04:00 UTC-5)","cadence":"weekly","utcOffsetMinutes":-300,"resetHour":4,"resetMinute":0,"resetWeekday":1},
            {"id":"ffxiv-daily","name":"FFXIV Daily (15:00 UTC)","cadence":"daily","utcOffsetMinutes":0,"resetHour":15,"resetMinute":0,"resetWeekday":null},
            {"id":"ffxiv-weekly","name":"FFXIV Weekly (Tue 08:00 UTC)","cadence":"weekly","utcOffsetMinutes":0,"resetHour":8,"resetMinute":0,"resetWeekday":2}
          ],
          "games": [
            {"id":"petit-planet","name":"Petit Planet","shortName":"Petit","accentColor":"#7DD3FC","defaultResetRuleId":"petit-na-daily","sortOrder":0,"archived":false}
          ],
          "items": [
            {"id":"pp-code-pepxmas1225","gameId":"petit-planet","kind":"event","eventMode":"one_time","title":"Redeem Holiday Code: PEPXMAS1225","subtitle":"Lucasprouts & Green Sparklers","promoCode":"PEPXMAS1225","externalUrl":"https://planet.hoyoverse.com/en-us/redeem?code=PEPXMAS1225","resetRuleId":null,"targetCount":1,"progressCount":0,"progressUpdatedAtUtc":null,"endsAtUtc":"2027-01-01T10:59:59Z","source":"seed","sortOrder":0,"archived":false,"updatedAtUtc":"$nowIso"},
            {"id":"pp-event-snowfall","gameId":"petit-planet","kind":"event","eventMode":"daily_during_event","title":"Season of Snowfall (v1.0 Winter Event)","subtitle":"Luca Arbor winter tasks & Sea Whistles","resetRuleId":"petit-na-daily","targetCount":1,"progressCount":0,"progressUpdatedAtUtc":null,"endsAtUtc":"2027-01-15T10:59:59Z","source":"seed","sortOrder":1,"archived":false,"updatedAtUtc":"$nowIso"},
            {"id":"pp-hoyolab-checkin","gameId":"petit-planet","kind":"routine","eventMode":null,"title":"HoYoLAB Daily Check-In","externalUrl":"https://act.hoyolab.com/planet/mx-community/signin/index.html?lang=en-us#/pages/index?act_id=e202611201450041","resetRuleId":"hoyolab-daily","targetCount":1,"progressCount":0,"progressUpdatedAtUtc":null,"source":"seed","sortOrder":10,"archived":false,"updatedAtUtc":"$nowIso"},
            {"id":"pp-puffpost-mail","gameId":"petit-planet","kind":"routine","eventMode":null,"title":"Claim PuffPost Mail & Login Events","resetRuleId":"petit-na-daily","targetCount":1,"progressCount":0,"progressUpdatedAtUtc":null,"source":"seed","sortOrder":20,"archived":false,"updatedAtUtc":"$nowIso"},
            {"id":"pp-daily-footprints","gameId":"petit-planet","kind":"routine","eventMode":null,"title":"Daily Footprints (Planet Visits)","resetRuleId":"petit-na-daily","targetCount":1,"progressCount":0,"progressUpdatedAtUtc":null,"source":"seed","sortOrder":30,"archived":false,"updatedAtUtc":"$nowIso"},
            {"id":"pp-star-anchors","gameId":"petit-planet","kind":"routine","eventMode":null,"title":"Buy Star Anchors & Run Starsea Voyages","resetRuleId":"petit-na-daily","targetCount":3,"progressCount":0,"progressUpdatedAtUtc":null,"source":"seed","sortOrder":40,"archived":false,"updatedAtUtc":"$nowIso"},
            {"id":"pp-water-crops","gameId":"petit-planet","kind":"routine","eventMode":null,"title":"Water & Tend Crops / Flowers / Luca Arbor","resetRuleId":"petit-na-daily","targetCount":1,"progressCount":0,"progressUpdatedAtUtc":null,"source":"seed","sortOrder":50,"archived":false,"updatedAtUtc":"$nowIso"},
            {"id":"pp-shops","gameId":"petit-planet","kind":"routine","eventMode":null,"title":"Check Glenn's Greenmarket & Loomix Mart","resetRuleId":"petit-na-daily","targetCount":1,"progressCount":0,"progressUpdatedAtUtc":null,"source":"seed","sortOrder":60,"archived":false,"updatedAtUtc":"$nowIso"},
            {"id":"pp-neighbors","gameId":"petit-planet","kind":"routine","eventMode":null,"title":"Neighbor Chat & Gifts","resetRuleId":"petit-na-daily","targetCount":1,"progressCount":0,"progressUpdatedAtUtc":null,"source":"seed","sortOrder":70,"archived":false,"updatedAtUtc":"$nowIso"},
            {"id":"pp-stardash","gameId":"petit-planet","kind":"routine","eventMode":null,"title":"StarDash Orders","resetRuleId":"petit-na-daily","targetCount":1,"progressCount":0,"progressUpdatedAtUtc":null,"source":"seed","sortOrder":80,"archived":false,"updatedAtUtc":"$nowIso"},
            {"id":"pp-foraging","gameId":"petit-planet","kind":"routine","eventMode":null,"title":"Drifting Stars / Mining & Foraging Sweep","resetRuleId":"petit-na-daily","targetCount":1,"progressCount":0,"progressUpdatedAtUtc":null,"source":"seed","sortOrder":90,"archived":false,"updatedAtUtc":"$nowIso"}
          ]
        }
        """.trimIndent()
    }
}
