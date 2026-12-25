import SwiftUI
import UIKit

/// Selected filter chip: solid accent. The rest are a flat glass tint (no live Liquid Glass, see below).
struct ChipChrome: ViewModifier {
  let on: Bool
  @ViewBuilder func body(content: Content) -> some View {
    // No live glassEffect here: on iOS 26 the unselected chips re-materialised a few hundred ms after
    // every switch back to this tab and flashed as grey / white blobs. A flat tint never does.
    if on { content.background(Color.accentColor, in: Capsule()) }
    else { content.background(.glass, in: Capsule()).overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)) }
  }
}

/// iOS 26: the chips' glass is drawn as one group (one pass, no per-chip re-materialising on appear).
struct ChipGlassGroup<C: View>: View {
  @ViewBuilder let content: C
  var body: some View { content }
}

struct SitesView: View {
  @Environment(Store.self) var store
  @State private var cat = "全部"
  @State private var query = ""
  /// 3.0: how the list is grouped — "cat" 按分类, "id" 按身份, "recent" 最近添加
  @AppStorage("sites.group") private var group = "cat"

  struct Group_: Identifiable { let id: String; let title: String; let tint: String?; let items: [Account] }

  var body: some View {
    NavigationStack {
      // 3.0: one rounded container per group with hairline dividers (system swipe actions kept), instead of a
      // stack of separately tinted cards
      List {
        Section { if store.data.accounts.isEmpty { empty } else { chips } }
          .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
        let gs = groups
        if !store.data.accounts.isEmpty && gs.isEmpty {
          Section {
            VStack(spacing: 8) {
              Image(systemName: "magnifyingglass").font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
              Text(query_.isEmpty ? "这个分类还没有网站" : "没有找到「\(query.trimmingCharacters(in: .whitespaces))」").font(.system(size: 15, weight: .semibold))
            }.frame(maxWidth: .infinity).padding(.vertical, 40)
          }.listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
        ForEach(gs) { g in
          Section {
            ForEach(g.items) { a in
              Button { store.route = .account(a.id) } label: { SiteLine(account: a, meta: group == "recent" ? ago(a.createdAt) : nil) }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                .listRowBackground(Rectangle().fill(.glass))
                .alignmentGuide(.listRowSeparatorLeading) { _ in 50 }
                .contextMenu { rowActions(a) }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                  Button(role: .destructive) { store.deleteAccounts([a.id]) } label: { Label("删除", systemImage: "trash") }
                  Button { store.route = .editAccount(a.id) } label: { Label("编辑", systemImage: "pencil") }.tint(.orange)
                  if a.handle != nil { Button { copyHandle(a) } label: { Label("复制账号名", systemImage: "doc.on.doc") }.tint(.blue) }
                }
            }
          } header: {
            HStack(spacing: 6) {
              if let t = g.tint { Circle().fill(Color(hex: t)).frame(width: 8, height: 8) }
              Text(g.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
              Text("\(g.items.count)").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            }.textCase(nil).padding(.leading, 2)
          }
        }
        Color.clear.frame(height: 20).listRowBackground(Color.clear).listRowSeparator(.hidden)
      }
      .listStyle(.insetGrouped)
      .listSectionSpacing(14)
      .scrollContentBackground(.hidden)
      .environment(\.defaultMinListRowHeight, 0)
      .animation(Motion.smooth, value: cat)
      .animation(Motion.smooth, value: group)
      .scrollIndicators(.hidden)
      .navigationTitle("网站与 App")
      .searchable(text: $query, prompt: "搜索名称、域名、账号名")
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Menu {
            Picker("排列方式", selection: $group.animation(Motion.smooth)) {
              Label("按分类", systemImage: "square.grid.2x2").tag("cat")
              Label("按身份", systemImage: "person.crop.rectangle.stack").tag("id")
              Label("最近添加", systemImage: "clock").tag("recent")
            }
          } label: { Image(systemName: "line.3.horizontal.decrease") }
        }
        TopButtons()
      }
      .background(Glow().ignoresSafeArea())
    }
  }

  func ago(_ ms: Double) -> String {
    let d = Date(timeIntervalSince1970: ms / 1000)
    let n = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: d), to: Calendar.current.startOfDay(for: Date())).day ?? 0
    if n <= 0 { return "今天" }
    if n == 1 { return "昨天" }
    if n < 30 { return "\(n) 天前" }
    return d.formatted(.dateTime.year().month().day())
  }

  /// the accounts the chip and the search leave, then grouped the chosen way
  var groups: [Group_] {
    let q = query_
    switch group {
    case "id", "recent":
      let inCat: [Account] = cat == "全部" || !cats.contains(cat) ? store.data.accounts : (store.index.byCategory[cat] ?? [])
      let base = q.isEmpty ? inCat : inCat.filter { matches($0, q) }
      if group == "recent" {
        let l = base.sorted { $0.createdAt > $1.createdAt }
        return l.isEmpty ? [] : [Group_(id: "recent", title: "最近添加", tint: nil, items: l)]
      }
      let byName: (Account, Account) -> Bool = { Array($0.name.lowercased().utf16).lexicographicallyPrecedes(Array($1.name.lowercased().utf16)) }
      var out: [Group_] = []
      let ids = store.index.emails + store.index.phones + store.index.logins
      for i in ids {
        let l = base.filter { $0.identityIds.contains(i.id) }.sorted(by: byName)
        if !l.isEmpty { out.append(Group_(id: i.id, title: store.title(i), tint: i.color, items: l)) }
      }
      let known = Set(ids.map(\.id))
      let loose = base.filter { !$0.identityIds.contains(where: known.contains) }.sorted(by: byName)
      if !loose.isEmpty { out.append(Group_(id: "_none", title: "没有绑定身份", tint: nil, items: loose)) }
      return out
    default:
      return sections.compactMap { c in
        let l = sectionItems(c)
        return l.isEmpty ? nil : Group_(id: c, title: c, tint: nil, items: l)
      }
    }
  }

  @ViewBuilder func rowActions(_ a: Account) -> some View {
    if a.handle != nil { Button { copyHandle(a) } label: { Label("复制账号名", systemImage: "doc.on.doc") } }
    Button { store.route = .editAccount(a.id) } label: { Label("编辑", systemImage: "pencil") }
    Button(role: .destructive) { store.deleteAccounts([a.id]) } label: { Label("删除", systemImage: "trash") }
  }
  func copyHandle(_ a: Account) {
    guard let h = a.handle else { return }
    UIPasteboard.general.string = h
    store.show("已复制账号名")
  }

  // Sections come straight from the store's prebuilt per-category lists (already name-sorted);
  // only a search query does any filtering, once per keystroke instead of once per category.
  var query_: String { query.trimmingCharacters(in: .whitespaces).lowercased() }
  func matches(_ a: Account, _ q: String) -> Bool {
    a.name.lowercased().contains(q) || a.domain.lowercased().contains(q) || (a.handle ?? "").lowercased().contains(q) || a.notes.lowercased().contains(q)
      || a.identityIds.compactMap { store.identity($0) }.contains { $0.value.lowercased().contains(q) || $0.label.lowercased().contains(q) }
  }
  func sectionItems(_ c: String) -> [Account] {
    let all = store.index.byCategory[c] ?? []
    let q = query_
    return q.isEmpty ? all : all.filter { matches($0, q) }
  }
  var cats: [String] { store.index.categories }
  var sections: [String] { cat == "全部" || !cats.contains(cat) ? cats : [cat] }

  var chips: some View {
    ScrollView(.horizontal) {
      ChipGlassGroup {
      HStack(spacing: 8) {
        ForEach(["全部"] + cats, id: \.self) { c in
          let n = c == "全部" ? store.data.accounts.count : (store.index.categoryCount[c] ?? 0)
          Button { withAnimation(Motion.snappy) { cat = c } } label: {
            HStack(spacing: 4) { Text(c); Text("\(n)").foregroundStyle(cat == c ? Color.white.opacity(0.75) : Color.secondary) }
              .font(.system(size: 14, weight: .semibold))
              .padding(.horizontal, 13).frame(height: 32)
              .foregroundStyle(cat == c ? Color.white : Color.primary)
              .modifier(ChipChrome(on: cat == c))
          }.buttonStyle(PressStyle(scale: 0.94))
        }
      }.padding(.horizontal, 16)
      }
    }
    .scrollIndicators(.hidden)
    .sensoryFeedback(.selection, trigger: cat)
  }

  var empty: some View {
    let noIds = store.data.identities.isEmpty
    return VStack(spacing: 12) {
      Image(systemName: "square.grid.2x2").font(.system(size: 44, weight: .light)).foregroundStyle(.secondary)
      Text("还没有网站").font(.system(size: 20, weight: .bold))
      Text(noIds ? "先添加一个邮箱或手机号，再记下用它注册的网站与 App。" : "记下一个网站或 App，选上它用的是哪个邮箱、哪个手机号。").font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center)
      if noIds {
        // nothing to pick in the picker yet: the identity comes first
        Button("添加身份") { store.route = .newIdentity(store.kind) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).padding(.top, 6)
        Button("添加网站或 App") { store.route = .picker(nil) }.buttonStyle(.borderless).font(.system(size: 15, weight: .semibold))
      } else {
        Button("添加网站或 App") { store.route = .picker(nil) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).padding(.top, 6)
      }
    }
    .padding(40).frame(maxWidth: .infinity).padding(.top, 60)
  }
}

/// one line inside a group container: icon, name and account name, which identities it uses
struct SiteLine: View {
  @Environment(Store.self) var store
  let account: Account
  var meta: String? = nil
  var body: some View {
    let a = account
    HStack(spacing: 12) {
      AppIcon(name: a.name, domain: a.domain, icon: a.icon, size: 36)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(a.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
          if let h = a.handle { Text(store.handleText(h)).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1) }
        }
        IdentityCaps(ids: a.identityIds)
      }
      Spacer(minLength: 4)
      if let meta { Text(meta).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary) }
      Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
    }
    .padding(.vertical, 10)
    .contentShape(Rectangle())
  }
}

private extension View {
  /// a List row that looks like part of a plain stack: no separator, no background, the old 16 pt margins
  func plainRow(_ insets: EdgeInsets = EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)) -> some View {
    listRowInsets(insets).listRowSeparator(.hidden).listRowBackground(Color.clear)
  }
}
