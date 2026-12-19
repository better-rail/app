package com.betterrail.data.stations

import kotlinx.serialization.Serializable

enum class AppLanguage(val code: String, val railApiName: String) {
    Hebrew("he", "Hebrew"),
    English("en", "English"),
    Arabic("ar", "Arabic"),
    Russian("ru", "Russian");

    val isRtl get() = this == Hebrew || this == Arabic

    companion object {
        /** Maps a locale language ("iw" is Android's legacy code for Hebrew) to an app language. */
        fun fromLocale(language: String?): AppLanguage = when (language) {
            "he", "iw" -> Hebrew
            "ar" -> Arabic
            "ru" -> Russian
            else -> English
        }

        fun fromCode(code: String?): AppLanguage? = entries.firstOrNull { it.code == code }
    }
}

@Serializable
data class ShortNames(
    val hebrew: String? = null,
    val english: String? = null,
    val russian: String? = null,
    val arabic: String? = null,
)

/** A station from `packages/stations` (generated into assets/stations.json). */
@Serializable
data class Station(
    val id: String,
    val hebrew: String,
    val english: String,
    val russian: String,
    val arabic: String,
    val shortName: ShortNames? = null,
    /** Photo file name under assets/stations, if the station has one */
    val image: String? = null,
    val alias: List<String> = emptyList(),
    val lat: Double? = null,
    val lon: Double? = null,
) {
    fun name(language: AppLanguage) = when (language) {
        AppLanguage.Hebrew -> hebrew
        AppLanguage.English -> english
        AppLanguage.Russian -> russian
        AppLanguage.Arabic -> arabic
    }

    fun shortName(language: AppLanguage) = when (language) {
        AppLanguage.Hebrew -> shortName?.hebrew
        AppLanguage.English -> shortName?.english
        AppLanguage.Russian -> shortName?.russian
        AppLanguage.Arabic -> shortName?.arabic
    }

    val imageUri: String? get() = image?.let { "file:///android_asset/stations/$it" }
}
