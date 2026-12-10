import java.util.Properties
import java.io.FileInputStream
import java.net.URI
import java.security.MessageDigest
import java.util.HexFormat

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

android {
    namespace = "com.example.eldercare_ai"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    signingConfigs {
        create("release") {
            storeFile = keystoreProperties["storeFile"]?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.eldercare_ai"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.exists()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")
    implementation("com.alphacephei:vosk-android:0.3.75")
}

// Bundle the verified model in the APK so wake detection works offline.
val wakeModelName = "vosk-model-small-en-us-0.15"
val wakeModelChecksum = "30f26242c4eb449f948e42cb302dd7a686cb29a3423a8367f99ff41780942498"
val wakeModelUrl = "https://alphacephei.com/vosk/models/$wakeModelName.zip"
val wakeModelArchive = rootProject.layout.buildDirectory.file("veda-wake-model.zip")
val downloadWakeModel = tasks.register("downloadWakeModel") {
    inputs.property("url", wakeModelUrl)
    inputs.property("sha256", wakeModelChecksum)
    outputs.file(wakeModelArchive)
    doLast {
        fun isValid(file: File): Boolean {
            if (!file.isFile) return false
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buffer = ByteArray(65536)
                var count = input.read(buffer)
                while (count != -1) {
                    digest.update(buffer, 0, count)
                    count = input.read(buffer)
                }
            }
            return HexFormat.of().formatHex(digest.digest()) == wakeModelChecksum
        }
        val archive = wakeModelArchive.get().asFile
        if (!isValid(archive)) {
            val candidate = temporaryDir.resolve("model.zip")
            val connection = URI(wakeModelUrl).toURL().openConnection().apply {
                connectTimeout = 30_000
                readTimeout = 60_000
            }
            connection.getInputStream().use { input ->
                candidate.outputStream().use { output -> input.copyTo(output) }
            }
            check(isValid(candidate)) { "Veda wake model checksum mismatch" }
            candidate.copyTo(archive, overwrite = true)
        }
    }
}
val wakeAssets = layout.buildDirectory.dir("generated/vedaWakeAssets")
tasks.register<Sync>("prepareWakeModel") {
    dependsOn(downloadWakeModel)
    from({ zipTree(wakeModelArchive.get().asFile) })
    into(wakeAssets)
    doLast {
        destinationDir.resolve("$wakeModelName/uuid").writeText(wakeModelChecksum)
    }
}
android.sourceSets["main"].assets.srcDir(wakeAssets)
tasks.named("preBuild") { dependsOn("prepareWakeModel") }
