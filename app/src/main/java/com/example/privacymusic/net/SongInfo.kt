package com.example.privacymusic.net

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.schabi.newpipe.extractor.Page
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.comments.CommentsInfo
import org.schabi.newpipe.extractor.comments.CommentsInfoItem
import java.util.concurrent.ConcurrentHashMap

/**
 * "About the song", like YouTube Music: views, likes, date, description and comments. The same guest requests
 * YouTube's own page makes (through NewPipe and the [Firewall]); loaded only when the user opens it.
 */
object SongInfo {
    data class Info(val views: Long, val likes: Long, val date: String, val channel: String, val description: String)
    data class Comment(val author: String, val avatar: String?, val text: String, val likes: Int, val date: String, val replies: Int,
                       val pinned: Boolean, val hearted: Boolean, val owner: Boolean, internal val replyPage: Page? = null)
    /** A comment's replies, loaded when its thread is opened (like "N replies" in YouTube Music). */
    class Replies(val items: List<Comment>, internal val next: Page?) { val hasMore get() = next != null }
    class Comments(val items: List<Comment>, val count: Int, val disabled: Boolean, internal val info: CommentsInfo?, internal val next: Page?) {
        val hasMore get() = next != null
    }

    private val cache = ConcurrentHashMap<String, Info>()
    private fun url(id: String) = "https://www.youtube.com/watch?v=$id"
    private fun plain(html: String) = android.text.Html.fromHtml(html.replace("\n", "<br>"), android.text.Html.FROM_HTML_MODE_LEGACY).toString().trim()

    /** Remembered from the page that was already fetched for playback (no extra request then). */
    internal fun remember(id: String, e: org.schabi.newpipe.extractor.stream.StreamExtractor) {
        runCatching { cache[id] = Info(e.viewCount, e.likeCount, e.textualUploadDate.orEmpty(), e.uploaderName.orEmpty(), e.description?.content?.let(::plain).orEmpty()) }
    }

    suspend fun info(id: String): Info = cache[id] ?: withContext(Dispatchers.IO) {
        Streams.init()
        val e = ServiceList.YouTube.getStreamExtractor(url(id))
        e.fetchPage()
        remember(id, e)
        cache[id] ?: throw java.io.IOException("no info")
    }

    private fun map(c: CommentsInfoItem) = Comment(c.uploaderName.orEmpty(), c.uploaderAvatars.maxByOrNull { it.height }?.url,
        c.commentText?.content?.let(::plain).orEmpty(), c.likeCount.coerceAtLeast(0), c.textualUploadDate.orEmpty(), c.replyCount.coerceAtLeast(0),
        c.isPinned, c.isHeartedByUploader, c.isChannelOwner, c.replies)

    suspend fun comments(id: String): Comments = withContext(Dispatchers.IO) {
        Streams.init()
        val info = CommentsInfo.getInfo(ServiceList.YouTube, url(id))
        Comments(info.relatedItems.map(::map), info.commentsCount, info.isCommentsDisabled, info, info.nextPage.takeIf { info.hasNextPage() })
    }

    suspend fun more(c: Comments): Comments = withContext(Dispatchers.IO) {
        val page = CommentsInfo.getMoreItems(ServiceList.YouTube, c.info!!, c.next!!)
        Comments(c.items + page.items.map(::map), c.count, c.disabled, c.info, page.nextPage.takeIf { page.hasNextPage() })
    }

    /** The first replies of [comment], or the next ones after [after]. */
    suspend fun replies(c: Comments, comment: Comment, after: Replies? = null): Replies = withContext(Dispatchers.IO) {
        val page = (after?.next ?: comment.replyPage) ?: return@withContext Replies(after?.items.orEmpty(), null)
        val r = CommentsInfo.getMoreItems(ServiceList.YouTube, c.info!!, page)
        Replies(after?.items.orEmpty() + r.items.map(::map), r.nextPage.takeIf { r.hasNextPage() })
    }

    /** 1 234 567 → "1,2 млн" in the interface language. */
    fun count(n: Long): String {
        fun short(v: Double) = "%.1f".format(v).replace(Regex("[.,]0$"), "")
        return when {
            n >= 1_000_000_000 -> com.example.privacymusic.i18n.T("{0} млрд", short(n / 1e9))
            n >= 1_000_000 -> com.example.privacymusic.i18n.T("{0} млн", short(n / 1e6))
            n >= 10_000 -> com.example.privacymusic.i18n.T("{0} тис.", (n / 1000).toString())
            n >= 1_000 -> com.example.privacymusic.i18n.T("{0} тис.", short(n / 1e3))
            n < 0 -> "—"
            else -> n.toString()
        }
    }
}
