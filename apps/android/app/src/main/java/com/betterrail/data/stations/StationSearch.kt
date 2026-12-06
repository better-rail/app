package com.betterrail.data.stations

import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

// Standard Hebrew keyboard (SI-1452): each Hebrew character → the Latin key it sits on.
private val hebrewToLatinKey = mapOf(
    'ק' to 'e', 'ר' to 'r', 'א' to 't', 'ט' to 'y', 'ו' to 'u', 'ן' to 'i', 'ם' to 'o', 'פ' to 'p',
    'ש' to 'a', 'ד' to 's', 'ג' to 'd', 'כ' to 'f', 'ע' to 'g', 'י' to 'h', 'ח' to 'j', 'ל' to 'k',
    'ך' to 'l', 'ף' to ';', 'ז' to 'z', 'ס' to 'x', 'ב' to 'c', 'ה' to 'v', 'נ' to 'b', 'מ' to 'n',
    'צ' to 'm', 'ת' to ',', 'ץ' to '.', '\'' to 'w', '.' to '/',
)

/** What typing `text` with the keyboard left on English produces, e.g. "השלום" → "vakuo". */
fun hebrewToQwerty(text: String): String = text.map { hebrewToLatinKey[it] ?: it }.joinToString("")

private fun hasHebrew(text: String) = text.any { Character.UnicodeScript.of(it.code) == Character.UnicodeScript.HEBREW }

/**
 * Fuzzy station search — a port of the Fuse.js 7.5 configuration in `packages/stations/src/search.ts`
 * (Bitap with `threshold: 0.32`, `ignoreLocation: true`, weighted keys and field-length norm), so results rank the same.
 */
class StationSearch(private val stations: List<Station>) {

    private class Field(val text: String, val norm: Double)
    private class Key(val weight: Double, val values: (Station) -> List<String>)

    private val keys: List<Key> = run {
        val raw = listOf(
            2.0 to { s: Station -> listOf(s.hebrew) },
            2.0 to { s: Station -> listOf(s.english) },
            1.0 to { s: Station -> s.alias },
            1.0 to { s: Station -> listOf(s.russian) },
            1.0 to { s: Station -> listOf(s.arabic) },
            1.0 to { s: Station -> (listOf(s.hebrew) + s.alias.filter(::hasHebrew)).map(::hebrewToQwerty) },
        )
        val total = raw.sumOf { it.first }
        raw.map { (weight, values) -> Key(weight / total, values) }
    }

    private val records: List<List<List<Field>>> = stations.map { station ->
        keys.map { key -> key.values(station).filter { it.isNotBlank() }.map { Field(it, fieldNorm(it)) } }
    }

    fun search(query: String): List<Station> {
        if (query.isBlank()) return stations
        val searcher = BitapSearcher(query.lowercase(java.util.Locale.ROOT))
        val scored = ArrayList<Pair<Int, Double>>()
        records.forEachIndexed { index, record ->
            var total = 1.0
            var matched = false
            record.forEachIndexed { keyIndex, fields ->
                val weight = keys[keyIndex].weight
                for (field in fields) {
                    val result = searcher.searchIn(field.text) ?: continue
                    matched = true
                    val score = if (result == 0.0) Math.ulp(1.0) else result
                    total *= score.pow(weight * field.norm)
                }
            }
            if (matched) scored += index to total
        }
        return scored.sortedWith(compareBy({ it.second }, { it.first })).map { stations[it.first] }
    }

    private companion object {
        const val THRESHOLD = 0.32

        fun isWordSeparator(c: Char) = c.code in 9..13 || c.code == 32 || c.code == 160

        /** 1/√tokens rounded to 3 decimals, as Fuse's field norm. */
        fun fieldNorm(text: String): Double {
            var tokens = 0
            var inWord = false
            for (c in text) {
                if (!isWordSeparator(c)) {
                    if (!inWord) tokens++
                    inWord = true
                } else {
                    inWord = false
                }
            }
            if (tokens == 0) tokens = 1
            return jsRound(1000 / sqrt(tokens.toDouble())) / 1000
        }

        fun jsRound(x: Double) = floor(x + 0.5)
    }

    private class Chunk(val pattern: String, val alphabet: Map<Char, Int>)

    private class BitapSearcher(val pattern: String) {
        private val chunks: List<Chunk> = buildList {
            fun add(p: String) = add(Chunk(p, alphabetOf(p)))
            if (pattern.length > 32) {
                val remainder = pattern.length % 32
                val end = pattern.length - remainder
                var i = 0
                while (i < end) {
                    add(pattern.substring(i, i + 32)); i += 32
                }
                if (remainder > 0) add(pattern.substring(pattern.length - 32))
            } else {
                add(pattern)
            }
        }

        private fun alphabetOf(p: String): Map<Char, Int> {
            val mask = HashMap<Char, Int>()
            p.forEachIndexed { i, c -> mask[c] = (mask[c] ?: 0) or (1 shl (p.length - i - 1)) }
            return mask
        }

        /** The match score (0 = exact), or null when the text doesn't match. */
        fun searchIn(rawText: String): Double? {
            val text = rawText.lowercase(java.util.Locale.ROOT)
            if (pattern == text) return 0.0
            var total = 0.0
            var hasMatch = false
            for (chunk in chunks) {
                val (isMatch, score) = bitap(text, chunk.pattern, chunk.alphabet)
                if (isMatch) hasMatch = true
                total += score
            }
            return if (hasMatch) total / chunks.size else null
        }

        // Fuse's bitap with ignoreLocation, kept line for line, quirks included (the last computed score wins)
        private fun bitap(text: String, pattern: String, alphabet: Map<Char, Int>): Pair<Boolean, Double> {
            val patternLen = pattern.length
            val textLen = text.length
            val expectedLocation = 0
            var currentThreshold = THRESHOLD
            var bestLocation = expectedLocation
            fun calcScore(errors: Int) = errors.toDouble() / patternLen

            var index = text.indexOf(pattern, bestLocation)
            while (index > -1) {
                currentThreshold = min(calcScore(0), currentThreshold)
                bestLocation = index + patternLen
                index = if (bestLocation > textLen) -1 else text.indexOf(pattern, bestLocation)
            }

            bestLocation = -1
            var lastBitArr = IntArray(0)
            var finalScore = 1.0
            var binMax = patternLen + textLen
            val mask = 1 shl (patternLen - 1)

            for (i in 0 until patternLen) {
                var binMin = 0
                var binMid = binMax
                while (binMin < binMid) {
                    if (calcScore(i) <= currentThreshold) binMin = binMid else binMax = binMid
                    binMid = floor((binMax - binMin) / 2.0 + binMin).toInt()
                }
                binMax = binMid
                var start = max(1, expectedLocation - binMid + 1)
                val finish = min(expectedLocation + binMid, textLen) + patternLen
                val bitArr = IntArray(finish + 2)
                bitArr[finish + 1] = (1 shl i) - 1
                var j = finish
                while (j >= start) {
                    val currentLocation = j - 1
                    val charMatch = if (currentLocation < textLen) alphabet[text[currentLocation]] ?: 0 else 0
                    bitArr[j] = ((bitArr[j + 1] shl 1) or 1) and charMatch
                    if (i != 0) {
                        val l1 = lastBitArr.getOrElse(j + 1) { 0 }
                        val l0 = lastBitArr.getOrElse(j) { 0 }
                        bitArr[j] = bitArr[j] or (((l1 or l0) shl 1) or 1 or l1)
                    }
                    if (bitArr[j] and mask != 0) {
                        finalScore = calcScore(i)
                        if (finalScore <= currentThreshold) {
                            currentThreshold = finalScore
                            bestLocation = currentLocation
                            if (bestLocation <= expectedLocation) break
                            start = max(1, 2 * expectedLocation - bestLocation)
                        }
                    }
                    j--
                }
                if (calcScore(i + 1) > currentThreshold) break
                lastBitArr = bitArr
            }
            return (bestLocation >= 0) to max(0.001, finalScore)
        }
    }
}
