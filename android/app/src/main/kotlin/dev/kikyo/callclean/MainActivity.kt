package dev.kikyo.callclean

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "recordings").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "contacts" -> {
                        pending = result
                        requestPermissions(arrayOf(Manifest.permission.READ_CONTACTS), CONTACTS)
                    }
                    "settings" -> {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                        result.success(null)
                    }
                    "pick" -> {
                        val folder = DocumentsContract.buildDocumentUri(DOCUMENTS, call.arguments as String)
                        pending = result
                        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                            .putExtra(DocumentsContract.EXTRA_INITIAL_URI, folder)
                            .addFlags(ACCESS or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION), FOLDER)
                    }
                    else -> dispatch(call, result)
                }
            } catch (_: Exception) {
                pending = null
                result.error(call.method, null, null)
            }
        }
    }

    private fun dispatch(call: MethodCall, result: MethodChannel.Result) {
        if (call.method in setOf("policy", "group", "profile", "switch", "forget", "enable", "schedule", "restore")) Tasks.revision.incrementAndGet()
        Tasks.queue.execute {
            try {
                val library = Library(applicationContext)
                var restored: Pair<Int, Int>? = null
                when (call.method) {
                    "schedule" -> library.changeTime(call.arguments as Int)
                    "restore" -> restored = library.restore()
                    "policy" -> library.savePolicy(Policy(
                        call.argument<List<String>>("remove")!!.toSet(),
                        call.argument<List<String>>("retain")!!.toSet(),
                        call.argument<Int>("days")!!,
                    ))
                    "group" -> library.editGroup(
                        call.argument("previous"), call.argument("name"),
                        call.argument<String>("mode")!!, call.argument<Map<String, String>>("members")!!,
                    )
                    "profile" -> library.saveProfile(call.argument<String>("name")!!,
                        call.argument<String>("path")!!, call.argument<String>("pattern")!!)
                    "switch", "forget" -> library.switchProfile(call.arguments as String, call.method == "forget")
                    "enable" -> library.setEnabled(call.arguments as Boolean)
                    "clean" -> library.clean(call.arguments<List<String>>()!!.toSet()) { false }
                    "play" -> {
                        val intent = PhoneStorage(applicationContext, library.path).playback(call.arguments as String)
                        runOnUiThread {
                            try {
                                startActivity(intent)
                                result.success(null)
                            } catch (_: Exception) {
                                result.error("play", null, null)
                            }
                        }
                        return@execute
                    }
                    "snapshot" -> Unit
                    else -> error("method")
                }
                val data = library.snapshot() + mapOf("restored" to restored?.first, "skipped" to restored?.second)
                runOnUiThread { result.success(data) }
            } catch (_: Exception) {
                runOnUiThread { result.error(call.method, null, null) }
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == CONTACTS) {
            pending?.success(canReadContacts())
            pending = null
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != FOLDER) return
        val result = pending ?: return
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) return result.success(null)
        try {
            val path = DocumentsContract.getTreeDocumentId(uri)
            PhoneStorage(this, path).authorize(uri)
            result.success(path)
        } catch (_: Exception) {
            result.error("pick", null, null)
        }
    }

    companion object {
        private const val CONTACTS = 1001
        private const val FOLDER = 1002
    }
}
