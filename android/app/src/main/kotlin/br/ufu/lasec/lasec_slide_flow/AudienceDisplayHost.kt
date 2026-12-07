package br.ufu.lasec.lasec_slide_flow

import android.app.Activity
import android.app.Presentation
import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Bundle
import android.view.Display
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.android.ExclusiveAppComponent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineGroup
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Shows the audience view on an external display (HDMI, USB-C or a wireless
 * display) with the Android Presentation API, while the tablet keeps the
 * presenter view.
 *
 * The audience runs in a second Flutter engine started at the Dart entry
 * point `publicPresentationMain`. The two engines talk over the channel
 * `lasec.slideflow.presentation`: a call from one engine is forwarded to the
 * other and its reply is returned, like desktop_multi_window on Windows.
 */
class AudienceDisplayHost(
    private val activity: FlutterActivity,
    mainEngine: FlutterEngine,
) {
    private val displayManager =
        activity.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
    private val engines = FlutterEngineGroup(activity.applicationContext)
    private val control =
        MethodChannel(mainEngine.dartExecutor.binaryMessenger, CONTROL_CHANNEL)
    private val mainPeer =
        MethodChannel(mainEngine.dartExecutor.binaryMessenger, PEER_CHANNEL)

    private var audienceEngine: FlutterEngine? = null
    private var audiencePeer: MethodChannel? = null
    private var presentation: AudiencePresentation? = null

    init {
        control.setMethodCallHandler { call, result ->
            when (call.method) {
                "list" -> result.success(listDisplays())
                "open" -> open(call, result)
                "close" -> {
                    close()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        mainPeer.setMethodCallHandler { call, result ->
            forward(audiencePeer, call, result)
        }
    }

    private fun listDisplays(): List<Map<String, Any>> =
        displayManager
            .getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION)
            .filter { it.displayId != Display.DEFAULT_DISPLAY }
            .map { display ->
                mapOf(
                    "id" to display.displayId.toString(),
                    "name" to display.name,
                    "width" to display.mode.physicalWidth,
                    "height" to display.mode.physicalHeight,
                )
            }

    private fun open(call: MethodCall, result: MethodChannel.Result) {
        val displayId = call.argument<String>("displayId")?.toIntOrNull()
        val arguments = call.argument<String>("arguments")
        val display = displayId?.let { displayManager.getDisplay(it) }
        if (display == null || arguments == null) {
            result.error("NO_DISPLAY", "A tela externa não está disponível.", null)
            return
        }
        close()
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            val entrypoint = DartExecutor.DartEntrypoint(
                loader.findAppBundlePath(),
                "publicPresentationMain",
            )
            val engine = engines.createAndRunEngine(
                FlutterEngineGroup.Options(activity)
                    .setDartEntrypoint(entrypoint)
                    .setDartEntrypointArgs(listOf(arguments)),
            )
            // Plugins with platform views (web slides) need an activity.
            engine.activityControlSurface.attachToActivity(
                object : ExclusiveAppComponent<Activity> {
                    // Nothing else attaches to this engine; close() detaches it.
                    override fun detachFromFlutterEngine() {}
                    override fun getAppComponent(): Activity = activity
                },
                activity.lifecycle,
            )
            val peer = MethodChannel(engine.dartExecutor.binaryMessenger, PEER_CHANNEL)
            peer.setMethodCallHandler { peerCall, peerResult ->
                forward(mainPeer, peerCall, peerResult)
            }
            audienceEngine = engine
            audiencePeer = peer
            val shown = AudiencePresentation(activity, display, engine)
            shown.setOnDismissListener {
                // The display was unplugged, or close() dismissed it.
                if (presentation === shown) activity.runOnUiThread { close() }
            }
            presentation = shown
            shown.show()
            result.success(null)
        } catch (error: Exception) {
            close()
            result.error("OPEN_FAILED", error.message, null)
        }
    }

    private fun forward(
        target: MethodChannel?,
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        if (target == null) {
            result.error("NO_PEER", "Nenhuma tela de apresentação aberta.", null)
            return
        }
        target.invokeMethod(call.method, call.arguments, object : MethodChannel.Result {
            override fun success(value: Any?) = result.success(value)
            override fun error(code: String, message: String?, details: Any?) =
                result.error(code, message, details)
            override fun notImplemented() = result.notImplemented()
        })
    }

    fun close() {
        val shown = presentation
        presentation = null
        shown?.dismiss()
        audiencePeer?.setMethodCallHandler(null)
        audiencePeer = null
        val engine = audienceEngine
        audienceEngine = null
        if (engine != null) {
            engine.activityControlSurface.detachFromActivity()
            engine.destroy()
        }
    }

    fun dispose() {
        close()
        control.setMethodCallHandler(null)
        mainPeer.setMethodCallHandler(null)
    }

    private companion object {
        const val CONTROL_CHANNEL = "lasec.slideflow/displays"
        const val PEER_CHANNEL = "lasec.slideflow.presentation"
    }
}

private class AudiencePresentation(
    context: Context,
    display: Display,
    private val engine: FlutterEngine,
) : Presentation(context, display) {
    private var view: FlutterView? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val flutterView = FlutterView(context)
        flutterView.attachToFlutterEngine(engine)
        setContentView(flutterView)
        view = flutterView
        engine.lifecycleChannel.appIsResumed()
    }

    override fun onStop() {
        view?.detachFromFlutterEngine()
        view = null
        super.onStop()
    }
}
