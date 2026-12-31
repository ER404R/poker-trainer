import java.io.File

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing is env-driven only and never falls back to the debug key.
// `python3 tool/signing.py init` creates .release-private/ (keystore plus
// credentials.json); the release script exports these four values from it.
fun envValue(name: String): String? =
    System.getenv(name)?.trim()?.takeIf { it.isNotEmpty() }

val envKeystorePath = envValue("ANDROID_KEYSTORE_PATH")
val envStorePassword = envValue("ANDROID_STORE_PASSWORD")
val envKeyPassword = envValue("ANDROID_KEY_PASSWORD")
val envKeyAlias = envValue("ANDROID_KEY_ALIAS")

// Relative keystore paths resolve from the repository root, where
// tool/signing.py stores .release-private/.
val repoRoot = rootDir.parentFile ?: rootDir
val releaseKeystore = envKeystorePath?.let { raw ->
    val direct = File(raw)
    if (direct.isAbsolute) direct else File(repoRoot, raw)
}

val missingReleaseCredentials = buildList {
    if (releaseKeystore == null || !releaseKeystore.isFile) add("ANDROID_KEYSTORE_PATH")
    if (envStorePassword == null) add("ANDROID_STORE_PASSWORD")
    if (envKeyPassword == null) add("ANDROID_KEY_PASSWORD")
    if (envKeyAlias == null) add("ANDROID_KEY_ALIAS")
}

android {
    namespace = "dev.offlinestudy.poker_trainer"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.offlinestudy.poker_trainer"
        // Avoid packaging stray plugin libraries for unsupported architectures.
        // Keep emulator debug builds multi-ABI.
        if (project.findProperty("target-platform") == "android-arm64") {
            ndk {
                abiFilters.clear()
                abiFilters.add("arm64-v8a")
            }
        }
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

    signingConfigs {
        if (releaseKeystore != null && envStorePassword != null && envKeyPassword != null && envKeyAlias != null) {
            create("release") {
                storeFile = releaseKeystore
                storePassword = envStorePassword
                keyPassword = envKeyPassword
                keyAlias = envKeyAlias
            }
        }
    }

    buildTypes {
        release {
            if (releaseKeystore != null && envStorePassword != null && envKeyPassword != null && envKeyAlias != null) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                // Debug and test tasks do not need signing credentials, so
                // only fail tasks that actually build a release variant.
                tasks.matching { it.name.contains("Release") }.configureEach {
                    doFirst {
                        error(
                            "Release signing credentials missing: ${missingReleaseCredentials.joinToString(", ")}. " +
                                "Run `python3 tool/signing.py init`, then export ANDROID_KEYSTORE_PATH, " +
                                "ANDROID_STORE_PASSWORD, ANDROID_KEY_PASSWORD and ANDROID_KEY_ALIAS."
                        )
                    }
                }
            }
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
