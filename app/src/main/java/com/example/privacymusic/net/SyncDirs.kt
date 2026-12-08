package com.example.privacymusic.net

import com.example.privacymusic.data.Settings
import org.json.JSONObject

/**
 * What the phone and the computer sync, and in which direction (same rules as desktop/src/link.rs):
 * "both" (⇄), "to_pc" (phone → computer), "to_phone" (computer → phone) or "off", per kind of data.
 * The choice is the same on both devices: whoever changes it last tells the other one.
 */
object SyncDirs {
    /** Liked songs, playlists, saved albums / artists, listening statistics, equalizer presets. */
    val CATS = listOf("likes", "playlists", "saved", "stats", "eq")
    val DIRS = listOf("to_pc", "both", "to_phone", "off")
    /** The library kinds an older app version sends and accepts (no "cats" list in its messages). */
    val LEGACY = setOf("likes", "playlists", "saved")

    fun get(): Map<String, String> {
        val o = runCatching { JSONObject(Settings.linkDirs.value) }.getOrNull()
        return CATS.associateWith { c -> o?.optString(c)?.takeIf { it in DIRS } ?: "both" }
    }
    fun at(): Long = Settings.linkDirsAt.value.toLongOrNull() ?: 0L

    fun set(cat: String, dir: String) {
        val m = get().toMutableMap(); m[cat] = dir
        save(m, System.currentTimeMillis())
    }
    private fun save(m: Map<String, String>, at: Long) {
        Settings.linkDirs.set(JSONObject(m).toString()); Settings.linkDirsAt.set(at.toString())
    }

    /** This phone sends / accepts these kinds. */
    fun sends(): Set<String> = get().filterValues { it == "both" || it == "to_pc" }.keys
    fun accepts(): Set<String> = get().filterValues { it == "both" || it == "to_phone" }.keys

    fun message(): JSONObject = JSONObject().put("t", "dirs").put("v", JSONObject(get())).put("at", at())

    /** The other device's choice, if it is newer. True when it changed here. */
    fun adopt(o: JSONObject): Boolean {
        val at = o.optLong("at"); val v = o.optJSONObject("v") ?: return false
        if (at <= at()) return false
        save(CATS.associateWith { c -> v.optString(c).takeIf { it in DIRS } ?: "both" }, at)
        return true
    }
}
