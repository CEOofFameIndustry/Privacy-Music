package com.example.privacymusic

import com.example.privacymusic.data.PlaylistShare
import com.example.privacymusic.data.Ref
import com.example.privacymusic.data.Song
import org.junit.Assert.*
import org.junit.Test

/** Playlist links: the same format as the computer app (desktop/src/share.rs) and the playlist page (docs/p). */
class PlaylistShareTest {
    private fun song(id: String, t: String, a: String) = Song(id, t, listOf(Ref(a, null)), null, 200, null)

    @Test fun roundTrip() {
        val l = PlaylistShare.link("Мій мікс & друзі", listOf(song("eVTXPUF4Oz4", "In the End", "Linkin Park"), song("9bZkp7q19f0", "Gangnam Style", "PSY")))!!
        assertTrue(l, l.startsWith(PlaylistShare.PAGE))
        val p = PlaylistShare.parseLink("look: $l !")!!
        assertEquals("Мій мікс & друзі", p.name)
        assertEquals(listOf("eVTXPUF4Oz4", "9bZkp7q19f0"), p.ids)
        // The page's "Open in Privacy Music" address.
        assertEquals(2, PlaylistShare.parseLink("privacymusic://playlist?d=" + l.substringAfter('#'))!!.ids.size)
        println("KLINK $l")
    }

    @Test fun readsTheComputersLinks() {
        val p = PlaylistShare.parseLink("https://ceooffameindustry.github.io/Privacy-Music/p/#1.HY27agJBFIZf5XCKVFskYJPtEpPAYkIkxFxcthjJmh12nMGZtVARvLyDjZ2NhY2I4t3CJzjzRo42P_w3vjZK9JHGtLQ92_fhNKWRHdKBthc97eAGaGG7dkArO0QPDfphiPHX50-x9JJ7b-VcFkjIkhie5Z8zr1ymXEKR6RQjL0T-eHcflJ5apvzvWpo4UJfmdHSINW2A9jSjrWsKSvCK5h6UBcsYFNT1Xf1oJnVVEbcmdZsHISCAbyYzqCoN-URzk9WYgcDAr2q4xRvTnCWQZzpuYhR1zg")!!
        assertEquals("Тест: «Лінкін» & друзі", p.name)
        assertEquals(listOf("eVTXPUF4Oz4", "iB19IUDzsZg", "fRyhqobl0sk"), p.ids)
        // The titles the link carries (kept if YouTube can't be asked).
        assertEquals("Червоний мак", p.fromLink[1].title)
        assertEquals("Kolibri, Zlata Ko", p.fromLink[1].artistText)
    }

    @Test fun longPlaylistsFitOneMessage() {
        val r = java.util.Random(7)
        val abc = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
        val words = listOf("love", "night", "fire", "дорога", "серце", "dream", "city", "lights", "ocean", "summer", "ніч", "home", "storm", "gold")
        val many = (0 until 400).map { song(String(CharArray(11) { abc[r.nextInt(64)] }), List(3) { words[r.nextInt(words.size)] }.joinToString(" "), "Artist " + r.nextInt(997)) }
        val l = PlaylistShare.link("Big", many)!!
        val n = PlaylistShare.linkCount(many)
        println("KLONG ${l.length} chars, $n of 400 songs")
        assertTrue(l.length < 4000)
        assertEquals(n, PlaylistShare.parseLink(l)!!.ids.size)
    }
}
