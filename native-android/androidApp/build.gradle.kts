plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

val omaApiBaseUrl = providers.gradleProperty("omaApiBaseUrl").orNull?.takeIf { it.isNotBlank() } ?: "https://oma-db.onrender.com/api"
val omaVersionCode = providers.gradleProperty("omaVersionCode").orNull?.toIntOrNull() ?: 32
val allowProductionWrites = providers.gradleProperty("omaAllowProductionWrites").orNull?.toBooleanStrictOrNull() ?: false
val fcmApiKey = providers.environmentVariable("FCM_API_KEY").orElse("").get()
val fcmAppId = providers.environmentVariable("FCM_APP_ID").orElse("").get()
val fcmSenderId = providers.environmentVariable("FCM_MESSAGING_SENDER_ID").orElse("").get()
val fcmProjectId = providers.environmentVariable("FCM_PROJECT_ID").orElse("").get()
val releaseKeystore = providers.environmentVariable("OMA_RELEASE_KEYSTORE").orNull
val releaseStorePassword = providers.environmentVariable("ANDROID_KEYSTORE_PASSWORD").orNull
val releaseKeyAlias = providers.environmentVariable("ANDROID_KEY_ALIAS").orNull
val releaseKeyPassword = providers.environmentVariable("ANDROID_KEY_PASSWORD").orNull

fun String.asBuildConfigString(): String =
    "\\"\\" + replace("\\\\", "\\\\\\\\").replace("\\\"","\\\\\\\"") + "\\"\\""

android {
    ndkVersion = "27.0.12077973"
    namespace = "com.omagroup.salesapp.preview"
    compileSdk {
        version = release(37) { minorApiLevel = 1 }
    }

    defaultConfig {
        applicationId = "com.omagroup.salesapp"
        minSdk = 34
        targetSdk = 36
        versionCode = omaVersionCode
        versionName = "0.4.0"
        buildConfigField("String", "OMA_API_BASE_URL", omaApiBaseUrl.asBuildConfigString())
        buildConfigField("boolean", "OMA_ALLOW_PRODUCTION_WRITES", allowProductionWrites.toString())
        buildConfigField("String", "FCM_API_KEY", fcmApiKey.asBuildConfigString())
        buildConfigField("String", "FCM_APP_ID", fcmAppId.asBuildConfigString())
        buildConfigField("String", "FCM_MESSAGING_SENDER_ID", fcmSenderId.asBuildConfigString())
        buildConfigField("String", "FCM_PROJECT_ID", fcmProjectId.asBuildConfigString())
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        ndk { abiFilters.addAll(listOf("arm64-v8a", "x86_64")) }
        externalNativeBuild { cmake { cppFlags += listOf("-std=c++17") } }
    }

    signingConfigs {
        create("release") {
            storeFile = file(releaseKeystore ?: "missing-release-keystore.jks")
            storePassword = releaseStorePassword.orEmpty()
            keyAlias = releaseKeyAlias.orEmpty()
            keyPassword = releaseKeyPassword.orEmpty()
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
        }
        release {
            signingConfig = signingConfigs.getByName("release")
            isDebuggable = false
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
    }
}

dependencies {
    implementation(project(":shared"))

    val composeBom = platform("androidx.compose:compose-bom:2026.12.00")
    implementation(composeBom)
    androidTestImplementation(composeBom)

    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("androidx.biometric:biometric:1.1.0")
    implementation("androidx.fragment:fragment-ktx:1.8.9")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.11.1")
    implementation("androidx.work:work-runtime-ktx:2.10.0")
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("com.google.firebase:firebase-messaging:24.1.0")

    debugImplementation("androidx.compose.ui:ui-tooling")
    debugImplementation("androidx.compose.ui:ui-test-manifest")

    testImplementation(composeBom)
    testImplementation("junit:junit:4.13.2")
    testImplementation("androidx.test:core:1.6.1")
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
    testImplementation("org.robolectric:robolectric:4.18.1")
    testImplementation("androidx.compose.ui:ui-test-junit4")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.test:core:1.6.1")
    androidTestImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
    androidTestImplementation("androidx.test.espresso:espresso-core:3.7.0")
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
}
