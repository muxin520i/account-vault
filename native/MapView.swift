import SwiftUI
import UIKit

// identities on the left, apps on the right, joined by threads in the identity's colour
struct MapView: View {
  @Environment(Store.self) var store
  /// the one focused node: an identity node id, or an App as "a:<id>"
  @State private var focus: String? = nil
  @Environment(\.selectedTab) private var tab
  @State private var drawn = false   // threads drawn in, nodes settled
  @State private var visible = false
  /// the map's width, measured off the scroll view (not inside the animated content)
  @State private var mapWidth: CGFloat = UIScreen.main.bounds.width
  /// 只看它: a double tap on a card shows only that card and its Apps (the focus), from the top
  @State private var zoom = false
  /// the last tap on a card, so a second tap on it within `dbl` upgrades to `zoom` (the first one has already acted)
  @State private var lastTap: (id: String, at: CFTimeInterval)? = nil
  /// in `zoom`, a single tap on the card opens it a moment later, unless a second tap (back out) cancels it
  @State private var pendingOpen: DispatchWorkItem? = nil
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let dbl: CFTimeInterval = 0.32
  /// node moves: a spring, or nothing at all with 减弱动态效果
  var move: Animation? { reduceMotion ? Motion.calm : Motion.mapMove }

  let cardH: CGFloat = 64, cardGap: CGFloat = 12, appH: CGFloat = 46, appGap: CGFloat = 8, groupGap: CGFloat = 30

  /// Every visit replays the build-up. The reset happens while the tab is hidden (when leaving),
  /// so entering only flips `drawn` on — one state change, no reset frame on screen.
  func play() {
    DispatchQueue.main.async { drawn = true }
  }
  func hide() {
    var tr = Transaction(); tr.disablesAnimations = true
    withTransaction(tr) { drawn = false; focus = nil; zoom = false }
    pendingOpen?.cancel(); lastTap = nil
  }

  var body: some View {
    NavigationStack {
      // the width is measured once, outside the scroll content (mapWidth): a GeometryReader inside the map's frame
      // re-ran the whole map body on every frame its height animated (a pick changes the column's height)
      ScrollViewReader { proxy in
        ScrollView {
          Color.clear.frame(height: 0).id("mapTop")
          if store.data.identities.isEmpty {
            Text("添加邮箱或手机号后，这里会画出它们和网站之间的关系。").foregroundStyle(.secondary).padding(40)
          } else {
            let layout = MapLayout(store.index, cardH: cardH, cardGap: cardGap, appH: appH, appGap: appGap, groupGap: groupGap)
            let place = layout.place(layout.resolve(focus), zoom: zoom)
            content(layout, place, width: mapWidth)
              // a pick (or 只看它) animates every card, App, group label and thread from here, by value: the moves
              // no longer depend on the tap's withAnimation reaching the nodes (it didn't on iOS — the cards jumped
              // in one frame while only the threads glided)
              .animation(move, value: "\(focus ?? "")|\(zoom)")
              .frame(width: mapWidth, height: place.height, alignment: .topLeading)
              .padding(.top, 10).padding(.bottom, 40)
          }
        }
        .scrollIndicators(.hidden)
        .background(GeometryReader { g in
          Color.clear
            .onAppear { if g.size.width > 0 { mapWidth = g.size.width } }
            .onChange(of: g.size.width) { _, w in if w > 0 { mapWidth = w } }
        })
        // the zoomed view starts at the top of the map: bring it into view when the page is scrolled past it
        .onChange(of: zoom) { _, z in if z { withAnimation(move) { proxy.scrollTo("mapTop", anchor: .top) } } }
        // a picked card (one tap or 只看它) floats to the top of the map with its Apps and 详情, a picked App with
        // its cards: bring the top into view
        .onChange(of: focus) { _, f in
          if f != nil { withAnimation(move) { proxy.scrollTo("mapTop", anchor: .top) } }
        }
      }
      .navigationTitle("关系图")
      .toolbar { TopButtons() }
      .background(Glow().ignoresSafeArea())
      .sensoryFeedback(.selection, trigger: focus)
      .sensoryFeedback(.impact(weight: .light), trigger: zoom)
    }
    // a delete (from this map's detail sheet or anywhere else): drop a focus whose node is gone
    .onChange(of: store.data.identities.map(\.id)) { _, _ in dropGone() }
    .onChange(of: store.data.accounts.map(\.id)) { _, _ in dropGone() }
    .onAppear { visible = tab == 2; if tab == 2 && !drawn { play() } }
    .onChange(of: store.demoFocus) { _, f in
      withAnimation(move) { focus = f == "none" ? nil : f; zoom = false }
    }
    .onChange(of: tab) { _, t in
      visible = t == 2
      if t == 2 { if !drawn { play() } }
      else {
        // reset only after the outgoing cross-fade has finished, so the map never empties on screen
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if !visible && (drawn || focus != nil) { hide() } }
      }
    }
  }

  func dropGone() {
    let f = MapLayout(store.index, cardH: cardH, cardGap: cardGap, appH: appH, appGap: appGap, groupGap: groupGap).resolve(focus)
    if f != focus { focus = f }
    if zoom && (f == nil || f!.hasPrefix("a:")) { zoom = false }
  }

  /// a card tap: one tap acts at once (pick it, or put it back); a second tap on the same card within `dbl`
  /// upgrades to 只看它. In that view a double tap goes back and a single tap opens the card.
  func tapCard(_ id: String, current cur: String?) {
    let now = CACurrentMediaTime()
    let twice = lastTap.map { $0.id == id && now - $0.at < dbl } ?? false
    lastTap = twice ? nil : (id: id, at: now)
    pendingOpen?.cancel(); pendingOpen = nil
    if zoom {
      if twice { withAnimation(move) { zoom = false } }
      else {
        let w = DispatchWorkItem { if zoom && focus == id { store.route = .identity(id) } }
        pendingOpen = w
        DispatchQueue.main.asyncAfter(deadline: .now() + dbl, execute: w)
      }
      return
    }
    withAnimation(move) {
      if twice { focus = id; zoom = true } else { focus = cur == id ? nil : id }
    }
  }
  /// 详情 at the top: the picked / focused card's details at once (no wait for a second tap)
  func openCard(_ id: String) {
    lastTap = nil; pendingOpen?.cancel(); pendingOpen = nil
    store.route = .identity(id)
  }
  /// empty space: out of 只看它 first, then off the picked card
  func tapBlank() {
    lastTap = nil; pendingOpen?.cancel(); pendingOpen = nil
    withAnimation(move) { if zoom { zoom = false } else { focus = nil } }
  }

  func content(_ m: MapLayout, _ pl: MapPlacement, width: CGFloat) -> some View {
    let L = min(160, width * 0.42), rx = width - 16 - (width * 0.4)
    // the focus as it applies to the map now: never a node that was deleted (that used to leave every node dimmed)
    let cur = m.resolve(focus)
    // an App focus keeps the cards it is threaded to at full opacity; an identity focus keeps its Apps
    let app = cur.flatMap { $0.hasPrefix("a:") ? String($0.dropFirst(2)) : nil }
    var linked = Set(m.apps.map(\.id)), lit = Set<String>()
    if let app {
      linked = [app]
      if let a = m.apps.first(where: { $0.id == app }) {
        lit = Set(m.ids.filter { i in (m.members[i.id] ?? [i.id]).contains(where: { a.identityIds.contains($0) }) }.map(\.id))
      }
    } else if let f = cur {
      let g = Set(m.members[f] ?? [f])
      linked = Set(m.apps.filter { $0.identityIds.contains(where: { g.contains($0) }) }.map(\.id))
    }
    var threads: [ThreadSpec] = []
    for k in m.ids.indices {
      let i = m.ids[k]
      let y0 = pl.idY[k] + cardH / 2
      let g = Set(m.members[i.id] ?? [i.id])
      // only App ↔ identity threads: a 微信 / QQ binding is a tag on its node, not a line
      for j in m.apps.indices where m.apps[j].identityIds.contains(where: { g.contains($0) }) {
        threads.append(ThreadSpec(id: i.id + ">" + m.apps[j].id, owner: i.id, app: m.apps[j].id, color: i.color,
                                  from: CGPoint(x: 16 + L, y: y0), to: CGPoint(x: rx, y: pl.appY[j] + appH / 2),
                                  delay: 0.18 + Double(k) * 0.07 + Double(j) * 0.012))
      }
    }
    return ZStack(alignment: .topLeading) {
      // tapping empty space clears the focus. A layer under the nodes, not a tap gesture on the whole
      // ZStack: that one made every node button wait to see whether the tap was the parent's, so the
      // app tiles on the right sometimes reacted late.
      Color.clear.frame(width: width, height: pl.height).contentShape(Rectangle())
        .onTapGesture { tapBlank() }
      // all threads are CAShapeLayers animated by the render server: the draw-in costs the main
      // thread nothing, so it can't stutter the tab switch it plays during
      MapThreadsLayer(threads: threads, drawn: drawn, focus: cur, zoom: zoom && cur != nil)
        .frame(width: width, height: pl.height)
        .allowsHitTesting(false)

      // group labels above each group's first card (with a card picked: the rest's groups, below it);
      // 只看它 keeps none of them, only the picked card's own name at the top
      if let y = m.labelY[0] { groupLabel("邮箱", group: 0, home: y, pl) }
      if let y = m.labelY[1] { groupLabel("手机号", group: 1, home: y, pl) }
      if let y = m.labelY[2] { groupLabel(loginGroupName(store.data), group: 2, home: y, pl) }
      if let g = pl.pinGroup {
        label(g == 0 ? "邮箱" : g == 1 ? "手机号" : loginGroupName(store.data))
          .offset(x: 18, y: 0).allowsHitTesting(false)
          .transition(.opacity)
          .id("pin\(g)")
      }

      // top right: 详情 while a card is picked (one tap or 只看它), and in 只看它 also 关闭, the way back
      let card = cur.flatMap { $0.hasPrefix("a:") ? nil : $0 }
      HStack(spacing: 8) {
        if let card {
          topPill("info.circle", "详情") { openCard(card) }
            .accessibilityLabel("打开这张卡的详情")
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
        if zoom && card != nil {
          topPill("xmark", "关闭") { tapBlank() }
            .accessibilityLabel("返回完整关系图")
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
      }
      .frame(width: width - 16, alignment: .trailing)
      .offset(y: -8)

      ForEach(Array(m.ids.enumerated()), id: \.element.id) { e in
        let k = e.offset, i = e.element
        let gone = pl.hiddenIds.contains(i.id)
        let shown: Double = cur == nil || cur == i.id || lit.contains(i.id) ? 1 : 0.4
        let scale: CGFloat = gone ? 0.96 : cur == i.id ? 1.015 : drawn ? 1 : 0.92
        Button { tapCard(i.id, current: cur) } label: { face(i, members: m.members[i.id] ?? [i.id], width: L).equatable() }
          .buttonStyle(MapPress())
          .opacity(drawn && !gone ? shown : 0)
          .scaleEffect(scale)
          .offset(x: drawn ? 16 : -10, y: pl.idY[k])
          .allowsHitTesting(!gone)
          .accessibilityHidden(gone)
          .animation(Animation.spring(duration: 0.5, bounce: 0).delay(drawn ? Double(k) * 0.05 : 0), value: drawn)
      }
      ForEach(Array(m.apps.enumerated()), id: \.element.id) { e in
        let j = e.offset, a = e.element
        let gone = pl.hiddenApps.contains(a.id)
        let shown: Double = linked.contains(a.id) ? 1 : 0.3
        let ax: CGFloat = drawn ? rx + (gone ? 12 : 0) : rx + 18
        // like a card: the first tap focuses the App, a second tap on the focused one opens it (in 只看它: opens at once)
        Button {
          lastTap = nil; pendingOpen?.cancel(); pendingOpen = nil
          if zoom || cur == "a:" + a.id { store.route = .account(a.id) }
          else { withAnimation(move) { focus = "a:" + a.id } }
        } label: {
          MapAppFace(name: a.name, domain: a.domain, icon: a.icon, text: store.appLabel(a),
                     width: width - 16 - rx, height: appH).equatable()
        }
        .buttonStyle(MapPress())
        .foregroundStyle(.primary)
        .opacity(drawn && !gone ? shown : 0)
        .scaleEffect(cur == "a:" + a.id ? 1.015 : 1)
        .offset(x: ax, y: pl.appY[j])
        .allowsHitTesting(!gone)
        .accessibilityHidden(gone)
        .animation(Animation.spring(duration: 0.5, bounce: 0).delay(drawn ? 0.1 + Double(j) * 0.02 : 0), value: drawn)
      }
    }
  }

  /// the small top-right buttons (详情 / 关闭): one style
  func topPill(_ icon: String, _ text: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Image(systemName: icon).font(.system(size: 11, weight: .bold))
        Text(text).font(.system(size: 13, weight: .semibold))
      }
      .padding(.leading, 9).padding(.trailing, 12).frame(height: 30)
      .background(Color.primary.opacity(0.1), in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(MapPress())
    .foregroundStyle(.secondary)
  }

  func label(_ s: String) -> some View {
    Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
  }
  /// a group's label: above its first card, or (its only card picked, or 只看它) faded out where it was
  func groupLabel(_ s: String, group g: Int, home: CGFloat, _ pl: MapPlacement) -> some View {
    let at = pl.labelY[g]
    return label(s).offset(x: 18, y: at ?? home).opacity(pl.zoom || at == nil ? 0 : 1).allowsHitTesting(false)
  }
  /// a card's face, from plain values: an Equatable view, so a pick (which only moves, dims and scales the cards)
  /// never rebuilds the faces. Rebuilding ~60 faces on every tap held the main thread long enough that SwiftUI's
  /// moves finished before their first frame: the cards jumped while the threads (render server) still glided.
  func face(_ i: Identity, members: [String], width: CGFloat) -> MapCardFace {
    let n = Set(members.flatMap { store.accounts(of: $0).map(\.id) }).count
    return MapCardFace(identity: i, count: n, tag: bindTags(store.boundLogins(i.id)), title: store.title(i),
                       sub: (i.label.isEmpty && !i.isLogin) ? nil : store.display(i), tint: i.color, width: width, height: cardH)
  }
}

/// One card on 关系图 (identity, count, tags, colours): drawn only when one of these changes.
struct MapCardFace: View, Equatable {
  let identity: Identity
  let count: Int
  let tag: String
  let title: String
  let sub: String?
  let tint: String
  let width: CGFloat
  let height: CGFloat
  var body: some View {
    let shape = CardShape(sim: identity.isPhone)
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 5) {
        IdentityGlyph(identity: identity, size: 11)
        Text("\(count)").font(.system(size: 13, weight: .bold, design: .rounded))
        if !tag.isEmpty {
          Text(tag).font(.system(size: 9.5, weight: .semibold)).lineLimit(1)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
      }.opacity(0.85)
      Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
      if let sub { Text(sub).font(.system(size: 11)).lineLimit(1).opacity(0.75) }
    }
    .foregroundStyle(.white)
    .padding(.horizontal, 11)
    .frame(width: width, height: height, alignment: .leading)
    .background(skinGradient(tint), in: shape)
    .bakedShadow(shape, key: "mini\(identity.isPhone)\(tint)", color: Color(hex: tint).opacity(0.4), radius: 10, y: 5)
  }
}

/// One App on 关系图: drawn only when its icon, name or size changes.
struct MapAppFace: View, Equatable {
  let name: String
  let domain: String
  let icon: String?
  let text: String
  let width: CGFloat
  let height: CGFloat
  var body: some View {
    HStack(spacing: 8) {
      AppIcon(name: name, domain: domain, icon: icon, size: 30)
      Text(text).font(.system(size: 13, weight: .medium)).lineLimit(1)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 8).frame(width: width, height: height)
    .background(.glass, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }
}

/// Positions computed once per body from the store's index (the old code re-filtered identities
/// for every node it placed).
struct MapLayout {
  let ids: [Identity]
  /// node id -> the ids it stands for: one node per distinct email / phone, even when duplicates weren't merged
  let members: [String: [String]]
  let apps: [Account]
  let idY: [CGFloat]
  /// each group's label (0 邮箱, 1 手机号, 2 微信 / QQ / logins) as laid out; nil = the group has no card
  let labelY: [CGFloat?]
  let groups: [Int]
  let appY: [CGFloat]
  let height: CGFloat
  let cardH: CGFloat, cardGap: CGFloat, groupGap: CGFloat, appH: CGFloat, appGap: CGFloat
  init(_ x: AtlasIndex, cardH: CGFloat, cardGap: CGFloat, appH: CGFloat, appGap: CGFloat, groupGap: CGFloat) {
    var ids: [Identity] = [], members: [String: [String]] = [:], keyNode: [String: String] = [:]
    for i in x.emails + x.phones + x.logins {
      let k = idKey(i) ?? i.id
      if let n = keyNode[k] { members[n, default: []].append(i.id) } else { keyNode[k] = i.id; members[i.id] = [i.id]; ids.append(i) }
    }
    // apps follow the first identity they belong to, so threads cross as little as possible
    var rank: [String: Int] = [:]
    for k in ids.indices { for id in members[ids[k].id] ?? [] { rank[id] = k } }
    var order: [String: Int] = [:]
    for a in x.byName { order[a.id] = a.identityIds.compactMap { rank[$0] }.min() ?? 999 }
    let apps = x.byName.enumerated().sorted { l, r in
      let a = order[l.element.id] ?? 999, b = order[r.element.id] ?? 999
      return a != b ? a < b : l.offset < r.offset
    }.map(\.element)
    // a gap (with its label) between the email, phone and login groups
    let groups = ids.map { $0.type == "email" ? 0 : $0.type == "phone" ? 1 : 2 }
    let col = MapLayout.column(groups, pinned: [], cardH: cardH, cardGap: cardGap, groupGap: groupGap)
    var ay: [CGFloat] = []
    for j in apps.indices { ay.append(CGFloat(j) * (appH + appGap) + 22) }
    self.ids = ids; self.members = members; self.apps = apps; self.idY = col.y; self.labelY = col.labelY
    self.groups = groups; self.appY = ay
    self.cardH = cardH; self.cardGap = cardGap; self.groupGap = groupGap; self.appH = appH; self.appGap = appGap
    height = max(col.bottom, (ay.last ?? 22) + appH) + 10
  }
  /// The left column with some cards pinned (one tap on a card: that card; one tap on an App: the cards it is
  /// threaded to), or none for the column as laid out. Pinned cards float to the very top, in their own order, with
  /// their group's name above them when they share one group; the others keep their order below, each group under
  /// its own label again (a group whose cards are all pinned has no label below). Same rule as MapModel.left (Android).
  static func column(_ g: [Int], pinned: [Int], cardH: CGFloat, cardGap: CGFloat, groupGap: CGFloat, top: CGFloat = 22)
    -> (y: [CGFloat], labelY: [CGFloat?], pinGroup: Int?, bottom: CGFloat) {
    let pins = g.indices.filter { pinned.contains($0) }
    let n = pins.count
    let order = pins + g.indices.filter { !pins.contains($0) }
    var y = [CGFloat](repeating: 0, count: g.count), label = [CGFloat?](repeating: nil, count: 3)
    var gaps: CGFloat = 0, bottom = top
    for (r, k) in order.enumerated() {
      let inPin = r < n
      let start = r == 0 || r == n || (!inPin && g[k] != g[order[r - 1]])
      if start && r > 0 { gaps += groupGap }
      y[k] = CGFloat(r) * (cardH + cardGap) + gaps + top
      if start && !inPin { label[g[k]] = y[k] - top }
      bottom = y[k] + cardH
    }
    let pinGroup = n > 0 && pins.allSatisfy({ g[$0] == g[pins[0]] }) ? g[pins[0]] : nil
    return (y, label, pinGroup, bottom)
  }
  /// A card picked with one tap: its Apps move together to the very top of the right column, the rest (dimmed)
  /// keep their order below them. Returns the App indices in row order. Same rule as MapModel.arrange (Android).
  static func arrange(count n: Int, linked: [Bool]) -> [Int] {
    (0..<n).filter { linked[$0] } + (0..<n).filter { !linked[$0] }
  }
  /// where every node is drawn for a focus: none → as laid out; a card → it at the very top of the left
  /// column and its Apps at the top of the right one, the rest below in their order (short threads);
  /// an App → it at the top of the right column and the cards it is threaded to at the top of the left one;
  /// a card in 只看它 (zoom) → only it and its Apps, from the top
  func place(_ f: String?, zoom: Bool) -> MapPlacement {
    var pl = MapPlacement(idY: idY, appY: appY, hiddenIds: [], hiddenApps: [], height: height, labelY: labelY, pinGroup: nil, zoom: false)
    guard let f else { return pl }
    let p = appH + appGap
    if f.hasPrefix("a:") {
      guard let j0 = apps.firstIndex(where: { "a:" + $0.id == f }) else { return pl }
      let own = Set(apps[j0].identityIds)
      let pins = ids.indices.filter { k in (members[ids[k].id] ?? [ids[k].id]).contains(where: { own.contains($0) }) }
      let col = MapLayout.column(groups, pinned: pins, cardH: cardH, cardGap: cardGap, groupGap: groupGap)
      pl.idY = col.y; pl.labelY = col.labelY; pl.pinGroup = col.pinGroup
      pl.height = max(col.bottom, (appY.last ?? 22) + appH) + 10
      for (row, j) in MapLayout.arrange(count: apps.count, linked: apps.indices.map { $0 == j0 }).enumerated() {
        pl.appY[j] = 22 + CGFloat(row) * p
      }
      return pl
    }
    guard let k0 = ids.firstIndex(where: { $0.id == f }) else { return pl }
    let g = Set(members[f] ?? [f])
    let linked = apps.map { $0.identityIds.contains(where: { g.contains($0) }) }
    let col = MapLayout.column(groups, pinned: [k0], cardH: cardH, cardGap: cardGap, groupGap: groupGap)
    pl.idY = col.y; pl.labelY = col.labelY; pl.pinGroup = col.pinGroup
    pl.height = max(col.bottom, (appY.last ?? 22) + appH) + 10
    if !zoom {
      for (row, j) in MapLayout.arrange(count: apps.count, linked: linked).enumerated() {
        pl.appY[j] = 22 + CGFloat(row) * p
      }
      return pl
    }
    pl.zoom = true
    pl.hiddenIds = Set(ids.map(\.id)).subtracting([f])
    var row = 0
    for j in apps.indices {
      if linked[j] { pl.appY[j] = 22 + CGFloat(row) * p; row += 1 } else { pl.hiddenApps.insert(apps[j].id) }
    }
    pl.height = max(22 + cardH, 22 + CGFloat(row) * p - appGap, 120) + 10
    return pl
  }
  /// the focused node after a change: kept while it is a node; an identity that now sits inside another node
  /// (a duplicate) moves to that node; anything deleted means no focus. An App focus ("a:<id>") goes with its App.
  func resolve(_ focus: String?) -> String? {
    guard let f = focus else { return nil }
    if f.hasPrefix("a:") { return apps.contains { "a:" + $0.id == f } ? f : nil }
    if members[f] != nil { return f }
    return ids.first { members[$0.id]?.contains(f) == true }?.id
  }
}

struct MapPlacement {
  var idY: [CGFloat]
  var appY: [CGFloat]
  var hiddenIds: Set<String>
  var hiddenApps: Set<String>
  var height: CGFloat
  /// each group's label (nil = none: its only card is picked, or no card); hidden in 只看它
  var labelY: [CGFloat?]
  /// a picked card's group, whose name sits above it at the top
  var pinGroup: Int?
  /// 只看它: only the picked card and its Apps
  var zoom: Bool
}

struct ThreadSpec: Equatable {
  let id: String
  let owner: String
  let app: String
  let color: String
  let from: CGPoint
  let to: CGPoint
  let delay: Double
}

struct MapThreadsLayer: UIViewRepresentable {
  let threads: [ThreadSpec]
  let drawn: Bool
  let focus: String?
  var zoom = false
  func makeUIView(context: Context) -> MapThreadsView { MapThreadsView() }
  func updateUIView(_ v: MapThreadsView, context: Context) {
    // threads glide to the nodes' new rows only when the nodes do (a withAnimation, not a data change or a reset)
    let t = context.transaction
    v.update(threads, drawn: drawn, focus: focus, zoom: zoom, animate: t.animation != nil && !t.disablesAnimations)
  }
}

final class MapThreadsView: UIView {
  private var layers: [String: CAShapeLayer] = [:]
  private var specs: [ThreadSpec] = []
  private var isDrawn = false
  private var focus: String? = nil
  private var zoom = false
  private var styled = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    backgroundColor = .clear
    layer.masksToBounds = false
  }
  required init?(coder: NSCoder) { fatalError() }

  static func path(_ s: ThreadSpec) -> CGPath {
    let p = UIBezierPath()
    let mx = (s.from.x + s.to.x) / 2
    p.move(to: s.from)
    p.addCurve(to: s.to, controlPoint1: CGPoint(x: mx, y: s.from.y), controlPoint2: CGPoint(x: mx, y: s.to.y))
    return p.cgPath
  }

  func update(_ new: [ThreadSpec], drawn: Bool, focus f: String?, zoom z: Bool = false, animate: Bool = false) {
    let geometryChanged = new != specs
    if geometryChanged {
      CATransaction.begin(); CATransaction.setDisableActions(true)
      var keep = Set<String>()
      let now = CACurrentMediaTime()
      for s in new {
        keep.insert(s.id)
        let l: CAShapeLayer
        var from: CGPath? = nil
        if let old = layers[s.id] { l = old; from = animate && styled ? (l.presentation()?.path ?? l.path) : nil } else {
          l = CAShapeLayer()
          l.fillColor = nil; l.lineCap = .round
          l.strokeEnd = isDrawn ? 1 : 0
          self.layer.addSublayer(l); layers[s.id] = l
        }
        let to = MapThreadsView.path(s)
        // the same spring as the nodes (Motion.mapMove), from wherever the thread is drawn right now
        if let from, from != to {
          let a = CASpringAnimation(perceptualDuration: 0.62, bounce: 0)
          a.keyPath = "path"; a.fromValue = from; a.toValue = to
          a.duration = a.settlingDuration; a.beginTime = now
          l.add(a, forKey: "move")
        }
        l.path = to
        l.strokeColor = UIColor(Color(hex: s.color)).cgColor
        l.contentsScale = window?.screen.scale ?? 3
      }
      for (id, l) in layers where !keep.contains(id) { l.removeFromSuperlayer(); layers[id] = nil }
      specs = new
      CATransaction.commit()
    }
    if drawn != isDrawn {
      isDrawn = drawn
      if drawn {
        let now = CACurrentMediaTime()
        for s in specs {
          guard let l = layers[s.id] else { continue }
          let a = CASpringAnimation(perceptualDuration: 0.75, bounce: 0)
          a.keyPath = "strokeEnd"
          a.fromValue = 0; a.toValue = 1
          a.duration = a.settlingDuration
          a.beginTime = now + s.delay
          a.fillMode = .backwards
          CATransaction.begin(); CATransaction.setDisableActions(true)
          l.strokeEnd = 1
          l.add(a, forKey: "draw")
          CATransaction.commit()
        }
      } else {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in layers.values { l.removeAnimation(forKey: "draw"); l.strokeEnd = 0 }
        CATransaction.commit()
      }
    }
    if f != focus || z != zoom || geometryChanged || !styled {
      let animate = styled && (f != focus || z != zoom)
      focus = f; zoom = z; styled = true
      CATransaction.begin()
      if animate {
        CATransaction.setAnimationDuration(0.3)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1))
      } else { CATransaction.setDisableActions(true) }
      for s in specs {
        guard let l = layers[s.id] else { continue }
        // an identity focus lights its own threads, an App focus ("a:<id>") the threads into that App
        let on = f == nil || f == s.owner || f == "a:" + s.app
        // 只看它 hides every thread that isn't the card's own
        l.opacity = on ? 0.75 : z ? 0 : 0.08
        l.lineWidth = on && f != nil ? 2 : 1.3
      }
      CATransaction.commit()
    }
  }
}

/// 3.0: a softer press for the map's cards: a slight dip that eases back, so the tap and the focus move that
/// follows read as one calm motion instead of a quick shrink-and-pop
struct MapPress: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.985 : 1)
      .animation(configuration.isPressed ? .easeOut(duration: 0.18) : .spring(duration: 0.5, bounce: 0), value: configuration.isPressed)
  }
}
