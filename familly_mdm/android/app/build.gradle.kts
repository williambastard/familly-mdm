import java.security.KeyStore
import java.security.MessageDigest
import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// Coolify ne reçoit la clé que dans l’étape de signature hors réseau.
val isolatedBuild = providers.gradleProperty("famillyIsolatedBuild").orNull == "true"
val parentOnly = providers.gradleProperty("famillyParentOnly").orNull == "true"
val keyFile = rootProject.file("key.properties")
val releaseDir = File(System.getProperty("user.home"), ".config/familly-mdm/release")

// Seule la chaîne de publication configure les mises à jour des appareils gérés.
val updateOrigin = providers.environmentVariable("FAMILLY_UPDATE_ORIGIN").orElse("").get()
require(updateOrigin.isEmpty() || updateOrigin.matches(Regex("https://[a-zA-Z0-9.-]+"))) {
    "FAMILLY_UPDATE_ORIGIN doit être une origine HTTPS sans chemin."
}

android {
    namespace = "org.familly.mdm"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion
    buildFeatures {
        buildConfig = true
        resValues = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    defaultConfig {
        applicationId = if (parentOnly) "org.familly.mdm.parent" else "org.familly.mdm"
        minSdk = 29
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        buildConfigField("String", "UPDATE_ORIGIN", "\"$updateOrigin\"")
        buildConfigField("boolean", "PARENT_ONLY", parentOnly.toString())
    }
    if (parentOnly) {
        sourceSets.getByName("main") {
            manifest.srcFile("src/parent/AndroidManifest.xml")
            assets.setSrcDirs(emptyList<String>())
        }
    }
    signingConfigs {
        if (!isolatedBuild) {
            create("production") {
                if (keyFile.isFile) {
                    val keys = Properties().apply { keyFile.inputStream().use { load(it) } }
                    storeFile = keys.getProperty("storeFile")?.let { rootProject.file(it) }
                    storePassword = keys.getProperty("storePassword")
                    keyAlias = keys.getProperty("keyAlias")
                    keyPassword = keys.getProperty("keyPassword")
                } else {
                    storeFile = releaseDir.resolve("release.p12")
                    storeType = "PKCS12"
                    keyAlias = "familly-mdm"
                    val password = releaseDir.resolve("FAMILLY_STORE_PASSWORD")
                    if (password.isFile) {
                        storePassword = password.readText().trimEnd('\r', '\n')
                        keyPassword = storePassword
                    }
                }
            }
        }
    }
    buildTypes {
        release {
            if (!isolatedBuild) signingConfig = signingConfigs.getByName("production")
        }
    }
}

if (!isolatedBuild) {
    val signing = android.signingConfigs.getByName("production")
    val certificateFile = rootProject.file("mdm-certificate.sha256")
    val verifyMdmCertificate = tasks.register("verifyMdmCertificate") {
        val file = signing.storeFile
        val password = signing.storePassword
        val alias = signing.keyAlias
        val hasKeyPassword = !signing.keyPassword.isNullOrEmpty()
        doLast {
            check(file != null && file.isFile && !password.isNullOrEmpty() &&
                !alias.isNullOrEmpty() && hasKeyPassword) {
                "Signature MDM requise. Vérifiez ~/.config/familly-mdm/release/ ou android/key.properties."
            }
            val store = KeyStore.getInstance(file, password.toCharArray())
            check(store.isKeyEntry(alias)) { "Clé de signature MDM introuvable." }
            val digest = MessageDigest.getInstance("SHA-256").digest(store.getCertificate(alias).encoded)
            check(digest.joinToString("") { "%02x".format(it) } == certificateFile.readText().trim()) {
                "Le certificat de signature ne correspond pas à celui de Familly MDM."
            }
        }
    }
    androidComponents.onVariants(androidComponents.selector().withBuildType("release")) {
        it.lifecycleTasks.registerPreBuild(verifyMdmCertificate)
    }
}

dependencies {
    implementation("org.jsoup:jsoup:1.22.1")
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
