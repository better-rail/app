import com.android.build.api.artifact.SingleArtifact
import groovy.json.JsonSlurper
import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.time.Duration
import java.util.Properties
import java.util.UUID
import java.util.concurrent.TimeUnit
import java.util.zip.Deflater
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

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
val upgradeTestFile = rootDir.resolve("upgrade-test.properties")
val upgradeTestProps = Properties().apply { if (upgradeTestFile.exists()) upgradeTestFile.inputStream().use { load(it) } }
fun upgradeValue(name: String, default: String? = null): String? = (findProperty(name) as String?) ?: upgradeTestProps.getProperty(name) ?: default

// Pre-upload check (-PbetterRail.releaseLike=true): the qa build (R8, not debuggable) as com.betterrail, so it gets the
// production Firebase client and can start a real live ride. Debug-signed: it can't install over a Play install.
val releaseLike = findProperty("betterRail.releaseLike") == "true"

// PostHog key and Sentry DSN: Gradle properties (-P or ~/.gradle/gradle.properties) or the gitignored telemetry.properties.
// Debug builds never get them, so nothing is sent from a development build.
val telemetryFile = rootDir.resolve("telemetry.properties")
val telemetry = Properties().apply { if (telemetryFile.exists()) telemetryFile.inputStream().use { load(it) } }
fun telemetryValue(name: String): String = (findProperty(name) as String?) ?: telemetry.getProperty(name) ?: ""
fun quoted(value: String) = "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

// Play upload key (the one EAS signs com.betterrail with): -PbetterRail.release<Name>, BETTER_RAIL_RELEASE_<NAME> or the
// gitignored release-signing/release-signing.properties. A relative storeFile resolves against release-signing/.
val releaseSigningDir = rootDir.resolve("release-signing")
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

// Every release build uploads its R8 mapping to Sentry (see README). Token: -PbetterRail.sentryAuthToken, SENTRY_AUTH_TOKEN
// or a logged-in `sentry` CLI; resolved only when a release task runs.
val skipSentryUpload = findProperty("betterRail.skipSentryUpload") == "true"
val sentryUploadDryRun = findProperty("betterRail.sentryUploadDryRun") == "true"
fun sentrySetting(name: String, default: String) = (findProperty("betterRail.$name") as String?)?.takeIf { it.isNotBlank() } ?: default
// A ValueSource, so it's looked up when a task reads it rather than while configuring, and isn't stored in the
// configuration cache
val sentryToken = providers.of(SentryToken::class) {
    parameters.property.set(providers.gradleProperty("betterRail.sentryAuthToken"))
    parameters.cli.set(providers.gradleProperty("betterRail.sentryCli"))
}

/**
 * -PbetterRail.sentryAuthToken, SENTRY_AUTH_TOKEN, or `sentry auth token` of the first `sentry` CLI found that's logged
 * in (-PbetterRail.sentryCli=<path>|none); never logged.
 */
abstract class SentryToken : ValueSource<String, SentryToken.Params> {
    interface Params : ValueSourceParameters {
        val property: Property<String>
        val cli: Property<String>
    }

    override fun obtain(): String? {
        fun String?.usable() = this?.trim()?.takeIf { it.isNotEmpty() }
        parameters.property.orNull.usable()?.let { return it }
        System.getenv("SENTRY_AUTH_TOKEN").usable()?.let { return it }
        val configured = parameters.cli.orNull
        if (configured == "none") return null
        val home = System.getProperty("user.home")
        val candidates = configured?.let { listOf(it) } ?: listOf("sentry", "$home/.local/bin/sentry", "/opt/homebrew/bin/sentry", "/usr/local/bin/sentry")
        for (cli in candidates) {
            try {
                val process = ProcessBuilder(cli, "auth", "token").redirectError(ProcessBuilder.Redirect.DISCARD).start()
                val out = process.inputStream.bufferedReader().readText().trim()
                if (!process.waitFor(60, TimeUnit.SECONDS)) process.destroyForcibly()
                else if (process.exitValue() == 0 && out.isNotEmpty() && out.none { it.isWhitespace() }) return out
            } catch (_: java.io.IOException) {
                // Not installed at this path
            }
        }
        return null
    }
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
        // Above 223, the first native build on Play; must stay above every RN build on Play
        versionCode = (findProperty("betterRail.versionCode") as String?)?.toInt() ?: 224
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
                // Installs next to the React Native app; -PbetterRail.debugSuffix=.name installs next to other debug builds
                applicationIdSuffix = (findProperty("betterRail.debugSuffix") as String?) ?: ".compose"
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
            if (!releaseLike) applicationIdSuffix = ".composerel"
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
        // Tests read these from the source tree; undeclared, a change to one would leave the tests up to date
        unitTests.all {
            it.inputs.files("src/main/res/values", "src/main/res/values-night", fileTree("src/main/assets") { include("*.json") })
                .withPathSensitivity(PathSensitivity.RELATIVE)
        }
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
    implementation(libs.sentry.android) {
        exclude(group = "io.sentry", module = "sentry-android-replay")
    }
    implementation(libs.play.services.auth.api.phone)
    implementation(libs.play.review)
    implementation(libs.zxing.core)
    implementation(libs.maplibre.android)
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
        // The id Sentry matches the uploaded R8 mapping by (what the Sentry Gradle plugin does); see README.
        // Order: R8 mapping -> id -> assets -> AAB/APK -> upload, so the artifact and the upload share one id.
        val mapping = variant.artifacts.get(SingleArtifact.OBFUSCATION_MAPPING_FILE)
        val uuidTask = tasks.register<SentryProguardUuid>("generate${capitalized}SentryProguardUuid") {
            this.mapping.set(mapping)
            uuidFile.set(layout.buildDirectory.file("outputs/sentry/${variant.name}/proguard-uuid.txt"))
        }
        variant.sources.assets?.addGeneratedSourceDirectory(uuidTask, SentryProguardUuid::output)

        val bundleTask = "bundle$capitalized"
        val assembleTask = "assemble$capitalized"
        val upload = tasks.register<UploadSentryMapping>("uploadSentryMapping$capitalized") {
            group = "publishing"
            description = "Uploads the ${variant.name} R8 mapping to Sentry under the id packaged in the app"
            this.mapping.set(mapping)
            uuidFile.set(uuidTask.flatMap { it.uuidFile })
            sentryUrl.set(sentrySetting("sentryUrl", "https://us.sentry.io").trimEnd('/'))
            org.set(sentrySetting("sentryOrg", "better-rail"))
            sentryProject.set(sentrySetting("sentryProject", "android"))
            dryRun.set(sentryUploadDryRun)
            token.set(sentryToken)
            bundle.set(variant.artifacts.get(SingleArtifact.BUNDLE))
            apkDir.set(variant.artifacts.get(SingleArtifact.APK))
            mustRunAfter(bundleTask, assembleTask)
        }
        // The artifacts this run builds must carry the uploaded id; run on its own, every artifact on disk must
        val projectPath = project.path
        gradle.taskGraph.whenReady {
            val builtBundle = hasTask("$projectPath:$bundleTask")
            val builtApk = hasTask("$projectPath:$assembleTask")
            upload.configure {
                checkBundle.set(builtBundle || !builtApk)
                checkApk.set(builtApk || !builtBundle)
            }
        }
        if (skipSentryUpload) {
            tasks.matching { it.name == "pre${capitalized}Build" }.configureEach {
                doFirst { logger.warn("Not uploading the R8 mapping to Sentry (betterRail.skipSentryUpload=true)") }
            }
        } else {
            tasks.matching { it.name == bundleTask || it.name == assembleTask }.configureEach { finalizedBy(upload) }
            // Fails before R8 runs rather than after a build whose crashes couldn't be read
            val token = sentryToken
            val dryRun = sentryUploadDryRun
            tasks.matching { it.name == "pre${capitalized}Build" }.configureEach {
                doFirst {
                    if (!dryRun && !token.isPresent) throw GradleException(
                        "No Sentry token to upload the R8 mapping with: set SENTRY_AUTH_TOKEN (or -PbetterRail.sentryAuthToken), " +
                            "run `sentry auth login`, or pass -PbetterRail.skipSentryUpload=true for a build that won't ship.",
                    )
                }
            }
        }
    }
    onVariants(selector().withBuildType("benchmark")) { variant ->
        if (benchmarkWithoutAppProfile) return@onVariants
        variant.sources.baselineProfiles?.addStaticSourceDirectory("src/main/generated/baselineProfiles")
        variant.experimentalProperties.put("android.experimental.art-profile-r8-rewriting", true)
        variant.experimentalProperties.put("android.experimental.r8.dex-startup-optimization", true)
    }
}

/**
 * A fresh id in assets/sentry-debug-meta.properties (and [uuidFile]) whenever R8 writes a new mapping; while the mapping
 * is unchanged the id is too, so the artifact on disk, its mapping and the id always belong together.
 */
abstract class SentryProguardUuid : DefaultTask() {
    @get:InputFile @get:PathSensitive(PathSensitivity.NONE) abstract val mapping: RegularFileProperty
    @get:OutputDirectory abstract val output: DirectoryProperty
    @get:OutputFile abstract val uuidFile: RegularFileProperty

    @TaskAction
    fun write() {
        val uuid = UUID.randomUUID().toString()
        output.get().asFile.resolve("sentry-debug-meta.properties").writeText("io.sentry.ProguardUuids=$uuid\n")
        uuidFile.get().asFile.writeText("$uuid\n")
    }
}

/**
 * Uploads [mapping] to Sentry as `proguard/<id>.txt` in a zip. Not via sentry-cli: its chunked upload fails on the ~90 MB
 * mapping ("unsupported object file format"), the zip endpoint takes it. The token is never logged.
 */
abstract class UploadSentryMapping : DefaultTask() {
    @get:InputFile @get:PathSensitive(PathSensitivity.NONE) abstract val mapping: RegularFileProperty
    @get:InputFile @get:PathSensitive(PathSensitivity.NONE) abstract val uuidFile: RegularFileProperty
    @get:Input abstract val sentryUrl: Property<String>
    @get:Input abstract val org: Property<String>
    @get:Input abstract val sentryProject: Property<String>
    @get:Input abstract val dryRun: Property<Boolean>
    @get:Internal abstract val token: Property<String>
    @get:Internal abstract val bundle: RegularFileProperty
    @get:Internal abstract val apkDir: DirectoryProperty
    @get:Internal abstract val checkBundle: Property<Boolean>
    @get:Internal abstract val checkApk: Property<Boolean>

    @TaskAction
    fun upload() {
        val mappingFile = mapping.get().asFile
        val uuid = UUID.fromString(uuidFile.get().asFile.readText().trim()).toString()
        // The AAB/APK must carry the id the mapping goes up under (see checkBundle/checkApk)
        val artifacts = buildList {
            if (checkBundle.getOrElse(true)) bundle.get().asFile.takeIf { it.isFile }?.let { add(it to "base/assets/sentry-debug-meta.properties") }
            if (checkApk.getOrElse(true)) apkDir.get().asFile.listFiles { f -> f.extension == "apk" }?.forEach {
                add(it to "assets/sentry-debug-meta.properties")
            }
        }
        for ((file, entry) in artifacts) {
            val packaged = ZipFile(file).use { zip -> zip.getEntry(entry)?.let { zip.getInputStream(it).reader().readText() } }
                ?.substringAfter("io.sentry.ProguardUuids=")?.trim()
            if (packaged != uuid) {
                throw GradleException("$file carries Sentry id $packaged, but this build's mapping is $uuid: rebuild it (bundleRelease)")
            }
        }

        val zip = File(temporaryDir, "proguard.zip")
        ZipOutputStream(zip.outputStream().buffered()).use { out ->
            out.setLevel(Deflater.BEST_COMPRESSION)
            out.putNextEntry(ZipEntry("proguard/$uuid.txt"))
            mappingFile.inputStream().use { it.copyTo(out) }
            out.closeEntry()
        }
        val url = "${sentryUrl.get()}/api/0/projects/${org.get()}/${sentryProject.get()}/files/dsyms/"
        val summary = "mapping ${mappingFile.length()} bytes (zip ${zip.length()}) as id $uuid to ${org.get()}/${sentryProject.get()}"
        if (dryRun.get()) {
            logger.lifecycle("Sentry dry run: would POST $summary at $url; checked ${artifacts.map { it.first.name }}; " +
                "token ${if (token.orNull != null) "available" else "MISSING"}")
            return
        }
        val auth = token.orNull ?: throw GradleException("No Sentry token to upload the R8 mapping with (see README)")

        val boundary = "----betterrail${UUID.randomUUID()}"
        val head = "--$boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"proguard.zip\"\r\n" +
            "Content-Type: application/zip\r\n\r\n"
        val body = HttpRequest.BodyPublishers.concat(
            HttpRequest.BodyPublishers.ofString(head),
            HttpRequest.BodyPublishers.ofFile(zip.toPath()),
            HttpRequest.BodyPublishers.ofString("\r\n--$boundary--\r\n"),
        )
        val request = HttpRequest.newBuilder(URI(url))
            .timeout(Duration.ofMinutes(10))
            .header("Authorization", "Bearer $auth")
            .header("Content-Type", "multipart/form-data; boundary=$boundary")
            .POST(body)
            .build()
        val client = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(30)).build()
        val response = client.send(request, HttpResponse.BodyHandlers.ofString())
        if (response.statusCode() != 201) {
            throw GradleException("Sentry rejected the R8 mapping upload (HTTP ${response.statusCode()}): ${response.body().take(2000)}")
        }
        fun find(json: String) = (JsonSlurper().parseText(json) as? List<*>).orEmpty().filterIsInstance<Map<*, *>>()
            .firstOrNull { it["debugId"]?.toString().equals(uuid, ignoreCase = true) }
        // An identical file already stored under this id comes back as 201 with an empty list; then look it up
        val file = find(response.body()) ?: run {
            val lookup = client.send(
                HttpRequest.newBuilder(URI("$url?debug_id=$uuid")).timeout(Duration.ofMinutes(1))
                    .header("Authorization", "Bearer $auth").GET().build(),
                HttpResponse.BodyHandlers.ofString(),
            )
            if (lookup.statusCode() != 200) throw GradleException("Couldn't confirm the upload of $uuid (HTTP ${lookup.statusCode()})")
            find(lookup.body())
        } ?: throw GradleException("Sentry doesn't list id $uuid after the upload: ${response.body().take(2000)}")
        val size = (file["size"] as? Number)?.toLong()
        if (file["symbolType"] != "proguard" || size != mappingFile.length()) {
            throw GradleException("Sentry stored id $uuid as ${file["symbolType"]} of $size bytes, expected proguard of ${mappingFile.length()}")
        }
        logger.lifecycle("Uploaded the R8 $summary (Sentry file ${file["id"]})")
    }
}

// Station photos, fonts and art are copied from the RN app by the generator and aren't in git; the app's profiles are
// checked in. The files are resolved up front as locals, so the action holds no script reference (configuration cache).
tasks.named("preBuild") {
    val requiredProfiles = listOf("baseline-prof.txt", "startup-prof.txt").map { file("src/main/generated/baselineProfiles/$it") }
    val generatedDirs = listOf(file("src/main/assets/stations"), file("src/main/res/font"))
    doFirst {
        for (profile in requiredProfiles) {
            if (!profile.isFile || profile.length() == 0L) {
                throw GradleException("$profile is missing or empty. Run macrobenchmark/perf/generate-profile.sh, or restore it from git.")
            }
        }
        if (generatedDirs.any { !it.isDirectory }) {
            throw GradleException("Generated assets are missing. Run `bun apps/android/scripts/generate.ts` from the repo root.")
        }
    }
}
