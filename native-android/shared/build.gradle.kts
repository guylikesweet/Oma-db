plugins {
    id("org.jetbrains.kotlin.multiplatform")
    id("com.android.kotlin.multiplatform.library")
}

kotlin {
    android {
        namespace = "com.omagroup.salesapp.shared"
        compileSdk {
            version = release(37) { minorApiLevel = 1 }
        }
        minSdk = 34
        withHostTest {
            isIncludeAndroidResources = true
        }
    }

    iosArm64().binaries.framework { baseName = "OmaSalesShared"; isStatic = true }
    iosSimulatorArm64().binaries.framework { baseName = "OmaSalesShared"; isStatic = true }
    iosX64().binaries.framework { baseName = "OmaSalesShared"; isStatic = true }

    sourceSets {
        commonMain.dependencies {
        }
        commonTest.dependencies {
            implementation(kotlin("test"))
        }
    }
}
