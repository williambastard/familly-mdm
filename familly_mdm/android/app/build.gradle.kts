import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val keyFile = rootProject.file("key.properties")
val releaseKeys = Properties().apply {
    if (keyFile.exists()) keyFile.inputStream().use { load(it) }
}
// Seule la chaîne de publication configure les mises à jour des appareils gérés.
val updateOrigin = providers.environmentVariable("FAMILLY_UPDATE_ORIGIN").orElse("").get()
require(updateOrigin.isEmpty() || updateOrigin.matches(Regex("https://[a-zA-Z0-9.-]+"))) {
    "FAMILLY_UPDATE_ORIGIN doit être une origine HTTPS sans chemin."
}

android {
    namespace = "org.familly.mdm"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion
    buildFeatures { buildConfig = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    defaultConfig {
        applicationId = "org.familly.mdm"
        minSdk = 29
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        buildConfigField("String", "UPDATE_ORIGIN", "\"$updateOrigin\"")
    }
    signingConfigs {
        if (keyFile.exists()) {
            create("production") {
                storeFile = rootProject.file(releaseKeys.getProperty("storeFile"))
                storePassword = releaseKeys.getProperty("storePassword")
                keyAlias = releaseKeys.getProperty("keyAlias")
                keyPassword = releaseKeys.getProperty("keyPassword")
            }
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("production")
        }
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
