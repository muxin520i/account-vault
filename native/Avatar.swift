import SwiftUI
import UIKit
import ImageIO
import PhotosUI

// MARK: - 3.0 头像与昵称: no account needed. The nickname and the built-in avatar ("e:<codepoint>", "" = the
// first letter of the name) live in the synced data (AtlasData.profile, Store.setProfile), so they follow the user
// to their other devices. A photo is this device's own: Documents/avatar.jpg plus a local switch (photoKey); the
// synced avatar underneath is left as it was, so other devices are unaffected. (Before sync, me.name / me.avatar in
// UserDefaults held both; Store.migrateProfile moves them over once.) The built-in avatars are animated emoji from
// Google Noto Emoji (CC BY 4.0), bundled as small animated WebP in avatars/.

enum Profile {
  /// this device shows its own photo instead of the synced avatar
  static let photoKey = "me.photo"
  static let revKey = "me.avatarRev"
  static let nameMax = 16
  static let emojis = ["1f60a", "1f970", "1f60b", "1f60e", "1f929", "1f973", "1f917", "1f63a",
                       "1f431", "1f43c", "1f98a", "1f427", "1f438", "1f422", "1f40c", "1f9a5",
                       "1f984", "1f47b", "1f916", "1f31f", "1f525", "1f680", "1f308"]
  static func url(_ code: String) -> URL? { Bundle.main.url(forResource: code, withExtension: "webp", subdirectory: "avatars") }
  static func firstFrame(_ code: String) -> UIImage? {
    guard let u = url(code), let s = CGImageSourceCreateWithURL(u as CFURL, nil),
          let c = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
    return UIImage(cgImage: c)
  }
  static var photoURL: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("avatar.jpg") }
  /// a photo picked in the editor, until 完成
  static var draftURL: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("avatar.new.jpg") }
  static func photo(_ url: URL = Profile.photoURL) -> UIImage? { UIImage(contentsOfFile: url.path) }
  /// the picked photo becomes the avatar photo
  static func commitDraft() -> Bool {
    let fm = FileManager.default
    guard fm.fileExists(atPath: draftURL.path) else { return fm.fileExists(atPath: photoURL.path) }
    _ = try? fm.removeItem(at: photoURL)
    return (try? fm.moveItem(at: draftURL, to: photoURL)) != nil
  }
  static func dropDraft() { try? FileManager.default.removeItem(at: draftURL) }
  /// square-cropped, 480 px, JPEG (into the draft file)
  static func savePhoto(_ img: UIImage) -> Bool {
    let s = min(img.size.width, img.size.height)
    guard s > 0 else { return false }
    let out = UIGraphicsImageRenderer(size: CGSize(width: 480, height: 480), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { _ in
      let k = 480 / s
      img.draw(in: CGRect(x: -(img.size.width - s) / 2 * k, y: -(img.size.height - s) / 2 * k, width: img.size.width * k, height: img.size.height * k))
    }
    guard let d = out.jpegData(compressionQuality: 0.85) else { return false }
    return (try? d.write(to: draftURL, options: [.atomic, .completeFileProtection])) != nil
  }
}

/// plays one bundled animated emoji; stops when off screen, holds the first frame with Reduce Motion on
struct AnimatedEmoji: UIViewRepresentable {
  let code: String
  func makeUIView(context: Context) -> EmojiPlayer { EmojiPlayer() }
  func updateUIView(_ v: EmojiPlayer, context: Context) { v.code = code }
}

final class EmojiPlayer: UIView {
  private let iv = UIImageView()
  private var token = 0
  var code = "" { didSet { if code != oldValue { restart() } } }
  override init(frame: CGRect) {
    super.init(frame: frame)
    iv.contentMode = .scaleAspectFit
    addSubview(iv)
    isUserInteractionEnabled = false
  }
  required init?(coder: NSCoder) { nil }
  override func layoutSubviews() { super.layoutSubviews(); iv.frame = bounds }
  override func didMoveToWindow() { super.didMoveToWindow(); restart() }
  private func restart() {
    token += 1
    let my = token
    iv.image = Profile.firstFrame(code)
    guard window != nil, !UIAccessibility.isReduceMotionEnabled, let u = Profile.url(code) else { return }
    _ = CGAnimateImageAtURLWithBlock(u as CFURL, nil) { [weak self] _, img, stop in
      guard let self, self.token == my, self.window != nil else { stop.pointee = true; return }
      self.iv.image = UIImage(cgImage: img)
    }
  }
}

/// what the editor shows before 完成
struct AvatarDraft: Equatable {
  var name: String
  var avatar: String
  var photo: Bool
  var draftPhoto: Bool
}

/// the user's avatar in a circle. `still` draws a plain image (for ImageRenderer, which can't play UIKit views).
/// Reads the synced profile and this device's photo switch; the editor passes its draft instead.
struct AvatarView: View {
  @Environment(Store.self) var store
  @AppStorage(Profile.photoKey) var usePhoto = false
  @AppStorage(Profile.revKey) var rev = 0
  var size: CGFloat
  var still = false
  var draft: AvatarDraft? = nil
  var body: some View {
    let name = draft?.name ?? store.profile.nameText
    let avatar = draft?.avatar ?? store.profile.avatarID
    let photo = draft?.photo ?? usePhoto
    let img: UIImage? = photo ? Profile.photo(draft?.draftPhoto == true ? Profile.draftURL : Profile.photoURL) : nil
    ZStack {
      Circle().fill(LinearGradient(colors: [Color(hex: "#7d7aff"), Color(hex: "#ff6fb1")], startPoint: .topLeading, endPoint: .bottomTrailing))
      if let img {
        Image(uiImage: img).resizable().scaledToFill().id(rev)
      } else if avatar.hasPrefix("e:") {
        let code = String(avatar.dropFirst(2))
        Circle().fill(.white.opacity(0.16))
        Group {
          if still, let img = Profile.firstFrame(code) { Image(uiImage: img).resizable().scaledToFit() }
          else { AnimatedEmoji(code: code) }
        }.frame(width: size * 0.74, height: size * 0.74)
      } else if let ch = name.trimmingCharacters(in: .whitespaces).first {
        Text(String(ch)).font(.system(size: size * 0.44, weight: .bold, design: .rounded)).foregroundStyle(.white)
      } else {
        Image(systemName: "person.fill").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white.opacity(0.92))
      }
    }
    .frame(width: size, height: size)
    .clipShape(Circle())
    .overlay(Circle().stroke(.white.opacity(0.22), lineWidth: max(1, size / 40)))
  }
}

/// 编辑头像和昵称
/// 3.0 sync: the choice is a draft until 完成 (one sync write, not one per tap); a picked photo waits in avatar.new.jpg
struct ProfileEditor: View {
  @Environment(\.dismiss) var dismiss
  @Environment(Store.self) var store
  @AppStorage(Profile.photoKey) var usePhoto = false
  @AppStorage(Profile.revKey) var rev = 0
  @State var draft = ""
  @State var avatar = ""
  @State var photo = false
  @State var draftPhoto = false
  @State var draftRev = 0
  @State var pick: PhotosPickerItem? = nil
  @State var error = ""
  @FocusState var typing: Bool
  let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: 5)

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 22) {
          AvatarView(size: 104, draft: AvatarDraft(name: draft, avatar: avatar, photo: photo, draftPhoto: draftPhoto))
            .id(draftRev)
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            .padding(.top, 8)
            .animation(Motion.snappy, value: avatar)
          TextField("给自己起个名字", text: $draft)
            .font(.system(size: 20, weight: .semibold)).multilineTextAlignment(.center)
            .focused($typing).submitLabel(.done)
            .padding(.vertical, 12).padding(.horizontal, 16)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onChange(of: draft) { _, v in if v.count > Profile.nameMax { draft = String(v.prefix(Profile.nameMax)) } }
          VStack(alignment: .leading, spacing: 12) {
            Text("动态头像").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            LazyVGrid(columns: cols, spacing: 10) {
              ForEach(Profile.emojis, id: \.self) { c in
                let on = !photo && avatar == "e:" + c
                Button { withAnimation(Motion.snappy) { avatar = "e:" + c; photo = false } } label: {
                  AnimatedEmoji(code: c).frame(width: 44, height: 44).frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                    .background(on ? Color.accentColor.opacity(0.14) : Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(on ? Color.accentColor : .clear, lineWidth: 2))
                }.buttonStyle(PressStyle(scale: 0.9))
              }
            }
          }
          VStack(spacing: 0) {
            PhotosPicker(selection: $pick, matching: .images) {
              row("photo.on.rectangle", "从相册选一张", photo)
            }
            Divider().padding(.leading, 48)
            Button { withAnimation(Motion.snappy) { avatar = ""; photo = false } } label: {
              row("textformat", "用名字的第一个字", !photo && avatar == "")
            }
          }
          .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
          if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.red) }
          Text("昵称和动态头像会通过加密同步带到你的其他设备；照片只存在这台设备上，不会上传。动态表情来自 Google Noto Emoji（CC BY 4.0）。")
            .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 8)
        }
        .padding(.horizontal, 20).padding(.bottom, 30)
      }
      .scrollDismissesKeyboard(.interactively)
      .background(Color(.systemGroupedBackground))
      .navigationTitle("头像与昵称").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("取消") { Profile.dropDraft(); dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("完成") {
            let keep = photo && (draftPhoto ? Profile.commitDraft() : FileManager.default.fileExists(atPath: Profile.photoURL.path))
            if keep && draftPhoto { rev += 1 }
            usePhoto = keep
            store.setProfile(name: draft.trimmingCharacters(in: .whitespacesAndNewlines), avatar: avatar)
            Profile.dropDraft()
            dismiss()
          }.bold()
        }
      }
      .onAppear { draft = store.profile.nameText; avatar = store.profile.avatarID; photo = usePhoto }
      .onChange(of: pick) { _, item in
        guard let item else { return }
        Task {
          let data = try? await item.loadTransferable(type: Data.self)
          await MainActor.run {
            if let data, let img = UIImage(data: data), Profile.savePhoto(img) {
              draftPhoto = true; draftRev += 1; error = ""
              withAnimation(Motion.snappy) { photo = true }
            } else { error = "这张照片读不出来，换一张试试。" }
            pick = nil
          }
        }
      }
    }
  }

  func row(_ icon: String, _ title: String, _ on: Bool) -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.accentColor).frame(width: 24)
      Text(title).foregroundStyle(.primary)
      Spacer()
      if on { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.accentColor) }
    }
    .padding(.horizontal, 12).frame(height: 50).contentShape(Rectangle())
  }
}
