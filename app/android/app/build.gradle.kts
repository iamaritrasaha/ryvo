import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// External release signing properties (kept outside the repository).
// Order: RYVO_KEY_PROPERTIES env var -> ~/.ryvo-keys/key.properties -> app/android/key.properties (gitignored).
val keyPropertiesPath: String? = System.getenv("RYVO_KEY_PROPERTIES")
val externalKeyFile = file(
    if (!keyPropertiesPath.isNullOrBlank()) keyPropertiesPath
    else "${System.getProperty("user.home")}/.ryvo-keys/key.properties"
)
val localKeyFile = rootProject.file("key.properties")
val keystorePropertiesFile = if (externalKeyFile.exists()) externalKeyFile else localKeyFile
val keystoreProperties = Properties()
val hasReleaseKeystore = keystorePropertiesFile.exists()
if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.iamaritrasaha.ryvo"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.iamaritrasaha.ryvo"
        minSdk = maxOf(flutter.minSdkVersion, 23)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                val storePath = keystoreProperties.getProperty("storeFile")
                    ?: error("Missing storeFile in ${keystorePropertiesFile.absolutePath}")
                storeFile = file(storePath)
                storePassword = keystoreProperties.getProperty("storePassword")
                    ?: error("Missing storePassword in ${keystorePropertiesFile.absolutePath}")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                    ?: error("Missing keyAlias in ${keystorePropertiesFile.absolutePath}")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                    ?: error("Missing keyPassword in ${keystorePropertiesFile.absolutePath}")
            }
        }
    }

    buildTypes {
        release {
            if (hasReleaseKeystore) {
                signingConfig = signingConfigs.getByName("release")
            }
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

gradle.taskGraph.whenReady {
    val wantsRelease = allTasks.any {
        it.name.contains("Release", ignoreCase = false) &&
            (it.name.startsWith("assemble") || it.name.startsWith("bundle"))
    }
    if (wantsRelease && !hasReleaseKeystore) {
        throw GradleException(
            "Release keystore not found. Expected key.properties at " +
                "${externalKeyFile.absolutePath} (or set RYVO_KEY_PROPERTIES)."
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
