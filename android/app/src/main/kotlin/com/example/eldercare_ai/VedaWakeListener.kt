package com.example.eldercare_ai

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import org.vosk.Model
import org.vosk.Recognizer
import org.vosk.android.StorageService
import java.util.concurrent.Executors

/** Owns the quiet wake and command microphone streams. */
class VedaWakeListener(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.eldercare/veda_wake")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var model: Model? = null
    @Volatile private var activeSession: Int? = null
    @Volatile private var finishSession: Int? = null

    init {
        channel.setMethodCallHandler { call, reply ->
            val session = call.arguments as? Int
            if (session == null) {
                reply.error("INVALID_SESSION", "Missing wake session", null)
            } else when (call.method) {
                "start", "startCommand" -> {
                    finishSession = null
                    activeSession = session
                    val command = call.method == "startCommand"
                    worker.execute { listen(session, command) }
                    reply.success(null)
                }
                "finish" -> {
                    if (activeSession == session) finishSession = session
                    reply.success(null)
                }
                "stop" -> {
                    if (activeSession == session) activeSession = null
                    // Acknowledge after the previous audio stream releases the mic.
                    worker.execute { main.post { reply.success(null) } }
                }
                else -> reply.notImplemented()
            }
        }
    }

    @SuppressLint("MissingPermission") // Flutter requests RECORD_AUDIO before starting.
    private fun listen(session: Int, command: Boolean) {
        if (activeSession != session) return
        try {
            val speechModel = model ?: Model(
                StorageService.sync(context, "vosk-model-small-en-us-0.15", "veda-wake-model")
            ).also { model = it }
            if (activeSession != session) return

            val finalText = Recognizer(speechModel, SAMPLE_RATE.toFloat()).use { recognizer ->
                // Delays are in seconds. Leave space for pauses between clauses.
                recognizer.setEndpointerDelays(12f, 2.5f, 300f)
                val channels = AudioFormat.CHANNEL_IN_MONO
                val encoding = AudioFormat.ENCODING_PCM_16BIT
                val minBuffer = AudioRecord.getMinBufferSize(SAMPLE_RATE, channels, encoding)
                check(minBuffer > 0) { "Unsupported microphone format" }
                val audio = AudioRecord(
                    MediaRecorder.AudioSource.VOICE_RECOGNITION,
                    SAMPLE_RATE, channels, encoding, maxOf(minBuffer, 6400)
                )
                try {
                    check(audio.state == AudioRecord.STATE_INITIALIZED) { "Microphone unavailable" }
                    if (activeSession != session) return
                    audio.startRecording()
                    check(audio.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                        "Microphone did not start"
                    }
                    val samples = ShortArray(1600)
                    var previousPartial = ""
                    var completedText: String? = null
                    while (activeSession == session) {
                        if (finishSession == session) {
                            completedText = JSONObject(recognizer.finalResult).optString("text")
                            break
                        }
                        val count = audio.read(samples, 0, samples.size)
                        check(count >= 0) { "Microphone read error $count" }
                        if (count == 0) continue
                        if (recognizer.acceptWaveForm(samples, count)) {
                            val text = JSONObject(recognizer.result).optString("text")
                            if (command) {
                                completedText = text
                                break
                            }
                            if (text.isNotBlank()) emit(session, "utterance", text)
                        } else if (command) {
                            val partial = JSONObject(recognizer.partialResult).optString("partial")
                            if (partial != previousPartial) {
                                previousPartial = partial
                                emit(session, "partial", partial)
                            }
                        }
                    }
                    completedText
                } finally {
                    audio.release()
                }
            }
            if (finalText != null) {
                Log.i("VedaWake", "Command capture ended (speech=${finalText.isNotBlank()})")
                emit(session, "command", finalText)
            }
        } catch (error: Exception) {
            Log.w("VedaWake", "Wake microphone failed", error)
            emit(session, "failure", "")
        }
    }

    private fun emit(session: Int, event: String, text: String) {
        main.post {
            if (activeSession == session) {
                channel.invokeMethod(event, mapOf("session" to session, "text" to text))
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        activeSession = null
        worker.execute { model?.close() }
        worker.shutdown()
    }

    private companion object {
        const val SAMPLE_RATE = 16000
    }
}
