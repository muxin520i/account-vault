package com.accountvault.app

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.File
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.builtins.serializer
import java.time.Instant
import kotlin.random.Random

sealed class Route {
  data class IdentityR(val id: String) : Route()
  data class AccountR(val id: String) : Route()
  data class NewIdentity(val type: String) : Route()
  data class EditIdentity(val id: String) : Route()
  data class EditAccount(val id: String) : Route()
  data class Picker(val preset: String?) : Route()
  data object Settings : Route()
  /** 3.0 头像与昵称 (Avatar.kt) */
  data object Profile : Route()
}

data class Entry(val key: Long, val route: Route)

data class Toast(val text: String, val action: String? = null, val id: Long = System.nanoTime())

/** App state. One instance, Compose reads the mutableState fields directly. */
object Store {
  private lateinit var prefs: SharedPreferences
  private lateinit var file: File
  val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

  var data by mutableStateOf(AtlasData())
  var privacy by mutableStateOf(false)
  var kind by mutableStateOf("email")
  var theme by mutableStateOf("light")
  /** What the home grid / relation graph caption shows for an app: "name" or "handle". */
  var labelMode by mutableStateOf("handle")
  var activeID by mutableStateOf<String?>(null)
  /** sheet stack: the last one is on top (iOS presents a sheet over a sheet) */
  var routes by mutableStateOf(listOf<Entry>())
  private var nextKey = 0L
  var toast by mutableStateOf<Toast?>(null)
  var demoFocus by mutableStateOf<String?>(null)
  var toastAction: (() -> Unit)? = null
  var onSaved: (() -> Unit)? = null
  var ready = false; private set

  private var seen = HashMap<String, Any>()
  private var seenCats: List<String>? = null
  private var catRenames = HashMap<String, String>()
  private var undoSnap: AtlasData? = null
  private var toastJob: Job? = null

  fun init(ctx: Context) {
    if (ready) return
    prefs = ctx.getSharedPreferences("atlas", Context.MODE_PRIVATE)
    file = File(ctx.filesDir, "atlas.json")
    privacy = prefs.getBoolean("atlas.privacy", false)
    kind = prefs.getString("atlas.kind", "email")?.takeIf { it in KINDS } ?: "email"
    theme = prefs.getString("atlas.theme", "light") ?: "light"
    labelMode = prefs.getString("atlas.labelMode", "handle") ?: "handle"
    // Data protection: keep the last copy that opened fine (atlas.prev.json) so an update can never
    // be the only copy; if the live file can't be read, set it aside and fall back to the last good copy.
    val raw = if (file.exists()) runCatching { file.readText() }.getOrNull() else null
    data = if (raw.isNullOrBlank()) demo() else runCatching { decodeAtlas(raw) }.fold(
      onSuccess = { d ->
        if (d.identities.isNotEmpty() || d.accounts.isNotEmpty()) runCatching { File(ctx.filesDir, "atlas.prev.json").writeText(raw) }
        d
      },
      onFailure = {
        runCatching { File(ctx.filesDir, "atlas.unreadable-${System.currentTimeMillis() / 1000}.json").writeText(raw) }
        runCatching { decodeAtlas(File(ctx.filesDir, "atlas.prev.json").readText()) }.getOrDefault(demo())
      })
    remember()
    activeID = deck.firstOrNull()?.id
    ready = true
  }
  fun prefs() = prefs

  fun putPrivacy(v: Boolean) { privacy = v; prefs.edit().putBoolean("atlas.privacy", v).apply() }
  fun putTheme(v: String) { theme = v; prefs.edit().putString("atlas.theme", v).apply() }
  fun putLabelMode(v: String) { labelMode = v; prefs.edit().putString("atlas.labelMode", v).apply() }
  /** Caption for an app tile / graph node, honouring the home display preference + privacy. */
  fun appLabel(a: Account) = if (labelMode == "name") a.name else (a.handle?.let { handleText(it) } ?: a.name)
  private fun setKindPref(v: String) { kind = v; prefs.edit().putString("atlas.kind", v).apply() }

  /** 3.0 头像与昵称 (Avatar.kt): the synced part (nickname + built-in avatar) */
  val profile: MeProfile get() = data.profile ?: MeProfile()
  /** saves the nickname and the built-in avatar ("" = first letter) with a new stamp, so the other devices take it */
  fun setProfile(name: String, avatar: String) {
    val p = MeProfile(name, avatar).normalized()
    if (p == data.profile?.normalized()) return
    mutate(null, undo = false) { it.copy(profile = p, profileAt = nowMS()) }
  }

  fun push(r: Route) { routes = routes + Entry(nextKey++, r) }
  fun pop() { routes = routes.dropLast(1) }
  fun popAll() { routes = emptyList() }

  val deck: List<Identity> get() = data.identities.filter { it.type == kind }
  val active: Identity? get() = deck.firstOrNull { it.id == activeID } ?: if (activeID == "add") null else deck.firstOrNull()
  fun identity(id: String) = data.identities.firstOrNull { it.id == id }
  fun account(id: String) = data.accounts.firstOrNull { it.id == id }
  fun accountsOf(id: String) = data.accounts.filter { id in it.identityIds }.sortedWith(compareBy(nameOrder) { it.name })
  /** The email / phone a login card is bound to; a dangling or odd reference counts as none. */
  fun viaOf(i: Identity): Identity? = if (!i.isLogin) null else i.via?.let { identity(it) }?.takeIf { !it.isLogin && it.id != i.id }
  /** 微信 / Apple cards bound to this email / phone. */
  fun loginsVia(id: String) = data.identities.filter { it.isLogin && it.via == id }
  /** Sites that log in with a 微信 / Apple card bound to this email / phone, minus the ones using it directly. */
  fun indirectAccounts(id: String): List<Pair<Identity, List<Account>>> {
    val direct = data.accounts.filter { id in it.identityIds }.map { it.id }.toSet()
    return loginsVia(id).map { l -> l to accountsOf(l.id).filter { it.id !in direct } }.filter { it.second.isNotEmpty() }
  }

  fun display(i: Identity): String {
    if (!privacy) return i.value
    if (i.isWechat) return i.value.take(2) + "•••"
    if (i.type == "email" || (i.isLogin && i.value.contains('@'))) {
      val parts = i.value.split("@", limit = 2)
      return parts[0].take(2) + "•••" + (if (parts.size > 1) "@" + parts[1] else "")
    }
    val digits = i.value.filter { it.isDigit() }
    return if (digits.length > 7) "••• •••• " + digits.takeLast(4) else "••••"
  }
  fun handleText(h: String) = if (privacy) h.take(1) + "•••" else h
  fun title(i: Identity) = i.label.ifEmpty { if (i.isLogin) providerName(i.provider) else display(i) }

  // every change goes through here: snapshot for undo, stamp, persist, sync
  fun mutate(message: String? = null, undo: Boolean = true, f: (AtlasData) -> AtlasData) {
    if (undo) undoSnap = data   // a silent fix-up must not replace what 撤销 restores
    data = f(data).copy(demo = null)
    save()
    if (message != null) show(message, if (undo) "撤销" else null) { undo() }
  }
  // 撤销 never takes back a 头像与昵称 change made since (that has its own stamp)
  fun undo() { undoSnap?.let { data = it.copy(profile = data.profile, profileAt = data.profileAt); save(); fixActive() } }

  private fun remember() {
    seen = HashMap()
    for (x in data.identities) seen[x.id] = x.copy(updatedAt = null)
    for (x in data.accounts) seen[x.id] = x.copy(updatedAt = null)
    seenCats = data.categories
  }
  fun save() {
    val now = nowMS()
    val del = HashMap(data.deleted)
    val live = HashSet<String>()
    val ids = data.identities.map { x -> live += x.id; del.remove(x.id); if (seen[x.id] != x.copy(updatedAt = null) || x.updatedAt == null) x.copy(updatedAt = now) else x }
    val accs = data.accounts.map { x -> live += x.id; del.remove(x.id); if (seen[x.id] != x.copy(updatedAt = null) || x.updatedAt == null) x.copy(updatedAt = now) else x }
    for (id in seen.keys) if (id !in live) del[id] = now
    // the category list is one value with one stamp (sync takes the side that changed it last)
    val catsAt = if (data.categories != seenCats) now else data.categoriesAt
    data = data.copy(identities = ids, accounts = accs, deleted = del, categoriesAt = catsAt)
    remember(); persist(); onSaved?.invoke()
  }
  // ---- categories ----
  val allCategories: List<String> get() = catList(data)
  fun catOf(c: String) = catOr(c, data)
  fun catFollow(c: String): String { var x = c; var n = 0; while (n < 20) { val nx = catRenames[x] ?: break; x = nx; n++ }; return catOr(x, data) }
  fun addCategory(raw: String): String? {
    val name = raw.trim()
    val list = allCategories
    catProblem(name, list)?.let { return it }
    mutate("已添加分类「$name」") { s -> s.copy(categories = list.dropLast(1) + name + OTHER_CAT) }
    return null
  }
  fun renameCategory(from: String, raw: String): String? {
    val name = raw.trim()
    val list = allCategories
    if (from == OTHER_CAT || name == from) return null
    catProblem(name, list, from)?.let { return it }
    catRenames[from] = name; catRenames.remove(name)
    mutate("已改名为「$name」") { s -> s.copy(categories = list.map { if (it == from) name else it }, accounts = s.accounts.map { if (it.category == from) it.copy(category = name) else it }) }
    return null
  }
  fun deleteCategory(c: String) {
    if (c == OTHER_CAT) return
    val list = allCategories
    mutate("已删除分类「$c」") { s -> s.copy(categories = list.filter { it != c }, accounts = s.accounts.map { if (it.category == c) it.copy(category = OTHER_CAT) else it }) }
  }
  fun deleteAccounts(ids: List<String>, message: String = "已删除") {
    mutate(message) { s -> s.copy(accounts = s.accounts.filter { it.id !in ids }) }
  }
  fun moveCategories(from: List<Int>, to: Int) {
    val l = allCategories.dropLast(1).toMutableList()
    var dest = to
    val items = from.sorted().map { l[it] }
    for (i in from.sorted().asReversed()) l.removeAt(i)
    dest = dest.coerceIn(0, l.size)
    l.addAll(dest, items)
    mutate(null) { s -> s.copy(categories = l + OTHER_CAT) }
  }
  fun persist() {
    runCatching {
      val tmp = File(file.parentFile, "atlas.json.tmp"); tmp.writeText(encodeAtlas(data)); tmp.renameTo(file)
    }
  }
  /** replace everything (sync merge), without new stamps */
  fun adopt(d: AtlasData) { data = d; remember(); persist(); fixActive() }
  fun catCount(c: String) = data.accounts.count { catOr(it.category, data) == c }
  private fun fixActive() { if (active == null || deck.none { it.id == activeID }) activeID = deck.firstOrNull()?.id ?: "add" }

  fun show(text: String, action: String? = null, fn: (() -> Unit)? = null) {
    toastAction = fn
    val t = Toast(text, action)
    toast = t
    toastJob?.cancel()
    toastJob = scope.launch { delay(if (action == null) 2200 else 4500); if (toast?.id == t.id) toast = null }
  }

  // MARK: copying an account value: marked sensitive (no clipboard preview), cleared after 60 s
  private var clip: Pair<String, Long>? = null
  fun copySecret(ctx: Context, value: String, shown: String) {
    val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
    val c = android.content.ClipData.newPlainText("账号", value)
    c.description.extras = android.os.PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
    runCatching { cm.setPrimaryClip(c) }.onFailure { show("复制失败"); return }
    clip = value to System.currentTimeMillis()
    show("已复制")
    val app = ctx.applicationContext
    scope.launch { delay(60_500); checkClipboard(app) }
  }
  /** clears the clipboard if it still holds what was copied 60 s ago */
  fun checkClipboard(ctx: Context) {
    val pair = clip ?: return
    if (System.currentTimeMillis() - pair.second < 60_000) return
    val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
    val now = runCatching { cm.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString() }.getOrNull() ?: return
    clip = null
    if (now == pair.first) runCatching {
      if (android.os.Build.VERSION.SDK_INT >= 28) cm.clearPrimaryClip() else cm.setPrimaryClip(android.content.ClipData.newPlainText("", ""))
    }
  }

  fun setKind(k: String, focus: String? = null) {
    setKindPref(k)
    activeID = focus ?: deck.firstOrNull()?.id ?: "add"
  }

  // apps the user typed in by hand come back in the picker. Local only, not synced.
  /** bumped when the local lists change, so the picker recomposes (prefs are not observable) */
  var customRev by mutableIntStateOf(0); private set
  private fun savedCustom(): List<List<String>> = runCatching {
    JSON.decodeFromString<List<List<String>>>(prefs.getString("atlas.custom", "[]") ?: "[]")
  }.getOrDefault(emptyList())
  private fun hiddenApps(): Set<String> = runCatching {
    JSON.decodeFromString<List<String>>(prefs.getString("atlas.custom.hidden", "[]") ?: "[]").toSet()
  }.getOrDefault(emptySet())
  private fun putHidden(h: Collection<String>) { prefs.edit().putString("atlas.custom.hidden", JSON.encodeToString(h.toList())).apply() }
  private fun isPreset(n: String) = Presets.all.any { it.name.lowercase() == n.lowercase() }

  val customAppList: List<CustomApp> get() {
    customRev
    return mergeCustomApps(savedCustom(), data.accounts, hiddenApps(), ::isPreset)
  }
  val customApps: List<Preset> get() = customAppList.map { it.preset }

  /** Remember a hand-added app (with its own icon, if one was chosen); adding it again un-hides it. */
  fun rememberApp(p: Preset, icon: String? = null) {
    unhideApps(listOf(p.name))
    if (isPreset(p.name)) return
    val saved = savedCustom().filter { it.firstOrNull()?.lowercase() != p.name.lowercase() }.toMutableList()
    saved.add(0, if (icon.isNullOrEmpty()) listOf(p.name, p.domain, p.category) else listOf(p.name, p.domain, p.category, "", icon))
    prefs.edit().putString("atlas.custom", JSON.encodeToString(saved.take(80))).apply()
    customRev++
  }
  fun unhideApps(names: List<String>) {
    val h = hiddenApps(); val keys = names.map { it.trim().lowercase() }.toSet()
    if (h.any { it in keys }) { putHidden(h - keys); customRev++ }
  }
  /** "从列表移除": drop it from the saved list and hide it, accounts stay as they are. */
  fun removeApp(name: String) {
    val k = name.trim().lowercase()
    val saved = savedCustom().filter { it.firstOrNull()?.trim()?.lowercase() != k }
    prefs.edit().putString("atlas.custom", JSON.encodeToString(saved)).apply()
    putHidden(hiddenApps() + k)
    customRev++
  }

  fun backupJSON(): String {
    val o = kotlinx.serialization.json.buildJsonObject {
      put("app", kotlinx.serialization.json.JsonPrimitive("atlas"))
      put("version", kotlinx.serialization.json.JsonPrimitive(1))
      put("exportedAt", kotlinx.serialization.json.JsonPrimitive(Instant.now().toString()))
      put("identities", JSON.encodeToJsonElement(kotlinx.serialization.builtins.ListSerializer(Identity.serializer()), data.identities))
      put("accounts", JSON.encodeToJsonElement(kotlinx.serialization.builtins.ListSerializer(Account.serializer()), data.accounts))
      data.categories?.let { put("categories", JSON.encodeToJsonElement(kotlinx.serialization.builtins.ListSerializer(String.serializer()), it)) }
    }
    return kotlinx.serialization.json.Json { prettyPrint = true }.encodeToString(kotlinx.serialization.json.JsonObject.serializer(), o)
  }
  fun importBackup(text: String): Boolean {
    val raw = runCatching { JSON.parseToJsonElement(text) as? kotlinx.serialization.json.JsonObject }.getOrNull() ?: return false
    if (raw["identities"] !is kotlinx.serialization.json.JsonArray || raw["accounts"] !is kotlinx.serialization.json.JsonArray) return false
    val b = runCatching { decodeAtlas(text) }.getOrNull() ?: return false
    mutate("已导入 ${b.identities.size} 个身份和 ${b.accounts.size} 个网站") { s -> s.copy(identities = b.identities, accounts = b.accounts, categories = b.categories ?: s.categories) }
    setKind(kind)
    return true
  }

  fun loadDemo() {
    mutate("已载入示例") { demo().copy(profile = data.profile, profileAt = data.profileAt) }
    data = data.copy(demo = true); persist(); setKind("email")
  }

  fun demo(): AtlasData {
    val ids = listOf(
      Identity(newID(), "email", "me@gmail.com", "主力邮箱", "#0a84ff"),
      Identity(newID(), "phone", "+86 138 0000 1234", "主力手机号", "#30d158", "移动，已实名"),
      Identity(newID(), "email", "shopping.fun@qq.com", "购物小号", "#ff375f"),
      Identity(newID(), "email", "dev@outlook.com", "开发专用", "#bf5af2"),
      Identity(newID(), "phone", "+86 170 0000 5678", "副卡", "#ff9f0a", esim = true),
    )
    val g = ids[0].id; val p1 = ids[1].id; val q = ids[2].id; val o = ids[3].id; val p2 = ids[4].id
    val wx = Identity(newID(), "login", "atlas_wx", "", "#07c160", provider = "wechat", via = p1)
    val ap = Identity(newID(), "login", "me@icloud.com", "", "#1d1d1f", provider = "apple", via = g)
    val w = wx.id; val ai = ap.id
    val day = 86_400_000.0; val now = nowMS()
    fun mk(n: String, d: String, c: String, i: List<String>, ago: Double, notes: String = "") =
      Account(newID(), n, d, c, i, notes, null, (now - ago * day - Random.nextDouble(0.0, 3e6)).let { Math.round(it).toDouble() })
    return AtlasData(ids + wx + ap, listOf(
      mk("GitHub", "github.com", "开发", listOf(o, p1), 0.0, "已开两步验证"), mk("Claude", "claude.ai", "AI", listOf(g), 0.0),
      mk("Cloudflare", "cloudflare.com", "开发", listOf(o), 1.0), mk("ChatGPT", "chatgpt.com", "AI", listOf(g), 1.0),
      mk("小红书", "xiaohongshu.com", "社交", listOf(w), 3.0), mk("Binance", "binance.com", "加密", listOf(o, p1), 3.0, "已完成 KYC"),
      mk("淘宝", "taobao.com", "购物", listOf(q, p1), 9.0), mk("京东", "jd.com", "购物", listOf(q, p2), 12.0),
      mk("微信", "weixin.qq.com", "社交", listOf(p1), 30.0), mk("支付宝", "alipay.com", "支付金融", listOf(p1), 30.0),
      mk("哔哩哔哩", "bilibili.com", "娱乐", listOf(p2), 40.0), mk("Steam", "steampowered.com", "游戏", listOf(q), 60.0, "令牌在主力手机上"),
      mk("Apple ID", "apple.com", "工具", listOf(g, p1), 90.0), mk("Notion", "notion.so", "工具", listOf(g), 120.0), mk("网易云音乐", "music.163.com", "娱乐", listOf(p2, ai), 150.0),
      mk("美团", "meituan.com", "出行", listOf(w), 6.0), mk("拼多多", "pinduoduo.com", "购物", listOf(w), 15.0),
    ), demo = true)
  }
}
