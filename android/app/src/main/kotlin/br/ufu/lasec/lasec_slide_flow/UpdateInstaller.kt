package br.ufu.lasec.lasec_slide_flow

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Hands a downloaded update APK to the Android package installer. Android
 * always asks the user to confirm, and it refuses an APK signed with a
 * different key than the installed app.
 */
class UpdateInstaller(private val activity: Activity, engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "install") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = call.argument<String>("path")
            val updates = File(activity.cacheDir, "updates").canonicalFile
            val apk = path?.let { File(it).canonicalFile }
            if (apk == null || apk.parentFile != updates || !apk.isFile ||
                !apk.name.endsWith(".apk")
            ) {
                result.error("INVALID_APK", "Arquivo de atualização inválido.", null)
                return@setMethodCallHandler
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                    !activity.packageManager.canRequestPackageInstalls()
                ) {
                    // "Install unknown apps" must be allowed once for this app.
                    activity.startActivity(
                        Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:${activity.packageName}"),
                        ),
                    )
                    result.success("permission")
                    return@setMethodCallHandler
                }
                val uri = FileProvider.getUriForFile(
                    activity,
                    "${activity.packageName}.updates",
                    apk,
                )
                activity.startActivity(
                    Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
                )
                result.success("started")
            } catch (error: Exception) {
                result.error("INSTALL_FAILED", error.message, null)
            }
        }
    }

    fun dispose() = channel.setMethodCallHandler(null)

    private companion object {
        const val CHANNEL = "lasec.slideflow/updates"
    }
}
