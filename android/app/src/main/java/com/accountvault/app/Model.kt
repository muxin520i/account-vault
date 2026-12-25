package com.accountvault.app

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.JsonUnquotedLiteral
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonPrimitive
import kotlin.math.roundToLong

// Same JSON shape as the web app and the iOS app, so backups and sync interoperate.
// Pure Kotlin (no Android imports) so it can be unit tested on the JVM.

/** Millisecond timestamps: written as plain integers when whole (like JS / Swift do), never 1.7E12. */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
object MsSerializer : KSerializer<Double> {
  override val descriptor = PrimitiveSerialDescriptor("atlas.ms", PrimitiveKind.DOUBLE)
  override fun serialize(encoder: Encoder, value: Double) {
    val e = encoder as? JsonEncoder
    if (e == null) { encoder.encodeDouble(value); return }
    if (value == Math.floor(value) && !value.isInfinite() && kotlin.math.abs(value) < 9e15) e.encodeJsonElement(JsonPrimitive(value.toLong()))
    else e.encodeJsonElement(JsonUnquotedLiteral(java.math.BigDecimal.valueOf(value).toPlainString()))
  }
  override fun deserialize(decoder: Decoder): Double {
    val d = decoder as? JsonDecoder ?: return decoder.decodeDouble()
    return d.decodeJsonElement().jsonPrimitive.double
  }
}

@Serializable
data class Identity(
  val id: String,
  val type: String = "email",          // "email" | "phone" | "login"
  val value: String = "",
  val label: String = "",
  val color: String = "#0a84ff",
  val notes: String = "",
  @Serializable(with = MsSerializer::class) val updatedAt: Double? = null,
  @Serializable(with = MsSerializer::class) val order: Double? = null,
  /** Phone only: an eSIM (no physical card). Written only when true; key omitted otherwise. */
  val esim: Boolean? = null,
  /** Login only: "wechat" | "qq" | "facebook" | "apple". Key omitted for email / phone. */
  val provider: String? = null,
  /** Login only: id of the email / phone identity this login is bound to. Key omitted when empty. */
  val via: String? = null,
) {
  val isPhone get() = type == "phone"
  val isESim get() = isPhone && esim == true
  val isLogin get() = type == "login"
  val isApple get() = isLogin && provider == "apple"
  val isQQ get() = isLogin && provider == "qq"
  val isFacebook get() = isLogin && provider == "facebook"
  /** 支付宝, whose account is a phone number or an email */
  val isAlipay get() = isLogin && provider == "alipay"
  val isWechat get() = isLogin && !isApple && !isQQ && !isFacebook && !isAlipay
}

/** Identity kinds in wallet order. */
val KINDS = listOf("email", "phone", "login")
fun kindRank(t: String) = KINDS.indexOf(t).let { if (it < 0) KINDS.size else it }

fun providerName(p: String?) = when (p) { "apple" -> "Apple 账户"; "qq" -> "QQ"; "facebook" -> "Facebook"; "alipay" -> "支付宝"; else -> "微信" }
fun providerColor(p: String?) = when (p) { "apple" -> "#1d1d1f"; "qq" -> "#12b7f5"; "facebook" -> "#1877f2"; "alipay" -> "#1677ff"; else -> "#07c160" }
val LOGIN_PROVIDERS = listOf("wechat", "qq", "facebook", "apple", "alipay")

// MARK: identity keys — two identities that are the same thing share a key (关系图 nodes, mirrors app.js / Model.swift)

fun normEmail(v: String) = v.trim().lowercase()
/** A Facebook value that is a phone number or numeric ID (digits, spaces, + - ( )). */
fun digitsy(v: String): Boolean { val t = v.trim(); return t.isNotEmpty() && t.any { it.isDigit() } && t.all { it.isDigit() || it in " +-()" } }
fun normPhone(v: String): String {
  var d = v.filter { it in '0'..'9' }
  if (d.startsWith("0086")) d = d.drop(4) else if (d.startsWith("86") && d.length == 13) d = d.drop(2)
  return d
}
/** The key two identities share when they are the same thing; null = never merged. */
fun idKey(type: String, provider: String?, value: String): String? {
  val v = value.trim()
  if (v.isEmpty()) return null
  return when (type) {
    "email" -> "e:" + normEmail(v)
    "phone" -> normPhone(v).takeIf { it.isNotEmpty() }?.let { "p:$it" }
    "login" -> when (provider) {
      "apple" -> null
      "qq" -> "q:" + (if (v.contains('@')) normEmail(v) else v.filter { it in '0'..'9' })
      "alipay" -> "z:" + (if (v.contains('@')) normEmail(v) else normPhone(v))
      "facebook" -> "f:" + (if (v.contains('@')) normEmail(v) else if (digitsy(v)) normPhone(v) else v.lowercase())
      else -> "w:" + v.lowercase()
    }
    else -> null
  }
}
fun idKey(i: Identity) = idKey(i.type, i.provider, i.value)

/** A 微信 / QQ card's binding without the full number: 尾号 1234, or ab•••@qq.com */
fun bindTag(v: Identity): String {
  if (v.type == "phone") { val d = v.value.filter { it.isDigit() }; return if (d.length >= 4) "尾号 " + d.takeLast(4) else "" }
  val parts = v.value.split("@", limit = 2)
  return parts[0].take(2) + "•••" + (if (parts.size > 1) "@" + parts[1] else "")
}
/** 关系图 / picker tag of every binding: the first one, then "+1" for each more */
fun bindTags(binds: List<Identity>): String {
  val first = binds.firstOrNull()?.let { bindTag(it) }.orEmpty()
  if (first.isEmpty()) return ""
  return if (binds.size > 1) first + " +" + (binds.size - 1) else first
}
/** The login cards' group name: 微信 / QQ, or 社交账号 once there is a Facebook card (mirrors app.js lgGroup). */
fun loginGroupName(d: AtlasData) = if (d.identities.any { it.isFacebook || it.isAlipay }) "社交账号" else "微信 / QQ"

/** 微信号: at least one char. QQ: a 5–12 digit number or an email. Apple ID: an email, or a phone number with >= 5 digits. */
fun validLogin(provider: String?, value: String): Boolean {
  val v = value.trim()
  if (v.isEmpty()) return false
  if (provider == "qq") {
    val d = v.filter { it != ' ' }
    return (d.length in 5..12 && d.all { it.isDigit() }) || Regex("""^[^\s@]+@[^\s@]+\.[^\s@]+$""").matches(v)
  }
  if (provider == "facebook") return !v.contains('@') || Regex("""^[^\s@]+@[^\s@]+\.[^\s@]+$""").matches(v)
  if (provider == "alipay") return if (v.contains('@')) Regex("""^[^\s@]+@[^\s@]+\.[^\s@]+$""").matches(v) else digitsy(v) && v.count { it.isDigit() } >= 5
  if (provider != "apple") return true
  if (Regex("""^[^\s@]+@[^\s@]+\.[^\s@]+$""").matches(v)) return true
  return !v.contains('@') && v.count { it.isDigit() } >= 5 && v.all { it.isDigit() || it in " +-()" }
}

@Serializable
data class Account(
  val id: String,
  val name: String = "?",
  val domain: String = "",
  val category: String = "其他",
  val identityIds: List<String> = emptyList(),
  val notes: String = "",
  val handle: String? = null,
  @Serializable(with = MsSerializer::class) val createdAt: Double = nowMS(),
  @Serializable(with = MsSerializer::class) val updatedAt: Double? = null,
  /** Custom / App Store icon: data:image/png|jpeg;base64 URL of a square image (<= 128 px). Omitted when absent. */
  val icon: String? = null,
)

@Serializable
data class AtlasData(
  val identities: List<Identity> = emptyList(),
  val accounts: List<Account> = emptyList(),
  val deleted: Map<String, @Serializable(with = MsSerializer::class) Double> = emptyMap(),
  val demo: Boolean? = null,
  /** the user's categories in order; null = DEFAULT_CATS. One value with one stamp: sync takes the side whose list changed last. */
  val categories: List<String>? = null,
  @Serializable(with = MsSerializer::class) val categoriesAt: Double? = null,
  /** 3.0 头像与昵称: the nickname and the built-in avatar ("e:<codepoint>", "" = first letter of the name),
   *  synced like the category list (one value, one stamp, the side that changed it last wins). Omitted when
   *  empty; profileAt alone means it was cleared. A photo never goes in here: it stays on its device. */
  val profile: MeProfile? = null,
  @Serializable(with = MsSerializer::class) val profileAt: Double? = null,
)

@Serializable
data class MeProfile(val name: String? = null, val avatar: String? = null) {
  val nameText: String get() = name?.trim().orEmpty()
  /** only a built-in emoji is synced; anything else reads as "" (the first letter) */
  val avatarId: String get() = avatar?.takeIf { it.startsWith("e:") && it.length > 2 }.orEmpty()
  /** what goes in the file: null when there is nothing to say */
  fun normalized(): MeProfile? {
    val n = nameText.take(PROFILE_NAME_MAX); val a = avatarId
    return if (n.isEmpty() && a.isEmpty()) null else MeProfile(n.ifEmpty { null }, a.ifEmpty { null })
  }
}
const val PROFILE_NAME_MAX = 16

val JSON = Json {
  ignoreUnknownKeys = true
  coerceInputValues = true
  explicitNulls = false
  encodeDefaults = true
  isLenient = true
}

/** Whole-file decode first; if one damaged entry breaks it, decode entry by entry and skip only that one. */
private fun decodeLossy(text: String): AtlasData = runCatching { JSON.decodeFromString(AtlasData.serializer(), text) }.getOrElse { e ->
  val o = runCatching { JSON.parseToJsonElement(text) as? kotlinx.serialization.json.JsonObject }.getOrNull() ?: throw e
  fun <T> items(key: String, ser: KSerializer<T>): List<T> =
    (o[key] as? kotlinx.serialization.json.JsonArray)?.mapNotNull { el -> runCatching { JSON.decodeFromJsonElement(ser, el) }.getOrNull() } ?: emptyList()
  val del = HashMap<String, Double>()
  (o["deleted"] as? kotlinx.serialization.json.JsonObject)?.entries?.forEach { (k, v) ->
    runCatching { (v as? JsonPrimitive)?.content?.toDoubleOrNull() } .getOrNull()?.let { del[k] = it }
  }
  AtlasData(
    identities = items("identities", Identity.serializer()),
    accounts = items("accounts", Account.serializer()),
    deleted = del,
    demo = (o["demo"] as? JsonPrimitive)?.content?.toBooleanStrictOrNull(),
    profile = runCatching { JSON.decodeFromJsonElement(MeProfile.serializer(), o["profile"]!!) }.getOrNull(),
    profileAt = (o["profileAt"] as? JsonPrimitive)?.content?.toDoubleOrNull(),
  )
}

fun decodeAtlas(text: String): AtlasData {
  val d = decodeLossy(text)
  return d.copy(profile = d.profile?.normalized(), identities = d.identities.map { i ->
    var x = i
    if (x.esim == false) x = x.copy(esim = null)
    if (x.provider != null && x.provider!!.isBlank()) x = x.copy(provider = null)
    if (x.via != null && x.via!!.isBlank()) x = x.copy(via = null)
    x
  }, accounts = d.accounts.map { a ->
    var x = a
    if (x.handle != null && x.handle!!.isEmpty()) x = x.copy(handle = null)
    if (x.icon != null && x.icon!!.isBlank()) x = x.copy(icon = null)
    x
  })
}
fun encodeAtlas(d: AtlasData): String = JSON.encodeToString(AtlasData.serializer(), d)

fun newID(): String {
  val a = "abcdefghijklmnopqrstuvwxyz0123456789"
  val r = (0 until 8).map { a.random() }.joinToString("")
  val t = System.currentTimeMillis().toString(36)
  return r + t.takeLast(4)
}
fun nowMS(): Double = System.currentTimeMillis().toDouble()

/// categories are the user's own: the ordered list lives in AtlasData.categories (null = these). 其他 always last.
val DEFAULT_CATS = listOf("社交", "购物", "支付金融", "开发", "AI", "娱乐", "游戏", "出行", "生活", "工具", "加密", "其他")
val CATS = DEFAULT_CATS   // kept as an alias for the fixed default list
const val OTHER_CAT = "其他"
const val CAT_MAX = 8
val CAT_RESERVED = setOf("全部", "常用", "我添加的")

/// in order: the saved list (or defaults), then any category an account still uses that isn't in it; 其他 last
fun catList(d: AtlasData): List<String> {
  val out = mutableListOf<String>()
  val base = if (d.categories.isNullOrEmpty()) DEFAULT_CATS else d.categories!!
  for (c in base) if (c.isNotBlank() && c != OTHER_CAT && !out.contains(c)) out.add(c)
  val extra = d.accounts.map { it.category }.filter { it.isNotEmpty() && it != OTHER_CAT && !out.contains(it) }.distinct().sorted()
  return out + extra + OTHER_CAT
}
/// a preset category that isn't in the list (deleted or renamed) becomes 其他
fun catOr(c: String, d: AtlasData): String = if (catList(d).contains(c)) c else OTHER_CAT
/// why a (trimmed) name can't be a category, null when it can
fun catProblem(name: String, list: List<String>, except: String? = null): String? = when {
  name.isEmpty() -> "分类名不能为空"
  name.length > CAT_MAX -> "分类名最多 ${CAT_MAX} 个字"
  CAT_RESERVED.contains(name) -> "这个名字不能用"
  list.any { it != except && it.equals(name, ignoreCase = true) } -> "已经有这个分类了"
  else -> null
}

data class Preset(val name: String, val domain: String, val category: String, val color: String, val aliases: String = "")

/** An app the user added by hand (or has an account for) and its own icon, if any. */
data class CustomApp(val preset: Preset, val icon: String?)

/**
 * The picker's "我添加的" list: the saved hand-added apps (atlas.custom rows [name, domain, category, color, icon]),
 * then apps that have accounts, newest first. Presets and names the user removed (atlas.custom.hidden) are left out.
 */
fun mergeCustomApps(saved: List<List<String>>, accounts: List<Account>, hidden: Set<String>, isPreset: (String) -> Boolean): List<CustomApp> {
  val out = ArrayList<CustomApp>(); val seen = HashSet<String>()
  val rows = saved.map { it to it.getOrNull(4) } + accounts.reversed().map { listOf(it.name, it.domain, it.category) to it.icon }
  for ((t, icon) in rows) {
    val n = t.getOrNull(0)?.trim().orEmpty(); val k = n.lowercase()
    if (k.isEmpty() || k in seen || k in hidden || isPreset(n)) continue
    seen += k
    out += CustomApp(Preset(n, t.getOrElse(1) { "" }, t.getOrNull(2)?.ifEmpty { null } ?: "其他", ""), icon?.takeIf { it.startsWith("data:image") })
  }
  return out
}

fun cleanDomain(d: String): String {
  var s = d.trim().lowercase()
  for (p in listOf("https://", "http://")) if (s.startsWith(p)) s = s.removePrefix(p)
  if (s.startsWith("www.")) s = s.removePrefix("www.")
  return s.split('/', '?', '#').firstOrNull { it.isNotEmpty() } ?: ""
}

/** search match: name or domain contains the (lowercased) query, or one of the aliases starts with it */
fun siteHit(p: Preset, q: String): Boolean =
  p.name.lowercase().contains(q) || (p.domain.isNotEmpty() && p.domain.contains(q)) || (p.aliases.isNotEmpty() && (" " + p.aliases).contains(" $q"))

/** category of a hand-added app: from the presets, else the site directory, else 其他 */
fun categoryFor(name: String, domain: String): String {
  val d = cleanDomain(domain)
  return presetFor(name, domain)?.category
    ?: Presets.directory.firstOrNull { (d.isNotEmpty() && it.domain == d) || it.name.lowercase() == name.lowercase() }?.category ?: "其他"
}

fun presetFor(name: String, domain: String): Preset? = presetMatch(name, domain, byName = true)

/** The built-in app an account is. Exact domain first, then (byName) the name, then a parent domain,
 *  the longest one, and only when the names agree too: 王者荣耀 on pvp.qq.com is not QQ, and
 *  企业微信 on work.weixin.qq.com is not 微信. */
fun presetMatch(name: String, domain: String, byName: Boolean): Preset? {
  val d = cleanDomain(domain)
  fun norm(s: String) = s.lowercase().filter { !it.isWhitespace() }
  val n = norm(name)
  if (d.isNotEmpty()) Presets.all.firstOrNull { it.domain == d }?.let { return it }
  if (byName && n.isNotEmpty()) Presets.all.firstOrNull { norm(it.name) == n }?.let { return it }
  if (d.isEmpty() || n.isEmpty()) return null
  return Presets.all.filter { d.endsWith("." + it.domain) && n.contains(norm(it.name)) }.maxByOrNull { it.domain.length }
}

/** ITU country calling codes of two digits (1 and 7 are the one-digit ones; every other code has three digits) */
private val twoDigitCC = setOf("20","27","30","31","32","33","34","36","39","40","41","43","44","45","46","47","48","49","51","52","53","54","55","56","57","58","60","61","62","63","64","65","66","81","82","84","86","90","91","92","93","94","95","98")
/** the calling code at the start of the digits after "+" / "00" */
fun callingCode(d: String): String {
  val f = d.firstOrNull() ?: return ""
  if (f == '1' || f == '7') return f.toString()
  return if (d.take(2) in twoDigitCC) d.take(2) else d.take(3)
}

/** Mainland China carrier from the number prefix. A number written with "+" / "00" and a code other than 86 is
 *  never looked up in the mainland table ("+1 310 555 1234" is "+1", not 中国联通). */
fun carrier(v: String): String {
  val t = v.trim()
  var d = t.filter { it in '0'..'9' }
  if (t.startsWith("+") || t.startsWith("00")) {
    if (t.startsWith("00")) d = d.drop(2)
    val cc = callingCode(d)
    if (cc.isEmpty()) return ""
    if (cc != "86") return "+$cc"
    d = d.drop(2)
  } else if (d.startsWith("86") && d.length == 13) d = d.drop(2)
  if (d.length != 11 || !d.startsWith("1")) return ""
  val p3 = d.take(3); val p4 = d.take(4)
  val mobile = setOf("134","135","136","137","138","139","147","148","150","151","152","157","158","159","172","178","182","183","184","187","188","195","197","198")
  val unicom = setOf("130","131","132","145","146","155","156","166","167","171","175","176","185","186","196")
  val telecom = setOf("133","149","153","173","174","177","180","181","189","190","191","193","199")
  if (p4 == "1349") return "中国电信"
  if (p3 in mobile) return "中国移动"
  if (p3 in unicom) return "中国联通"
  if (p3 in telecom) return "中国电信"
  if (p3 == "192") return "中国广电"
  return ""
}

// MARK: App Store search (itunes.apple.com/search) — mirrors app.js / the iOS app

data class AppHit(
  val trackName: String,
  val sellerUrl: String? = null,
  val primaryGenreName: String = "",
  val genres: List<String> = emptyList(),
  val genreIds: List<String> = emptyList(),
  val artworkUrl100: String? = null,
  val artworkUrl512: String? = null,
  val contentAdvisoryRating: String? = null,
  val trackContentRating: String? = null,
  val advisories: List<String> = emptyList(),
) {
  /** 18+ / sexual content: never shown in search (see [isAdultApp]) */
  val adult: Boolean get() = isAdultApp(trackName, primaryGenreName, genres, contentAdvisoryRating, trackContentRating, advisories)
  /** "支付宝-你的AI生活伙伴" -> "支付宝"; only when what is left before the dash is >= 2 chars. */
  val name: String get() = appStoreName(trackName)
  val domain: String get() = sellerUrl?.let { cleanDomain(it) } ?: ""
  val category: String get() = appStoreCategory(primaryGenreName, genres, genreIds)
  /** big artwork to download for the stored icon */
  val artwork: String? get() = artworkUrl512?.takeIf { it.isNotBlank() } ?: artworkUrl100?.replace("100x100", "256x256")
}

fun appStoreURL(term: String): String =
  "https://itunes.apple.com/search?term=" + java.net.URLEncoder.encode(term.trim(), "UTF-8") + "&country=cn&entity=software&limit=10&explicit=No"

/** 2.5: adult apps never show up in App Store search. Mirrors app.js / AppStore.swift. */
private val ADULT_WORDS = Regex("""\b(sex|sexy|porn|porno|nsfw|hentai|adult|xxx|nude|nudes|onlyfans|camgirl|hookup)\b|18\s*\+|18禁|性爱|色情|约炮|裸聊|福利姬|情色|黄片|一夜情|成年人|av女优|成人(?!教育|高考|自考|学历|英语|本科|大学|学习)""", RegexOption.IGNORE_CASE)
private val SEXUAL = Regex("""sexual|nudity|性内容|性相关|裸露|色情""", RegexOption.IGNORE_CASE)
private val STRONG = Regex("""\b(frequent|intense|graphic)\b|频繁|强烈|极端|大量""", RegexOption.IGNORE_CASE)
fun isAdultApp(name: String, genre: String = "", genres: List<String> = emptyList(), rating: String? = null, trackRating: String? = null, advisories: List<String> = emptyList()): Boolean {
  if (listOf(rating, trackRating).any { it?.trim()?.startsWith("18") == true }) return true
  if (advisories.any { SEXUAL.containsMatchIn(it) && STRONG.containsMatchIn(it) }) return true
  return ADULT_WORDS.containsMatchIn(name) || ADULT_WORDS.containsMatchIn(genre) || genres.any { ADULT_WORDS.containsMatchIn(it) }
}

fun appStoreName(raw: String): String {
  val t = raw.trim()
  val m = Regex("""\s*[-–—]""").find(t) ?: return t
  val head = t.substring(0, m.range.first).trim()
  return if (head.length >= 2) head else t
}

fun appStoreCategory(primary: String, genres: List<String>, ids: List<String> = emptyList()): String {
  val byName = mapOf(
    "Social Networking" to "社交", "社交" to "社交",
    "Shopping" to "购物", "购物" to "购物",
    "Finance" to "支付金融", "财务" to "支付金融",
    "Developer Tools" to "开发", "开发工具" to "开发",
    "Games" to "游戏", "游戏" to "游戏",
    "Entertainment" to "娱乐", "娱乐" to "娱乐", "Music" to "娱乐", "音乐" to "娱乐", "Video" to "娱乐",
    "Photo & Video" to "娱乐", "摄影与录像" to "娱乐",
    "Travel" to "出行", "旅游" to "出行", "旅行" to "出行", "Navigation" to "出行", "导航" to "出行",
  )
  val byId = mapOf("6005" to "社交", "6024" to "购物", "6015" to "支付金融", "6026" to "开发", "6014" to "游戏",
    "6016" to "娱乐", "6011" to "娱乐", "6008" to "娱乐", "6003" to "出行", "6010" to "出行")
  byName[primary.trim()]?.let { return it }
  for (g in genres) byName[g.trim()]?.let { return it }
  for (i in ids) byId[i.trim()]?.let { return it }
  return "工具"
}

fun parseAppStore(text: String): List<AppHit> = runCatching {
  val root = JSON.parseToJsonElement(text) as? kotlinx.serialization.json.JsonObject ?: return emptyList()
  val arr = root["results"] as? kotlinx.serialization.json.JsonArray ?: return emptyList()
  fun kotlinx.serialization.json.JsonObject.str(k: String) = (this[k] as? JsonPrimitive)?.takeIf { it.isString }?.content
  fun kotlinx.serialization.json.JsonObject.list(k: String) =
    (this[k] as? kotlinx.serialization.json.JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.content } ?: emptyList()
  arr.mapNotNull { e ->
    val o = e as? kotlinx.serialization.json.JsonObject ?: return@mapNotNull null
    val n = o.str("trackName")?.trim().orEmpty()
    if (n.isEmpty()) null
    else AppHit(n, o.str("sellerUrl"), o.str("primaryGenreName").orEmpty(), o.list("genres"), o.list("genreIds"), o.str("artworkUrl100"), o.str("artworkUrl512"),
      o.str("contentAdvisoryRating"), o.str("trackContentRating"), o.list("advisories"))
  }.filter { !it.adult }
}.getOrDefault(emptyList())

/** Natural, locale-aware-ish name order (like localizedStandardCompare). */
val nameOrder: Comparator<String> = run {
  val c = java.text.Collator.getInstance(java.util.Locale.CHINA)
  Comparator { a, b -> c.compare(a, b) }
}

// MARK: merge (per item, newest wins, tombstones) — mirrors Sync.swift / app.js
object Merge {
  fun merge(a: AtlasData, b: AtlasData, now: Double = nowMS()): AtlasData {
    val del = HashMap(a.deleted)
    for ((id, t) in b.deleted) del[id] = maxOf(del[id] ?: 0.0, t)
    fun <T> pick(xs: List<T>, ys: List<T>, id: (T) -> String, up: (T) -> Double): List<T> {
      val order = ArrayList<String>(); val map = HashMap<String, T>()
      for (x in xs + ys) {
        val c = map[id(x)]
        if (c != null) { if (up(x) > up(c)) map[id(x)] = x } else { map[id(x)] = x; order.add(id(x)) }
      }
      return order.mapNotNull { map[it] }.filter { !((del[id(it)] ?: -1.0) >= up(it)) }
    }
    var ids = pick(a.identities, b.identities, { it.id }) { it.updatedAt ?: 0.0 }
    var accs = pick(a.accounts, b.accounts, { it.id }) { it.updatedAt ?: 0.0 }
    val live = ids.map { it.id }.toSet() + accs.map { it.id }.toSet()
    for (k in del.keys.toList()) if (k in live) del.remove(k)
    ids = ids.withIndex().sortedWith(compareBy({ it.value.order ?: 1e9 }, { it.index.toDouble() })).map { it.value }
    val idSet = ids.map { it.id }.toSet()
    accs = accs.map { it.copy(identityIds = it.identityIds.filter { x -> x in idSet }) }
    val old = now - 90 * 86_400_000.0
    // the category list is one value: the side that changed it last wins; a tie takes the larger text (as UTF-16)
    val ca = a.categoriesAt ?: 0.0
    val cb = b.categoriesAt ?: 0.0
    val w = when { ca > cb -> a; cb > ca -> b; else -> if (joined(a.categories) >= joined(b.categories)) a else b }
    // 头像与昵称: the same rule (a side with no stamp, e.g. a file the web client rewrote, never wins over one with a stamp)
    val p = profileWinner(a, b)
    return AtlasData(identities = ids, accounts = accs, deleted = del.filterValues { it >= old }, categories = w.categories, categoriesAt = w.categoriesAt,
      profile = p.profile?.normalized(), profileAt = p.profileAt)
  }
  fun profileText(p: MeProfile?): String = (p?.nameText ?: "") + "\n" + (p?.avatarId ?: "")
  fun profileWinner(a: AtlasData, b: AtlasData): AtlasData {
    val pa = a.profileAt ?: 0.0; val pb = b.profileAt ?: 0.0
    return if (pa > pb) a else if (pb > pa) b else if (profileText(a.profile) >= profileText(b.profile)) a else b
  }
  private fun joined(c: List<String>?) = (c ?: emptyList()).joinToString("\n")
  /** Signature used to decide whether anything changed (order-sensitive like the iOS one). */
  fun sig(d: AtlasData): String = encodeAtlas(AtlasData(d.identities, d.accounts, d.deleted.toSortedMap(), categories = d.categories,
    profile = d.profile?.normalized(), profileAt = d.profileAt)) + "|${d.categoriesAt ?: 0.0}"
}
