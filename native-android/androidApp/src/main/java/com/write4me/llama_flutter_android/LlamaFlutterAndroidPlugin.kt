package com.write4me.llama_flutter_android

/**
 * Minimal native entry point for the pinned llama.cpp JNI library.
 * This class intentionally has no Flutter dependency; the same JNI symbols
 * are used by the native Android client.
 */
internal class LlamaFlutterAndroidPlugin {
    companion object {
        val nativeLibAvailable: Boolean = try {
            System.loadLibrary("llama_jni")
            true
        } catch (_: Throwable) {
            false
        }
    }

    external fun nativeLoadModel(
        path: String,
        nThreads: Long,
        contextSize: Long,
        nGpuLayers: Long,
        progressCallback: (Double) -> Unit
    )

    external fun nativeGenerate(
        prompt: String,
        maxTokens: Long,
        temperature: Double,
        topP: Double,
        topK: Long,
        minP: Double,
        typicalP: Double,
        repeatPenalty: Double,
        frequencyPenalty: Double,
        presencePenalty: Double,
        repeatLastN: Long,
        mirostat: Long,
        mirostatTau: Double,
        mirostatEta: Double,
        seed: Long,
        penalizeNewline: Boolean,
        tokenCallback: (String) -> Unit
    )

    external fun nativeStop()
    external fun nativeFreeModel()
    external fun nativeGetTokensUsed(): Int
    external fun nativeGetContextSize(): Int
    external fun nativeClearContext()
    external fun nativeSetSystemPromptLength(length: Int)
    external fun nativeDetectGpu(outStats: LongArray): String?
}
