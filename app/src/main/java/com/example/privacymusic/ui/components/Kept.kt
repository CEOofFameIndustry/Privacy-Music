package com.example.privacymusic.ui.components

import androidx.compose.runtime.*
import kotlinx.coroutines.flow.Flow

/** What the pages showed last (in memory only, the two dozen used most recently). */
object Seen {
    internal val last = object : LinkedHashMap<String, Any?>(32, .75f, true) { override fun removeEldestEntry(eldest: Map.Entry<String, Any?>) = size > 24 }
    fun forget() = last.clear()
}

/**
 * What the library says now and after every change. The last answer to the same [key] is there from the first frame, so a
 * page that comes back stands where it was left (an empty list would forget its place) and a cover has a row to fly home to.
 */
@Composable
fun <T> kept(key: String, empty: T, flow: () -> Flow<T>): State<T> {
    @Suppress("UNCHECKED_CAST")
    val state = remember(key) { mutableStateOf(if (Seen.last.containsKey(key)) Seen.last[key] as T else empty) }
    LaunchedEffect(key) { flow().collect { state.value = it; Seen.last[key] = it } }
    return state
}

/** Finds out [key] ahead of the moment it is asked for (nothing is done if it is known). */
suspend fun <T> keepAhead(key: String, find: suspend () -> T) { if (!Seen.last.containsKey(key)) { val v = find(); if (!Seen.last.containsKey(key)) Seen.last[key] = v } }
