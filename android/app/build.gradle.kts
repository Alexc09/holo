import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.holo.assistant"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.holo.assistant"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Phone AI (1.1.8) runs on arm64 only (PhoneAiSupport), so the on-phone
    // libraries' other-ABI copies stay out of every APK and AAB split.
    // --target-platform and ndk.abiFilters don't drop a plugin's or an AAR's
    // jniLibs; only these excludes do (NOTES.md, holo bench).
    packaging {
        jniLibs {
            for (abi in listOf("armeabi-v7a", "x86", "x86_64")) {
                excludes += setOf(
                    "lib/$abi/libonnxruntime.so",
                    "lib/$abi/libsherpa-onnx-c-api.so",
                    "lib/$abi/libsherpa-onnx-cxx-api.so",
                    "lib/$abi/liblitertlm_jni.so",
                )
            }
        }
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // Always the upload key. Without key.properties the release build
            // fails (see the check below) instead of signing with the debug key.
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            // Native symbol tables go into the bundle (BUNDLE-METADATA) so Play
            // can symbolicate native crashes; the shipped .so files stay stripped.
            ndk {
                debugSymbolLevel = "SYMBOL_TABLE"
            }
        }
    }
}

// Fail a release build clearly when the upload key is missing. Debug builds
// don't need it.
gradle.taskGraph.whenReady {
    val isRelease = allTasks.any {
        it.project == project && it.name.contains("Release") &&
            (it.name.startsWith("assemble") || it.name.startsWith("bundle") ||
                it.name.startsWith("package") || it.name.startsWith("sign"))
    }
    if (isRelease && !keystorePropertiesFile.exists()) {
        throw GradleException(
            "Release signing: ${keystorePropertiesFile.path} is missing, so the release build " +
                "can't be signed with the upload key. Restore key.properties (and the keystore it " +
                "points to) and build again. Debug builds don't need it.",
        )
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // On-phone tags and gists (1.1.8): Google's LiteRT-LM runs LFM2.5 1.2B.
    // It ships no consumer ProGuard rules: see proguard-rules.pro.
    implementation("com.google.ai.edge.litertlm:litertlm-android:0.19.1")
}
