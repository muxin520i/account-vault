package com.accountvault.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.drawable.AnimatedImageDrawable
import android.graphics.drawable.Drawable
import android.net.Uri
import android.widget.ImageView
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

private fun reduceMotionNow(ctx: Context): Boolean = runCatching {
  android.provider.Settings.Global.getFloat(ctx.contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
}.getOrDefault(false)

// MARK: - 3.0 头像与昵称 (like native/Avatar.swift). No account needed. The nickname and the built-in avatar
// ("e:<codepoint>", "" = the first letter of the name) live in the synced data (AtlasData.profile, Store.setProfile),
// so they follow the user to their other devices. A photo is this device's own: filesDir/avatar.jpg plus a local
// "use the photo" switch; the synced avatar underneath is left as it was, so other devices are unaffected.
// The built-in avatars are animated emoji from Google Noto Emoji (CC BY 4.0), bundled from the repo's /avatars
// as assets/avatars/<code>.webp (copyAvatars in build.gradle.kts).

object Avatars {
  val emojis = listOf("1f60a", "1f970", "1f60b", "1f60e", "1f929", "1f973", "1f917", "1f63a",
    "1f431", "1f43c", "1f98a", "1f427", "1f438", "1f422", "1f40c", "1f9a5",
    "1f984", "1f47b", "1f916", "1f31f", "1f525", "1f680", "1f308")
  /** this device shows its own photo instead of the synced avatar */
  var usePhoto by mutableStateOf(false); private set
  /** bumped whenever the photo file changes, so it is read again */
  var rev by mutableIntStateOf(0); private set
  private lateinit var dir: File
  private lateinit var app: Context
  private val frames = HashMap<String, ImageBitmap?>()

  fun init(ctx: Context) {
    app = ctx.applicationContext; dir = ctx.filesDir
    usePhoto = Store.prefs().getBoolean("me.photo", false) && photoFile().exists()
  }
  fun photoFile() = File(dir, "avatar.jpg")
  fun draftFile() = File(dir, "avatar.new.jpg")
  fun putUsePhoto(v: Boolean) { usePhoto = v; Store.prefs().edit().putBoolean("me.photo", v).apply() }
  /** the picked photo (draft) becomes the avatar */
  fun commitDraft(): Boolean {
    val d = draftFile()
    if (!d.exists()) return photoFile().exists()
    val ok = d.renameTo(photoFile()) || runCatching { d.copyTo(photoFile(), true); d.delete() }.isSuccess
    if (ok) rev++
    return ok
  }
  fun dropDraft() { runCatching { draftFile().delete() } }

  /** square-cropped, 480 px, JPEG (orientation applied on Android 9+) */
  fun saveDraft(ctx: Context, uri: Uri): Boolean = runCatching {
    val src: Bitmap = if (android.os.Build.VERSION.SDK_INT >= 28) {
      ImageDecoder.decodeBitmap(ImageDecoder.createSource(ctx.contentResolver, uri)) { dec, info, _ ->
        dec.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        val s = minOf(info.size.width, info.size.height)
        if (s > 1400) { val k = 1400f / s; dec.setTargetSize((info.size.width * k).toInt().coerceAtLeast(1), (info.size.height * k).toInt().coerceAtLeast(1)) }
      }
    } else {
      val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
      ctx.contentResolver.openInputStream(uri)!!.use { BitmapFactory.decodeStream(it, null, o) }
      var sample = 1
      while (minOf(o.outWidth, o.outHeight) / (sample * 2) >= 480) sample *= 2
      ctx.contentResolver.openInputStream(uri)!!.use { BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample }) }!!
    }
    val s = minOf(src.width, src.height)
    val crop = Bitmap.createBitmap(src, (src.width - s) / 2, (src.height - s) / 2, s, s)
    val out = Bitmap.createScaledBitmap(crop, 480, 480, true)
    draftFile().outputStream().use { out.compress(Bitmap.CompressFormat.JPEG, 85, it) }
    true
  }.getOrDefault(false)

  /** the still first frame of a built-in avatar (cached; also what the share image and Reduce Motion use) */
  fun firstFrame(ctx: Context, code: String): ImageBitmap? = frames.getOrPut(code) {
    runCatching {
      val bmp = if (android.os.Build.VERSION.SDK_INT >= 28)
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(ctx.assets, "avatars/$code.webp")) { d, _, _ -> d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE }
      else ctx.assets.open("avatars/$code.webp").use { BitmapFactory.decodeStream(it) }
      bmp?.asImageBitmap()
    }.getOrNull()
  }
}

/** one bundled animated emoji. Android 9+ plays it (AnimatedImageDrawable); older versions and 移除动画 hold the first frame. */
@Composable
fun AnimatedEmoji(code: String, modifier: Modifier = Modifier, still: Boolean = false) {
  val ctx = LocalContext.current
  val quiet = still || android.os.Build.VERSION.SDK_INT < 28 || remember { reduceMotionNow(ctx) }
  if (quiet) {
    val img by produceState<ImageBitmap?>(Avatars.firstFrame(ctx, code).takeIf { still }, code) { value = withContext(Dispatchers.IO) { Avatars.firstFrame(ctx, code) } }
    img?.let { Image(it, null, modifier, contentScale = ContentScale.Fit) } ?: Box(modifier)
    return
  }
  if (android.os.Build.VERSION.SDK_INT >= 28) PlayingEmoji(code, modifier)
}

@androidx.annotation.RequiresApi(28)
@Composable
private fun PlayingEmoji(code: String, modifier: Modifier) {
  val ctx = LocalContext.current
  val d by produceState<Drawable?>(null, code) {
    value = withContext(Dispatchers.IO) { runCatching { ImageDecoder.decodeDrawable(ImageDecoder.createSource(ctx.assets, "avatars/$code.webp")) }.getOrNull() }
  }
  AndroidView({ c -> ImageView(c).apply { scaleType = ImageView.ScaleType.FIT_CENTER } }, modifier, update = { v ->
    if (v.drawable !== d) {
      (v.drawable as? AnimatedImageDrawable)?.stop()
      v.setImageDrawable(d)
      (d as? AnimatedImageDrawable)?.let { it.repeatCount = AnimatedImageDrawable.REPEAT_INFINITE; it.start() }
    }
  })
}

/** the photo on this device, read again when it changes */
@Composable
private fun rememberPhoto(file: File, rev: Int): ImageBitmap? {
  val img by produceState<ImageBitmap?>(null, file.path, rev) {
    value = withContext(Dispatchers.IO) { runCatching { BitmapFactory.decodeFile(file.path)?.asImageBitmap() }.getOrNull() }
  }
  return img
}

/** The user's avatar in a circle. [still] draws a plain first frame (for the share image, which records layers).
 *  The values default to what is saved; the editor passes its draft. */
@Composable
fun AvatarView(size: Dp, still: Boolean = false, name: String = Store.profile.nameText, avatar: String = Store.profile.avatarId,
               photo: Boolean = Avatars.usePhoto, photoFile: File? = null) {
  Box(Modifier.size(size).clip(CircleShape).background(Brush.linearGradient(listOf(hex("#7d7aff"), hex("#ff6fb1")))), contentAlignment = Alignment.Center) {
    val img = if (photo) rememberPhoto(photoFile ?: Avatars.photoFile(), Avatars.rev) else null
    when {
      photo && img != null -> Image(img, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
      avatar.startsWith("e:") -> {
        Box(Modifier.fillMaxSize().background(Color.White.copy(alpha = 0.16f)))
        AnimatedEmoji(avatar.drop(2), Modifier.size(size * 0.74f), still)
      }
      name.isNotBlank() -> androidx.compose.material3.Text(name.trim().take(1), color = Color.White,
        style = TextStyle(fontSize = (size.value * 0.44f).sp, fontWeight = FontWeight.Bold))
      else -> Icon(Icons.Filled.Person, null, Modifier.size(size * 0.5f), tint = Color.White.copy(alpha = 0.92f))
    }
    Box(Modifier.fillMaxSize().border(maxOf(1f, size.value / 40f).dp, Color.White.copy(alpha = 0.22f), CircleShape))
  }
}

/** 头像与昵称 (a sheet): the choice is a draft until 完成, the photo too (picked into avatar.new.jpg) */
@Composable
fun ProfileEditor() {
  val ctx = LocalContext.current
  val hap = haptics()
  val scope = rememberCoroutineScope()
  var name by remember { mutableStateOf(Store.profile.nameText) }
  var avatar by remember { mutableStateOf(Store.profile.avatarId) }
  var photo by remember { mutableStateOf(Avatars.usePhoto) }
  var draftPhoto by remember { mutableStateOf(false) }
  var draftRev by remember { mutableIntStateOf(0) }
  var error by remember { mutableStateOf("") }
  val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
    if (uri != null) scope.launch {
      val ok = withContext(Dispatchers.IO) { Avatars.saveDraft(ctx, uri) }
      if (ok) { draftPhoto = true; draftRev++; photo = true; error = ""; hap(TICK) } else error = "这张照片读不出来，换一张试试。"
    }
  }
  fun close() { Avatars.dropDraft(); Store.pop() }
  Column {
    SheetBar("取消", "头像与昵称", "完成", onLeft = { close() }) {
      hap(CONFIRM)
      val usePhoto = photo && (if (draftPhoto) Avatars.commitDraft() else Avatars.photoFile().exists())
      Avatars.putUsePhoto(usePhoto)
      Store.setProfile(name.trim(), avatar)
      Avatars.dropDraft()
      Store.pop()
    }
    FormScroll {
      Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.padding(top = 12.dp)) {
          key(draftRev) {
            AvatarView(104.dp, name = name, avatar = avatar, photo = photo, photoFile = if (draftPhoto) Avatars.draftFile() else null)
          }
        }
        Box(Modifier.padding(top = 20.dp).fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(pal.field).padding(horizontal = 16.dp, vertical = 12.dp), contentAlignment = Alignment.Center) {
          if (name.isEmpty()) T("给自己起个名字", 20f, FontWeight.SemiBold, pal.tertiary, lines = 1, align = TextAlign.Center, modifier = Modifier.fillMaxWidth())
          BasicTextField(name, { name = it.take(PROFILE_NAME_MAX) }, Modifier.fillMaxWidth(), singleLine = true,
            textStyle = TextStyle(color = pal.primary, fontSize = 20.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center), cursorBrush = SolidColor(pal.accent))
        }
        T("动态头像", 13f, FontWeight.SemiBold, pal.secondary, Modifier.fillMaxWidth().padding(start = 4.dp, top = 22.dp, bottom = 12.dp))
        Avatars.emojis.chunked(5).forEach { row ->
          Row(Modifier.fillMaxWidth().padding(bottom = 10.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            row.forEach { c ->
              val on = !photo && avatar == "e:$c"
              val sc by animateFloatAsState(if (on) 1f else 0.98f, calm(), label = "emo")
              Box(Modifier.weight(1f).aspectRatio(1f).graphicsLayer { scaleX = sc; scaleY = sc }
                .press(0.9f) { hap(TICK); avatar = "e:$c"; photo = false }
                .clip(RoundedCornerShape(16.dp)).background(if (on) pal.accent.copy(alpha = 0.14f) else pal.field)
                .border(2.dp, if (on) pal.accent else Color.Transparent, RoundedCornerShape(16.dp)), contentAlignment = Alignment.Center) {
                AnimatedEmoji(c, Modifier.size(44.dp))
              }
            }
            repeat(5 - row.size) { Spacer(Modifier.weight(1f)) }
          }
        }
      }
      FormGroup {
        EditorRow(Icons.Outlined.PhotoLibrary, "从相册选一张", photo) {
          picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
        }
        Divider()
        EditorRow(Icons.Outlined.TextFields, "用名字的第一个字", !photo && avatar.isEmpty()) { hap(TICK); avatar = ""; photo = false }
      }
      if (error.isNotEmpty()) T(error, 13f, color = pal.red, modifier = Modifier.padding(start = 32.dp, top = 8.dp))
      T("昵称和动态头像会通过加密同步带到你的其他设备；照片只存在这台设备上，不会上传。动态表情来自 Google Noto Emoji（CC BY 4.0）。",
        12f, color = pal.secondary, align = TextAlign.Center, modifier = Modifier.fillMaxWidth().padding(horizontal = 28.dp, vertical = 16.dp))
    }
  }
}

@Composable
private fun EditorRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, on: Boolean, onClick: () -> Unit) {
  Row(Modifier.fillMaxWidth().press(1f, onClick = onClick).padding(horizontal = 16.dp).height(50.dp), verticalAlignment = Alignment.CenterVertically) {
    Icon(icon, null, Modifier.size(22.dp), tint = pal.accent)
    Spacer(Modifier.width(12.dp))
    T(title, 17f, modifier = Modifier.weight(1f))
    if (on) Icon(Icons.Filled.Check, null, Modifier.size(18.dp), tint = pal.accent)
  }
}
