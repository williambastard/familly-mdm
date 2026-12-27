import java.net.URI
import java.security.DigestInputStream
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
    sourceSets.getByName("main").java.srcDir(if (parentOnly) "src/parent/kotlin" else "src/child/kotlin")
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
            if (!parentOnly) proguardFiles("src/child/reading.pro")
        }
    }
}

// Bundle a verified model in the child APK. A locked device must never need
// Play Services, an installed language pack or a network request to read.
abstract class PrepareFrenchReading : DefaultTask() {
    @get:OutputDirectory abstract val assetsDir: DirectoryProperty

    @TaskAction
    fun prepare() {
        val model = "vosk-model-small-fr-0.22.zip"
        val sha256 = "cabf6180e177eb9b3a9a9d43a437bd5e549f3a7d09525e5d69a3fed787be12ad"
        val target = assetsDir.get().file(model).asFile
        val archive = temporaryDir.resolve(model)
        val digest = MessageDigest.getInstance("SHA-256")
        val connection = URI("https://alphacephei.com/vosk/models/$model").toURL().openConnection()
        connection.connectTimeout = 30_000
        connection.readTimeout = 60_000
        DigestInputStream(connection.getInputStream(), digest).use { input ->
            archive.outputStream().use { input.copyTo(it) }
        }
        check(digest.digest().joinToString("") { "%02x".format(it) } == sha256) {
            "Empreinte incorrecte du modèle vocal français."
        }
        archive.copyTo(target, overwrite = true)
    }
}

if (!parentOnly) {
    val frenchReading = tasks.register<PrepareFrenchReading>("prepareFrenchReading") {
        assetsDir.set(layout.buildDirectory.dir("generated/frenchReading"))
    }
    androidComponents.onVariants { variant ->
        variant.sources.assets?.addGeneratedSourceDirectory(frenchReading, PrepareFrenchReading::assetsDir)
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
    if (!parentOnly) {
        implementation("com.alphacephei:vosk-android:0.3.75@aar")
        implementation("net.java.dev.jna:jna:5.18.1@aar")
    }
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
