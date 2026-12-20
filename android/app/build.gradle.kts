import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("keystore.properties")
val hasKeystore = keystorePropertiesFile.exists()
if (hasKeystore) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.ahmed.netline"
    compileSdk = 37
    compileSdkMinor = 2 // GeckoView 162 requires compiling against API 37.2+
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.ahmed.netline"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            abiFilters += "arm64-v8a"
        }
    }

    signingConfigs {
        if (hasKeystore) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    androidResources {
        // Xray geo assets unused by Netline configs (docs/vpn.md)
        ignoreAssetsPattern = "geoip.dat:geosite.dat:geoip-only-cn-private.dat"
    }

    packaging {
        jniLibs {
            // Compress native libs in the APK (Gecko+Xray are huge stored);
            // installer extracts them. Keeps download near ~120MB.
            useLegacyPackaging = true
            excludes += listOf(
                "lib/armeabi-v7a/**",
                "lib/x86/**",
                "lib/x86_64/**",
            )
        }
        resources {
            excludes += listOf("META-INF/*.SF", "META-INF/*.DSA", "META-INF/*.RSA")
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // Mozilla GeckoView — the Firefox engine. No Chromium/WebView anywhere.
    implementation("org.mozilla.geckoview:geckoview:162.0.20261214154921")
    implementation("androidx.biometric:biometric:1.1.0")
    implementation("androidx.core:core-ktx:1.15.0")
    // QR scanner: CameraX preview/analysis + ZXing decoding (Apache-2.0).
    implementation("androidx.camera:camera-core:1.7.0")
    implementation("androidx.camera:camera-camera2:1.7.0")
    implementation("androidx.camera:camera-lifecycle:1.7.0")
    implementation("androidx.camera:camera-view:1.7.0")
    implementation("androidx.activity:activity-ktx:1.11.0")
    implementation("com.google.zxing:core:3.5.4")
    // Xray core (AndroidLibXrayLite v26.12.11, LGPL-3.0 wrapper / MPL-2.0 core) — see docs/vpn.md
    implementation(files("libs/libv2ray.aar"))
}

flutter {
    source = "../.."
}
