package com.accountvault.app

import androidx.compose.foundation.background
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.Sort
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.Badge
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.offset
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.graphics.vector.ImageVector
import kotlin.math.roundToInt
import kotlinx.coroutines.launch
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.Apps
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun SearchField(q: String, hint: String, modifier: Modifier = Modifier, onChange: (String) -> Unit) {
  Row(modifier.fillMaxWidth().height(40.dp).clip(RoundedCornerShape(12.dp)).background(pal.glass).padding(horizontal = 10.dp),
    verticalAlignment = Alignment.CenterVertically) {
    Icon(Icons.Filled.Search, null, Modifier.size(18.dp), tint = pal.secondary)
    Spacer(Modifier.width(6.dp))
    Box(Modifier.weight(1f)) {
      if (q.isEmpty()) T(hint, 16f, color = pal.secondary, lines = 1)
      BasicTextField(q, onChange, singleLine = true, textStyle = TextStyle(color = pal.primary, fontSize = 16.sp), cursorBrush = SolidColor(pal.accent), modifier = Modifier.fillMaxWidth())
    }
    if (q.isNotEmpty()) Icon(Icons.Filled.Close, "清除", Modifier.size(18.dp).press(0.9f) { onChange("") }, tint = pal.secondary)
  }
}

@Composable
fun Chips(items: List<Pair<String, String?>>, selected: String?, onPick: (String) -> Unit) {
  val hap = haptics()
  Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
    items.forEach { (c, n) ->
      val on = c == selected
      Row(Modifier.press(0.94f) { if (!on) hap(TICK); onPick(c) }.height(32.dp).clip(CircleShape).background(if (on) pal.accent else pal.glass).padding(horizontal = 13.dp),
        verticalAlignment = Alignment.CenterVertically) {
        T(c, 14f, FontWeight.SemiBold, if (on) Color.White else pal.primary)
        if (n != null) { Spacer(Modifier.width(4.dp)); T(n, 14f, FontWeight.SemiBold, if (on) Color.White.copy(alpha = 0.75f) else pal.secondary) }
      }
    }
  }
}

private data class SiteGroup(val id: String, val title: String, val tint: Color?, val items: List<Account>)

private fun agoText(ms: Double): String {
  val d = java.time.Instant.ofEpochMilli(ms.toLong()).atZone(java.time.ZoneId.systemDefault()).toLocalDate()
  val n = java.time.temporal.ChronoUnit.DAYS.between(d, java.time.LocalDate.now())
  return when { n <= 0 -> "今天"; n == 1L -> "昨天"; n < 30 -> "$n 天前"; else -> "${d.year}年${d.monthValue}月${d.dayOfMonth}日" }
}

@Composable
fun SitesScreen() {
  var cat by rememberSaveable { mutableStateOf("全部") }
  var query by rememberSaveable { mutableStateOf("") }
  // 3.0: how the list is grouped — "cat" 按分类, "id" 按身份, "recent" 最近添加
  var group by remember { mutableStateOf(Store.prefs().getString("sites.group", "cat") ?: "cat") }
  var sortMenu by remember { mutableStateOf(false) }
  val hap = haptics()
  val all = Store.data.accounts
  val q = query.trim().lowercase()
  val filtered = if (q.isEmpty()) all else all.filter { a ->
    a.name.lowercase().contains(q) || a.domain.lowercase().contains(q) || (a.handle ?: "").lowercase().contains(q) || a.notes.lowercase().contains(q) ||
      a.identityIds.mapNotNull { Store.identity(it) }.any { it.value.lowercase().contains(q) || it.label.lowercase().contains(q) }
  }
  val have = all.map { Store.catOf(it.category) }.toSet()
  val cats = Store.allCategories.filter { it in have }
  val shown = if (cat == "全部" || cat !in cats) cats else listOf(cat)
  val groups: List<SiteGroup> = run {
    val inCat = if (cat == "全部" || cat !in cats) filtered else filtered.filter { Store.catOf(it.category) == cat }
    when (group) {
      "recent" -> inCat.sortedByDescending { it.createdAt }.let { if (it.isEmpty()) emptyList() else listOf(SiteGroup("recent", "最近添加", null, it)) }
      "id" -> {
        val ids = Store.data.identities.filter { it.type == "email" } + Store.data.identities.filter { it.type == "phone" } + Store.data.identities.filter { it.isLogin }
        val out = ids.mapNotNull { i ->
          inCat.filter { i.id in it.identityIds }.sortedWith(compareBy(nameOrder) { it.name }).takeIf { it.isNotEmpty() }?.let { SiteGroup(i.id, Store.title(i), hex(i.color), it) }
        }
        val known = ids.map { it.id }.toSet()
        val loose = inCat.filter { a -> a.identityIds.none { it in known } }.sortedWith(compareBy(nameOrder) { it.name })
        if (loose.isEmpty()) out else out + SiteGroup("_none", "没有绑定身份", null, loose)
      }
      else -> shown.mapNotNull { c -> filtered.filter { Store.catOf(it.category) == c }.sortedWith(compareBy(nameOrder) { it.name }).takeIf { it.isNotEmpty() }?.let { SiteGroup(c, c, null, it) } }
    }
  }

  LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 110.dp)) {
    item {
      TopButtons(leading = if (all.isEmpty()) null else ({
        Box {
          RoundButton(onClick = { hap(TICK); sortMenu = true }) { Icon(Icons.AutoMirrored.Filled.Sort, "排列方式", Modifier.size(20.dp), tint = pal.accent) }
          DropdownMenu(sortMenu, { sortMenu = false }) {
            listOf(Triple("cat", "按分类", Icons.Outlined.GridView), Triple("id", "按身份", Icons.Outlined.Badge), Triple("recent", "最近添加", Icons.Outlined.Schedule)).forEach { (k, n, ic) ->
              DropdownMenuItem({ androidx.compose.material3.Text(n) }, { sortMenu = false; group = k; Store.prefs().edit().putString("sites.group", k).apply() },
                leadingIcon = { Icon(ic, null) }, trailingIcon = { if (group == k) Icon(Icons.Filled.Check, null, tint = pal.accent) })
            }
          }
        }
      }))
    }
    item { LargeTitle("网站与 App") }
    item { SearchField(query, "搜索名称、域名、账号名", Modifier.padding(horizontal = 16.dp).padding(top = 10.dp, bottom = 10.dp)) { query = it } }
    if (all.isEmpty()) {
      item {
        Column(Modifier.fillMaxWidth().padding(40.dp).padding(top = 40.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
          Icon(Icons.Outlined.Apps, null, Modifier.size(48.dp), tint = pal.secondary)
          T("还没有网站", 20f, FontWeight.Bold)
          T(if (Store.data.identities.isEmpty()) "先添加一个邮箱或手机号，再记下用它注册的网站与 App。" else "记下一个网站或 App，选上它用的是哪个邮箱、哪个手机号。", 15f, color = pal.secondary, align = TextAlign.Center)
          if (Store.data.identities.isEmpty()) {
            // nothing to pick in the picker yet: the identity comes first
            Box(Modifier.padding(top = 6.dp).press { Store.push(Route.NewIdentity(Store.kind)) }.clip(CircleShape).background(pal.accent).padding(horizontal = 18.dp, vertical = 10.dp)) {
              T("添加身份", 15f, FontWeight.SemiBold, Color.White)
            }
            T("添加网站或 App", 15f, FontWeight.SemiBold, pal.accent, Modifier.press { Store.push(Route.Picker(null)) }.padding(8.dp))
          } else {
            Box(Modifier.padding(top = 6.dp).press { Store.push(Route.Picker(null)) }.clip(CircleShape).background(pal.accent).padding(horizontal = 18.dp, vertical = 10.dp)) {
              T("添加网站或 App", 15f, FontWeight.SemiBold, Color.White)
            }
          }
        }
      }
    } else {
      item {
        Chips(listOf("全部" to "${all.size}") + cats.map { c -> c to "${all.count { Store.catOf(it.category) == c }}" }, cat) { cat = it }
      }
      if (groups.isEmpty()) item(key = "nothing") {
        Column(Modifier.animateItem(fadeInSpec = calm(), placementSpec = calm(), fadeOutSpec = calm()).fillMaxWidth().padding(vertical = 40.dp),
          horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
          Icon(Icons.Filled.Search, null, Modifier.size(30.dp), tint = pal.secondary)
          T(if (q.isEmpty()) "这个分类还没有网站" else "没有找到「${query.trim()}」", 15f, FontWeight.SemiBold)
        }
      }
      // 3.0: one rounded container per group with hairline dividers, instead of a stack of separately tinted cards
      groups.forEach { g ->
        item(key = "h-$group-${g.id}") {
          Row(Modifier.animateItem(fadeInSpec = calm(), placementSpec = calm(), fadeOutSpec = calm()).padding(start = 22.dp, end = 22.dp, top = 18.dp, bottom = 7.dp), verticalAlignment = Alignment.CenterVertically) {
            if (g.tint != null) { Box(Modifier.size(8.dp).clip(CircleShape).background(g.tint)); Spacer(Modifier.width(6.dp)) }
            T(g.title, 15f, FontWeight.SemiBold, lines = 1, modifier = Modifier.weight(1f, fill = false))
            Spacer(Modifier.width(6.dp)); T("${g.items.size}", 13f, FontWeight.Medium, pal.secondary)
          }
        }
        itemsIndexed(g.items, key = { _, a -> "$group-${g.id}-${a.id}" }) { k, a ->
          Box(Modifier.animateItem(fadeInSpec = calm(), placementSpec = calm(), fadeOutSpec = calm()).padding(horizontal = 16.dp)) {
            SiteRow(a, first = k == 0, last = k == g.items.size - 1, meta = if (group == "recent") agoText(a.createdAt) else null)
          }
        }
      }
    }
  }
}

/** one line inside a group container: icon, name and account name, which identities it uses */
@Composable
private fun SiteLine(a: Account, meta: String?) {
  Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
    AppIcon(a, 36.dp)
    Spacer(Modifier.width(12.dp))
    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
      Row(verticalAlignment = Alignment.CenterVertically) {
        T(a.name, 16f, FontWeight.SemiBold, lines = 1, modifier = Modifier.weight(1f, fill = false))
        a.handle?.let { Spacer(Modifier.width(6.dp)); T(Store.handleText(it), 13f, color = pal.secondary, lines = 1) }
      }
      IdentityCaps(a.identityIds)
    }
    Spacer(Modifier.width(4.dp))
    if (meta != null) { T(meta, 12f, FontWeight.Medium, pal.secondary); Spacer(Modifier.width(4.dp)) }
    Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(20.dp), tint = pal.tertiary)
  }
}

/** a row of 全部 App: long-press for a menu, swipe left for the same actions (复制账号名 / 编辑 / 删除, 删除 keeps 撤销) */
@Composable
private fun SiteRow(a: Account, first: Boolean, last: Boolean, meta: String?) {
  val ctx = LocalContext.current
  val hap = haptics()
  val density = LocalDensity.current
  var menu by remember { mutableStateOf(false) }
  val actions = buildList<Triple<String, ImageVector, Color>> {
    if (a.handle != null) add(Triple("复制账号名", Icons.Outlined.ContentCopy, pal.accent))
    add(Triple("编辑", Icons.Outlined.Edit, Color(0xFFFF9F0A)))
    add(Triple("删除", Icons.Outlined.Delete, pal.red))
  }
  val revealPx = with(density) { (64.dp * actions.size).toPx() }
  val offset = remember { Animatable(0f) }
  val scope = rememberCoroutineScope()
  fun close() { scope.launch { offset.animateTo(0f, calm()) } }
  fun run(label: String) {
    close(); menu = false
    when (label) {
      "复制账号名" -> a.handle?.let { h ->
        val cm = ctx.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
        cm.setPrimaryClip(android.content.ClipData.newPlainText("账号名", h)); Store.show("已复制账号名")
      }
      "编辑" -> Store.push(Route.EditAccount(a.id))
      "删除" -> Store.deleteAccounts(listOf(a.id))
    }
  }
  val r = 14.dp
  val shape = RoundedCornerShape(if (first) r else 0.dp, if (first) r else 0.dp, if (last) r else 0.dp, if (last) r else 0.dp)
  val bg = if (pal.dark) hex("#1c1c1e") else Color.White
  Box(Modifier.fillMaxWidth().clip(shape).background(bg)) {
    // the actions sit behind the row and show as it slides left
    if (offset.value < 0f) Row(Modifier.matchParentSize(), horizontalArrangement = Arrangement.End) {
      actions.forEach { (label, icon, tint) ->
        Column(Modifier.width(64.dp).fillMaxHeight().press(0.92f) { run(label) }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
          Box(Modifier.size(40.dp).clip(CircleShape).background(tint), contentAlignment = Alignment.Center) { Icon(icon, null, Modifier.size(20.dp), tint = Color.White) }
          T(label, 11f, FontWeight.Medium, pal.secondary, Modifier.padding(top = 3.dp), lines = 1)
        }
      }
    }
    Box(Modifier.offset { IntOffset(offset.value.roundToInt(), 0) }
      .draggable(rememberDraggableState { d -> scope.launch { offset.snapTo((offset.value + d).coerceIn(-revealPx, 0f)) } },
        Orientation.Horizontal, onDragStopped = { v ->
          val open = offset.value < -revealPx / 2 || v < -800f
          if (open) hap(TICK)
          offset.animateTo(if (open) -revealPx else 0f, calm())
        })) {
      Box(Modifier.background(bg).press(1f, onLongClick = { hap(CONFIRM); menu = true }) { if (offset.value < 0f) close() else Store.push(Route.AccountR(a.id)) }) {
        SiteLine(a, meta)
      }
      // hairline between rows, from the text on (like a grouped list)
      if (!first) Box(Modifier.padding(start = 62.dp).fillMaxWidth().height(0.5.dp).background(pal.stroke))
      DropdownMenu(menu, { menu = false }) {
        actions.forEach { (label, icon, tint) ->
          DropdownMenuItem({ androidx.compose.material3.Text(label, color = if (label == "删除") pal.red else androidx.compose.ui.graphics.Color.Unspecified) }, { run(label) },
            leadingIcon = { Icon(icon, null, tint = if (label == "删除") pal.red else pal.secondary) })
        }
      }
    }
  }
}
