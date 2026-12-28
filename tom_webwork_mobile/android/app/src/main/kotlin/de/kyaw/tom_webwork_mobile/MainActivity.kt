package de.kyaw.tom_webwork_mobile

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// The activity, with the channel of *Open in another app* (OR-12): a file of
/// the app's hand-over folder goes to another app as a content URI it may
/// write to (ACTION_EDIT, else ACTION_VIEW), and a link to the platform's
/// handler. The changed file is read back by the Dart side when the app
/// comes to the foreground again.
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "openFile" -> {
                            openFile(
                                call.argument<String>("path")!!,
                                call.argument<String>("mimeType")!!,
                                call.argument<String>("title")!!,
                            )
                            result.success(null)
                        }
                        "openUri" -> {
                            startActivity(
                                Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("uri")!!)),
                            )
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: ActivityNotFoundException) {
                    result.error("noApp", error.message, null)
                } catch (error: IllegalArgumentException) {
                    result.error("notShared", error.message, null)
                }
            }
    }

    private fun openFile(path: String, mimeType: String, title: String) {
        val uri = FileProvider.getUriForFile(this, "$packageName.handover", File(path))
        val edit = Intent(Intent.ACTION_EDIT).apply {
            setDataAndType(uri, mimeType)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        }
        val target = if (edit.resolveActivity(packageManager) != null) {
            edit
        } else {
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mimeType)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
        }
        if (target.resolveActivity(packageManager) == null) {
            throw ActivityNotFoundException("no app on this device opens $mimeType")
        }
        startActivity(Intent.createChooser(target, title))
    }

    companion object {
        const val CHANNEL = "tom_webwork_mobile/another_app"
    }
}
