import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

plugins {
    id("com.android.application")
}

// Firebase, which wakes a child's phone the moment a parent changes something (a lock, Play Sound, the live map).
// Its settings come from google-services.json in this folder, downloaded from your Firebase project; it's not in
// git. Without it the app still builds, and phones check in by themselves instead (every 30 seconds while in use).
// (Read here rather than with Google's Gradle plugin, so a build without the file still works.)
val firebase: Map<String, String>? = file("google-services.json").takeIf { it.exists() }?.let { f ->
    @Suppress("UNCHECKED_CAST")
    val j = groovy.json.JsonSlurper().parse(f) as Map<String, Any?>
    val project = j["project_info"] as Map<String, Any?>
    val client = (j["client"] as List<Map<String, Any?>>).first {
        ((it["client_info"] as Map<String, Any?>)["android_client_info"] as Map<String, Any?>)["package_name"] == "com.kindkeys.app"
    }
    mapOf(
        "google_app_id" to (client["client_info"] as Map<String, Any?>)["mobilesdk_app_id"] as String,
        "google_api_key" to ((client["api_key"] as List<Map<String, Any?>>).first())["current_key"] as String,
        "gcm_defaultSenderId" to project["project_number"].toString(),
        "project_id" to project["project_id"] as String,
    )
}

android {
    namespace = "com.kindkeys.app"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.kindkeys.app"
        minSdk = 26
        targetSdk = 36
        versionCode = 2
        versionName = "2.0.0"
        // When this copy was built, shown at the foot of Settings, so which one is on a phone can be told.
        buildConfigField("String", "BUILT", "\"" + LocalDateTime.now().format(DateTimeFormatter.ofPattern("d MMM, HH:mm", Locale.UK)) + "\"")
        // The names Firebase looks for when the app starts.
        firebase?.forEach { (name, value) -> resValue("string", name, value) }
    }

    buildFeatures {
        resValues = true
        buildConfig = true
    }

    buildTypes {
        // Plain http is only for a test server on this computer or home network, which only a test build can use.
        debug {
            manifestPlaceholders["cleartext"] = "true"
        }
        release {
            isMinifyEnabled = false
            manifestPlaceholders["cleartext"] = "false"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    androidResources {
        noCompress += listOf("bin", "tflite")
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    implementation("androidx.work:work-runtime:2.12.0")
    // Google's Material 3 pieces, as on Pixel phones: text boxes, the date and time pickers, the loading indicator.
    implementation("com.google.android.material:material:1.14.0")
    // Firebase Cloud Messaging only (no analytics): wake-ups from the server that say "check in now".
    implementation(platform("com.google.firebase:firebase-bom:35.2.0"))
    implementation("com.google.firebase:firebase-messaging")
    // Google's LiteRT (Apache 2.0): runs the photo check model on the phone.
    implementation("com.google.ai.edge.litert:litert:1.4.2")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20260814")
}
