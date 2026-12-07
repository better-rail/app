import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import java.util.Properties
import java.util.UUID

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.ksp)
    alias(libs.plugins.hilt)
    alias(libs.plugins.baselineprofile)
}

// Firebase is optional except for release: without the (gitignored) config other builds have push disabled
val firebaseConfig = file("google-services.json")
val hasFirebaseConfig = firebaseConfig.exists()
// The packages the config has clients for; the plugin fails any other variant, so those build without push instead
val firebasePackages = if (hasFirebaseConfig) {
    Regex("\"package_name\"\\s*:\\s*\"([^\"]+)\"").findAll(firebaseConfig.readText()).map { it.groupValues[1] }.toSet()
} else {
    emptySet()
}
if (hasFirebaseConfig) {
    apply(plugin = "com.google.gms.google-services")
} else {
    logger.lifecycle("app/google-services.json not found: building without Firebase, push is disabled")
}

// In-place upgrade test (-PbetterRail.upgradeTest=true): the debug build as com.betterrail, signed with the key of the RN
// build it replaces. Keystore: -PbetterRail.upgradeKeystore=<absolute path> or the gitignored upgrade-test.properties.
val upgradeTest = findProperty("betterRail.upgradeTest") == "true"
val upgradeTestFile = rootProject.file("upgrade-test.properties")
val upgradeTestProps = Properties().apply { if (upgradeTestFile.exists()) upgradeTestFile.inputStream().use { load(it) } }
fun upgradeValue(name: String, default: String? = null): String? = (findProperty(name) as String?) ?: upgradeTestProps.getProperty(name) ?: default

// PostHog key and Sentry DSN: Gradle properties (-P or ~/.gradle/gradle.properties) or the gitignored telemetry.properties.
// Debug builds never get them, so nothing is sent from a development build.
val telemetryFile = rootProject.file("telemetry.properties")
val telemetry = Properties().apply { if (telemetryFile.exists()) telemetryFile.inputStream().use { load(it) } }
fun telemetryValue(name: String): String = (findProperty(name) as String?) ?: telemetry.getProperty(name) ?: ""
fun quoted(value: String) = "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

// Play upload key (the one EAS signs com.betterrail with): -PbetterRail.release<Name>, BETTER_RAIL_RELEASE_<NAME> or the
// gitignored release-signing/release-signing.properties. A relative storeFile resolves against release-signing/.
val releaseSigningDir = rootProject.file("release-signing")
val releaseSigningFile = releaseSigningDir.resolve("release-signing.properties")
val releaseSigningProps = Properties().apply { if (releaseSigningFile.exists()) releaseSigningFile.inputStream().use { load(it) } }
val releaseSigning = mapOf(
    "storeFile" to "STORE_FILE",
    "storePassword" to "STORE_PASSWORD",
    "keyAlias" to "KEY_ALIAS",
    "keyPassword" to "KEY_PASSWORD",
).mapValues { (key, env) ->
    (findProperty("betterRail.release" + key.replaceFirstChar { it.uppercase() }) as String?)
        ?: providers.environmentVariable("BETTER_RAIL_RELEASE_$env").orNull
        ?: releaseSigningProps.getProperty(key)
}
val releaseKeystore = releaseSigning["storeFile"]?.let { releaseSigningDir.resolve(it) }
val releaseSigningProblem = when {
    releaseSigning.values.any { it.isNullOrEmpty() } ->
        "missing " + releaseSigning.filterValues { it.isNullOrEmpty() }.keys.joinToString()
    releaseKeystore?.isFile != true -> "keystore not found at $releaseKeystore"
    else -> null
}

android {
    namespace = "com.betterrail"
    compileSdk = libs.versions.compileSdk.get().toInt()
    // Compose BOM 2026.12 libraries require the 37.2 platform
    compileSdkMinor = 2

    defaultConfig {
        applicationId = "com.betterrail"
        minSdk = libs.versions.minSdk.get().toInt()
        targetSdk = libs.versions.targetSdk.get().toInt()
        // EAS's remote Android versionCode (222, read 2026-12-07) + 1; must stay above every RN build on Play
        versionCode = (findProperty("betterRail.versionCode") as String?)?.toInt() ?: 223
        versionName = "3.0.0"
        buildConfigField("boolean", "PUSH_CONFIGURED", hasFirebaseConfig.toString())
        buildConfigField("String", "POSTHOG_API_KEY", quoted(telemetryValue("betterRail.posthogApiKey")))
        buildConfigField("String", "SENTRY_DSN", quoted(telemetryValue("betterRail.sentryDsn")))
        // Measurement-only markers (the benchmark and profile capture builds); compiled out elsewhere
        buildConfigField("boolean", "PERF_MARKERS", "false")
    }

    androidResources {
        // Keeps aapt from dropping the RN-generated locale folders for unsupported qualifiers
        localeFilters += listOf("en", "iw", "ar", "ru")
    }

    // The in-app language picker switches to any of the four, so every install carries all of them
    bundle {
        language {
            enableSplit = false
        }
    }

    if (releaseSigningProblem == null) {
        signingConfigs.create("release") {
            storeFile = releaseKeystore
            storePassword = releaseSigning["storePassword"]
            keyAlias = releaseSigning["keyAlias"]
            keyPassword = releaseSigning["keyPassword"]
        }
    }

    if (upgradeTest) {
        signingConfigs.create("upgradeTest") {
            val keystore = upgradeValue("betterRail.upgradeKeystore")
                ?: throw GradleException("betterRail.upgradeTest needs betterRail.upgradeKeystore (the RN build's keystore)")
            storeFile = file(keystore)
            // The standard Android debug keystore's credentials, unless given
            storePassword = upgradeValue("betterRail.upgradeStorePassword", "android")
            keyAlias = upgradeValue("betterRail.upgradeKeyAlias", "androiddebugkey")
            keyPassword = upgradeValue("betterRail.upgradeKeyPassword", "android")
        }
    }

    buildTypes {
        debug {
            if (upgradeTest) {
                // Replaces the installed RN app in place (same package and key)
                signingConfig = signingConfigs.getByName("upgradeTest")
            } else {
                // Installs next to the React Native app
                applicationIdSuffix = ".compose"
            }
            buildConfigField("String", "POSTHOG_API_KEY", "\"\"")
            buildConfigField("String", "SENTRY_DSN", "\"\"")
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // Without the upload key the release tasks fail (below); never the debug key
            signingConfig = signingConfigs.findByName("release")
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
            buildConfigField("boolean", "PERF_MARKERS", "true")
            // Measurement runs never send analytics or crash reports, whatever keys the machine has (profileCapture
            // inherits this)
            buildConfigField("String", "POSTHOG_API_KEY", "\"\"")
            buildConfigField("String", "SENTRY_DSN", "\"\"")
            matchingFallbacks += listOf("qa", "release")
        }
        // The benchmark build without R8 (same package), so the profile generator records unobfuscated names. Not the
        // baselineprofile plugin's nonMinifiedQa: that one installs over the composerel QA app.
        create("profileCapture") {
            initWith(getByName("benchmark"))
            isMinifyEnabled = false
            isShrinkResources = false
            matchingFallbacks += listOf("benchmark", "qa", "release")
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

    sourceSets {
        // The benchmark build's profileable manifest
        getByName("profileCapture").manifest.srcFile("src/benchmark/AndroidManifest.xml")
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
        // SplashThemesTest reads the colour and theme XML
        unitTests.all { it.inputs.dir("src/main/res/values").withPathSensitivity(PathSensitivity.RELATIVE) }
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
    implementation(libs.androidx.profileinstaller)

    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.okhttp.mockwebserver)
}

composeCompiler {
    // ./gradlew :app:assembleQa -PcomposeReports=true writes stability reports to app/build/compose-reports
    if (findProperty("composeReports") == "true") {
        reportsDestination = layout.buildDirectory.dir("compose-reports")
        metricsDestination = layout.buildDirectory.dir("compose-reports")
    }
}

// The app's Baseline and Startup Profiles are generated on a device by macrobenchmark/perf/generate-profile.sh and checked
// in under src/main/generated/baselineProfiles; the build only merges them (and lays out the startup classes in the dex)
baselineProfile {
    automaticGenerationDuringBuild = false
    dexLayoutOptimization = true
    mergeIntoMain = true
    saveInSrc = true
}

// The plugin treats build types named "benchmark*" as its own and skips them, so the measured benchmark build gets
// the profiles and the startup dex layout here, the same as qa and release. `-PbrNoAppProfile=true` leaves them out of
// that build only (library profiles alone, for macrobenchmark/perf/run.sh); every other build is unaffected.
val benchmarkWithoutAppProfile = findProperty("brNoAppProfile") == "true"
androidComponents {
    // The plugin's own copies of the profile capture build aren't used (they'd only be extra variants to build)
    beforeVariants(selector().all()) {
        if (it.buildType == "nonMinifiedProfileCapture" || it.buildType == "benchmarkProfileCapture") it.enable = false
    }
    // A package the Firebase config has no client for builds without push (the plugin would fail the build)
    onVariants { variant ->
        if (!hasFirebaseConfig || variant.applicationId.get() in firebasePackages) return@onVariants
        val task = "process${variant.name.replaceFirstChar { it.uppercase() }}GoogleServices"
        // Runs empty rather than skipped: a skipped task would leave another package's config from an earlier build
        tasks.matching { it.name == task }.configureEach {
            actions.clear()
            outputs.cacheIf { false }
            doLast {
                // The resources directory empty; the app-id file (read only by Crashlytics) blank
                outputs.files.forEach { out ->
                    out.deleteRecursively()
                    if (out.extension.isEmpty()) out.mkdirs() else out.apply { parentFile.mkdirs() }.writeText("")
                }
            }
        }
    }
    // A store build without the production client couldn't get a push token: no live rides, reminders or alarm moves
    onVariants(selector().withBuildType("release")) { variant ->
        val packageName = variant.applicationId.get()
        if (packageName in firebasePackages) return@onVariants
        val message = "app/google-services.json has no Firebase client for $packageName; a release build needs it for push"
        tasks.matching { it.name == "pre${variant.name.replaceFirstChar { c -> c.uppercase() }}Build" }.configureEach {
            doFirst { throw GradleException(message) }
        }
    }
    onVariants(selector().withBuildType("release")) { variant ->
        val capitalized = variant.name.replaceFirstChar { it.uppercase() }
        if (releaseSigningProblem != null) {
            val message = "Release signing isn't set up ($releaseSigningProblem). Put the Play upload key in " +
                "apps/android/release-signing/ or set the betterRail.release* properties (see README)."
            tasks.matching { it.name == "pre${capitalized}Build" }.configureEach { doFirst { throw GradleException(message) } }
        }
        // The id Sentry matches the uploaded R8 mapping by (what the Sentry Gradle plugin does); see README
        val uuidTask = tasks.register<SentryProguardUuid>("generate${capitalized}SentryProguardUuid") {
            uuidFile.set(layout.buildDirectory.file("outputs/sentry/${variant.name}/proguard-uuid.txt"))
        }
        variant.sources.assets?.addGeneratedSourceDirectory(uuidTask, SentryProguardUuid::output)
    }
    onVariants(selector().withBuildType("benchmark")) { variant ->
        if (benchmarkWithoutAppProfile) return@onVariants
        variant.sources.baselineProfiles?.addStaticSourceDirectory("src/main/generated/baselineProfiles")
        variant.experimentalProperties.put("android.experimental.art-profile-r8-rewriting", true)
        variant.experimentalProperties.put("android.experimental.r8.dex-startup-optimization", true)
    }
}

/** A fresh id per build in assets/sentry-debug-meta.properties, plus a copy for `sentry-cli upload-proguard --uuid`. */
abstract class SentryProguardUuid : DefaultTask() {
    @get:OutputDirectory abstract val output: DirectoryProperty
    @get:OutputFile abstract val uuidFile: RegularFileProperty

    init {
        outputs.upToDateWhen { false }
    }

    @TaskAction
    fun write() {
        val uuid = UUID.randomUUID().toString()
        output.get().asFile.resolve("sentry-debug-meta.properties").writeText("io.sentry.ProguardUuids=$uuid\n")
        uuidFile.get().asFile.writeText("$uuid\n")
    }
}

// Station photos, fonts and art are copied from the RN app by the generator and aren't in git; the app's profiles are
tasks.named("preBuild") {
    doFirst {
        for (name in listOf("baseline-prof.txt", "startup-prof.txt")) {
            val profile = file("src/main/generated/baselineProfiles/$name")
            if (!profile.isFile || profile.length() == 0L) {
                throw GradleException("$profile is missing or empty. Run macrobenchmark/perf/generate-profile.sh, or restore it from git.")
            }
        }
        if (!file("src/main/assets/stations").isDirectory || !file("src/main/res/font").isDirectory) {
            throw GradleException("Generated assets are missing. Run `bun apps/android/scripts/generate.ts` from the repo root.")
        }
    }
}
