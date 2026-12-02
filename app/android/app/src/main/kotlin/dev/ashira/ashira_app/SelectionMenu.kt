package dev.ashira.ashira_app

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Rect
import android.view.ActionMode
import android.view.Menu
import android.view.MenuItem
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

/// The floating text toolbar Android shows over a selection (copy, paste, select all and
/// the apps that process text, such as translators), for text Flutter draws itself: the
/// terminal. Dart sends where the selection is and its text; paste, select all and a
/// dismissal go back to Dart.
class SelectionMenu(private val activity: Activity, private val channel: MethodChannel) {
    private var mode: ActionMode? = null
    private var text = ""
    private val rect = Rect()

    /// Returns what Dart asked for: the system selection colors for `colors`, else nothing.
    fun handle(method: String, args: Map<String, Any?>?): Any? {
        when (method) {
            "show" -> show(
                args?.get("text") as? String ?: "",
                Rect(px(args, "left"), px(args, "top"), px(args, "right"), px(args, "bottom")),
            )
            "hide" -> hide()
            "colors" -> return colors()
        }
        return null
    }

    /// The device theme's selection colors, as its text fields draw them: the handles take
    /// `colorControlActivated` (the accent), the highlight `textColorHighlight`.
    private fun colors(): Map<String, Long>? {
        val attrs = activity.obtainStyledAttributes(intArrayOf(android.R.attr.colorControlActivated, android.R.attr.textColorHighlight))
        try {
            if (!attrs.hasValue(0) || !attrs.hasValue(1)) return null
            // Unsigned ARGB, so Dart's Color gets the alpha byte instead of a negative Int.
            return mapOf("handle" to (attrs.getColor(0, 0).toLong() and 0xFFFFFFFFL), "highlight" to (attrs.getColor(1, 0).toLong() and 0xFFFFFFFFL))
        } finally {
            attrs.recycle()
        }
    }

    private fun px(args: Map<String, Any?>?, key: String) = (args?.get(key) as? Number)?.toInt() ?: 0

    private fun show(text: String, at: Rect) {
        this.text = text
        rect.set(at)
        // Already up (select all, or the selection moved): only its place changes.
        mode?.let {
            it.invalidateContentRect()
            return
        }
        val view = activity.findViewById<View>(FlutterActivity.FLUTTER_VIEW_ID) ?: activity.window.decorView
        mode = view.startActionMode(callback, ActionMode.TYPE_FLOATING)
    }

    /// Hidden by Dart (a finger is down, the tab changed): the selection stays.
    private fun hide() {
        val current = mode ?: return
        mode = null
        current.finish()
    }

    private val processors by lazy {
        activity.packageManager.queryIntentActivities(Intent(Intent.ACTION_PROCESS_TEXT).setType("text/plain"), 0)
    }

    /// A framework string that android.R does not export, in the device's language.
    private fun systemString(name: String, fallback: String): String {
        val id = activity.resources.getIdentifier(name, "string", "android")
        return if (id != 0) activity.getString(id) else fallback
    }

    private val callback = object : ActionMode.Callback2() {
        override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean {
            menu.add(Menu.NONE, android.R.id.copy, 0, android.R.string.copy)
            menu.add(Menu.NONE, android.R.id.paste, 1, android.R.string.paste)
            // android.R.string has no public "share"; the system's own label is looked up by name.
            menu.add(Menu.NONE, android.R.id.shareText, 2, systemString("share", "分享"))
            menu.add(Menu.NONE, android.R.id.selectAll, 3, android.R.string.selectAll)
            processors.forEachIndexed { index, info ->
                menu.add(Menu.NONE, Menu.FIRST + index, 100 + index, info.loadLabel(activity.packageManager))
                    .setShowAsAction(MenuItem.SHOW_AS_ACTION_NEVER)
            }
            return true
        }

        override fun onPrepareActionMode(mode: ActionMode, menu: Menu) = false

        override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
            when (item.itemId) {
                android.R.id.shareText -> {
                    activity.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), null))
                    mode.finish()
                }
                android.R.id.copy -> {
                    val clipboard = activity.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    clipboard.setPrimaryClip(ClipData.newPlainText("terminal", text))
                    mode.finish()
                }
                android.R.id.paste -> {
                    channel.invokeMethod("paste", null)
                    mode.finish()
                }
                // Dart selects everything and moves the menu over it.
                android.R.id.selectAll -> channel.invokeMethod("selectAll", null)
                else -> {
                    val info = processors.getOrNull(item.itemId - Menu.FIRST) ?: return false
                    activity.startActivity(Intent(Intent.ACTION_PROCESS_TEXT).apply {
                        setClassName(info.activityInfo.packageName, info.activityInfo.name)
                        type = "text/plain"
                        putExtra(Intent.EXTRA_PROCESS_TEXT, text)
                        putExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, true)
                    })
                    mode.finish()
                }
            }
            return true
        }

        override fun onDestroyActionMode(destroyed: ActionMode) {
            // Closed by a button or the system, not by hide(): the selection ends too.
            if (destroyed !== mode) return
            mode = null
            channel.invokeMethod("dismissed", null)
        }

        override fun onGetContentRect(mode: ActionMode, view: View, outRect: Rect) {
            outRect.set(rect)
        }
    }
}
