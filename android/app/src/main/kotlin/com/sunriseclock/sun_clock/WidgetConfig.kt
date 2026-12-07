package com.sunriseclock.sun_clock

import android.content.Context

/**
 * One home-screen widget's settings, edited in the app (lib/widget_editor.dart).
 * Keys and defaults match lib/home_widget.dart. Colours are ARGB; the
 * background's alpha is its opacity.
 */
data class WidgetConfig(
    /** "sun", "local" or "both". */
    val clocks: String = "sun",
    /** With both clocks: "stacked" (one large, one small) or "side". */
    val layout: String = "stacked",
    /** With both clocks: the large or left one, "sun" or "local". */
    val first: String = "sun",
    val labels: Boolean = false,
    val dayNight: Boolean = true,
    val next: Boolean = true,
    val hourLength: Boolean = false,
    /** How long the current day or night lasts. */
    val dayLength: Boolean = false,
    val offset: Boolean = false,
    val place: Boolean = false,
    /** Time until the next sunrise or sunset, or since the last one. */
    val switchTime: Boolean = false,
    /** Percentage of the day or night left or passed. */
    val percent: Boolean = false,
    val progress: Boolean = false,
    /** "down" (what is left) or "up" (what has passed), for the three above. */
    val count: String = "down",
    val background: Int = 0xFF1C1B17.toInt(),
    /** Corner radius in dp: 0, 8, 16 or 28. */
    val corners: Int = 16,
    val autoColors: Boolean = true,
    val timeColor: Int = 0xFFFFFFFF.toInt(),
    val textColor: Int = 0xB3FFFFFF.toInt(),
) {
    val showsSun get() = clocks != "local"
    val both get() = clocks == "both"
    val side get() = both && layout == "side"

    /** The large (or left) clock: true for sun time. */
    val primaryIsSun get() = if (both) first != "local" else clocks != "local"

    val countsDown get() = count != "up"

    fun toMap(): Map<String, Any> = mapOf(
        "clocks" to clocks, "layout" to layout, "first" to first,
        "labels" to labels, "dayNight" to dayNight, "next" to next,
        "hourLength" to hourLength, "dayLength" to dayLength, "offset" to offset,
        "place" to place, "switchTime" to switchTime, "percent" to percent,
        "progress" to progress, "count" to count,
        "background" to background, "corners" to corners,
        "autoColors" to autoColors, "timeColor" to timeColor, "textColor" to textColor,
    )

    companion object {
        private val CORNERS = setOf(0, 8, 16, 28)

        /**
         * Unknown or malformed values fall back to the defaults. Settings
         * saved before there was a direction keep their bar filling up.
         */
        fun from(m: Map<String, Any?>): WidgetConfig {
            val d = WidgetConfig()
            fun s(k: String, allowed: Set<String>, def: String) =
                (m[k] as? String)?.takeIf { it in allowed } ?: def
            fun b(k: String, def: Boolean) = m[k] as? Boolean ?: def
            // Dart sends colours above 2^31 as Long.
            fun i(k: String, def: Int) = (m[k] as? Number)?.toLong()?.toInt() ?: def
            val progress = b("progress", d.progress)
            return WidgetConfig(
                clocks = s("clocks", setOf("sun", "local", "both"), d.clocks),
                layout = s("layout", setOf("stacked", "side"), d.layout),
                first = s("first", setOf("sun", "local"), d.first),
                labels = b("labels", d.labels),
                dayNight = b("dayNight", d.dayNight),
                next = b("next", d.next),
                hourLength = b("hourLength", d.hourLength),
                dayLength = b("dayLength", d.dayLength),
                offset = b("offset", d.offset),
                place = b("place", d.place),
                switchTime = b("switchTime", d.switchTime),
                percent = b("percent", d.percent),
                progress = progress,
                count = s(
                    "count", setOf("down", "up"),
                    if ("count" in m || !progress) d.count else "up",
                ),
                background = i("background", d.background),
                corners = i("corners", d.corners).takeIf { it in CORNERS } ?: d.corners,
                autoColors = b("autoColors", d.autoColors),
                timeColor = i("timeColor", d.timeColor),
                textColor = i("textColor", d.textColor),
            )
        }
    }
}

/** The settings of each placed widget, plus the last saved ones for new widgets. */
object WidgetStore {
    private const val PREFS = "sun_clock_widgets"
    private const val TEMPLATE = "template"

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun read(c: Context, key: String): WidgetConfig? {
        val prefix = "$key."
        val all = prefs(c).all.filterKeys { it.startsWith(prefix) }
        if (all.isEmpty()) return null
        return WidgetConfig.from(all.mapKeys { it.key.removePrefix(prefix) })
    }

    private fun write(c: Context, key: String, cfg: WidgetConfig) {
        val e = prefs(c).edit()
        for ((k, v) in cfg.toMap()) {
            when (v) {
                is Boolean -> e.putBoolean("$key.$k", v)
                is Int -> e.putInt("$key.$k", v)
                is String -> e.putString("$key.$k", v)
            }
        }
        e.apply()
    }

    /**
     * A widget without saved settings starts with the ones saved last and
     * keeps that copy, so editing another widget later doesn't change it.
     */
    fun load(c: Context, id: Int): WidgetConfig {
        read(c, "$id")?.let { return it }
        val start = read(c, TEMPLATE) ?: WidgetConfig()
        write(c, "$id", start)
        return start
    }

    fun save(c: Context, id: Int, cfg: WidgetConfig) {
        write(c, "$id", cfg)
        write(c, TEMPLATE, cfg)
    }

    fun delete(c: Context, ids: IntArray) {
        val e = prefs(c).edit()
        val keys = prefs(c).all.keys
        for (id in ids) keys.filter { it.startsWith("$id.") }.forEach(e::remove)
        e.apply()
    }

    /**
     * Widgets restored from a backup or moved to a new launcher get new
     * ids: their settings move from each old id to its new one.
     */
    fun restore(c: Context, oldIds: IntArray, newIds: IntArray) {
        val e = prefs(c).edit()
        for ((k, v) in restoredEntries(prefs(c).all, oldIds, newIds)) {
            when (v) {
                null -> e.remove(k)
                is Boolean -> e.putBoolean(k, v)
                is Int -> e.putInt(k, v)
                is String -> e.putString(k, v)
            }
        }
        e.apply()
    }

    /**
     * The changes [restore] makes to the stored [all]: every setting of
     * the old and new ids is removed (null) and each old id's settings are
     * written under its new id. Read in full first, so swapped ids (5 -> 6,
     * 6 -> 5) can't overwrite each other, and a later widget that gets an
     * old id doesn't inherit stale settings.
     */
    internal fun restoredEntries(
        all: Map<String, *>, oldIds: IntArray, newIds: IntArray,
    ): Map<String, Any?> {
        val out = mutableMapOf<String, Any?>()
        val prefixes = (oldIds + newIds).map { "$it." }
        for (k in all.keys) if (prefixes.any { k.startsWith(it) }) out[k] = null
        for (i in 0 until minOf(oldIds.size, newIds.size)) {
            val from = "${oldIds[i]}."
            for ((k, v) in all) {
                if (k.startsWith(from)) out["${newIds[i]}." + k.removePrefix(from)] = v
            }
        }
        return out
    }
}
