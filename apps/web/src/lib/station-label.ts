/** The first " - " or " – " in a station name: what splits a city from the station's own name ("Tel Aviv - HaShalom"). */
const SEPARATOR = / [-–] /

function splitAtSeparator(name: string): [string, string] | undefined {
  const match = SEPARATOR.exec(name)
  if (!match) return undefined
  return [name.slice(0, match.index).trim(), name.slice(match.index + match[0].length).trim()]
}

/**
 * How an alternative trip's card names the open station that stands in for the picked one, in the small label above
 * its time. Next to a picked station in the same city the city adds nothing, so it is dropped ("Savidor Center" for
 * HaShalom), but only when what is left still reads as a station: a lone word like "West" says too little. The iOS and
 * Android apps apply the same rule, so keep them in step.
 */
export function stationLabelName(openName: string, pickedName: string): string {
  const open = splitAtSeparator(openName)
  const picked = splitAtSeparator(pickedName)
  if (open && picked && open[0] === picked[0] && open[1].split(/\s+/).filter(Boolean).length >= 2) return open[1]
  return openName.trim()
}
