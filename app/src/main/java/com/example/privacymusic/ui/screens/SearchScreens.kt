package com.example.privacymusic.ui.screens

import com.example.privacymusic.i18n.T

import com.example.privacymusic.ui.theme.Pal

import androidx.compose.foundation.clickable
import androidx.compose.ui.focus.focusRequester
import androidx.compose.foundation.background
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.example.privacymusic.data.*
import com.example.privacymusic.net.YouTubeMusic
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.components.*
import com.example.privacymusic.ui.theme.*
import androidx.compose.foundation.border
import androidx.compose.ui.focus.onFocusChanged
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun SearchScreen() {
    val app = LocalApp.current
    var query by rememberSaveable { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val history by remember(query) { Library.observe { Library.searches(query) } }.collectAsState(emptyList())
    var suggestions by remember { mutableStateOf<Pair<List<String>, List<YTItem>>>(emptyList<String>() to emptyList()) }
    val searchHistory by Settings.searchHistory.state.collectAsState()
    val explore = viewModel(key = "explore") { PageModel(null, { YouTubeMusic.browse("FEmusic_explore") }) }
    val actions = remember { app.actions() }
    val keyboard = androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    val layout by Settings.layoutSearch.state.collectAsState()
    var editing by remember { mutableStateOf(false) }
    val exploreIds = explore.page?.shelves?.mapNotNull { it.title }?.map { "x:" + Layouts.clean(it) to it }.orEmpty()
    if (editing) {
        LayoutEditor(T("Пошук"), Settings.layoutSearch, listOf("history" to T("Історія пошуку")) + exploreIds, onDone = { editing = false })
        return
    }
    val order = Layouts.visible(layout, listOf("history") + exploreIds.map { it.first })
    LaunchedEffect(app.focusSearch) {
        if (!app.focusSearch) return@LaunchedEffect
        // One tap on the magnifier = ready to type: focus the field and open the keyboard.
        delay(120)
        runCatching { focus.requestFocus(); keyboard?.show() }
        app.focusSearch = false
    }
    LaunchedEffect(query) {
        if (query.isBlank()) { suggestions = emptyList<String>() to emptyList(); return@LaunchedEffect }
        // Off = nothing is sent until you actually press Search.
        if (!Settings.searchSuggestions.value || Settings.offline.value) { suggestions = emptyList<String>() to emptyList(); return@LaunchedEffect }
        delay(250)
        try { suggestions = YouTubeMusic.suggestions(query) } catch (e: CancellationException) { throw e } catch (_: Exception) { }
    }
    // The keyboard belongs to this page: it goes when the page does, or when the search starts.
    val focusManager = androidx.compose.ui.platform.LocalFocusManager.current
    DisposableEffect(Unit) { onDispose { keyboard?.hide() } }
    fun submit(q: String) {
        val text = q.trim(); if (text.isEmpty()) return
        focusManager.clearFocus(); keyboard?.hide()
        com.example.privacymusic.data.PlaylistShare.parseLink(text)?.let { query = ""; com.example.privacymusic.data.PlaylistShare.incoming.value = it; return }
        YouTubeMusic.parseLink(text)?.takeIf { text.contains("youtu") }?.let { query = ""; app.endpoint(it); return }
        scope.launch(Dispatchers.IO) { Library.addSearch(text) }
        app.search(text)
    }
    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        val focused = remember { mutableStateOf(false) }
        // The title steps aside while something is being typed.
        androidx.compose.animation.AnimatedVisibility(query.isEmpty() && !focused.value, enter = androidx.compose.animation.expandVertically(glide()) + androidx.compose.animation.fadeIn(), exit = androidx.compose.animation.shrinkVertically(glide()) + androidx.compose.animation.fadeOut(androidx.compose.animation.core.tween(90))) {
            Row(Modifier.fillMaxWidth().height(68.dp).padding(start = Look.side, end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(T("Пошук"), Modifier.weight(1f), style = title(29))
                BarAction(Icons.Rounded.Edit, T("Налаштувати сторінку")) { editing = true }
                BarAction(Icons.Rounded.Settings, T("Налаштування")) { app.nav.navigate("settings") { launchSingleTop = true } }
            }
        }
        Row(Modifier.padding(horizontal = Look.side, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            androidx.compose.foundation.text.BasicTextField(query, { query = it }, Modifier.weight(1f).focusRequester(focus).onFocusChanged { focused.value = it.isFocused }, singleLine = true,
                textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontSize = 16.5.sp), cursorBrush = androidx.compose.ui.graphics.SolidColor(Pal.accent),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { submit(query) })) { inner ->
                val edge by androidx.compose.animation.animateColorAsState(if (focused.value) Pal.accent.copy(alpha = .8f) else Color.Transparent, label = "edge")
                Row(Modifier.fillMaxWidth().height(50.dp).clip(RoundedCornerShape(25.dp)).background(Pal.chip).border(1.5.dp, edge, RoundedCornerShape(25.dp)).padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Search, null, Modifier.size(23.dp), tint = if (focused.value) Pal.accent else Dim)
                    Box(Modifier.weight(1f).padding(horizontal = 11.dp)) {
                        if (query.isEmpty()) Text(T("Шукати пісні, виконавців, альбоми"), color = Dim, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        inner()
                    }
                    if (query.isNotEmpty()) RoundButton({ query = "" }, Modifier.size(42.dp)) { Icon(Icons.Rounded.Close, T("Очистити"), Modifier.size(21.dp), tint = Dim) }
                }
            }
            androidx.compose.animation.AnimatedVisibility(focused.value || query.isNotEmpty(), enter = androidx.compose.animation.expandHorizontally(glide()) + androidx.compose.animation.fadeIn(), exit = androidx.compose.animation.shrinkHorizontally(glide()) + androidx.compose.animation.fadeOut()) {
                Text(T("Скасувати"), Modifier.padding(start = 14.dp).press { query = ""; keyboard?.hide(); focusManager.clearFocus() }, color = Pal.accent, fontSize = 16.sp, fontWeight = FontWeight.Medium, maxLines = 1, softWrap = false)
            }
        }
        PageList {
            if (query.isBlank() && !searchHistory) item {
                Text(T("Історію пошуку вимкнено в налаштуваннях приватності — запити не зберігаються."), Modifier.padding(horizontal = Look.side, vertical = 16.dp), color = Dim, fontSize = 13.sp)
            }
            if ("history" in order) items(history, key = { "h:${it}" }) { h ->
                SuggestionRow(Icons.Rounded.History, h, { submit(h) }, onFill = { query = "${h} " }, onRemove = { scope.launch(Dispatchers.IO) { Library.removeSearch(h) } })
            }
            items(suggestions.first.filter { it !in history }, key = { "s:${it}" }) { s -> SuggestionRow(Icons.Rounded.Search, s, { submit(s) }, onFill = { query = "${s} " }) }
            if (suggestions.second.isNotEmpty()) item { HorizontalDivider(Modifier.padding(vertical = 6.dp), color = Pal.chip) }
            itemsIndexed(suggestions.second, key = { i, it -> "i:${i}:${it.key}" }) { _, item -> ItemRow(item, { app.open(item) }, { app.menu = com.example.privacymusic.ui.AppController.MenuRequest(item) }) }
            // Nothing typed yet: show what used to be the "Огляд" tab (new releases, charts, moods & genres) right here.
            if (query.isBlank()) {
                when {
                    explore.loading && explore.page == null -> item { Column { SkeletonShelf(); SkeletonShelf() } }
                    explore.error != null && explore.page == null -> item { ErrorBox(explore.error!!, { explore.refresh() }) }
                    else -> shelves(explore, actions, arrange = { list ->
                        // Explore shelves in the user's order; untitled shelves keep their place at the end.
                        order.mapNotNull { id -> list.firstOrNull { it.title != null && "x:" + Layouts.clean(it.title) == id } } + list.filter { it.title == null }
                    })
                }
            }
        }
    }
}

@Composable
private fun SuggestionRow(icon: androidx.compose.ui.graphics.vector.ImageVector, text: String, onClick: () -> Unit, onFill: () -> Unit, onRemove: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(start = 20.dp, end = 6.dp, top = 2.dp, bottom = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(22.dp), tint = Dim)
        Text(text, Modifier.weight(1f).padding(start = 18.dp), maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 16.sp)
        if (onRemove != null) RoundButton(onRemove, Modifier.size(44.dp)) { Icon(Icons.Rounded.Close, T("Видалити з історії"), Modifier.size(20.dp), tint = Dim) }
        RoundButton(onFill, Modifier.size(44.dp)) { Icon(Icons.Rounded.NorthWest, T("Вставити"), Modifier.size(20.dp), tint = Dim) }
    }
}

@Composable
fun SearchResultsScreen(query: String, params: String?) {
    val app = LocalApp.current
    val model = viewModel(key = "search:${query}") {
        PageModel(params, { p -> YouTubeMusic.search(query, p) }, { YouTubeMusic.searchContinuation(it) })
    }
    val actions = remember { app.actions() }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.statusBarsPadding().padding(start = 10.dp, end = 16.dp, top = 8.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            BackButton { app.nav.popBackStack() }
            Row(Modifier.padding(start = 10.dp).weight(1f).height(48.dp).press(.98f) { app.focusSearch = true; app.nav.navigate("search") }.clip(RoundedCornerShape(24.dp)).background(Pal.chip).padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Search, null, Modifier.size(21.dp), tint = Dim)
                Text(query, Modifier.padding(start = 10.dp), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        val page = model.page
        if (page != null && page.chips.isNotEmpty()) ChipsRow(page.chips.map { it.title to it.selected }, { i ->
            val chip = page.chips[i]
            model.refresh(if (chip.selected) null else (chip.endpoint as? SearchEndpoint)?.params)
        }, Modifier.padding(vertical = 6.dp))
        when {
            model.loading -> Column(Modifier.fillMaxSize()) { SkeletonRows(7); SkeletonShelf() }
            model.error != null -> ErrorBox(model.error!!, { model.refresh() })
            page != null && page.shelves.all { it.items.isEmpty() } -> EmptyState(Icons.Rounded.SearchOff, T("Нічого не знайдено"), T("Спробуйте інший запит або фільтр."))
            else -> PageList { shelves(model, actions) }
        }
    }
}
