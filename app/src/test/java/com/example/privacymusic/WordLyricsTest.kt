package com.example.privacymusic

import com.example.privacymusic.net.LyricsRepo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Word timing from Better Lyrics (TTML) and NetEase (yrc); the same cases as desktop/src/lyrics.rs. */
class WordLyricsTest {
    @Test fun betterLyricsTtml() {
        val ttml = """<tt><head><metadata><ttm:agent xml:id="v1"/></metadata></head><body><div>
<p begin="7.926" end="9.318"><span begin="7.926" end="8.342">First</span> <span begin="8.342" end="8.826">things</span> <span begin="9.0" end="9.318">first</span></p>
<p begin="00:01:02.500" end="00:01:04.000"><span begin="1:02.500" end="1:03.000">Be</span><span begin="1:03.000" end="1:03.400">liev</span><span begin="1:03.400" end="1:04.000">er&apos;s</span><span ttm:role="x-bg" begin="1:03.5" end="1:04"><span begin="1:03.5" end="1:04">(ooh)</span></span></p>
<p begin="70.0" end="72.0">Just a line</p></div></body></tt>"""
        val lrc = LyricsRepo.ttmlToLrc(ttml)
        assertEquals("[00:07.926]<00:07.926>First <00:08.342>things<00:08.826> <00:09.000>first<00:09.318>\n" +
            "[01:02.500]<01:02.500>Be<01:03.000>liev<01:03.400>er's<01:04.000>\n[01:10.000]Just a line", lrc)
        val l = LyricsRepo.parseLrc(lrc)
        assertEquals("First things first", l[0].text)
        assertEquals(listOf(7926L to 0, 8342L to 6, 8826L to 12, 9000L to 13, 9318L to 18), l[0].marks)
        assertEquals("Believer's", l[1].text)
        assertTrue(l[2].marks.isEmpty())
    }

    @Test fun youtubeTimedLines() {
        val json = org.json.JSONObject("""{"contents":{"x":[{"timedLyricsModel":{"lyricsData":{"timedLyricsData":[
            {"lyricLine":"♪","cueRange":{"startTimeMilliseconds":"0","endTimeMilliseconds":"14550"}},
            {"lyricLine":"Коли настане  день","cueRange":{"startTimeMilliseconds":"14550","endTimeMilliseconds":"21110"}},
            {"lyricLine":"Закінчиться війна","cueRange":{"startTimeMilliseconds":"21110"}},
            {"lyricLine":"Там загубив себе","cueRange":{"startTimeMilliseconds":"27470"}}],
            "sourceMessage":"Source: Musixmatch"}}}]}}""")
        val l = com.example.privacymusic.net.Parser.timedLyrics(json)!!
        assertEquals("YouTube Music (Musixmatch)", l.source)
        assertEquals("Коли настане день\nЗакінчиться війна\nТам загубив себе", l.text)
        assertEquals(0L to "", l.synced!![0].time to l.synced!![0].text)
        assertEquals(14550L to "Коли настане день", l.synced!![1].time to l.synced!![1].text)
        assertEquals("YouTube Music (LyricFind)", com.example.privacymusic.net.Parser.youtubeSource("Джерело: LyricFind"))
    }

    @Test fun neteaseYrc() {
        val yrc = "{\"t\":0,\"c\":[{\"tx\":\"作词: \"}]}\n[7850,1560](7850,510,0)First (8360,450,0)things (8810,600,0)first"
        assertEquals("[00:07.850]<00:07.850>First <00:08.360>things <00:08.810>first<00:09.410>", LyricsRepo.yrcToLrc(yrc))
        assertTrue(!LyricsRepo.rushed(yrc))
        assertTrue(LyricsRepo.rushed("[21469,1637](21469,500,0)З(21969,34,0)а(22003,34,0)к(22037,33,0)і(22070,34,0)н"))
    }
}
