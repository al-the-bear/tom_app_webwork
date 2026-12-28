import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The release key is kept outside every repository: the properties file
// named by TOM_WEBWORK_ANDROID_SIGNING, else ~/.tom/android/tom_webwork_mobile.properties
// (storeFile, storePassword, keyAlias, keyPassword). Without it a release
// build is signed with the debug key, which is fine for development and
// never published.
val signingFile = file(
    System.getenv("TOM_WEBWORK_ANDROID_SIGNING")
        ?: "${System.getProperty("user.home")}/.tom/android/tom_webwork_mobile.properties"
)
val signing = Properties().apply {
    if (signingFile.exists()) load(FileInputStream(signingFile))
}

android {
    namespace = "de.kyaw.tom_webwork_mobile"
    // flutter_local_notifications and androidx.core compile against Android
    // 37; compiling against it changes no runtime behaviour (targetSdk does).
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications uses java.time on Android 8.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "de.kyaw.tomWebworkApp"
        // Android 8.0, the lowest version Webwork supports.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (signingFile.exists()) {
            create("release") {
                storeFile = file(signing.getProperty("storeFile"))
                storePassword = signing.getProperty("storePassword")
                keyAlias = signing.getProperty("keyAlias")
                keyPassword = signing.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (signingFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    // FileProvider: a file handed to another app as a content URI it may
    // write to (Open in another app, OR-12).
    implementation("androidx.core:core:1.17.0")
}
