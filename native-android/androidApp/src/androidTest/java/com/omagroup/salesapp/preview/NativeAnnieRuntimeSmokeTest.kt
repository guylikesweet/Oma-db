package com.omagroup.salesapp.preview

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.write4me.llama_flutter_android.LlamaFlutterAndroidPlugin
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NativeAnnieRuntimeSmokeTest {
    @Test
    fun pinnedLlamaCppJniLibraryIsPackagedForThisAndroidAbi() {
        assertTrue(
            "libllama_jni.so must be packaged for the emulator/device ABI for the target Android device ABI before Annie can run.",
            LlamaFlutterAndroidPlugin.nativeLibAvailable
        )
    }
}
