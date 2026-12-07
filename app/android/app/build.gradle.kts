plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.chownyourlife.noxray"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "io.github.chownyourlife.noxray"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // NoDelay's Xray core (libxray.so) and its geo files, from `tool/build_core.sh android`.
    sourceSets.getByName("main") {
        jniLibs.srcDir("../../build/core/android/jniLibs")
        assets.srcDir("../../build/core/android/assets")
    }
    // Compressed in the APK (about a third of the size) and unpacked on install: the APK is downloaded, often on slow links.
    packaging.jniLibs.useLegacyPackaging = true

    // Releases are signed with NoXray's own key, so a new version installs over the old one. CI passes
    // it in from repository secrets; without these variables, release builds use the debug key.
    val keystore = System.getenv("NOXRAY_KEYSTORE")
    signingConfigs {
        if (keystore != null) {
            create("release") {
                storeFile = file(keystore)
                storePassword = System.getenv("NOXRAY_KEYSTORE_PASSWORD")
                keyAlias = "noxray"
                keyPassword = System.getenv("NOXRAY_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (keystore != null) "release" else "debug")
        }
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
