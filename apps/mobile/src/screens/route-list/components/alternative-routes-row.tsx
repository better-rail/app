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

const BORDER_WIDTH = 2
const RADIUS = 16

/**
 * One row of the card wrapping a run of the open stations' trains. The first row carries the banner naming the
 * station, which a tester missed when it was small text, so it's the card's boldest part.
 */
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
          style={styles.banner}
          accessible
          accessibilityRole="header"
          accessibilityLabel={`${titles.title}. ${titles.subtitle}`}
        >
          <Text preset="bold" text={titles.title ?? ""} style={styles.title} />
          <Text text={titles.subtitle ?? ""} style={styles.subtitle} />
        </View>
      )}
      <View style={[styles.cards, isFirst && styles.firstCards]}>{children}</View>
    </View>
  )
}

/** The height a row adds around its route card, except the first row's banner, whose height depends on its text */
export const alternativeRowPadding = (position: AlternativeGroupPosition, spacing: number[]) =>
  spacing[2] + (position === "last" || position === "only" ? BORDER_WIDTH + spacing[3] : 0)

const styles = StyleSheet.create((theme) => ({
  row: {
    backgroundColor: theme.colors.alternativeBackground,
    borderColor: theme.colors.primary,
    borderLeftWidth: BORDER_WIDTH,
    borderRightWidth: BORDER_WIDTH,
  },
  firstRow: {
    borderTopWidth: BORDER_WIDTH,
    borderTopLeftRadius: RADIUS,
    borderTopRightRadius: RADIUS,
    overflow: "hidden",
  },
  lastRow: {
    borderBottomWidth: BORDER_WIDTH,
    borderBottomLeftRadius: RADIUS,
    borderBottomRightRadius: RADIUS,
    marginBottom: theme.spacing[3],
  },
  banner: {
    backgroundColor: theme.colors.primary,
    paddingHorizontal: theme.spacing[4],
    paddingVertical: theme.spacing[3],
  },
  title: {
    color: theme.colors.whiteText,
    fontSize: 18,
    lineHeight: 24,
  },
  subtitle: {
    color: theme.colors.whiteText,
    opacity: 0.9,
    fontSize: 14,
    lineHeight: 19,
    marginTop: 2,
  },
  // Inset only by the border and a hair more, so the times stay close to the other cards' columns
  cards: {
    paddingHorizontal: theme.spacing[1],
  },
  firstCards: {
    paddingTop: theme.spacing[2],
  },
}))
