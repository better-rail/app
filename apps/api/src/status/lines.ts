/**
 * lines.ts — the Israel Railways line catalogue used by the Service Status endpoint.
 *
 * Israel Railways publishes no official line numbering, so the grouping below
 * follows the community "Line Explorer" map built from the MOT GTFS feed: every
 * train number the feed runs is assigned to one of fourteen marketing lines
 * (e.g. "2" Binyamina – Ashkelon, "34" Karmiel – Be'er Sheva, "7" Hadera West –
 * Jerusalem). Weekend runs reuse the weekday number + 6000/7000 and are listed
 * explicitly as well.
 *
 * `stationIds` is the full ordered corridor of the line (every station any of
 * its trains calls at), as the app's canonical "3700"-style ids, so a trip that
 * carries an unknown train number can still be matched by its stop sequence.
 * The stations a line runs through without calling (an express line's Netanya)
 * are in through-stations.ts, generated from the map; `corridorOf` merges both.
 * The app keeps a display copy of this catalogue in
 * apps/mobile/src/data/rail-lines.ts (ids, badges and colours must stay in sync).
 *
 * `id` and `badge` are internal keys: Israel Railways publishes no line numbering and the app
 * shows neither — a passenger sees a line's colour and its name (the two termini). Three ids
 * differ from their badge (3X→34, 12→8, 8→12); always look a line up, never read one off the
 * other. See .claude/skills/israel-railways-lines for the numbering the catalogue follows.
 *
 * Generated from the Line Explorer export — regenerate rather than hand-edit.
 */

import { THROUGH_STATIONS } from "./through-stations"

export type RailLineId = "1" | "2" | "3" | "3X" | "4" | "5" | "25" | "6" | "7" | "12" | "9" | "10" | "11" | "8"

export type RailLineDefinition = {
  id: RailLineId
  /** The number shown in the line's badge (the catalogue id is not always the public number). */
  badge: string
  color: string
  textColor: string
  badgeStyle: "solid" | "outline"
  name: { he: string; en: string }
  /** Ordered corridor, first terminus to last, as "3700"-style station ids. */
  stationIds: string[]
  /** Every train number known to run on the line (weekday and weekend timetables). */
  trainNumbers: number[]
}

export const RAIL_LINES: RailLineDefinition[] = [
  {
    id: "1",
    badge: "1",
    color: "#B1DB1F",
    textColor: "#363942",
    badgeStyle: "solid",
    name: { he: "נהריה – מודיעין", en: "Nahariya – Modi'in" },
    stationIds: [
      "1600",
      "1500",
      "1400",
      "700",
      "1300",
      "1220",
      "2100",
      "2200",
      "2300",
      "2500",
      "2800",
      "2820",
      "3100",
      "3300",
      "3400",
      "3500",
      "3600",
      "3700",
      "4600",
      "4900",
      "8600",
      "300",
      "400",
    ],
    trainNumbers: [
      1, 2, 3, 8, 10, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119, 120,
      121, 122, 123, 124, 125, 126, 127, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143, 144, 145,
      147, 149, 151, 152, 153, 154, 155, 156, 157, 158, 159, 160, 161, 162, 163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 173,
      174, 175, 176, 177, 178, 179, 180, 181, 182, 183, 184, 185, 186, 187, 188, 189, 190, 191, 192, 194, 196, 198, 1161, 6001,
      6003, 6004, 6005, 6006, 6007, 6008, 6010, 6012, 6100, 6101, 6102, 6103, 6104, 6105, 6106, 6107, 6108, 6120, 6121, 6122,
      6123, 6124, 6125, 6126, 6127, 6128, 6129, 6130, 6131, 6132, 6133, 6134, 6135, 6136, 6137, 6138, 6139, 7002, 7148, 7149,
      7150, 7151, 7152, 7153, 7154, 7155, 7156, 7157, 7158, 7159, 7198,
    ],
  },
  {
    id: "2",
    badge: "2",
    color: "#0083CD",
    textColor: "#FFFFFF",
    badgeStyle: "solid",
    name: { he: "בנימינה – אשקלון", en: "Binyamina – Ashkelon" },
    stationIds: [
      "2800",
      "2820",
      "3100",
      "3300",
      "3310",
      "3400",
      "3500",
      "3600",
      "3700",
      "4600",
      "4900",
      "4800",
      "5150",
      "5000",
      "5300",
      "5200",
      "5410",
      "5800",
      "5900",
    ],
    trainNumbers: [
      217, 219, 220, 221, 222, 223, 224, 225, 226, 227, 228, 229, 230, 231, 232, 233, 234, 235, 236, 237, 238, 239, 240, 241, 242,
      243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 253, 254, 255, 256, 257, 258, 259, 260, 261, 262, 263, 264, 265, 266, 267,
      268, 269, 270, 271, 272, 273, 274, 275, 276, 277, 278, 279, 280, 281, 282, 283, 284, 285, 286, 287, 289, 290, 291, 294, 296,
      5289, 5296, 6220, 6221, 6222, 6223, 6224, 6225, 6226, 6227, 6228, 6229, 6230, 6231, 6232, 6233, 6234, 6235, 6236, 6237,
      6238, 6239, 6240, 6241, 7216, 7217, 7218, 7219, 7220, 7221, 7222, 7223, 7224, 7225, 7226, 7227,
    ],
  },
  {
    id: "3",
    badge: "3",
    color: "#1BC741",
    textColor: "#FFFFFF",
    badgeStyle: "solid",
    name: { he: "נהריה – באר שבע", en: "Nahariya – Be'er Sheva" },
    stationIds: [
      "1600",
      "1500",
      "1400",
      "700",
      "1300",
      "1220",
      "2100",
      "2200",
      "2300",
      "2500",
      "2800",
      "3500",
      "3600",
      "3700",
      "4600",
      "4900",
      "5000",
      "5010",
      "6900",
      "6150",
      "7000",
      "8550",
      "7300",
      "7320",
    ],
    trainNumbers: [
      4, 5, 6, 7, 12, 13, 14, 15, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42,
      43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 56, 6019, 6020, 6021, 6022, 6023, 6024, 6025, 6026, 6027, 6028, 6029, 6030,
      6031, 6032, 6033, 6034, 6035, 6036, 6037, 6039, 7015, 7016, 7017, 7018, 7019, 7020, 7021, 7022, 7023, 7024, 7025, 7026,
    ],
  },
  {
    id: "3X",
    badge: "34",
    color: "#FF7A00",
    textColor: "#FFFFFF",
    badgeStyle: "outline",
    name: { he: "כרמיאל – באר שבע", en: "Karmiel – Be'er Sheva" },
    stationIds: [
      "1840",
      "1820",
      "1400",
      "1220",
      "2100",
      "2200",
      "2300",
      "3500",
      "3600",
      "3700",
      "4600",
      "4900",
      "5000",
      "7000",
      "8550",
      "7300",
      "7320",
    ],
    trainNumbers: [401, 402, 403, 404, 405, 406, 407, 409, 418, 419, 420, 421, 422, 423, 424, 425, 426, 429],
  },
  {
    id: "4",
    badge: "4",
    color: "#FF0099",
    textColor: "#FFFFFF",
    badgeStyle: "solid",
    name: { he: "כרמיאל – חיפה", en: "Karmiel – Haifa" },
    stationIds: ["1840", "1820", "1400", "700", "1300", "1220", "2100", "2200", "2300"],
    trainNumbers: [
      400, 411, 414, 415, 416, 427, 440, 441, 442, 443, 444, 445, 446, 447, 448, 449, 450, 451, 452, 453, 454, 455, 456, 457, 458,
      459, 460, 461, 462, 463, 464, 465, 466, 467, 468, 469, 470, 471, 472, 473, 474, 475, 1446, 6440, 6441, 6442, 6443, 6444,
      6445, 6446, 6447, 6448, 6449, 6450, 6451, 6452, 6453, 6454, 6455, 6456, 6457, 6459, 7438, 7439, 7440, 7441, 7442, 7443,
      7444, 7445, 7447,
    ],
  },
  {
    id: "5",
    badge: "5",
    color: "#37C3FF",
    textColor: "#FFFFFF",
    badgeStyle: "solid",
    name: { he: "הרצליה – בית שמש", en: "Herzliya – Bet Shemesh" },
    stationIds: ["3500", "3600", "3700", "4600", "4900", "5000", "5010", "6300"],
    trainNumbers: [
      500, 501, 502, 503, 504, 505, 506, 507, 508, 509, 510, 511, 512, 513, 514, 515, 516, 517, 518, 519, 520, 521, 522, 523, 524,
      525, 526, 527, 528, 529, 530, 531, 532, 533, 534, 535, 1501, 6500, 6501, 6502, 6503, 6504, 6505, 6506, 6507, 6508, 6509,
      6510, 6511, 6512, 6513, 6514, 6515, 6516, 6517, 6518, 6519, 7500, 7501, 7502, 7503, 7504, 7505, 7506, 7507, 7508, 7509,
    ],
  },
  {
    id: "25",
    badge: "25",
    color: "#37C3FF",
    textColor: "#FFFFFF",
    badgeStyle: "outline",
    name: { he: "הרצליה – רחובות", en: "Herzliya – Rehovot" },
    stationIds: ["3500", "3600", "3700", "4600", "4900", "5000", "5200"],
    trainNumbers: [
      950, 952, 953, 954, 955, 956, 957, 958, 959, 961, 963, 968, 970, 972, 974, 975, 976, 977, 978, 979, 980, 981, 983, 985,
      6521,
    ],
  },
  {
    id: "6",
    badge: "6",
    color: "#EC0000",
    textColor: "#FFFFFF",
    badgeStyle: "solid",
    name: { he: "הרצליה – באר שבע", en: "Herzliya – Be'er Sheva" },
    stationIds: [
      "3500",
      "2940",
      "2960",
      "9200",
      "8700",
      "8800",
      "4250",
      "4170",
      "4100",
      "3600",
      "3700",
      "4600",
      "4900",
      "4640",
      "4660",
      "4680",
      "4690",
      "9800",
      "9000",
      "5800",
      "5900",
      "9600",
      "9650",
      "9700",
      "7300",
      "7320",
    ],
    trainNumbers: [
      300, 301, 302, 303, 304, 305, 306, 307, 308, 309, 310, 311, 312, 313, 314, 315, 316, 317, 318, 319, 320, 321, 322, 323, 324,
      325, 326, 327, 328, 329, 330, 331, 332, 333, 334, 335, 336, 337, 338, 339, 340, 341, 342, 343, 345, 347, 349, 609, 611, 613,
      614, 615, 616, 617, 618, 619, 620, 621, 622, 623, 624, 625, 626, 627, 628, 629, 630, 631, 632, 633, 634, 635, 636, 637, 638,
      639, 640, 641, 642, 643, 644, 645, 646, 647, 648, 649, 650, 651, 652, 653, 654, 655, 656, 657, 658, 659, 660, 661, 662, 663,
      664, 665, 666, 667, 668, 669, 670, 671, 672, 673, 674, 675, 676, 678, 679, 682, 683, 686, 687, 690, 6609, 6611, 6613, 6615,
      6616, 6617, 6618, 6619, 6620, 6621, 6622, 6623, 6624, 6625, 6626, 6627, 6628, 6629, 6630, 6631, 6632, 6634, 6636, 6638,
      7608, 7609, 7610, 7611, 7612, 7613, 7614, 7615, 7616, 7617, 7618, 7619, 7620,
    ],
  },
  {
    id: "7",
    badge: "7",
    color: "#FF5FBF",
    textColor: "#FFFFFF",
    badgeStyle: "solid",
    name: { he: "חדרה מערב – ירושלים", en: "Hadera West – Jerusalem" },
    stationIds: ["3100", "3300", "3400", "3500", "3600", "3700", "4600", "4900", "8600", "680"],
    trainNumbers: [
      700, 701, 702, 703, 704, 705, 706, 707, 708, 709, 710, 712, 713, 714, 715, 716, 717, 718, 719, 720, 721, 722, 723, 724, 725,
      726, 727, 728, 729, 730, 731, 732, 733, 734, 735, 736, 737, 738, 739, 740, 741, 742, 743, 744, 745, 746, 747, 748, 749, 750,
      751, 752, 753, 754, 755, 756, 757, 758, 759, 760, 761, 762, 763, 764, 765, 766, 767, 768, 769, 770, 771, 772, 773, 774, 775,
      776, 777, 778, 779, 780, 781, 782, 783, 784, 785, 789, 790, 791, 794, 795, 798, 799, 802, 803, 806, 807, 810, 811, 814, 815,
      6700, 6701, 6702, 6703, 6704, 6705, 6706, 6707, 6708, 6709, 6715, 6716, 6719, 6720, 6723, 6724, 6727, 6728, 6731, 6732,
      6735, 6736, 6739, 6740, 6743, 6744, 6747, 6748, 6751, 6752, 6755, 6756, 7715, 7716, 7717, 7718, 7719, 7720, 7721, 7722,
      7723, 7724, 8718, 9700, 9701, 9702, 9703, 9704, 9705, 9706, 9707, 9708, 9709, 9710,
    ],
  },
  {
    id: "12",
    badge: "8",
    color: "#8FD0CA",
    textColor: "#1F3D3A",
    badgeStyle: "solid",
    name: { he: "חיפה – ראש העין", en: "Haifa – Rosh Ha'Ayin" },
    stationIds: ["2300", "3900", "4300", "4310", "8800"],
    trainNumbers: [
      822, 824, 826, 827, 828, 829, 830, 831, 832, 833, 834, 835, 836, 837, 838, 839, 840, 841, 842, 843, 844, 845, 846, 847, 848,
      849, 850, 851, 852, 853, 854, 855, 856, 857, 858, 859, 860, 861, 862, 863, 864, 865, 866, 867, 868, 869, 870, 871, 872, 873,
      874, 875, 876, 877, 878, 879, 881, 883,
    ],
  },
  {
    id: "9",
    badge: "9",
    color: "#D176FF",
    textColor: "#FFFFFF",
    badgeStyle: "solid",
    name: { he: "לוד – ראשון לציון", en: "Lod – Rishon LeTsiyon" },
    stationIds: ["5000", "9100"],
    trainNumbers: [
      900, 901, 902, 903, 904, 905, 906, 907, 908, 909, 910, 911, 912, 913, 914, 915, 916, 917, 918, 919, 920, 921, 922, 923, 924,
      925, 926, 927, 928, 929, 930, 931, 932, 933, 1907, 6900, 6901, 6902, 6903, 6904, 6905, 6906, 6907, 6908, 6909, 6910, 6911,
      6912, 6913, 6914, 6915, 6916, 6917, 6918, 6919, 6920, 7900, 7901, 7902, 7903, 7904, 7905, 7906,
    ],
  },
  {
    id: "10",
    badge: "10",
    color: "#D176FF",
    textColor: "#FFFFFF",
    badgeStyle: "solid",
    name: { he: "מודיעין – ירושלים", en: "Modi'in – Jerusalem" },
    stationIds: ["400", "300", "680"],
    trainNumbers: [
      542, 543, 544, 545, 546, 547, 548, 549, 550, 551, 552, 553, 554, 555, 558, 559, 561, 562, 563, 564, 565, 566, 568, 569, 572,
      573, 574, 575, 576, 577, 578, 579, 580, 581, 582, 583, 584, 585, 586, 587, 588, 589, 592, 593, 594, 6542, 6543, 6544, 6545,
      6546, 6547, 6548, 6549, 6550, 6551, 6552, 6553, 6554, 6555, 6556, 6557, 6558, 6559, 6560, 6561, 7540, 7541, 7542, 7543,
      7544, 7545, 7546, 7547,
    ],
  },
  {
    id: "11",
    badge: "11",
    color: "#D176FF",
    textColor: "#FFFFFF",
    badgeStyle: "solid",
    name: { he: "בית שאן – עתלית", en: "Beit She'an – Atlit" },
    stationIds: ["1280", "1260", "1250", "1240", "1220", "2100", "2200", "2300", "2500"],
    trainNumbers: [
      59, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90,
      91, 92, 93, 94, 95, 96, 97, 98, 99, 6063, 6064, 6065, 6066, 6067, 6068, 6069, 6070, 6071, 6072, 6073, 6074, 6075, 6076,
      6077, 6078, 6079, 6080, 6081, 7057, 7058, 7059, 7060, 7061, 7062, 7063, 7064, 7065, 7066, 7067,
    ],
  },
  {
    id: "8",
    badge: "12",
    color: "#D176FF",
    textColor: "#FFFFFF",
    badgeStyle: "outline",
    name: { he: "באר שבע – דימונה", en: "Be'er Sheva – Dimona" },
    stationIds: ["7300", "7500"],
    trainNumbers: [990, 991, 994, 995, 996, 997, 998, 999, 1991, 6990, 6991, 6992, 6993, 6994, 6995, 7990, 7991],
  },
]

export const railLineById: ReadonlyMap<RailLineId, RailLineDefinition> = new Map(RAIL_LINES.map((line) => [line.id, line]))

/**
 * Lines that left the catalogue, each with the lines that took its trains over (none when nothing did). A line that
 * only changes its route or its name keeps its id and is not listed here. Station alerts registered for a retired line
 * follow its successors (`linesInForce`), and the apps do the same with the alerts they keep (the catalogue they
 * download carries this table), so an entry stays for as long as an app that knew the line may still open.
 */
export const RETIRED_RAIL_LINES: Record<string, RailLineId[]> = {}

type LineChoiceCatalogue = { lines: { id: string; stationIds: string[] }[]; retired: Record<string, string[]> }

/**
 * The lines a station's alerts are limited to, in today's catalogue: a retired line gives way to the lines that took
 * over and call at the station, and a line the catalogue never had is dropped. Null, every line calling there, when
 * that was the choice or when none of the chosen lines is left: the station is still followed, so it must not go quiet.
 */
export const linesInForce = (
  lineIds: string[] | null,
  stationId: string,
  catalogue: LineChoiceCatalogue = { lines: RAIL_LINES, retired: RETIRED_RAIL_LINES },
): string[] | null => {
  if (lineIds === null) return null
  const byId = new Map(catalogue.lines.map((line) => [line.id, line]))
  const inForce: string[] = []
  const add = (id: string) => {
    if (!inForce.includes(id)) inForce.push(id)
  }
  const follow = (id: string, seen: Set<string>) => {
    if (seen.has(id)) return
    seen.add(id)
    const line = byId.get(id)
    if (line) {
      if (line.stationIds.includes(stationId)) add(id)
      return
    }
    for (const successor of catalogue.retired[id] ?? []) follow(successor, seen)
  }
  for (const id of lineIds) {
    if (byId.has(id)) add(id)
    else follow(id, new Set())
  }
  return inForce.length ? inForce : null
}

/** One station of a line's track: called at, or run through without stopping. */
export type CorridorStop = { stationId: string; calls: boolean }

const corridors = new Map<RailLineId, CorridorStop[]>()

/**
 * The line's whole track in order: every station its trains call at, and between them the
 * stations they run through without stopping. A suspended stretch cuts a line when both its
 * ends are on this corridor, whether or not the line calls there.
 */
export const corridorOf = (line: RailLineDefinition): CorridorStop[] => {
  let corridor = corridors.get(line.id)
  if (corridor) return corridor
  corridor = []
  for (const stationId of line.stationIds) {
    corridor.push({ stationId, calls: true })
    for (const through of THROUGH_STATIONS[line.id])
      if (through.after === stationId) corridor.push({ stationId: through.stationId, calls: false })
  }
  corridors.set(line.id, corridor)
  return corridor
}
