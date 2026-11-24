package com.memoryvoice.app

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.MethodChannel
import org.xmlpull.v1.XmlPullParser
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 【诊断专用·只读】直接调用 Android 原生 API 检查语音识别能力。
 *
 * 不参与录音 / 转写主流程，不改动现有识别架构：
 *  - 静态检查：A isRecognitionAvailable / B isOnDeviceRecognitionAvailable /
 *    C 权限 / D RecognitionService 查询 / E 能否创建 recognizer / F 语言列表 / G 中文
 *  - 动态试验：H 真实起一次识别，收集回调与错误码（普通在线 与 端侧离线 分开跑）
 *
 * 结果以 Map 返回给 Flutter，日志一并带回，便于整段复制。
 */
class AsrDiagnostics(private val context: Context) {

    private val main = Handler(Looper.getMainLooper())
    private val logs = mutableListOf<String>()
    private val startedAt = System.currentTimeMillis()

    private fun log(msg: String) {
        val stamp = SimpleDateFormat("HH:mm:ss.SSS", Locale.US).format(Date())
        logs += "[$stamp +${System.currentTimeMillis() - startedAt}ms] $msg"
    }

    companion object {
        private const val ACTION_RECOGNITION_SERVICE = "android.speech.RecognitionService"
        private const val META_DATA_SPEECH = "android.speech"
        private val LOCALE_RE = Regex("^[a-zA-Z]{2,3}([-_][A-Za-z0-9]{2,8})*$")

        fun errorName(code: Int): String = when (code) {
            SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "ERROR_NETWORK_TIMEOUT(1 网络超时)"
            SpeechRecognizer.ERROR_NETWORK -> "ERROR_NETWORK(2 网络错误)"
            SpeechRecognizer.ERROR_AUDIO -> "ERROR_AUDIO(3 录音出错)"
            SpeechRecognizer.ERROR_SERVER -> "ERROR_SERVER(4 服务端错误)"
            SpeechRecognizer.ERROR_CLIENT -> "ERROR_CLIENT(5 客户端错误)"
            SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "ERROR_SPEECH_TIMEOUT(6 没听到说话)"
            SpeechRecognizer.ERROR_NO_MATCH -> "ERROR_NO_MATCH(7 没匹配到)"
            SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "ERROR_RECOGNIZER_BUSY(8 识别器忙)"
            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "ERROR_INSUFFICIENT_PERMISSIONS(9 权限不足)"
            SpeechRecognizer.ERROR_SERVER_DISCONNECTED -> "ERROR_SERVER_DISCONNECTED(11 服务断开)"
            SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED -> "ERROR_LANGUAGE_NOT_SUPPORTED(12 不支持该语言)"
            SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> "ERROR_LANGUAGE_UNAVAILABLE(13 语言资源不可用)"
            SpeechRecognizer.ERROR_TOO_MANY_REQUESTS -> "ERROR_TOO_MANY_REQUESTS(14 请求过多)"
            SpeechRecognizer.ERROR_CANNOT_CHECK_SUPPORT -> "ERROR_CANNOT_CHECK_SUPPORT(15 无法检查支持性)"
            SpeechRecognizer.ERROR_CANNOT_LISTEN_TO_DOWNLOAD_EVENTS -> "ERROR_CANNOT_LISTEN_TO_DOWNLOAD_EVENTS(16 无法监听下载)"
            else -> "ERROR_UNKNOWN($code)"
        }

        private fun isLanguageError(code: Int?): Boolean =
            code == SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED ||
                code == SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE
    }

    // ───────────────────────────── 入口 ─────────────────────────────

    fun run(result: MethodChannel.Result) {
        val out = linkedMapOf<String, Any?>()
        try {
            out["device"] = deviceInfo()
            log("=== Android ASR 原生诊断开始 ===")
            log("设备: ${Build.MANUFACTURER} ${Build.MODEL}, Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})")

            // A. 系统是否报告"有识别服务可用"
            val recognitionAvailable = try {
                SpeechRecognizer.isRecognitionAvailable(context)
            } catch (t: Throwable) {
                log("A 抛异常: ${t.javaClass.simpleName}: ${t.message}")
                false
            }
            log("A isRecognitionAvailable = $recognitionAvailable")
            out["A_isRecognitionAvailable"] = recognitionAvailable

            // B. 端侧离线识别是否可用（API 31+）
            var onDeviceAvailable: Boolean? = null
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                onDeviceAvailable = try {
                    SpeechRecognizer.isOnDeviceRecognitionAvailable(context)
                } catch (t: Throwable) {
                    log("B 抛异常: ${t.javaClass.simpleName}: ${t.message}")
                    null
                }
                log("B isOnDeviceRecognitionAvailable = $onDeviceAvailable")
            } else {
                log("B 跳过：API ${Build.VERSION.SDK_INT} < 31，无端侧识别接口")
            }
            out["B_isOnDeviceRecognitionAvailable"] = onDeviceAvailable

            // C. 权限：清单是否声明 + 运行时是否已授权
            val permissionDeclared = isPermissionDeclared(Manifest.permission.RECORD_AUDIO)
            val permissionGranted = isPermissionGranted(Manifest.permission.RECORD_AUDIO)
            log("C RECORD_AUDIO 清单声明 = $permissionDeclared, 运行时授权 = $permissionGranted")
            out["C_permissionDeclared"] = permissionDeclared
            out["C_permissionGranted"] = permissionGranted

            // D. Android 11+ 能否发现系统 RecognitionService
            val services = queryRecognitionServices()
            val defaultService = readDefaultRecognitionService()
            log("D 查询到 ${services.size} 个 RecognitionService；系统默认 = ${defaultService ?: "未设置"}")
            out["D_recognitionServiceCount"] = services.size
            out["D_services"] = services
            out["D_defaultService"] = defaultService

            // F. 从服务元数据里读支持的语言列表
            val languages = collectLanguages()
            log("F 语言列表 ${languages.size} 个: ${languages.take(40).joinToString(", ")}${if (languages.size > 40) " ..." else ""}")
            out["F_languages"] = languages

            // G. 是否包含中文
            val zh = languages.filter {
                val l = it.replace('_', '-').lowercase(Locale.US)
                l.startsWith("zh") || l.contains("cmn") || l.contains("yue")
            }
            log("G 中文条目 ${zh.size} 个: ${zh.joinToString(", ").ifEmpty { "无" }}")
            out["G_zhLanguages"] = zh
            out["G_zhSupported"] = when {
                zh.isNotEmpty() -> true
                languages.isEmpty() -> null // 列表读不到，不能据此判定不支持中文
                else -> false
            }

            // E. 能否创建普通 SpeechRecognizer
            val created = try {
                val r = SpeechRecognizer.createSpeechRecognizer(context)
                val ok = r != null
                runCatching { r?.destroy() }
                ok
            } catch (t: Throwable) {
                log("E 创建失败: ${t.javaClass.simpleName}: ${t.message}")
                false
            }
            log("E 普通 SpeechRecognizer 可创建 = $created")
            out["E_canCreateRecognizer"] = created

            // H. 真实起一次识别
            val specs = buildTestSpecs(recognitionAvailable, onDeviceAvailable)
            if (specs.isEmpty()) {
                log("H 跳过：没有可测的识别路径（A=${recognitionAvailable}, B=${onDeviceAvailable}）")
                out["H_tests"] = emptyList<Map<String, Any?>>()
                out["logs"] = logs
                out["verdicts"] = verdicts(recognitionAvailable, onDeviceAvailable, permissionDeclared,
                    permissionGranted, services.size, languages, zh, emptyList())
                result.success(out)
                return
            }

            val collected = mutableListOf<Map<String, Any?>>()
            runNext(specs, 0, collected) {
                out["H_tests"] = collected
                out["logs"] = logs
                out["verdicts"] = verdicts(recognitionAvailable, onDeviceAvailable, permissionDeclared,
                    permissionGranted, services.size, languages, zh, collected)
                log("=== 诊断结束 ===")
                result.success(out)
            }
        } catch (t: Throwable) {
            log("诊断整体异常: ${t.javaClass.simpleName}: ${t.message}")
            out["logs"] = logs
            out["fatal"] = "${t.javaClass.simpleName}: ${t.message}"
            result.success(out)
        }
    }

    // ─────────────────────────── 静态检查 ───────────────────────────

    private fun deviceInfo(): Map<String, Any?> = linkedMapOf(
        "manufacturer" to Build.MANUFACTURER,
        "brand" to Build.BRAND,
        "model" to Build.MODEL,
        "sdkInt" to Build.VERSION.SDK_INT,
        "release" to Build.VERSION.RELEASE,
        "packageName" to context.packageName,
        "appVersion" to runCatching {
            val pm = context.packageManager
            val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(0L))
            } else {
                pm.getPackageInfo(context.packageName, 0)
            }
            info.versionName
        }.getOrNull()
    )

    private fun isPermissionDeclared(permission: String): Boolean = runCatching {
        val pm = context.packageManager
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageInfo(
                context.packageName,
                PackageManager.PackageInfoFlags.of(PackageManager.GET_PERMISSIONS.toLong())
            )
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
        }
        info.requestedPermissions?.contains(permission) == true
    }.getOrElse {
        log("C 读取清单权限失败: ${it.javaClass.simpleName}: ${it.message}")
        false
    }

    private fun isPermissionGranted(permission: String): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }

    private fun queryRecognitionServices(): List<Map<String, Any?>> {
        val pm = context.packageManager
        val intent = Intent(ACTION_RECOGNITION_SERVICE)
        val resolves = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.queryIntentServices(intent, PackageManager.ResolveInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                pm.queryIntentServices(intent, 0)
            }
        }.getOrElse {
            log("D 查询异常: ${it.javaClass.simpleName}: ${it.message}")
            emptyList()
        }

        return resolves.mapNotNull { ri ->
            val si = ri.serviceInfo ?: return@mapNotNull null
            linkedMapOf<String, Any?>(
                "component" to "${si.packageName}/${si.name}",
                "appLabel" to runCatching { si.applicationInfo?.loadLabel(pm)?.toString() }.getOrNull(),
                "enabled" to si.enabled,
                "exported" to si.exported,
                "permission" to si.permission
            )
        }
    }

    private fun readDefaultRecognitionService(): String? = runCatching {
        Settings.Secure.getString(context.contentResolver, "voice_recognition_service")
    }.getOrNull()

    private fun collectLanguages(): List<String> {
        val pm = context.packageManager
        val intent = Intent(ACTION_RECOGNITION_SERVICE)
        val resolves = runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.queryIntentServices(intent, PackageManager.ResolveInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                pm.queryIntentServices(intent, 0)
            }
        }.getOrElse { emptyList() }

        val found = linkedSetOf<String>()
        for (ri in resolves) {
            val si = ri.serviceInfo ?: continue
            val resId = si.metaData?.getInt(META_DATA_SPEECH) ?: 0
            if (resId == 0) {
                log("F ${si.name} 没有 $META_DATA_SPEECH 元数据，读不到语言列表")
                continue
            }
            try {
                val res = pm.getResourcesForApplication(si.packageName)
                val parser = res.getXml(resId)
                var event = parser.eventType
                while (event != XmlPullParser.END_DOCUMENT) {
                    if (event == XmlPullParser.START_TAG) {
                        val tag = parser.name
                        if (tag != null && (tag.equals("lang", true) || tag.equals("language", true))) {
                            val text = parser.nextText()?.trim()
                            if (!text.isNullOrEmpty()) found += text
                        } else if (parser.attributeCount > 0) {
                            for (i in 0 until parser.attributeCount) {
                                val v = parser.getAttributeValue(i)?.trim() ?: continue
                                if (LOCALE_RE.matches(v)) found += v
                            }
                        }
                    }
                    event = parser.next()
                }
            } catch (t: Throwable) {
                log("F 解析 ${si.packageName} 的语言列表失败: ${t.javaClass.simpleName}: ${t.message}")
            }
        }
        return found.toList()
    }

    // ─────────────────────────── 动态识别 ───────────────────────────

    private data class TestSpec(
        val id: String,
        val label: String,
        val onDevice: Boolean,
        val intent: Intent,
        val timeoutMs: Long = 12_000L
    )

    private fun buildTestSpecs(recognitionAvailable: Boolean, onDeviceAvailable: Boolean?): List<TestSpec> {
        val specs = mutableListOf<TestSpec>()

        // H1 普通（在线/系统默认服务）+ 指定 zh-CN
        specs += TestSpec(
            id = "H1",
            label = "普通 SpeechRecognizer + zh-CN",
            onDevice = false,
            intent = recognizeIntent("zh-CN", preferOffline = false)
        )

        // H2 普通 + 不指定语言（区分"中文不支持"和"整个服务挂了"）
        specs += TestSpec(
            id = "H2",
            label = "普通 SpeechRecognizer + 系统默认语言",
            onDevice = false,
            intent = recognizeIntent(null, preferOffline = false)
        )

        // H3 普通 + 强制离线优先（看在线/离线是不是两套引擎）
        specs += TestSpec(
            id = "H3",
            label = "普通 SpeechRecognizer + prefer offline（zh-CN）",
            onDevice = false,
            intent = recognizeIntent("zh-CN", preferOffline = true)
        )

        // H4 端侧 recognizer（API 31+ 且系统报告可用）+ zh-CN
        if (onDeviceAvailable == true && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            specs += TestSpec(
                id = "H4",
                label = "端侧 SpeechRecognizer（createOnDevice）+ zh-CN",
                onDevice = true,
                intent = recognizeIntent("zh-CN", preferOffline = true)
            )
        }

        if (!recognitionAvailable && onDeviceAvailable != true) {
            log("H 提示：A 为 false 且端侧不可用，仍会尝试起一次识别以拿真实错误码")
        }
        return specs
    }

    private fun recognizeIntent(language: String?, preferOffline: Boolean): Intent =
        Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM
            )
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
            if (language != null) putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
            if (preferOffline) putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, context.packageName)
        }

    private fun runNext(
        specs: List<TestSpec>,
        index: Int,
        collected: MutableList<Map<String, Any?>>,
        done: () -> Unit
    ) {
        if (index >= specs.size) {
            done()
            return
        }
        val spec = specs[index]
        executeTest(spec) { entry ->
            collected += entry
            log("H[${spec.id}] => ${entry["summary"]}")
            // 顺序执行，每次间隔 400ms，避免上一个识别器还没释放
            main.postDelayed({ runNext(specs, index + 1, collected, done) }, 400L)
        }
    }

    private fun executeTest(spec: TestSpec, onDone: (Map<String, Any?>) -> Unit) {
        val entry = linkedMapOf<String, Any?>(
            "id" to spec.id,
            "label" to spec.label,
            "onDevice" to spec.onDevice,
            "language" to (spec.intent.getStringExtra(RecognizerIntent.EXTRA_LANGUAGE) ?: "系统默认"),
            "preferOffline" to spec.intent.getBooleanExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, false)
        )
        val events = mutableListOf<String>()
        val finishedFlag = AtomicBoolean(false)
        var recognizer: SpeechRecognizer? = null
        var timeoutRunnable: Runnable? = null
        val t0 = System.currentTimeMillis()

        fun finish(exception: String? = null) {
            if (!finishedFlag.compareAndSet(false, true)) return
            timeoutRunnable?.let { main.removeCallbacks(it) }
            entry["events"] = events
            entry["elapsedMs"] = System.currentTimeMillis() - t0
            if (exception != null) entry["exception"] = exception
            val code = entry["errorCode"] as? Int
            entry["summary"] = when {
                exception != null -> "异常：$exception"
                code != null -> "错误 ${errorName(code)}"
                entry["resultText"] != null -> "识别成功：" + (entry["resultText"] as String)
                entry["timeout"] == true -> "超时：${spec.timeoutMs}ms 内没有任何回调结果"
                else -> "结束（无结果）"
            }
            runCatching { recognizer?.destroy() }
            log("H[${spec.id}] 结束，用时 ${entry["elapsedMs"]}ms，事件: ${events.joinToString(" | ")}")
            onDone(entry)
        }

        val listener = object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) {
                events += "onReadyForSpeech"
            }

            override fun onBeginningOfSpeech() {
                events += "onBeginningOfSpeech"
            }

            override fun onRmsChanged(rmsdB: Float) {
                // 只记一次，避免刷屏
                if (events.none { it.startsWith("onRmsChanged") }) {
                    events += "onRmsChanged(首帧 ${"%.2f".format(Locale.US, rmsdB)}dB)"
                }
            }

            override fun onBufferReceived(buffer: ByteArray?) {
                events += "onBufferReceived(${buffer?.size ?: 0} bytes)"
            }

            override fun onEndOfSpeech() {
                events += "onEndOfSpeech"
            }

            override fun onError(error: Int) {
                entry["errorCode"] = error
                entry["errorName"] = errorName(error)
                events += "onError($error ${errorName(error)})"
                finish()
            }

            override fun onResults(results: Bundle?) {
                val list = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    ?: arrayListOf<String>()
                entry["confidences"] = results?.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)?.toList()
                entry["resultText"] = list.firstOrNull() ?: ""
                entry["resultCount"] = list.size
                events += "onResults(${list.size} 条)"
                finish()
            }

            override fun onPartialResults(partialResults: Bundle?) {
                val list = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    ?: arrayListOf<String>()
                val text = list.firstOrNull() ?: return
                if (events.none { it.startsWith("onPartialResults") }) {
                    events += "onPartialResults(\"${text.take(40)}\")"
                }
            }

            override fun onEvent(eventType: Int, params: Bundle?) {
                events += "onEvent($eventType)"
            }
        }

        try {
            recognizer = if (spec.onDevice) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
                } else {
                    null
                }
            } else {
                SpeechRecognizer.createSpeechRecognizer(context)
            }
            if (recognizer == null) {
                finish("创建 recognizer 返回 null")
                return
            }
            recognizer.setRecognitionListener(listener)

            timeoutRunnable = Runnable {
                if (!finishedFlag.get()) {
                    entry["timeout"] = true
                    events += "timeout(${spec.timeoutMs}ms)"
                    finish()
                }
            }
            timeoutRunnable?.let { main.postDelayed(it, spec.timeoutMs) }

            recognizer.startListening(spec.intent)
            log("H[${spec.id}] startListening（${spec.label}）")
        } catch (t: Throwable) {
            finish("${t.javaClass.simpleName}: ${t.message}")
        }
    }

    // ─────────────────────────── 结论分类 ───────────────────────────

    private fun verdicts(
        recognitionAvailable: Boolean,
        onDeviceAvailable: Boolean?,
        permissionDeclared: Boolean,
        permissionGranted: Boolean,
        serviceCount: Int,
        languages: List<String>,
        zh: List<String>,
        tests: List<Map<String, Any?>>
    ): Map<String, Any?> {
        val codes = tests.mapNotNull { it["errorCode"] as? Int }.distinct()
        val languageErrors = codes.filter { isLanguageError(it) }
        val otherErrors = codes.filterNot { isLanguageError(it) }
        val anySuccess = tests.any { (it["resultText"] as? String)?.isNotEmpty() == true }
        val anyTimeout = tests.any { it["timeout"] == true }

        val tags = mutableListOf<String>()
        if (!permissionDeclared || !permissionGranted) tags += "permission"
        if (!recognitionAvailable && serviceCount == 0) tags += "no_recognition_service"
        if (!recognitionAvailable && serviceCount > 0) tags += "service_present_but_unavailable"
        if (recognitionAvailable && serviceCount == 0) tags += "visibility_or_query_issue"
        if (languages.isEmpty()) tags += "language_list_unreadable"
        if (languageErrors.isNotEmpty()) tags += "zh_or_language_unsupported"
        if (otherErrors.isNotEmpty()) tags += "recognition_runtime_error"
        if (anySuccess) tags += "recognition_works"
        if (anyTimeout) tags += "no_callbacks_timeout"
        if (onDeviceAvailable == true) tags += "on_device_api_available"

        log("结论标签: ${tags.joinToString(", ")}")

        return linkedMapOf(
            "tags" to tags,
            "errorCodes" to codes.map { linkedMapOf("code" to it, "name" to errorName(it)) },
            "anySuccess" to anySuccess,
            "anyTimeout" to anyTimeout,
            "languageErrors" to languageErrors,
            "otherErrors" to otherErrors,
            "zhFromLanguageList" to (zh.isNotEmpty()),
            "hint" to buildString {
                if (!permissionGranted) append("录音权限未授权，识别必然拿不到音频；先授权再重测。")
                if (tags.contains("no_recognition_service")) append("系统未发现任何 RecognitionService：可能是设备确实没有识别服务，或 Android 11+ 可见性/查询声明问题。")
                if (tags.contains("service_present_but_unavailable")) append("存在识别服务但 isRecognitionAvailable=false：服务被禁用/未启用。")
                if (tags.contains("language_list_unreadable")) append("语言列表读不到（元数据解析失败）：不能由此判断不支持中文。")
                if (languageErrors.isNotEmpty()) append("识别返回语言错误码 12/13：该服务不支持/未下载对应语言。")
                if (otherErrors.isNotEmpty()) append("识别有非语言类错误码，看 H 段每次的事件与错误。")
                if (anySuccess) append("至少一条识别成功，说明服务可用，问题可能在语言或调用参数。")
            }
        )
    }
}

