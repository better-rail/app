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
    /** The same, over another that is above and beside it */
    High("bottom", 0, -68),
    AboveRight("bottom-left", 8, -12),
    /** Over the door, and more of it to the right */
    AboveAndRight("bottom-left", -32, -12),
    BelowLeft("top-right", 10, 12),
    /** Under another that is below */
    LowLeft("top-right", 10, 54),
    BelowRight("top-left", -10, 12);

    val offset get() = "[$x,$y]"

    /** What the door needs of the map for it and for a label of two lines, as wide as they get */
    fun mark(at: TrackCoordinate): TiltedView.Mark {
        val (left, right) = when (this) {
            AboveLeft, HighLeft, BelowLeft, LowLeft -> WIDEST - x to x.toDouble()
            Above, High -> WIDEST / 2 to WIDEST / 2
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

        /** Haifa Hof HaKarmel's: the platforms, the way in from the beach, and the hall over the tracks. */
        val hofHaKarmel = listOf(
            StationHall(
                "hofcarmel-tracks",
                null,
                listOf(
                    TrackCoordinate(32.7930028, 34.9582236), TrackCoordinate(32.7924908, 34.957324),
                    TrackCoordinate(32.7934832, 34.9565307), TrackCoordinate(32.7939952, 34.9574303),
                ),
            ),
            StationHall(
                "hofcarmel-sea",
                Door(662, TrackCoordinate(32.793039, 34.957176), LabelSide.BelowLeft),
                listOf(
                    TrackCoordinate(32.7927727, 34.9574615), TrackCoordinate(32.7926258, 34.9572035),
                    TrackCoordinate(32.7930164, 34.9568913), TrackCoordinate(32.7931633, 34.9571493),
                ),
            ),
            StationHall(
                "hofcarmel-main",
                Door(661, TrackCoordinate(32.793738, 34.957656), LabelSide.BelowRight),
                listOf(
                    TrackCoordinate(32.7933116, 34.9582266), TrackCoordinate(32.7930076, 34.9576926),
                    TrackCoordinate(32.7937183, 34.9571245), TrackCoordinate(32.7940222, 34.9576585),
                ),
            ),
        )

        /** Haifa Bat Galim's only one. */
        val batGalim = listOf(
            StationHall(
                "batgalim-station",
                Door(660, TrackCoordinate(32.830627, 34.982057), LabelSide.BelowRight),
                listOf(
                    TrackCoordinate(32.8294938, 34.981176), TrackCoordinate(32.8305668, 34.980636),
                    TrackCoordinate(32.8311325, 34.9822161), TrackCoordinate(32.8300595, 34.982756),
                ),
            ),
        )

        /** Haifa Center HaShmona's only one. Its hall is closed for works since February 2024: the door is the temporary one by the bridge to the port. */
        val haShmona = listOf(
            StationHall(
                "hashmona-station",
                Door(663, TrackCoordinate(32.821866, 34.99737), LabelSide.BelowLeft),
                listOf(
                    TrackCoordinate(32.8229239, 34.9966271), TrackCoordinate(32.8224366, 34.9982142),
                    TrackCoordinate(32.8216193, 34.9978615), TrackCoordinate(32.8221065, 34.9962745),
                ),
            ),
        )

        /** HaMifrats Central's: the coast's platforms and the Valley's, the ways in from the cable car and from the mall, and the hall over the buses. */
        val haMifrats = listOf(
            StationHall(
                "hamifrats-tracks",
                null,
                listOf(
                    TrackCoordinate(32.7937065, 35.0342343), TrackCoordinate(32.7950848, 35.0365671),
                    TrackCoordinate(32.7939455, 35.0375125), TrackCoordinate(32.7925672, 35.0351798),
                ),
            ),
            StationHall(
                "hamifrats-cable",
                Door(772, TrackCoordinate(32.793211, 35.033218), LabelSide.AboveRight),
                listOf(
                    TrackCoordinate(32.7933497, 35.0326505), TrackCoordinate(32.7935892, 35.0330559),
                    TrackCoordinate(32.7930662, 35.0334899), TrackCoordinate(32.7928266, 35.0330845),
                ),
            ),
            StationHall(
                "hamifrats-emek",
                null,
                listOf(
                    TrackCoordinate(32.7933028, 35.0323015), TrackCoordinate(32.7942139, 35.0338437),
                    TrackCoordinate(32.7931613, 35.0347171), TrackCoordinate(32.7922501, 35.033175),
                ),
            ),
            StationHall(
                "hamifrats-main",
                Door(740, TrackCoordinate(32.793093, 35.035254), LabelSide.BelowLeft),
                listOf(
                    TrackCoordinate(32.7933096, 35.034423), TrackCoordinate(32.7937196, 35.0351169),
                    TrackCoordinate(32.793047, 35.0356751), TrackCoordinate(32.792637, 35.0349812),
                ),
            ),
            StationHall(
                "hamifrats-mall",
                Door(769, TrackCoordinate(32.793695, 35.037203), LabelSide.LowLeft),
                listOf(
                    TrackCoordinate(32.7938867, 35.0368421), TrackCoordinate(32.7940107, 35.037052),
                    TrackCoordinate(32.7936424, 35.0373576), TrackCoordinate(32.7935184, 35.0371477),
                ),
            ),
        )

        /** Hutzot HaMifrats' only one. */
        val hutzotHaMifrats = listOf(
            StationHall(
                "hutzot-station",
                Door(659, TrackCoordinate(32.80933, 35.054491), LabelSide.BelowRight),
                listOf(
                    TrackCoordinate(32.8092576, 35.0537509), TrackCoordinate(32.8100383, 35.0542852),
                    TrackCoordinate(32.8097111, 35.054957), TrackCoordinate(32.8089304, 35.0544227),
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
         * Netanya's: the platforms with the bridge between them, the hall by the bus stops, and the one across the tracks with the rest of
         * the bridge, which is only its way in. Israel Railways has the entrances some 15 and 20 meters to the north. Both are behind their
         * roofs as they are seen, so the marks are just outside the doors.
         */
        val netanya = listOf(
            StationHall(
                "netanya-tracks",
                null,
                listOf(
                    TrackCoordinate(32.3203449, 34.8687865), TrackCoordinate(32.3205007, 34.869472),
                    TrackCoordinate(32.3194542, 34.8698025), TrackCoordinate(32.3192984, 34.8691171),
                ),
            ),
            StationHall(
                "netanya-west",
                Door(610, TrackCoordinate(32.31992, 34.868916), LabelSide.High),
                listOf(
                    TrackCoordinate(32.3202563, 34.868742), TrackCoordinate(32.3203537, 34.8691704),
                    TrackCoordinate(32.3197323, 34.8693666), TrackCoordinate(32.3196349, 34.8689383),
                ),
            ),
            StationHall(
                "netanya-east",
                Door(609, TrackCoordinate(32.319861, 34.869787), LabelSide.Above),
                listOf(
                    TrackCoordinate(32.3198906, 34.8691855), TrackCoordinate(32.3200316, 34.869806),
                    TrackCoordinate(32.319453, 34.8699888), TrackCoordinate(32.319312, 34.8693683),
                ),
            ),
        )

        /**
         * Netanya Sapir's: the hall on the street, and the bridge from it to the platforms it is the only way in to. Israel Railways has the
         * entrance some 10 meters to the north, at the corner of its roof.
         */
        val netanyaSapir = listOf(
            StationHall(
                "netanyasapir-station",
                Door(611, TrackCoordinate(32.279664, 34.864649), LabelSide.BelowRight),
                listOf(
                    TrackCoordinate(32.2803226, 34.865783), TrackCoordinate(32.2794292, 34.8662739),
                    TrackCoordinate(32.2788541, 34.8648208), TrackCoordinate(32.2797476, 34.8643299),
                ),
            ),
        )

        /**
         * Hadera West's: the hall with the rolled roofs behind it, and the platforms it is the only way in to. Israel Railways has the
         * entrance some 25 meters to the south-west, past the way out.
         */
        val haderaWest = listOf(
            StationHall(
                "haderawest-station",
                Door(657, TrackCoordinate(32.438131, 34.899474), LabelSide.BelowRight),
                listOf(
                    TrackCoordinate(32.4387625, 34.898435), TrackCoordinate(32.4388754, 34.8999595),
                    TrackCoordinate(32.4379101, 34.9000592), TrackCoordinate(32.4377972, 34.8985347),
                ),
            ),
        )

        /**
         * Hadera East's: the hall and the platforms it is the only way in to, by a subway. Israel Railways has the entrance some 100
         * meters to the south-east, on the platforms.
         */
        val haderaEast = listOf(
            StationHall(
                "haderaeast-station",
                Door(779, TrackCoordinate(32.444403, 34.95042), LabelSide.BelowLeft),
                listOf(
                    TrackCoordinate(32.4456265, 34.9500727), TrackCoordinate(32.4455274, 34.95141),
                    TrackCoordinate(32.4438843, 34.9512403), TrackCoordinate(32.4439834, 34.949903),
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
