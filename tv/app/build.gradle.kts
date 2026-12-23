import java.net.URI
import java.security.MessageDigest

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
}

val buildNumber = (System.getenv("TV_BUILD_NUMBER") ?: "1").toInt()

android {
    testOptions { unitTests { isIncludeAndroidResources = false; isReturnDefaultValues = true; all { it.maxHeapSize = "3g"; it.testLogging { showStandardStreams = true } } } }
    namespace = "com.favlib.tv"
    compileSdk = 35
    defaultConfig {
        applicationId = "com.favlib.favoritestv"
        minSdk = 26
        targetSdk = 35
        versionCode = buildNumber
        versionName = "1.0.$buildNumber"
        buildConfigField("String", "UPDATE_URL", "\"https://api.github.com/repos/cvcv81554-lang/favorites-ios/releases/tags/tv-latest\"")
    }
    signingConfigs {
        // مفتاح ثابت (عام، للتطوير) عشان التحديثات تركب فوق النسخة القديمة بدون حذف.
        // لو انضاف مفتاح خاص كأسرار في GitHub (TV_KEYSTORE_*) يُستخدم هو بدلًا منه.
        getByName("debug") {
            storeFile = file("debug.keystore")
            storePassword = "android"
            keyAlias = "androiddebugkey"
            keyPassword = "android"
        }
        create("release") {
            val ks = System.getenv("TV_KEYSTORE_FILE")
            if (ks != null && file(ks).exists()) {
                storeFile = file(ks)
                storePassword = System.getenv("TV_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("TV_KEY_ALIAS")
                keyPassword = System.getenv("TV_KEY_PASSWORD")
            }
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = false
            val rel = signingConfigs.getByName("release")
            signingConfig = if (rel.storeFile != null) rel else signingConfigs.getByName("debug")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true; buildConfig = true }
    packaging { resources { excludes += "/META-INF/{AL2.0,LGPL2.1}" } }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(composeBom)
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.tv:tv-material:1.0.0")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    implementation("androidx.navigation:navigation-compose:2.8.5")
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.security:security-crypto:1.1.0-alpha06")

    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.7.3")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("io.coil-kt:coil-compose:2.7.0")
    implementation("org.nanohttpd:nanohttpd:2.3.1")
    implementation("com.google.zxing:core:3.5.3")
    implementation("androidx.tvprovider:tvprovider:1.0.0")
    implementation("com.wireguard.android:tunnel:1.0.20230706")

    val media3 = "1.5.1"
    implementation("androidx.media3:media3-exoplayer:$media3")
    implementation("androidx.media3:media3-exoplayer-hls:$media3")
    implementation("androidx.media3:media3-exoplayer-dash:$media3")
    implementation("androidx.media3:media3-datasource-okhttp:$media3")
    implementation("androidx.media3:media3-ui:$media3")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.14.1")
    testImplementation("androidx.test:core:1.6.1")
}

// Bundle the pinned version at build time. The login view never loads remote scripts.
val megaAssets = layout.buildDirectory.dir("generated/megaAssets")
val bundleMega by tasks.registering {
    outputs.dir(megaAssets)
    val archive = layout.buildDirectory.file("megajs-1.3.10.tgz")
    doLast {
        val file = archive.get().asFile
        val data = URI("https://registry.npmjs.org/megajs/-/megajs-1.3.10.tgz").toURL().readBytes()
        val sha = MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }
        check(sha == "22184dfa6b5c95c9b7aba452716443d7e3decbde16ef14fe45e1410a1e5c7a3a")
        file.writeBytes(data)
        project.copy {
            from(project.tarTree(project.resources.gzip(file)))
            include("package/dist/main.browser-umd.js", "package/LICENSE")
            into(megaAssets)
        }
    }
}
android.sourceSets.getByName("main").assets.srcDir(megaAssets)
tasks.named("preBuild").configure { dependsOn(bundleMega) }
