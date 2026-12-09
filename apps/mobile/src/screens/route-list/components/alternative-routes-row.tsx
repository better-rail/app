import React from "react"
import { View } from "react-native"
import { StyleSheet } from "react-native-unistyles"
import { Text } from "@/components"
import { translate } from "@/i18n"
import { stationsObject, stationLocale } from "@/data/stations"
import type { AlternativeStations } from "@/services/api"
import type { AlternativeGroupPosition } from "../route-list-query"

const stationName = (stationId: string) => stationsObject[stationId]?.[stationLocale] ?? ""

/**
 * The card title names the open station the trains leave from or arrive at, and the subtitle says the rider's
 * station has none at these hours, so they're never taken for trains of the station the rider picked.
 */
export function alternativeRoutesTitles(
  { originId, destinationId }: { originId: string; destinationId: string },
  alternative: AlternativeStations,
) {
  const originReplaced = alternative.originId !== originId
  const destinationReplaced = alternative.destinationId !== destinationId

  if (originReplaced && destinationReplaced) {
    return {
      title: translate("routes.alternativeBetweenTitle", {
        origin: stationName(alternative.originId),
        destination: stationName(alternative.destinationId),
      }),
      subtitle: translate("routes.alternativeNoTrainsBetween"),
    }
  }
  if (originReplaced) {
    return {
      title: translate("routes.alternativeFromTitle", { station: stationName(alternative.originId) }),
      subtitle: translate("routes.alternativeNoTrainsFrom", { station: stationName(originId) }),
    }
  }
  return {
    title: translate("routes.alternativeToTitle", { station: stationName(alternative.destinationId) }),
    subtitle: translate("routes.alternativeNoTrainsTo", { station: stationName(destinationId) }),
  }
}

type Props = {
  position: AlternativeGroupPosition
  originId: string
  destinationId: string
  alternativeStations: AlternativeStations
  children: React.ReactNode
}

/** One row of the card wrapping a run of the open stations' trains; the first row carries the card's title */
export function AlternativeRoutesRow({ position, originId, destinationId, alternativeStations, children }: Props) {
  const isFirst = position === "first" || position === "only"
  const isLast = position === "last" || position === "only"
  const titles = isFirst ? alternativeRoutesTitles({ originId, destinationId }, alternativeStations) : undefined

  return (
    <View
      testID={isFirst ? "alternative-routes-card" : undefined}
      style={[styles.row, isFirst && styles.firstRow, isLast && styles.lastRow]}
    >
      {titles && (
        <View
          style={styles.header}
          accessible
          accessibilityRole="header"
          accessibilityLabel={`${titles.title}. ${titles.subtitle}`}
        >
          <Text preset="bold" text={titles.title ?? ""} style={styles.title} />
          <Text text={titles.subtitle ?? ""} style={styles.subtitle} />
        </View>
      )}
      {children}
    </View>
  )
}

/** The height a row adds around its route card, except the first row's title, whose height depends on its text */
export const alternativeRowPadding = (position: AlternativeGroupPosition, spacing: number[]) =>
  spacing[2] + (position === "last" || position === "only" ? spacing[3] : 0)

const styles = StyleSheet.create((theme) => ({
  row: {
    backgroundColor: theme.colors.secondaryLighter,
    paddingHorizontal: theme.spacing[2],
  },
  firstRow: {
    borderTopLeftRadius: 16,
    borderTopRightRadius: 16,
    paddingTop: theme.spacing[3],
  },
  lastRow: {
    borderBottomLeftRadius: 16,
    borderBottomRightRadius: 16,
    marginBottom: theme.spacing[3],
  },
  header: {
    paddingHorizontal: theme.spacing[2],
    paddingBottom: theme.spacing[3],
  },
  title: {
    fontSize: 16,
  },
  subtitle: {
    color: theme.colors.label,
    fontSize: 14,
  },
}))
