import Foundation
import SwiftUI
import UIKit
import Observation
import UniformTypeIdentifiers

// MARK: - data (same JSON shape as the web app, so backups and sync interoperate)

/// Any JSON value: fields this build doesn't know (written by a newer web/Android client) are kept
/// as-is and written back, so a sync or backup round trip never drops them.
indirect enum JSONValue: Codable, Hashable {
  case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])
  init(from d: Decoder) throws {
    let c = try d.singleValueContainer()
    if c.decodeNil() { self = .null }
    else if let b = try? c.decode(Bool.self) { self = .bool(b) }
    else if let n = try? c.decode(Double.self) { self = .number(n) }
    else if let s = try? c.decode(String.self) { self = .string(s) }
    else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
    else { self = .object(try c.decode([String: JSONValue].self)) }
  }
  func encode(to e: Encoder) throws {
    var c = e.singleValueContainer()
    switch self {
    case .null: try c.encodeNil()
    case .bool(let b): try c.encode(b)
    case .number(let n): try c.encode(n)
    case .string(let s): try c.encode(s)
    case .array(let a): try c.encode(a)
    case .object(let o): try c.encode(o)
    }
  }
}

struct AnyKey: CodingKey {
  var stringValue: String
  var intValue: Int? { nil }
  init(_ s: String) { stringValue = s }
  init?(stringValue: String) { self.stringValue = stringValue }
  init?(intValue: Int) { return nil }
}

/// reads every key of a JSON object that isn't in `known`
func unknownFields(_ d: Decoder, known: Set<String>) -> [String: JSONValue] {
  guard let c = try? d.container(keyedBy: AnyKey.self) else { return [:] }
  var out: [String: JSONValue] = [:]
  for k in c.allKeys where !known.contains(k.stringValue) {
    if let v = try? c.decode(JSONValue.self, forKey: k) { out[k.stringValue] = v }
  }
  return out
}

struct Identity: Codable, Identifiable, Hashable {
  var id: String
  var type: String            // "email" | "phone" | "login"
  var value: String
  var label: String = ""
  var color: String
  var notes: String = ""
  var updatedAt: Double? = nil
  var order: Double? = nil
  /// phone only: an eSIM (no physical card). Written only when true; the key is omitted otherwise.
  var esim: Bool? = nil
  /// login only: "wechat" | "apple"
  var provider: String? = nil
  /// login only: id of the email / phone identity it is bound to. Omitted when empty; a dangling id counts as none.
  var via: String? = nil
  /// fields from newer clients, written back untouched
  var extra: [String: JSONValue] = [:]

  static let knownKeys: Set<String> = ["id", "type", "value", "label", "color", "notes", "updatedAt", "order", "esim", "provider", "via"]

  init(id: String = newID(), type: String, value: String, label: String = "", color: String, notes: String = "", esim: Bool = false, provider: String? = nil, via: String? = nil) {
    self.id = id; self.type = type; self.value = value; self.label = label; self.color = color; self.notes = notes
    self.esim = esim ? true : nil
    self.provider = (provider?.isEmpty ?? true) ? nil : provider
    self.via = (via?.isEmpty ?? true) ? nil : via
  }
  init(from d: Decoder) throws {
    let c = try d.container(keyedBy: AnyKey.self)
    id = try c.decode(String.self, forKey: AnyKey("id"))
    type = (try? c.decode(String.self, forKey: AnyKey("type"))) ?? "email"
    value = (try? c.decode(String.self, forKey: AnyKey("value"))) ?? ""
    label = (try? c.decode(String.self, forKey: AnyKey("label"))) ?? ""
    color = (try? c.decode(String.self, forKey: AnyKey("color"))) ?? "#0a84ff"
    notes = (try? c.decode(String.self, forKey: AnyKey("notes"))) ?? ""
    updatedAt = try? c.decode(Double.self, forKey: AnyKey("updatedAt"))
    order = try? c.decode(Double.self, forKey: AnyKey("order"))
    esim = (try? c.decode(Bool.self, forKey: AnyKey("esim"))) == true ? true : nil
    let p = try? c.decode(String.self, forKey: AnyKey("provider"))
    provider = (p?.isEmpty ?? true) ? nil : p
    let v = try? c.decode(String.self, forKey: AnyKey("via"))
    via = (v?.isEmpty ?? true) ? nil : v
    extra = unknownFields(d, known: Identity.knownKeys)
  }
  func encode(to e: Encoder) throws {
    var c = e.container(keyedBy: AnyKey.self)
    for (k, v) in extra where !Identity.knownKeys.contains(k) { try c.encode(v, forKey: AnyKey(k)) }
    try c.encode(id, forKey: AnyKey("id"))
    try c.encode(type, forKey: AnyKey("type"))
    try c.encode(value, forKey: AnyKey("value"))
    try c.encode(label, forKey: AnyKey("label"))
    try c.encode(color, forKey: AnyKey("color"))
    try c.encode(notes, forKey: AnyKey("notes"))
    try c.encodeIfPresent(updatedAt, forKey: AnyKey("updatedAt"))
    try c.encodeIfPresent(order, forKey: AnyKey("order"))
    if esim == true { try c.encode(true, forKey: AnyKey("esim")) }
    if let provider, !provider.isEmpty { try c.encode(provider, forKey: AnyKey("provider")) }
    if let via, !via.isEmpty { try c.encode(via, forKey: AnyKey("via")) }
  }
  var isPhone: Bool { type == "phone" }
  var isESim: Bool { isPhone && esim == true }
  var isLogin: Bool { type == "login" }
  var isApple: Bool { isLogin && provider == "apple" }
  var isQQ: Bool { isLogin && provider == "qq" }
  var isFacebook: Bool { isLogin && provider == "facebook" }
  /// 3.0: 支付宝, whose account is a phone number or an email
  var isAlipay: Bool { isLogin && provider == "alipay" }
  /// "wechat" | "qq" | "facebook" | "alipay" | "apple" for a login card (anything unknown reads as 微信)
  var loginProvider: String { isApple ? "apple" : isQQ ? "qq" : isFacebook ? "facebook" : isAlipay ? "alipay" : "wechat" }
  /// 微信 / QQ / Facebook / Apple 账户 (login cards), 手机号, 邮箱
  var kindName: String { isLogin ? loginName(loginProvider) : isPhone ? "手机号" : "邮箱" }
}

let KINDS = ["email", "phone", "login"]
func loginDefaultColor(_ provider: String) -> String { provider == "apple" ? "#1d1d1f" : provider == "qq" ? "#12b7f5" : provider == "facebook" ? "#1877f2" : provider == "alipay" ? "#1677ff" : "#07c160" }
/// the login cards you can make, in picker order
let LOGIN_PROVIDERS = ["wechat", "qq", "facebook", "apple", "alipay"]
/// a login provider in words ("apple": pre-2.4 data only)
func loginName(_ provider: String) -> String { provider == "apple" ? "Apple 账户" : provider == "qq" ? "QQ" : provider == "facebook" ? "Facebook" : provider == "alipay" ? "支付宝" : "微信" }
/// the login cards' group name: 微信 / QQ, or 社交账号 once there is a Facebook card
func loginGroupName(_ d: AtlasData) -> String { d.identities.contains(where: { $0.isFacebook || $0.isAlipay }) ? "社交账号" : "微信 / QQ" }
/// a Facebook value that is a phone number or numeric ID (digits, spaces, + - ( ))
func digitsy(_ v: String) -> Bool {
  let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
  return !t.isEmpty && t.contains(where: { $0.isASCII && $0.isNumber }) && t.allSatisfy { ($0.isASCII && $0.isNumber) || " +-()".contains($0) }
}

// MARK: identity keys — two identities that are the same thing share a key (关系图 nodes, mirrors app.js / Model.kt)

func normEmail(_ v: String) -> String { v.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
func normPhone(_ v: String) -> String {
  var d = v.filter { $0.isASCII && $0.isNumber }
  if d.hasPrefix("0086") { d.removeFirst(4) } else if d.hasPrefix("86") && d.count == 13 { d.removeFirst(2) }
  return d
}
/// The key two identities share when they are the same thing; nil = never merged.
func idKey(type: String, provider: String?, value: String) -> String? {
  let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
  if v.isEmpty { return nil }
  switch type {
  case "email": return "e:" + normEmail(v)
  case "phone": return normPhone(v).isEmpty ? nil : "p:" + normPhone(v)
  case "login":
    switch provider {
    case "apple": return nil
    case "qq": return "q:" + (v.contains("@") ? normEmail(v) : v.filter { $0.isASCII && $0.isNumber })
    case "alipay": return "z:" + (v.contains("@") ? normEmail(v) : normPhone(v))
    case "facebook": return "f:" + (v.contains("@") ? normEmail(v) : digitsy(v) ? normPhone(v) : v.lowercased())
    default: return "w:" + v.lowercased()
    }
  default: return nil
  }
}
func idKey(_ i: Identity) -> String? { idKey(type: i.type, provider: i.provider, value: i.value) }

/// A 微信 / QQ card's binding without the full number: 尾号 1234, or ab•••@qq.com
func bindTag(_ v: Identity) -> String {
  if v.type == "phone" {
    let d = v.value.filter { $0.isASCII && $0.isNumber }
    return d.count >= 4 ? "尾号 " + String(d.suffix(4)) : ""
  }
  let parts = v.value.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
  return String(parts[0].prefix(2)) + "•••" + (parts.count > 1 ? "@" + parts[1] : "")
}
/// 关系图 / picker tag of every binding: the first one, then "+1" for each more
func bindTags(_ binds: [Identity]) -> String {
  let first = binds.first.map { bindTag($0) } ?? ""
  if first.isEmpty { return "" }
  return binds.count > 1 ? first + " +" + String(binds.count - 1) : first
}
/// 微信号: at least one character. QQ: a 5–12 digit number or an email. Apple ID: an email, or a phone number (≥5 digits).
func loginValueValid(provider: String, value: String) -> Bool {
  let v = value.trimmingCharacters(in: .whitespaces)
  if v.isEmpty { return false }
  if provider == "qq" {
    let d = v.filter { $0 != " " }
    return (d.count >= 5 && d.count <= 12 && d.allSatisfy(\.isNumber)) || v.range(of: "^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", options: .regularExpression) != nil
  }
  if provider == "facebook" { return !v.contains("@") || v.range(of: "^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", options: .regularExpression) != nil }
  if provider == "alipay" {
    if v.contains("@") { return v.range(of: "^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", options: .regularExpression) != nil }
    return digitsy(v) && v.filter(\.isNumber).count >= 5
  }
  if provider != "apple" { return true }
  if v.range(of: "^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", options: .regularExpression) != nil { return true }
  return v.allSatisfy { $0.isNumber || " +-()".contains($0) } && v.filter(\.isNumber).count >= 5
}

struct Account: Codable, Identifiable, Hashable {
  var id: String
  var name: String
  var domain: String = ""
  var category: String = "其他"
  var identityIds: [String] = []
  var notes: String = ""
  var handle: String? = nil
  var createdAt: Double = nowMS()
  var updatedAt: Double? = nil
  /// custom / App Store icon: a data:image/png|jpeg;base64 URL (square, ≤128 px). nil = preset/favicon.
  var icon: String? = nil
  /// fields from newer clients, written back untouched
  var extra: [String: JSONValue] = [:]

  init(id: String = newID(), name: String, domain: String, category: String, identityIds: [String], notes: String = "", handle: String? = nil, createdAt: Double = nowMS(), icon: String? = nil) {
    self.id = id; self.name = name; self.domain = domain; self.category = category; self.identityIds = identityIds; self.notes = notes; self.handle = handle; self.createdAt = createdAt
    self.icon = (icon?.isEmpty ?? true) ? nil : icon
  }
  init(from d: Decoder) throws {
    let c = try d.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = (try? c.decode(String.self, forKey: .name)) ?? "?"
    domain = (try? c.decode(String.self, forKey: .domain)) ?? ""
    category = (try? c.decode(String.self, forKey: .category)) ?? "其他"
    identityIds = (try? c.decode([String].self, forKey: .identityIds)) ?? []
    notes = (try? c.decode(String.self, forKey: .notes)) ?? ""
    let h = try? c.decode(String.self, forKey: .handle)
    handle = (h?.isEmpty ?? true) ? nil : h
    createdAt = (try? c.decode(Double.self, forKey: .createdAt)) ?? nowMS()
    updatedAt = try? c.decode(Double.self, forKey: .updatedAt)
    let ic = try? c.decode(String.self, forKey: .icon)
    icon = (ic?.isEmpty ?? true) ? nil : ic
    extra = unknownFields(d, known: Set(CodingKeys.allCases.map(\.rawValue)))
  }
  enum CodingKeys: String, CodingKey, CaseIterable { case id, name, domain, category, identityIds, notes, handle, createdAt, updatedAt, icon }
  // written by hand so an empty icon is never written (old clients just see the key missing)
  func encode(to e: Encoder) throws {
    if !extra.isEmpty {
      let known = Set(CodingKeys.allCases.map(\.rawValue))
      var x = e.container(keyedBy: AnyKey.self)
      for (k, v) in extra where !known.contains(k) { try x.encode(v, forKey: AnyKey(k)) }
    }
    var c = e.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encode(name, forKey: .name)
    try c.encode(domain, forKey: .domain)
    try c.encode(category, forKey: .category)
    try c.encode(identityIds, forKey: .identityIds)
    try c.encode(notes, forKey: .notes)
    try c.encodeIfPresent(handle, forKey: .handle)
    try c.encode(createdAt, forKey: .createdAt)
    try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
    if let icon, !icon.isEmpty { try c.encode(icon, forKey: .icon) }
  }
}

struct AtlasData: Codable {
  var identities: [Identity] = []
  var accounts: [Account] = []
  var deleted: [String: Double] = [:]
  var demo: Bool? = nil
  /// the user's categories in order; nil = DEFAULT_CATS. One value with one stamp: sync takes the side
  /// whose list changed last. Older clients drop both keys (their list is just the defaults).
  var categories: [String]? = nil
  var categoriesAt: Double? = nil
  /// 3.0 头像与昵称: the nickname and the built-in avatar ("e:<codepoint>", nil = first letter of the name), synced
  /// like the category list (one value, one stamp, the side that changed it last wins). Omitted when empty;
  /// profileAt alone means it was cleared. A photo never goes in here: it stays on its device (Avatar.swift).
  var profile: MeProfile? = nil
  var profileAt: Double? = nil
  init(identities: [Identity] = [], accounts: [Account] = [], deleted: [String: Double] = [:], demo: Bool? = nil, categories: [String]? = nil) {
    self.identities = identities; self.accounts = accounts; self.deleted = deleted; self.demo = demo; self.categories = categories
  }
  init(from d: Decoder) throws {
    let c = try d.container(keyedBy: CodingKeys.self)
    // element by element: one damaged entry is skipped instead of emptying the whole list
    identities = (try? c.decode(Lossy<Identity>.self, forKey: .identities))?.items ?? []
    accounts = (try? c.decode(Lossy<Account>.self, forKey: .accounts))?.items ?? []
    // the same id twice (an old import / sync merge) makes SwiftUI lists crash; keep the first
    var si = Set<String>(), sa = Set<String>()
    identities = identities.filter { si.insert($0.id).inserted }
    accounts = accounts.filter { sa.insert($0.id).inserted }
    deleted = (try? c.decode([String: Double].self, forKey: .deleted)) ?? [:]
    demo = try? c.decode(Bool.self, forKey: .demo)
    categories = try? c.decode([String].self, forKey: .categories)
    categoriesAt = try? c.decode(Double.self, forKey: .categoriesAt)
    profile = (try? c.decode(MeProfile.self, forKey: .profile))?.normalized
    profileAt = try? c.decode(Double.self, forKey: .profileAt)
  }
}

/// the synced part of 头像与昵称 (see AtlasData.profile)
struct MeProfile: Codable, Equatable {
  var name: String? = nil
  var avatar: String? = nil
  static let nameMax = 16
  var nameText: String { (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
  /// only a built-in emoji is synced; anything else reads as "" (the first letter)
  var avatarID: String { if let a = avatar, a.hasPrefix("e:"), a.count > 2 { return a } else { return "" } }
  /// what goes in the file: nil when there is nothing to say
  var normalized: MeProfile? {
    let n = String(nameText.prefix(MeProfile.nameMax)), a = avatarID
    if n.isEmpty && a.isEmpty { return nil }
    return MeProfile(name: n.isEmpty ? nil : n, avatar: a.isEmpty ? nil : a)
  }
}

/// decodes an array, dropping only the elements that fail
struct Lossy<T: Decodable>: Decodable {
  var items: [T] = []
  init(from d: Decoder) throws {
    var c = try d.unkeyedContainer()
    while !c.isAtEnd {
      if let x = try? c.decode(T.self) { items.append(x) } else if (try? c.decode(JSONValue.self)) == nil { break }
    }
  }
}

func newID() -> String {
  let a = "abcdefghijklmnopqrstuvwxyz0123456789"
  let r = String((0..<8).map { _ in a.randomElement()! })
  let t = String(Int(Date().timeIntervalSince1970 * 1000), radix: 36)
  return r + String(t.suffix(4))
}
func nowMS() -> Double { (Date().timeIntervalSince1970 * 1000).rounded() }

/// categories are the user's own: the ordered list lives in the synced data (AtlasData.categories, nil = these).
/// 其他 is always there and always last; it can't be renamed or deleted.
let DEFAULT_CATS = ["社交", "购物", "支付金融", "开发", "AI", "娱乐", "游戏", "出行", "生活", "工具", "加密", "其他"]
let CATS = DEFAULT_CATS   // kept as an alias for the fixed default list
let OTHER_CAT = "其他"
let CAT_MAX = 8
let CAT_RESERVED: Set<String> = ["全部", "常用", "我添加的"]

/// in order: the saved list (or the defaults), then any category an account still uses that isn't in it
/// (renamed on another device, an older client), so nothing disappears; 其他 always last
func catList(_ d: AtlasData) -> [String] {
  var out: [String] = []
  let base = (d.categories?.isEmpty ?? true) ? DEFAULT_CATS : d.categories!
  for c in base where !c.trimmingCharacters(in: .whitespaces).isEmpty && c != OTHER_CAT && !out.contains(c) { out.append(c) }
  var extra = Set<String>()
  for a in d.accounts where !a.category.isEmpty && a.category != OTHER_CAT && !out.contains(a.category) { extra.insert(a.category) }
  return out + extra.sorted { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) } + [OTHER_CAT]
}
/// a preset/sample category that isn't in the list (deleted or renamed) becomes 其他
func catOrIn(_ c: String, _ d: AtlasData) -> String { catList(d).contains(c) ? c : OTHER_CAT }
/// why a (trimmed) name can't be a category, nil when it can
func catProblem(_ name: String, in list: [String], except: String? = nil) -> String? {
  if name.isEmpty { return "分类名不能为空" }
  if name.count > CAT_MAX { return "分类名最多 \(CAT_MAX) 个字" }
  if CAT_RESERVED.contains(name) { return "这个名字不能用" }
  if list.contains(where: { $0 != except && $0.lowercased() == name.lowercased() }) { return "已经有这个分类了" }
  return nil
}

struct Preset: Hashable { let name: String; let domain: String; let category: String; let color: String; var icon: String? = nil; var aliases: String = "" }

/// search match: name or domain contains the (lowercased) query, or one of the aliases starts with it
func siteHit(_ p: Preset, _ q: String) -> Bool {
  p.name.lowercased().contains(q) || p.domain.contains(q) || (!p.aliases.isEmpty && (" " + p.aliases).contains(" " + q))
}

// MARK: - helpers

func cleanDomain(_ d: String) -> String {
  var s = d.trimmingCharacters(in: .whitespaces).lowercased()
  for p in ["https://", "http://"] where s.hasPrefix(p) { s.removeFirst(p.count) }
  if s.hasPrefix("www.") { s.removeFirst(4) }
  return String(s.split(whereSeparator: { "/?#".contains($0) }).first ?? "")
}

func presetFor(name: String, domain: String) -> Preset? { presetMatch(name: name, domain: domain, byName: true) }

/// The built-in app an account is. Exact domain first, then (byName) the name, then a parent domain,
/// the longest one, and only when the names agree too: 王者荣耀 on pvp.qq.com is not QQ, and
/// 企业微信 on work.weixin.qq.com is not 微信.
func presetMatch(name: String, domain: String, byName: Bool) -> Preset? {
  let d = cleanDomain(domain)
  func norm(_ s: String) -> String { s.lowercased().filter { !$0.isWhitespace } }
  let n = norm(name)
  if !d.isEmpty, let p = Presets.all.first(where: { $0.domain == d }) { return p }
  if byName, !n.isEmpty, let p = Presets.all.first(where: { norm($0.name) == n }) { return p }
  guard !d.isEmpty, !n.isEmpty else { return nil }
  return Presets.all.filter { d.hasSuffix("." + $0.domain) && n.contains(norm($0.name)) }.max { $0.domain.count < $1.domain.count }
}

/// ITU country calling codes of two digits (1 and 7 are the one-digit ones; every other code has three digits)
private let twoDigitCC: Set<String> = ["20","27","30","31","32","33","34","36","39","40","41","43","44","45","46","47","48","49","51","52","53","54","55","56","57","58","60","61","62","63","64","65","66","81","82","84","86","90","91","92","93","94","95","98"]
/// the calling code at the start of the digits after "+" / "00"
func callingCode(_ d: String) -> String {
  guard let f = d.first else { return "" }
  if f == "1" || f == "7" { return String(f) }
  return twoDigitCC.contains(String(d.prefix(2))) ? String(d.prefix(2)) : String(d.prefix(3))
}

/// Mainland China carrier from the number prefix. A number written with "+" / "00" and a code other than 86 is
/// never looked up in the mainland table ("+1 310 555 1234" is "+1", not 中国联通).
func carrier(_ v: String) -> String {
  let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
  var d = t.filter { $0.isASCII && $0.isNumber }
  if t.hasPrefix("+") || t.hasPrefix("00") {
    if t.hasPrefix("00") { d.removeFirst(min(2, d.count)) }
    let cc = callingCode(d)
    if cc.isEmpty { return "" }
    if cc != "86" { return "+" + cc }
    d.removeFirst(2)
  } else if d.hasPrefix("86") && d.count == 13 { d.removeFirst(2) }
  guard d.count == 11, d.hasPrefix("1") else { return "" }
  let p3 = String(d.prefix(3)), p4 = String(d.prefix(4))
  let mobile: Set<String> = ["134","135","136","137","138","139","147","148","150","151","152","157","158","159","172","178","182","183","184","187","188","195","197","198"]
  let unicom: Set<String> = ["130","131","132","145","146","155","156","166","167","171","175","176","185","186","196"]
  let telecom: Set<String> = ["133","149","153","173","174","177","180","181","189","190","191","193","199"]
  if p4 == "1349" { return "中国电信" }
  if mobile.contains(p3) { return "中国移动" }
  if unicom.contains(p3) { return "中国联通" }
  if telecom.contains(p3) { return "中国电信" }
  if p3 == "192" { return "中国广电" }
  return ""
}

// MARK: - store

struct Toast: Identifiable, Equatable {
  let id = UUID()
  var text: String
  var action: String? = nil
  static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

enum Route: Identifiable, Equatable {
  case identity(String), account(String), newIdentity(String), editIdentity(String), editAccount(String), picker(String?), settings
  var id: String {
    switch self {
    case .identity(let s): return "i" + s
    case .account(let s): return "a" + s
    case .newIdentity(let s): return "n" + s
    case .editIdentity(let s): return "ei" + s
    case .editAccount(let s): return "ea" + s
    case .picker(let s): return "p" + (s ?? "")
    case .settings: return "s"
    }
  }
}

/// Everything views read that is derived from `data`, built once per change instead of on every
/// body evaluation (sorting with localizedStandardCompare in every card/row was the main cost).
struct AtlasIndex {
  var byIdentity: [String: [Account]] = [:]     // sorted by name
  var identityByID: [String: Identity] = [:]
  var accountByID: [String: Account] = [:]
  var byName: [Account] = []
  var recent: [Account] = []                     // newest 5
  var emails: [Identity] = []
  var phones: [Identity] = []
  var logins: [Identity] = []                    // 微信 / Apple
  var boundLogins: [String: [Identity]] = [:]    // email/phone id -> login cards bound to it
  var categoryCount: [String: Int] = [:]
  var categories: [String] = []                  // the ones with apps, in the user's order
  var allCategories: [String] = DEFAULT_CATS   // every category, in the user's order (其他 last)
  var byCategory: [String: [Account]] = [:]      // sorted by name
  init() {}
  init(_ d: AtlasData) {
    byName = d.accounts.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    for i in d.identities {
      identityByID[i.id] = i
      if i.type == "email" { emails.append(i) } else if i.type == "phone" { phones.append(i) } else if i.type == "login" { logins.append(i) }
    }
    for l in logins {
      if let v = l.via, let t = identityByID[v], t.type == "email" || t.type == "phone" { boundLogins[v, default: []].append(l) }
    }
    for a in byName {
      accountByID[a.id] = a
      for id in a.identityIds { byIdentity[id, default: []].append(a) }
      let c = catOrIn(a.category, d)
      categoryCount[c, default: 0] += 1
      byCategory[c, default: []].append(a)
    }
    recent = Array(d.accounts.sorted { $0.createdAt > $1.createdAt }.prefix(5))
    let all = catList(d)
    allCategories = all
    categories = all.filter { categoryCount[$0] != nil }
  }
}

@MainActor
@Observable
final class Store {
  // Observation tracks each property separately, so swiping the card deck (activeID) or showing a
  // toast no longer invalidates every view of every tab the way one ObservableObject did.
  var data = AtlasData() { didSet { index = AtlasIndex(data) } }
  private(set) var index = AtlasIndex()
  var privacy: Bool = UserDefaults.standard.bool(forKey: "atlas.privacy") { didSet { UserDefaults.standard.set(privacy, forKey: "atlas.privacy") } }
  var kind: String = Store.savedKind() { didSet { UserDefaults.standard.set(kind, forKey: "atlas.kind") } }
  var theme: String = UserDefaults.standard.string(forKey: "atlas.theme") ?? "light" { didSet { UserDefaults.standard.set(theme, forKey: "atlas.theme") } }
  /// Caption shown for an app on the home grid / graph: "name" or "handle" (default).
  var labelMode: String = UserDefaults.standard.string(forKey: "atlas.labelMode") ?? "handle" { didSet { UserDefaults.standard.set(labelMode, forKey: "atlas.labelMode") } }
  var activeID: String? = nil
  var route: Route? = nil
  var toast: Toast? = nil
  var demoFocus: String? = nil
  @ObservationIgnored var toastAction: (() -> Void)? = nil
  @ObservationIgnored var onSaved: (() -> Void)? = nil

  @ObservationIgnored private var seenI: [String: Identity] = [:]
  @ObservationIgnored private var seenA: [String: Account] = [:]
  @ObservationIgnored private var seenCats: [String]? = nil
  @ObservationIgnored private var catRenames: [String: String] = [:]
  @ObservationIgnored private var undoSnap: AtlasData? = nil
  private let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("atlas.json")
  private let io = DispatchQueue(label: "atlas.persist", qos: .utility)

  init() {
    // Data protection: keep the last copy that opened fine (atlas.prev.json) so an update can never
    // be the only copy; if the live file can't be read, set it aside and fall back to the last good copy.
    let raw = try? Data(contentsOf: url)
    if let d = raw, let s = try? JSONDecoder().decode(AtlasData.self, from: d) {
      data = s
      if !s.identities.isEmpty || !s.accounts.isEmpty { try? d.write(to: url.deletingLastPathComponent().appendingPathComponent("atlas.prev.json"), options: .atomic) }
    } else if let d = raw, !d.isEmpty {
      let stamp = Int(Date().timeIntervalSince1970)
      try? d.write(to: url.deletingLastPathComponent().appendingPathComponent("atlas.unreadable-\(stamp).json"), options: .atomic)
      let prev = url.deletingLastPathComponent().appendingPathComponent("atlas.prev.json")
      if let p = try? Data(contentsOf: prev), let s = try? JSONDecoder().decode(AtlasData.self, from: p) { data = s }
      else { data = Store.demo() }
    } else {
      data = Store.demo()
    }
    index = AtlasIndex(data)
    remember()
    activeID = deck.first?.id
    // decode every icon the first screens will show, off the main thread, before they're needed
    IconStore.shared.prefetch(data.accounts)
  }

  static func savedKind() -> String {
    let k = UserDefaults.standard.string(forKey: "atlas.kind") ?? "email"
    return KINDS.contains(k) ? k : "email"
  }
  var deck: [Identity] {
    switch kind {
    case "phone": return index.phones
    case "email": return index.emails
    case "login": return index.logins
    default: return data.identities.filter { $0.type == kind }
    }
  }
  /// the email / phone a login card is bound to; a dangling or wrong-typed id counts as none
  func via(_ i: Identity) -> Identity? {
    guard i.isLogin, let v = i.via, let t = index.identityByID[v], t.type == "email" || t.type == "phone" else { return nil }
    return t
  }
  /// login cards bound to this email / phone
  func boundLogins(_ id: String) -> [Identity] { index.boundLogins[id] ?? [] }
  var active: Identity? { deck.first { $0.id == activeID } ?? (activeID == "add" ? nil : deck.first) }
  func identity(_ id: String) -> Identity? { index.identityByID[id] }
  func account(_ id: String) -> Account? { index.accountByID[id] }
  func accounts(of id: String) -> [Account] { index.byIdentity[id] ?? [] }

  func display(_ i: Identity) -> String {
    guard privacy else { return i.value }
    func mail(_ v: String) -> String {
      let parts = v.split(separator: "@", maxSplits: 1).map(String.init)
      return String((parts.first ?? "").prefix(2)) + "•••" + (parts.count > 1 ? "@" + parts[1] : "")
    }
    func number(_ v: String) -> String {
      let digits = v.filter(\.isNumber)
      return digits.count > 7 ? "••• •••• " + digits.suffix(4) : "••••"
    }
    if i.type == "email" { return mail(i.value) }
    if i.isLogin {
      if i.isApple || i.isQQ || i.isAlipay { return i.value.contains("@") ? mail(i.value) : number(i.value) }
      return String(i.value.prefix(2)) + "•••"
    }
    return number(i.value)
  }
  func handleText(_ h: String) -> String { privacy ? String(h.prefix(1)) + "•••" : h }
  /// Caption for an app tile / graph node, honouring the home display preference + privacy.
  func appLabel(_ a: Account) -> String { labelMode == "name" ? a.name : (a.handle.map { handleText($0) } ?? a.name) }
  // MARK: 3.0 头像与昵称 (Avatar.swift): the nickname and built-in avatar are synced; a photo stays on this device
  var profile: MeProfile { data.profile ?? MeProfile() }
  /// saves the nickname and the built-in avatar ("" = first letter) with a new stamp, so the other devices take it
  func setProfile(name: String, avatar: String) {
    let p = MeProfile(name: name, avatar: avatar).normalized
    guard p != data.profile?.normalized else { return }
    mutate(nil, undo: false) { s in s.profile = p; s.profileAt = nowMS() }
  }
  func title(_ i: Identity) -> String { i.label.isEmpty ? display(i) : i.label }

  // every change goes through here: snapshot for undo, stamp, persist, sync.
  // Works on a copy and assigns once, so observers and the index update exactly once per change.
  func mutate(_ message: String? = nil, undo: Bool = true, _ f: (inout AtlasData) -> Void) {
    if undo { undoSnap = data }   // a silent fix-up must not replace what 撤销 restores
    var d = data
    f(&d)
    d.demo = nil
    stamp(&d)
    data = d
    afterSave()
    if let message { show(message, action: undo ? "撤销" : nil) { [weak self] in self?.undo() } }
  }
  func undo() {
    guard var s = undoSnap else { return }
    // 撤销 never takes back a 头像与昵称 change made since (that has its own stamp)
    s.profile = data.profile; s.profileAt = data.profileAt
    data = s; save()
  }

  private static func plain(_ x: Identity) -> Identity { var y = x; y.updatedAt = nil; return y }
  private static func plain(_ x: Account) -> Account { var y = x; y.updatedAt = nil; return y }
  func remember() {
    seenI = [:]; seenA = [:]
    for x in data.identities { seenI[x.id] = Store.plain(x) }
    for x in data.accounts { seenA[x.id] = Store.plain(x) }
    seenCats = data.categories
  }
  /// stamps changed records (compared field by field, ignoring updatedAt) and tombstones removed ones
  private func stamp(_ d: inout AtlasData) {
    let now = nowMS()
    var live = Set<String>()
    for k in d.identities.indices {
      let x = d.identities[k]; live.insert(x.id)
      if seenI[x.id] != Store.plain(x) || x.updatedAt == nil { d.identities[k].updatedAt = now }
      d.deleted[x.id] = nil
    }
    for k in d.accounts.indices {
      let x = d.accounts[k]; live.insert(x.id)
      if seenA[x.id] != Store.plain(x) || x.updatedAt == nil { d.accounts[k].updatedAt = now }
      d.deleted[x.id] = nil
    }
    for id in seenI.keys where !live.contains(id) { d.deleted[id] = now }
    for id in seenA.keys where !live.contains(id) { d.deleted[id] = now }
    // the category list is one value with one stamp (sync takes the side that changed it last)
    if d.categories != seenCats { d.categoriesAt = now }
  }
  func save() {
    var d = data
    stamp(&d)
    data = d
    afterSave()
  }
  private func afterSave() {
    remember()
    persist()
    onSaved?()
  }
  /// encoding is cheap; the file write happens off the main thread so a tap never waits on disk
  func persist() {
    guard let d = try? JSONEncoder().encode(data) else { return }
    let u = url
    io.async { try? d.write(to: u, options: .atomic) }
  }
  // replace everything (sync merge), without new stamps
  func adopt(_ d: AtlasData) {
    data = d; remember(); persist()
    IconStore.shared.prefetch(d.accounts)
    if active == nil || !deck.contains(where: { $0.id == activeID }) { activeID = deck.first?.id }
  }

  func show(_ text: String, action: String? = nil, _ fn: (() -> Void)? = nil) {
    toastAction = fn
    withAnimation(Motion.smooth) { toast = Toast(text: text, action: action) }
    let t = toast
    DispatchQueue.main.asyncAfter(deadline: .now() + (action == nil ? 2.2 : 4.5)) { [weak self] in
      if self?.toast == t { withAnimation(.easeInOut(duration: 0.3)) { self?.toast = nil } }
    }
  }

  // MARK: 2.5 copying an account value: local only, expires after 60 s
  func copySecret(_ i: Identity) {
    UIPasteboard.general.setItems([[UTType.plainText.identifier: i.value]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
    show("已复制")
  }

  /// copy any sensitive text (e.g. the password field) with the same local-only 60 s expiry
  func copyText(_ value: String, label: String = "密码") {
    guard !value.isEmpty else { return }
    UIPasteboard.general.setItems([[UTType.plainText.identifier: value]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
    show("已复制")
  }

  func setKind(_ k: String, focus: String? = nil) {
    kind = k
    activeID = focus ?? deck.first?.id ?? "add"
  }

  // MARK: - categories (add / rename / delete / reorder). Every change is saved right away.
  /// follow a category through this session's renames, then make sure it still exists
  func catOr(_ c: String) -> String { catOrIn(c, data) }
  func catFollow(_ c: String) -> String {
    var c = c
    for _ in 0..<20 { guard let n = catRenames[c] else { break }; c = n }
    return catOrIn(c, data)
  }
  func addCategory(_ raw: String) -> String? {
    let name = raw.trimmingCharacters(in: .whitespaces), list = index.allCategories
    if let bad = catProblem(name, in: list) { return bad }
    mutate("已添加分类「\(name)」") { s in s.categories = Array(list.dropLast()) + [name, OTHER_CAT] }
    return nil
  }
  func renameCategory(_ from: String, to raw: String) -> String? {
    let name = raw.trimmingCharacters(in: .whitespaces), list = index.allCategories
    guard from != OTHER_CAT, name != from else { return nil }
    if let bad = catProblem(name, in: list, except: from) { return bad }
    catRenames[from] = name; catRenames[name] = nil
    var saved = (UserDefaults.standard.array(forKey: "atlas.custom") as? [[String]]) ?? []
    if saved.contains(where: { $0.count > 2 && $0[2] == from }) {
      saved = saved.map { t in var t = t; if t.count > 2 && t[2] == from { t[2] = name }; return t }
      UserDefaults.standard.set(saved, forKey: "atlas.custom"); customRev &+= 1
    }
    mutate("已改名为「\(name)」") { s in
      s.categories = list.map { $0 == from ? name : $0 }
      for k in s.accounts.indices where s.accounts[k].category == from { s.accounts[k].category = name }
    }
    return nil
  }
  func deleteCategory(_ c: String) {
    guard c != OTHER_CAT else { return }
    let list = index.allCategories
    mutate("已删除分类「\(c)」") { s in
      s.categories = list.filter { $0 != c }
      for k in s.accounts.indices where s.accounts[k].category == c { s.accounts[k].category = OTHER_CAT }
    }
  }
  func deleteAccounts(_ ids: [String], message: String = "已删除") {
    mutate(message) { s in s.accounts.removeAll { ids.contains($0.id) } }
  }
  /// offsets within the list without 其他 (it stays last)
  func moveCategories(_ from: IndexSet, _ to: Int) {
    var l = Array(index.allCategories.dropLast())
    l.move(fromOffsets: from, toOffset: to)
    mutate(nil) { s in s.categories = l + [OTHER_CAT] }
  }

  // apps the user typed in by hand come back in the picker.
  // atlas.custom entries are [name, domain, category, "", icon?] (same shape as the web app);
  // atlas.custom.hidden holds lowercase names the user removed from 我添加的 (local only, not synced).
  var customRev = 0   // UserDefaults isn't observed: bump this so views re-read customApps
  var customApps: [Preset] {
    let _ = customRev
    var out: [Preset] = [], seenN = Set<String>()
    let hidden = Set((UserDefaults.standard.stringArray(forKey: "atlas.custom.hidden") ?? []).map { $0.lowercased() })
    let saved = (UserDefaults.standard.array(forKey: "atlas.custom") as? [[String]]) ?? []
    let all = saved + data.accounts.reversed().map { [$0.name, $0.domain, $0.category, "", $0.icon ?? ""] }
    for t in all where t.count >= 1 {
      let k = t[0].lowercased()
      if k.isEmpty || seenN.contains(k) || hidden.contains(k) || Presets.all.contains(where: { $0.name.lowercased() == k }) { continue }
      seenN.insert(k)
      let ic = t.count > 4 && t[4].hasPrefix("data:image/") ? t[4] : nil
      out.append(Preset(name: t[0], domain: t.count > 1 ? t[1] : "", category: t.count > 2 ? t[2] : "其他", color: "", icon: ic))
    }
    return out
  }
  func rememberApp(_ p: Preset) {
    unhideApps([p.name])
    if Presets.all.contains(where: { $0.name.lowercased() == p.name.lowercased() }) { return }
    var saved = (UserDefaults.standard.array(forKey: "atlas.custom") as? [[String]]) ?? []
    saved.removeAll { $0.first?.lowercased() == p.name.lowercased() }
    var t = [p.name, p.domain, p.category]
    if let ic = p.icon, !ic.isEmpty { t += ["", ic] }
    saved.insert(t, at: 0)
    UserDefaults.standard.set(Array(saved.prefix(80)), forKey: "atlas.custom")
    customRev &+= 1
  }
  /// takes an app out of 我添加的; accounts already recorded for it stay untouched
  func hideApp(_ name: String) {
    let k = name.lowercased()
    var saved = (UserDefaults.standard.array(forKey: "atlas.custom") as? [[String]]) ?? []
    saved.removeAll { $0.first?.lowercased() == k }
    UserDefaults.standard.set(saved, forKey: "atlas.custom")
    var hidden = UserDefaults.standard.stringArray(forKey: "atlas.custom.hidden") ?? []
    if !hidden.contains(k) { hidden.append(k) }
    UserDefaults.standard.set(hidden, forKey: "atlas.custom.hidden")
    customRev &+= 1
  }
  /// adding an app again (by hand or from the App Store) brings it back
  func unhideApps(_ names: [String]) {
    let ks = Set(names.map { $0.lowercased() })
    let hidden = UserDefaults.standard.stringArray(forKey: "atlas.custom.hidden") ?? []
    let kept = hidden.filter { !ks.contains($0) }
    guard kept.count != hidden.count else { return }
    UserDefaults.standard.set(kept, forKey: "atlas.custom.hidden")
    customRev &+= 1
  }

  func backupJSON() -> Data {
    let iso = ISO8601DateFormatter().string(from: Date())
    let ids = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(data.identities))) ?? []
    let accs = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(data.accounts))) ?? []
    var o: [String: Any] = ["app": "atlas", "version": 1, "exportedAt": iso, "identities": ids, "accounts": accs]
    if let c = data.categories { o["categories"] = c }
    return (try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])) ?? Data()
  }
  func importBackup(_ d: Data) -> Bool {
    guard let b = try? JSONDecoder().decode(AtlasData.self, from: d),
          let raw = try? JSONSerialization.jsonObject(with: d) as? [String: Any], raw["identities"] is [Any], raw["accounts"] is [Any] else { return false }
    mutate("已导入 \(b.identities.count) 个身份和 \(b.accounts.count) 个网站") { s in
      s.identities = b.identities; s.accounts = b.accounts
      if let c = b.categories { s.categories = c }   // a backup without a list keeps the categories you have
    }
    setKind(kind)
    return true
  }

  static func demo() -> AtlasData {
    let ids = [
      Identity(type: "email", value: "me@gmail.com", label: "主力邮箱", color: "#0a84ff"),
      Identity(type: "phone", value: "+86 138 0000 1234", label: "主力手机号", color: "#30d158", notes: "移动，已实名"),
      Identity(type: "email", value: "shopping.fun@qq.com", label: "购物小号", color: "#ff375f"),
      Identity(type: "email", value: "dev@outlook.com", label: "开发专用", color: "#bf5af2"),
      Identity(type: "phone", value: "+86 170 0000 5678", label: "副卡", color: "#ff9f0a", esim: true),
    ]
    let g = ids[0].id, p1 = ids[1].id, q = ids[2].id, o = ids[3].id, p2 = ids[4].id
    let wx = Identity(type: "login", value: "atlas_wx2024", label: "", color: loginDefaultColor("wechat"), provider: "wechat", via: p1)
    let ap = Identity(type: "login", value: "me@icloud.com", label: "", color: loginDefaultColor("apple"), provider: "apple", via: g)
    let w = wx.id, a = ap.id
    let day = 86_400_000.0, now = nowMS()
    func mk(_ n: String, _ d: String, _ c: String, _ i: [String], _ ago: Double, _ notes: String = "") -> Account {
      Account(name: n, domain: d, category: c, identityIds: i, notes: notes, createdAt: now - ago * day - Double.random(in: 0..<3e6))
    }
    return AtlasData(identities: ids + [wx, ap], accounts: [
      mk("GitHub", "github.com", "开发", [o, p1], 0, "已开两步验证"), mk("Claude", "claude.ai", "AI", [g], 0),
      mk("Cloudflare", "cloudflare.com", "开发", [o], 1), mk("ChatGPT", "chatgpt.com", "AI", [g], 1),
      mk("小红书", "xiaohongshu.com", "社交", [p2, w], 3), mk("Binance", "binance.com", "加密", [o, p1], 3, "已完成 KYC"),
      mk("淘宝", "taobao.com", "购物", [q, p1], 9), mk("京东", "jd.com", "购物", [q, p2], 12),
      mk("微信", "weixin.qq.com", "社交", [p1], 30), mk("支付宝", "alipay.com", "支付金融", [p1], 30),
      mk("哔哩哔哩", "bilibili.com", "娱乐", [p2], 40), mk("Steam", "steampowered.com", "游戏", [q], 60, "令牌在主力手机上"),
      mk("Apple ID", "apple.com", "工具", [g, p1], 90), mk("Notion", "notion.so", "工具", [a], 120), mk("网易云音乐", "music.163.com", "娱乐", [p2], 150),
      mk("美团", "meituan.com", "出行", [w], 20), mk("拼多多", "pinduoduo.com", "购物", [w], 25),
    ], demo: true)
  }
}
