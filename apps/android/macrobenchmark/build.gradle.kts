plugins {
    alias(libs.plugins.android.test)
}

// Measures the release-like `benchmark` build of :app (R8, profileable, package com.betterrail.composebench)
android {
    namespace = "com.betterrail.macrobenchmark"
    compileSdk = libs.versions.compileSdk.get().toInt()
    compileSdkMinor = 2

    defaultConfig {
        // Macrobenchmark needs API 23; the rules it uses for compilation state need 24
        minSdk = 28
        targetSdk = libs.versions.targetSdk.get().toInt()
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    buildTypes {
        create("benchmark") {
            isDebuggable = true
            signingConfig = signingConfigs.getByName("debug")
            matchingFallbacks += listOf("qa", "release")
        }
        // Targets the app's non-minified profileCapture build for BaselineProfileGenerator (perf/generate-profile.sh)
        create("profileCapture") {
            isDebuggable = true
            signingConfig = signingConfigs.getByName("debug")
            matchingFallbacks += listOf("benchmark", "qa", "release")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    targetProjectPath = ":app"
    experimentalProperties["android.experimental.self-instrumenting"] = true
}

// Only the benchmark and profile capture variants: debug would target the debuggable app, which Macrobenchmark refuses
androidComponents {
    beforeVariants(selector().all()) { it.enable = it.buildType == "benchmark" || it.buildType == "profileCapture" }
}

dependencies {
    implementation(libs.androidx.benchmark.macro.junit4)
    implementation(libs.androidx.uiautomator)
    implementation(libs.androidx.test.ext.junit)
}
