import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.ksp)
    alias(libs.plugins.hilt)
}

// Firebase is optional: without the (gitignored) config the app builds with push disabled
val hasFirebaseConfig = file("google-services.json").exists()
if (hasFirebaseConfig) {
    apply(plugin = "com.google.gms.google-services")
} else {
    logger.lifecycle("app/google-services.json not found: building without Firebase, push is disabled")
}

// PostHog key and Sentry DSN: Gradle properties (-P or ~/.gradle/gradle.properties) or the gitignored telemetry.properties.
// Debug builds never get them, so nothing is sent from a development build.
val telemetryFile = rootProject.file("telemetry.properties")
val telemetry = Properties().apply { if (telemetryFile.exists()) telemetryFile.inputStream().use { load(it) } }
fun telemetryValue(name: String): String = (findProperty(name) as String?) ?: telemetry.getProperty(name) ?: ""
fun quoted(value: String) = "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

android {
    namespace = "com.betterrail"
    compileSdk = libs.versions.compileSdk.get().toInt()
    // Compose BOM 2026.12 libraries require the 37.2 platform
    compileSdkMinor = 2

    defaultConfig {
        applicationId = "com.betterrail"
        minSdk = libs.versions.minSdk.get().toInt()
        targetSdk = libs.versions.targetSdk.get().toInt()
        // Must stay above the RN app's highest Play build (157 today) so the native app installs over it
        versionCode = (findProperty("betterRail.versionCode") as String?)?.toInt() ?: 100000
        versionName = "4.0.0-compose"
        buildConfigField("boolean", "PUSH_CONFIGURED", hasFirebaseConfig.toString())
        buildConfigField("String", "POSTHOG_API_KEY", quoted(telemetryValue("betterRail.posthogApiKey")))
        buildConfigField("String", "SENTRY_DSN", quoted(telemetryValue("betterRail.sentryDsn")))
    }

    androidResources {
        // Keeps aapt from dropping the RN-generated locale folders for unsupported qualifiers
        localeFilters += listOf("en", "iw", "ar", "ru")
    }

    buildTypes {
        debug {
            // Installs next to the React Native app
            applicationIdSuffix = ".compose"
            buildConfigField("String", "POSTHOG_API_KEY", "\"\"")
            buildConfigField("String", "SENTRY_DSN", "\"\"")
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
        // Release code (R8, not debuggable) signed with the debug key, installable next to the other builds
        create("qa") {
            initWith(getByName("release"))
            applicationIdSuffix = ".composerel"
            signingConfig = signingConfigs.getByName("debug")
            matchingFallbacks += "release"
        }
        // The qa build made profileable (src/benchmark/AndroidManifest.xml) for :macrobenchmark; its own package
        create("benchmark") {
            initWith(getByName("qa"))
            applicationIdSuffix = ".composebench"
            matchingFallbacks += listOf("qa", "release")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlin {
        compilerOptions {
            jvmTarget = JvmTarget.JVM_17
            optIn.addAll(
                "androidx.compose.material3.ExperimentalMaterial3Api",
                "androidx.compose.material3.ExperimentalMaterial3ExpressiveApi",
                "androidx.compose.animation.ExperimentalSharedTransitionApi",
                "androidx.compose.foundation.ExperimentalFoundationApi",
            )
        }
    }

    sourceSets {
        // Licensed fonts copied in locally (gitignored); the app falls back to Heebo without them
        getByName("main").assets.srcDir("licensed-fonts")
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }
}

dependencies {
    coreLibraryDesugaring(libs.desugar.jdk.libs)

    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.appcompat)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.lifecycle.viewmodel.navigation3)
    implementation(libs.androidx.lifecycle.process)
    implementation(libs.androidx.navigation3.runtime)
    implementation(libs.androidx.navigation3.ui)
    implementation(libs.androidx.datastore)
    implementation(libs.androidx.datastore.preferences)
    implementation(libs.androidx.glance.appwidget)
    implementation(libs.androidx.core.splashscreen)
    implementation(libs.androidx.hilt.lifecycle.viewmodel.compose)

    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.ui.graphics)
    implementation(libs.compose.foundation)
    implementation(libs.compose.animation)
    implementation(libs.compose.material3)
    implementation(libs.compose.material.icons.core)
    implementation(libs.compose.ui.tooling.preview)
    debugImplementation(libs.compose.ui.tooling)

    implementation(libs.hilt.android)
    ksp(libs.hilt.compiler)

    implementation(libs.kotlinx.serialization.json)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.okhttp)
    implementation(libs.retrofit)
    implementation(libs.retrofit.kotlinx.serialization)
    implementation(libs.coil.compose)
    implementation(libs.androidx.work.runtime)
    implementation(platform(libs.firebase.bom))
    implementation(libs.firebase.messaging)
    implementation(libs.androidx.browser)
    implementation(libs.posthog.android)
    implementation(libs.sentry.android)
    implementation(libs.play.services.auth.api.phone)
    implementation(libs.play.review)
    implementation(libs.zxing.core)

    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.okhttp.mockwebserver)
}

// Station photos, fonts and art are copied from the RN app by the generator and aren't in git
tasks.named("preBuild") {
    doFirst {
        if (!file("src/main/assets/stations").isDirectory || !file("src/main/res/font").isDirectory) {
            throw GradleException("Generated assets are missing. Run `bun apps/android/scripts/generate.ts` from the repo root.")
        }
    }
}
