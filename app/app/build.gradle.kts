plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.lemonnative.app"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.lemonnative.app"
        minSdk = 28            // libvulkan.so do sistema + dlopen de code
        targetSdk = 35
        versionCode = 1
        versionName = "0.1.0"
        // ABI alvo: arm64 (Adreno/Turnip). x86_64 p/ emulador opcional.
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }

    // Empacotamento legado: permite dlopen de .so em app storage (drivers/DXVK).
    packaging { jniLibs { useLegacyPackaging = true } }

    buildTypes {
        release {
            isMinifyEnabled = false
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }
    buildFeatures { compose = true }

    // Libs nativas de port vêm do build Zig (zig-out/android/<abi>/) para jniLibs.
    sourceSets["main"].jniLibs.srcDirs("src/main/jniLibs", "../../zig-out/android")
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2024.10.01")
    implementation(composeBom)
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
}
