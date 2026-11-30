package com.accountvault.app

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/** 分类管理: add, rename, delete, reorder (up/down). 其他 is always last and can't be renamed or deleted. */
@Composable
fun CategoriesPage(back: () -> Unit) {
  val adding = remember { mutableStateOf(false) }
  val renaming = remember { mutableStateOf<String?>(null) }
  val deleting = remember { mutableStateOf<String?>(null) }
  val all = Store.allCategories
  val list = all.dropLast(1)
  Column {
    SheetBar(null, "分类管理", "完成") { back() }
    FormScroll {
      FormGroup(footer = "用上下箭头调整顺序。排在前面的分类，在「全部 App」里也排在前面。「其他」不能改名或删除，总在最后。") {
        list.forEachIndexed { i, c ->
          Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 6.dp, top = 6.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            SettingRow(Icons.Outlined.Folder, c, trailing = { T("${Store.catCount(c)} 个 App", 14f, color = pal.secondary) }) { renaming.value = c }
          }
          Row(Modifier.fillMaxWidth().padding(end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Spacer(Modifier.weight(1f))
            IconButton(onClick = { if (i > 0) Store.moveCategories(listOf(i), i - 1) }, enabled = i > 0) {
              Icon(Icons.Filled.KeyboardArrowUp, "上移", Modifier.size(20.dp), tint = if (i > 0) pal.accent else pal.tertiary)
            }
            IconButton(onClick = { if (i < list.size - 1) Store.moveCategories(listOf(i), i + 2) }, enabled = i < list.size - 1) {
              Icon(Icons.Filled.KeyboardArrowDown, "下移", Modifier.size(20.dp), tint = if (i < list.size - 1) pal.accent else pal.tertiary)
            }
            IconButton(onClick = { deleting.value = c }) {
              Icon(Icons.Outlined.DeleteOutline, "删除", Modifier.size(20.dp), tint = pal.red)
            }
          }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 13.dp), verticalAlignment = Alignment.CenterVertically) {
          T(OTHER_CAT, 17f, color = pal.primary, modifier = Modifier.weight(1f))
          T("${Store.catCount(OTHER_CAT)} 个 App", 14f, color = pal.secondary)
        }
      }
      FormGroup {
        SettingRow(Icons.Filled.Add, "添加分类") { adding.value = true }
      }
    }
  }
  if (adding.value) CategoryNameDialog("添加分类", "新分类会排在「其他」前面。", "", "添加", { adding.value = false }) { Store.addCategory(it) }
  renaming.value?.let { c -> CategoryNameDialog("重命名分类", "用这个分类的 App 会一起改过去。", c, "保存", { renaming.value = null }) { Store.renameCategory(c, it) } }
  deleting.value?.let { c ->
    val n = Store.catCount(c)
    Confirm("删除分类「$c」？", if (n > 0) "其中的 $n 个 App 会移到「其他」。" else "这个分类里还没有 App。", "删除", { deleting.value = null }) { Store.deleteCategory(c) }
  }
}

/** add / rename: a refused name stays in the dialog with the reason under it */
@Composable
fun CategoryNameDialog(title: String, hint: String, initial: String, action: String, onDismiss: () -> Unit, submit: (String) -> String?) {
  val text = remember { mutableStateOf(initial) }
  val error = remember { mutableStateOf("") }
  AlertDialog(onDismissRequest = onDismiss, title = { Text(title) },
    text = {
      Column {
        Text(if (error.value.isEmpty()) hint else error.value, color = if (error.value.isEmpty()) androidx.compose.ui.graphics.Color.Unspecified else pal.red)
        Spacer(Modifier.size(10.dp))
        OutlinedTextField(text.value, { text.value = it; error.value = "" }, label = { Text("分类名") }, placeholder = { Text("最多 $CAT_MAX 个字") }, singleLine = true)
      }
    },
    confirmButton = { TextButton({ val e = submit(text.value); if (e == null) onDismiss() else error.value = e }) { Text(action) } },
    dismissButton = { TextButton(onDismiss) { Text("取消") } })
}
