package com.example.privacymusic

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.example.privacymusic.data.Endpoint
import com.example.privacymusic.data.PlaylistShare
import com.example.privacymusic.net.YouTubeMusic
import com.example.privacymusic.playback.Playback
import com.example.privacymusic.ui.MusicApp
import com.example.privacymusic.ui.theme.PrivacyMusicTheme

class MainActivity : ComponentActivity() {
    private var link by mutableStateOf<Endpoint?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Both bars see-through: the bottom menu paints its own colour under the system's buttons. A black navigation bar
        // showed as a strip of another colour below the menu (Android 14 and older, most visible with a coloured theme).
        enableEdgeToEdge(SystemBarStyle.dark(android.graphics.Color.TRANSPARENT), SystemBarStyle.dark(android.graphics.Color.TRANSPARENT))
        handle(intent)
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
            getSharedPreferences("ui", MODE_PRIVATE).getBoolean("asked_notifications", false).not()) {
            getSharedPreferences("ui", MODE_PRIVATE).edit().putBoolean("asked_notifications", true).apply()
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
        setContent { PrivacyMusicTheme { MusicApp(link) { link = null } } }
    }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); handle(intent) }

    /** music.youtube.com / youtu.be links and shared text open here instead of in Google's app. */
    private fun handle(intent: Intent?) {
        // A shared playlist file (".pmplaylist.json") opened from a messenger or the file manager.
        val stream = when (intent?.action) {
            Intent.ACTION_VIEW -> intent.data?.takeIf { it.scheme == "content" || it.scheme == "file" }
            Intent.ACTION_SEND -> @Suppress("DEPRECATION") (intent.getParcelableExtra<android.net.Uri>(Intent.EXTRA_STREAM))
            else -> null
        }
        if (stream != null) {
            val text = runCatching { contentResolver.openInputStream(stream)?.use { it.readBytes().takeIf { b -> b.size < 8 shl 20 }?.decodeToString() } }.getOrNull()
            val list = text?.let { PlaylistShare.parseFile(it) }
            if (list != null) PlaylistShare.incoming.value = list
            else android.widget.Toast.makeText(this, com.example.privacymusic.i18n.T("Це не файл плейлиста Privacy Music"), android.widget.Toast.LENGTH_LONG).show()
            return
        }
        val text = when (intent?.action) {
            Intent.ACTION_VIEW -> intent.dataString
            Intent.ACTION_SEND -> intent.getStringExtra(Intent.EXTRA_TEXT)
            else -> null
        } ?: return
        // A shared playlist link (several songs in one link).
        PlaylistShare.parseLink(text)?.let { PlaylistShare.incoming.value = it; return }
        link = YouTubeMusic.parseLink(text)
    }

    override fun onStart() { super.onStart(); Playback.connect(this) }
    override fun onStop() { Playback.disconnect(); super.onStop() }
}
