package br.ufu.lasec.lasec_slide_flow

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var audience: AudienceDisplayHost? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        audience = AudienceDisplayHost(this, flutterEngine)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        audience?.dispose()
        audience = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
