package com.betterrail.ui.status

import com.betterrail.data.status.OpenBadge
import com.betterrail.data.tracks.TrackCoordinate
import com.betterrail.ui.map.TiltedView
import kotlin.math.max

/** An entrance of the station the map is on: where its door is, whether it is open, and what its label says of it. */
data class EntranceMark(val id: Long, val at: TrackCoordinate, val badge: OpenBadge?, val name: String, val state: String?)

/** Where an entrance's label is from its door, by which of its corners, in dp right and down */
internal enum class LabelSide(val anchor: String, private val x: Int, private val y: Int) {
    AboveLeft("bottom-right", -8, -12),
    /** Over another that is above */
    HighLeft("bottom-right", -8, -54),
    Above("bottom", 0, -10),
    AboveRight("bottom-left", 8, -12),
    /** Over the door, and more of it to the right */
    AboveAndRight("bottom-left", -32, -12),
    BelowLeft("top-right", 10, 12),
    BelowRight("top-left", -10, 12);

    val offset get() = "[$x,$y]"

    /** What the door needs of the map for it and for a label of two lines, as wide as they get */
    fun mark(at: TrackCoordinate): TiltedView.Mark {
        val (left, right) = when (this) {
            AboveLeft, HighLeft, BelowLeft -> WIDEST - x to x.toDouble()
            Above -> WIDEST / 2 to WIDEST / 2
            AboveRight, AboveAndRight, BelowRight -> -x.toDouble() to WIDEST + x
        }
        val (above, below) = if (y < 0) 52.0 - y to 15.0 else 15.0 to 52.0 + y
        return TiltedView.Mark(at, above, below, left = max(0.0, left - MARGIN), right = max(0.0, right - MARGIN))
    }

    companion object {
        /** A label's text wraps at this, in dp, and [PADDING] is either side of it */
        const val TEXT = 150f
        const val PADDING = 10f
        private const val WIDEST = TEXT + 2.0 * PADDING

        /** How far a label may reach out of the sides of the room for the map's places */
        private const val MARGIN = 16
    }
}

/**
 * A hall of a station: its 3D model as [StationModel.viewpoint] has it, lying on the ground it covers in the view from there, so that
 * it stands where the hall does. It is lit while its own entrance is open, and grey while that is closed; one between the entrances,
 * while any of them is.
 */
internal class StationHall private constructor(
    /** Its picture's, without the look */
    private val name: String,
    val door: Door?,
    /** Of the picture on the ground: far left, far right, near right, near left */
    val corners: List<TrackCoordinate>,
) {
    /**
     * @property entrance Israel Railways' number for it
     * @property at The page of the station has some of them elsewhere
     * @property label Where its label is clear of the halls
     */
    data class Door(val entrance: Long, val at: TrackCoordinate, val label: LabelSide)

    fun isClosed(entrances: List<EntranceMark>): Boolean {
        val ways = if (door == null) entrances else entrances.filter { it.id == door.entrance }
        return ways.isNotEmpty() && ways.all { it.badge == OpenBadge.Closed }
    }

    fun picture(isOpen: Boolean, dark: Boolean) = name + (if (isOpen) "" else "-closed") + if (dark) "-night" else ""

    /** In all of its looks */
    val pictures get() = listOf(true, false).flatMap { isOpen -> listOf(true, false).map { picture(isOpen, dark = it) } }

    companion object {
        /** Tel Aviv HaShalom's, either side of the road bridge. The corners are from the models' `pictures.json`: the pictures are cut to them. */
        val haShalom = listOf(
            StationHall(
                "hashalom-north",
                Door(638, TrackCoordinate(32.073082, 34.793165), LabelSide.AboveLeft),
                listOf(
                    TrackCoordinate(32.0733569, 34.7923163), TrackCoordinate(32.0741109, 34.7927876),
                    TrackCoordinate(32.0736935, 34.7937105), TrackCoordinate(32.0729395, 34.7932392),
                ),
            ),
            StationHall(
                "hashalom-south",
                Door(707, TrackCoordinate(32.072789, 34.79313), LabelSide.BelowRight),
                listOf(
                    TrackCoordinate(32.0722833, 34.7922424), TrackCoordinate(32.0730405, 34.7927157),
                    TrackCoordinate(32.0726256, 34.7936331), TrackCoordinate(32.0718685, 34.7931597),
                ),
            ),
        )

        /** Tel Aviv University's: the platforms' vault, and the ways in over the tracks from the campus and from the fairgrounds. */
        val university = listOf(
            StationHall(
                "university-vault",
                null,
                listOf(
                    TrackCoordinate(32.102976, 34.8040826), TrackCoordinate(32.1037083, 34.8038193),
                    TrackCoordinate(32.1039583, 34.804781), TrackCoordinate(32.1032261, 34.8050443),
                ),
            ),
            StationHall(
                "university-west",
                Door(724, TrackCoordinate(32.104614, 34.804208), LabelSide.BelowLeft),
                listOf(
                    TrackCoordinate(32.1041688, 34.8039203), TrackCoordinate(32.1045822, 34.8037716),
                    TrackCoordinate(32.1047098, 34.8042624), TrackCoordinate(32.1042964, 34.8044111),
                ),
            ),
            StationHall(
                "university-expo",
                Door(725, TrackCoordinate(32.103627, 34.805316), LabelSide.BelowRight),
                listOf(
                    TrackCoordinate(32.1034874, 34.8051946), TrackCoordinate(32.1036797, 34.8051254),
                    TrackCoordinate(32.1037514, 34.8054013), TrackCoordinate(32.1035591, 34.8054704),
                ),
            ),
        )

        /** Tel Aviv Savidor Center's: the bridges to Modai and to the Bursa, the platforms, and the old hall. */
        val savidor = listOf(
            StationHall(
                "savidor-modai",
                Door(703, TrackCoordinate(32.084976, 34.798463), LabelSide.AboveRight),
                listOf(
                    TrackCoordinate(32.0853522, 34.7987562), TrackCoordinate(32.0848917, 34.7992105),
                    TrackCoordinate(32.0844014, 34.7985234), TrackCoordinate(32.0848618, 34.7980691),
                ),
            ),
            StationHall(
                "savidor-bursa",
                Door(736, TrackCoordinate(32.083745, 34.799963), LabelSide.HighLeft),
                listOf(
                    TrackCoordinate(32.084529, 34.7995233), TrackCoordinate(32.0836953, 34.8003459),
                    TrackCoordinate(32.0829478, 34.7992985), TrackCoordinate(32.0837815, 34.7984759),
                ),
            ),
            StationHall(
                "savidor-tracks",
                null,
                listOf(
                    TrackCoordinate(32.0851251, 34.798774), TrackCoordinate(32.0840932, 34.799792),
                    TrackCoordinate(32.0830445, 34.7983225), TrackCoordinate(32.0840764, 34.7973045),
                ),
            ),
            StationHall(
                "savidor-west",
                Door(642, TrackCoordinate(32.083599, 34.796926), LabelSide.BelowRight),
                listOf(
                    TrackCoordinate(32.0843762, 34.797706), TrackCoordinate(32.0839191, 34.7981569),
                    TrackCoordinate(32.0832255, 34.797185), TrackCoordinate(32.0836826, 34.7967341),
                ),
            ),
        )

        /** Tel Aviv HaHagana's only one. */
        val haHagana = listOf(
            StationHall(
                "hahagana",
                Door(643, TrackCoordinate(32.054307, 34.784811), LabelSide.BelowRight),
                listOf(
                    TrackCoordinate(32.0530098, 34.784646), TrackCoordinate(32.0535369, 34.7837611),
                    TrackCoordinate(32.054582, 34.7846213), TrackCoordinate(32.0540549, 34.7855061),
                ),
            ),
        )

        /** Jerusalem Yitzhak Navon's: the hall, and the roofs over the eastern way down. */
        val navon = listOf(
            StationHall(
                "navon-hall",
                Door(669, TrackCoordinate(31.788333, 35.202439), LabelSide.BelowRight),
                listOf(
                    TrackCoordinate(31.7876953, 35.2021246), TrackCoordinate(31.7882966, 35.2018681),
                    TrackCoordinate(31.7885887, 35.2028088), TrackCoordinate(31.7879874, 35.2030653),
                ),
            ),
            StationHall(
                "navon-east",
                Door(782, TrackCoordinate(31.787949, 35.203105), LabelSide.BelowRight),
                listOf(
                    TrackCoordinate(31.7878569, 35.2029401), TrackCoordinate(31.7881694, 35.2028068),
                    TrackCoordinate(31.7882713, 35.203135), TrackCoordinate(31.7879588, 35.2032683),
                ),
            ),
        )

        /**
         * Bet Yehoshua's: the platforms, the village's hall, and the one by the car park. Israel Railways has each entrance on the
         * other's side of the tracks. Both are entered from the north, behind the halls as they are seen, so the marks are just outside the doors.
         */
        val betYehoshua = listOf(
            StationHall(
                "yehoshua-tracks",
                null,
                listOf(
                    TrackCoordinate(32.262671, 34.8595867), TrackCoordinate(32.2629822, 34.860373),
                    TrackCoordinate(32.2622286, 34.860787), TrackCoordinate(32.2619174, 34.8600007),
                ),
            ),
            StationHall(
                "yehoshua-east",
                Door(602, TrackCoordinate(32.262489, 34.86037), LabelSide.AboveAndRight),
                listOf(
                    TrackCoordinate(32.2625762, 34.8600192), TrackCoordinate(32.262714, 34.8603673),
                    TrackCoordinate(32.2623054, 34.8605918), TrackCoordinate(32.2621676, 34.8602437),
                ),
            ),
            StationHall(
                "yehoshua-west",
                Door(603, TrackCoordinate(32.262613, 34.860056), LabelSide.AboveLeft),
                listOf(
                    TrackCoordinate(32.2626269, 34.8597781), TrackCoordinate(32.262772, 34.8601445),
                    TrackCoordinate(32.2624129, 34.8603417), TrackCoordinate(32.2622679, 34.8599753),
                ),
            ),
        )

        /**
         * Herzliya's: the round hall across the motorway from its platforms, and what it is the only way in to. The stairs to the
         * footbridge only lead out. Israel Railways has the entrance at the north of the hall, and it is at the south-east.
         */
        val herzliya = listOf(
            StationHall(
                "herzliya-station",
                Door(656, TrackCoordinate(32.163669, 34.818517), LabelSide.BelowLeft),
                listOf(
                    TrackCoordinate(32.1650593, 34.8165401), TrackCoordinate(32.1655367, 34.8186368),
                    TrackCoordinate(32.1635883, 34.8192512), TrackCoordinate(32.1631109, 34.8171545),
                ),
            ),
        )
    }
}
