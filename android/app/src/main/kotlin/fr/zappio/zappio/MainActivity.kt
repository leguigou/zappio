package fr.zappio.zappio

import android.app.AlertDialog
import android.app.PictureInPictureParams
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.text.InputType
import android.util.Log
import android.util.Rational
import android.view.KeyEvent
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.FrameLayout
import androidx.annotation.RequiresApi
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.roundToInt

/** Classe à part : un plugin peut déclarer son propre FileProvider. */
class UpdateProvider : FileProvider()

class MainActivity : FlutterActivity() {
    private var pipChannel: MethodChannel? = null
    private var pipAllowed = false
    private var linkChannel: MethodChannel? = null

    /** Adresse qui a lancé Zappio, tant que l'interface ne l'a pas lue. */
    private var firstLink: String? = null
    private var pipRatio = Rational(16, 9)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Rouverte depuis les applications récentes, l'ancienne adresse ne compte plus.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            firstLink = intent.dataString
        }
        linkChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "zappio/link").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "initial") {
                    result.success(firstLink)
                    firstLink = null
                } else {
                    result.notImplemented()
                }
            }
        }
        pipChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "zappio/pip").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "allow" -> {
                        pipAllowed = call.argument<Boolean>("allowed") == true
                        pipRatio = ratio(call.argument<Int>("width")!!, call.argument<Int>("height")!!)
                        // Depuis Android 12, le système ouvre lui-même la fenêtre.
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && pipSupported) {
                            setPictureInPictureParams(pipParams())
                        }
                        result.success(null)
                    }
                    "enter" -> {
                        enterPip()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        val audio = getSystemService(AUDIO_SERVICE) as AudioManager
        // Les boutons du téléphone règlent la vidéo, même entre deux chaînes.
        volumeControlStream = AudioManager.STREAM_MUSIC
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "zappio/volume")
            .setMethodCallHandler { call, result ->
                val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                when (call.method) {
                    "get" -> result.success(
                        if (audio.isVolumeFixed) {
                            null
                        } else {
                            audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max
                        },
                    )
                    "set" -> try {
                        val level = ((call.arguments as Double) * max).roundToInt()
                        audio.setStreamVolume(AudioManager.STREAM_MUSIC, level, 0)
                        result.success(null)
                    } catch (e: SecurityException) {
                        result.error("refusé", e.message, null)
                    }
                    else -> result.notImplemented()
                }
            }
        val network = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "zappio/device")
            .setMethodCallHandler { call, result ->
                if (call.method == "isTv") {
                    result.success(
                        packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK),
                    )
                } else if (call.method == "ask") {
                    ask(call, result)
                } else if (call.method == "read") {
                    result.success(
                        mapOf(
                            "wifi" to onWifi(network),
                            "network" to describe(network),
                            "free" to cacheDir.usableSpace,
                        ),
                    )
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "zappio/updates")
            .setMethodCallHandler { call, result ->
                if (call.method != "install") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    result.success(install(File(call.arguments as String)))
                } catch (e: ActivityNotFoundException) {
                    result.error("indisponible", e.message, null)
                } catch (e: IllegalArgumentException) {
                    result.error("fichier", e.message, null)
                }
            }
    }

    /**
     * Champ de saisie d'Android, pour la télé : avec ceux de Flutter, les flèches de la
     * télécommande n'atteignent pas le clavier. Répond `null` si on renonce.
     */
    private fun ask(call: MethodCall, result: MethodChannel.Result) {
        val margin = (24 * resources.displayMetrics.density).roundToInt()
        var answer: String? = null
        val builder = AlertDialog.Builder(this, R.style.AskDialog)
        val field = EditText(builder.context).apply {
            inputType = InputType.TYPE_CLASS_TEXT or if (call.argument<Boolean>("url") == true) {
                InputType.TYPE_TEXT_VARIATION_URI or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            } else {
                InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            }
            // Le clavier ne doit pas remplacer tout l'écran.
            imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_EXTRACT_UI
            hint = call.argument<String>("hint")
            setText(call.argument<String>("initial"))
            setSelection(text.length)
        }
        val dialog = builder
            .setTitle(call.argument<String>("title"))
            .setMessage(call.argument<String>("error"))
            .setView(FrameLayout(this).apply { setPadding(margin, 0, margin, 0); addView(field) })
            .setPositiveButton(call.argument<String>("action")) { _, _ -> answer = "${field.text}" }
            .setNegativeButton("Annuler", null)
            .setOnDismissListener { result.success(answer) }
            .create()
        field.setOnEditorActionListener { _, _, event ->
            if (event == null || event.action == KeyEvent.ACTION_DOWN) {
                answer = "${field.text}"
                dialog.dismiss()
            }
            true
        }
        dialog.window?.setSoftInputMode(
            WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE or
                WindowManager.LayoutParams.SOFT_INPUT_ADJUST_PAN,
        )
        dialog.show()
        field.requestFocus()
    }

    /**
     * Connexion sans forfait mobile. `isActiveNetworkMetered` ne suffit pas : Android
     * dit « limités » un Wi-Fi réglé ainsi, ou presque tous les VPN.
     */
    private fun onWifi(manager: ConnectivityManager): Boolean {
        if (!manager.isActiveNetworkMetered) return true
        val active = manager.getNetworkCapabilities(manager.activeNetwork) ?: return false
        if (active.isLocal) return true
        if (!active.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return false
        // Un VPN ne dit pas toujours par où il passe.
        @Suppress("DEPRECATION")
        return manager.allNetworks.any { manager.getNetworkCapabilities(it)?.isLocal == true }
    }

    private val NetworkCapabilities.isLocal: Boolean
        get() = hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)

    /** Pour le diagnostic, par exemple « Wi-Fi, VPN, limitée ». */
    private fun describe(manager: ConnectivityManager): String {
        val active = manager.getNetworkCapabilities(manager.activeNetwork) ?: return "aucune"
        return listOfNotNull(
            "Wi-Fi".takeIf { active.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) },
            "câble".takeIf { active.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) },
            "mobile".takeIf { active.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) },
            "VPN".takeIf { active.hasTransport(NetworkCapabilities.TRANSPORT_VPN) },
            "limitée".takeIf { manager.isActiveNetworkMetered },
        ).joinToString()
    }

    private val pipSupported: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    /** Android refuse les fenêtres plus allongées que 2,39 pour 1. */
    private fun ratio(width: Int, height: Int): Rational {
        val value = width.toFloat() / height
        return if (value in 0.42f..2.38f) Rational(width, height) else Rational(16, 9)
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun pipParams(): PictureInPictureParams =
        PictureInPictureParams.Builder().setAspectRatio(pipRatio).apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) setAutoEnterEnabled(pipAllowed)
        }.build()

    private fun enterPip() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !pipSupported) return
        try {
            enterPictureInPictureMode(pipParams())
        } catch (e: IllegalStateException) {
            // Fenêtre interdite pour Zappio dans les réglages d'Android.
            Log.w("Zappio", "Fenêtre flottante refusée", e)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.dataString?.let { linkChannel?.invokeMethod("open", it) }
    }

    /** Avant Android 12, c'est à nous d'ouvrir la fenêtre quand on quitte l'application. */
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (pipAllowed && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) enterPip()
    }

    override fun onPictureInPictureModeChanged(active: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(active, newConfig)
        pipChannel?.invokeMethod("changed", active)
    }

    /** Ouvre l'installateur, ou renvoie `false` après avoir ouvert le réglage qui l'autorise. */
    private fun install(apk: File): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            try {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.fromParts("package", packageName, null),
                    ),
                )
            } catch (e: ActivityNotFoundException) {
                // Certaines télés n'ont pas cet écran : à chercher dans les réglages.
                Log.w("Zappio", "Autorisation d'installer introuvable", e)
                startActivity(Intent(Settings.ACTION_SETTINGS))
            }
            return false
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NO_USER_ACTION,
                ),
        )
        return true
    }
}
