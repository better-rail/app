pluginManagement {
    repositories {
        // Google's repository is asked only for the groups it hosts, saving a failed lookup there for everything else
        google {
            content {
                includeGroupAndSubgroups("androidx")
                includeGroupAndSubgroups("com.android")
                includeGroupAndSubgroups("com.google.android")
                includeGroupAndSubgroups("com.google.firebase")
                includeGroupAndSubgroups("com.google.gms")
                includeGroupAndSubgroups("com.google.testing.platform")
            }
        }
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google {
            content {
                includeGroupAndSubgroups("androidx")
                includeGroupAndSubgroups("com.android")
                includeGroupAndSubgroups("com.google.android")
                includeGroupAndSubgroups("com.google.firebase")
                includeGroupAndSubgroups("com.google.gms")
                includeGroupAndSubgroups("com.google.testing.platform")
            }
        }
        mavenCentral()
    }
}
rootProject.name = "BetterRail"
include(":app")
include(":macrobenchmark")
