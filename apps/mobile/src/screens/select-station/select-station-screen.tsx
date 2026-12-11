import React, { useEffect, useMemo, useRef, useState } from "react"
import { View, Pressable, Platform, Alert, Image } from "react-native"
import { StyleSheet } from "react-native-unistyles"
import { Screen, Text, StationCard, FavoriteRoutes } from "@/components"
import { ThemeBackground } from "@/components/theme-background/theme-background"
import type { StationCardBadge } from "@/components/station-card/station-card"
import { useShallow } from "zustand/react/shallow"
import { useRoutePlanStore, useRecentSearchesStore, useFavoritesStore } from "@/models"
import { useNavigationParamsStore } from "@/models/navigation-params/navigation-params"
import { useRouter, useLocalSearchParams, useNavigation } from "expo-router"
import { NormalizedStation, useStations } from "@/data/stations"
import { buttonFontStyle } from "@/theme/theme-fonts"
import { SearchInput } from "./search-input"
import { RecentSearchesBox } from "./recent-searches-box/recent-searches-box"
import { LegendList, type LegendListRef } from "@legendapp/list/react-native"
import { useFilteredStations } from "@/hooks"
import { fetchChangeStationRoute, prefetchChangeStations } from "@/screens/route-details/replace-change-station"
import { useQueryClient } from "react-query"
import * as Burnt from "burnt"
import { translate } from "@/i18n"

const STAR_ICON = require("../../../assets/star-fill.png")
const CHECKMARK_ICON = require("../../../assets/checkmark.png")
const INFO_ICON = require("../../../assets/info.circle.png")

export type SelectionType = "origin" | "destination" | "via"

export function SelectStationScreen() {
  const router = useRouter()
  const navigation = useNavigation()
  const { selectionType, stationIds, currentStationId, trainStartId, samePlatformIds, acrossPlatformIds } = useLocalSearchParams<{
    selectionType: SelectionType
    stationIds?: string
    currentStationId?: string
    trainStartId?: string
    samePlatformIds?: string
    acrossPlatformIds?: string
  }>()
  const allStations = useStations()
  const allowedStations = useMemo(() => {
    if (!stationIds) return undefined
    const ids = stationIds.split(",")
    return ids.map((id) => allStations.find((s) => s.id === id)).filter((s): s is NormalizedStation => !!s)
  }, [stationIds, allStations])
  const { setOrigin, setDestination } = useRoutePlanStore(
    useShallow((s) => ({
      setOrigin: s.setOrigin,
      setDestination: s.setDestination,
    })),
  )
  const saveRecentSearch = useRecentSearchesStore((s) => s.save)
  const recentSearchEntries = useRecentSearchesStore((s) => s.entries)
  const favoriteRoutesData = useFavoritesStore((s) => s.routes)
  const [searchTerm, setSearchTerm] = useState("")
  const [replacingStationId, setReplacingStationId] = useState<string>()
  const queryClient = useQueryClient()
  const setRouteItem = useNavigationParamsStore((s) => s.setRouteItem)
  const { filteredStations } = useFilteredStations(searchTerm)
  const listData = allowedStations ?? filteredStations
  const listRef = useRef<LegendListRef>(null)

  useEffect(() => {
    if (selectionType !== "via" || !allowedStations) return
    prefetchChangeStations(
      queryClient,
      allowedStations.filter((s) => s.id !== currentStationId).map((s) => s.id),
    )
  }, [selectionType, allowedStations, currentStationId, queryClient])

  // Scroll back to the top whenever the search results change.
  useEffect(() => {
    listRef.current?.scrollToOffset({ offset: 0, animated: false })
  }, [searchTerm])

  const pickChangeStation = async (stationId: string) => {
    if (replacingStationId) return
    if (stationId === currentStationId) {
      router.back()
      return
    }
    setReplacingStationId(stationId)
    // A search that failed (a timeout, no connection) is not the same as no route: the station is worth trying again
    const replacement = await fetchChangeStationRoute(queryClient, stationId).catch(() => "failed" as const)
    setReplacingStationId(undefined)
    // The picker was closed or covered by another screen mid-search
    if (!navigation.isFocused()) return
    if (replacement === "failed") {
      Burnt.alert({ title: translate("routeDetails.changeStationSearchFailed") ?? "", preset: "error", message: "" })
      return
    }
    if (!replacement) {
      Burnt.alert({ title: translate("routeDetails.noRouteViaStation"), preset: "error", message: "" })
      return
    }
    setRouteItem({ ...replacement, viaStationId: stationId })
    router.back()
  }

  const hasTrainStart = selectionType === "via" && !!allowedStations?.some((s) => s.id === trainStartId)
  const showTrainStartInfo = () =>
    Alert.alert(translate("routeDetails.trainStartsHereInfoTitle") ?? "", translate("routeDetails.trainStartsHereInfo") ?? "")

  const samePlatformSet = useMemo(() => new Set(samePlatformIds?.split(",")), [samePlatformIds])
  const acrossPlatformSet = useMemo(() => new Set(acrossPlatformIds?.split(",")), [acrossPlatformIds])
  const changeBadges = (stationId: string) => {
    if (selectionType !== "via") return undefined
    const badges: StationCardBadge[] = []
    if (stationId === trainStartId) {
      badges.push({
        label: translate("routeDetails.trainStartsHere") ?? "",
        icon: STAR_ICON,
        tone: "highlight",
      })
    }
    if (samePlatformSet.has(stationId)) {
      badges.push({ label: translate("routeDetails.samePlatform") ?? "", icon: CHECKMARK_ICON })
    } else if (acrossPlatformSet.has(stationId)) {
      badges.push({ label: translate("routeDetails.acrossPlatform") ?? "", icon: CHECKMARK_ICON })
    }
    return badges
  }

  const renderItem = (station: NormalizedStation) => (
    <StationCard
      testID={`station-item-${station.id}`}
      name={station.name}
      image={station.image}
      badges={changeBadges(station.id)}
      selected={selectionType === "via" && station.id === currentStationId}
      style={styles.stationCard}
      loading={station.id === replacingStationId}
      disabled={!!replacingStationId}
      accessibilityState={
        selectionType === "via" ? { selected: station.id === currentStationId, disabled: !!replacingStationId } : undefined
      }
      onPress={() => {
        if (selectionType === "origin") {
          saveRecentSearch({ id: station.id })
          setOrigin(station)
        } else if (selectionType === "destination") {
          saveRecentSearch({ id: station.id })
          setDestination(station)
        } else if (selectionType === "via") {
          pickChangeStation(station.id)
          return
        } else {
          throw new Error("Selection type was not provided.")
        }
        router.back()
      }}
    />
  )

  return (
    <Screen testID="select-station-screen" style={styles.root} preset="fixed" unsafe={true}>
      <View style={styles.searchBarWrapper}>
        {!allowedStations && (
          <SearchInput searchTerm={searchTerm} setSearchTerm={setSearchTerm} autoFocus={favoriteRoutesData.length < 2} />
        )}
        <Pressable testID="cancel-station-selection" onPress={() => router.back()}>
          <Text style={styles.cancelLink} tx="common.cancel" />
        </Pressable>
        {hasTrainStart && (
          <Pressable
            testID="train-start-info-button"
            style={styles.infoButton}
            onPress={showTrainStartInfo}
            hitSlop={12}
            accessibilityRole="button"
            accessibilityLabel={translate("routeDetails.trainStartsHereInfoTitle") ?? ""}
          >
            <Image source={INFO_ICON} style={styles.infoIcon} />
          </Pressable>
        )}
      </View>

      <View style={styles.listContainer}>
        <ThemeBackground fade="uniform" surface="secondaryBackground" />
        <LegendList
          ref={listRef}
          data={listData}
          renderItem={({ item }) => renderItem(item)}
          keyExtractor={(item) => item.id}
          recycleItems
          keyboardShouldPersistTaps="handled"
          contentContainerStyle={styles.listContent}
          ListFooterComponent={<View style={styles.listFooter} />}
          extraData={replacingStationId}
          // An element rather than a component: an inline component remounts on every render and resets the favorites' edit mode
          ListEmptyComponent={
            allowedStations ? null : (
              <View>
                <RecentSearchesBox selectionType={selectionType} />
                {recentSearchEntries.length > 1 && <FavoriteRoutes />}
              </View>
            )
          }
        />
      </View>
    </Screen>
  )
}

const styles = StyleSheet.create((theme, rt) => ({
  root: {
    backgroundColor: theme.colors.secondaryBackground,
    flex: 1,
  },
  // Android is edge-to-edge, so the keyboard doesn't resize the screen (iOS uses Screen's KeyboardAvoidingView).
  listContainer: {
    flex: 1,
    paddingBottom: Platform.OS === "android" && rt.insets.ime > 0 ? rt.insets.ime + rt.insets.bottom : 0,
  },
  listContent: {
    paddingBottom: theme.spacing[0],
  },
  // A native view, since the list doesn't apply contentContainerStyle changes without a re-render.
  listFooter: {
    height: rt.insets.ime > 0 ? 0 : rt.insets.bottom,
  },
  searchBarWrapper: {
    flexDirection: "row",
    alignItems: "center",
    paddingTop: rt.insets.top > 20 ? rt.insets.top : Platform.select({ ios: 27.5, android: 12.5 }),
    paddingHorizontal: theme.spacing[3],
    paddingBottom: theme.spacing[3],
    marginBottom: theme.spacing[3],
    backgroundColor: theme.colors.background,
    borderBottomWidth: 0.75,
    borderBottomColor: Platform.select({
      ios: theme.colors.dimmer,
      android: rt.themeName === "dark" ? "#3a3a3c" : "lightgrey",
    }),
  },
  stationCard: {
    marginHorizontal: theme.spacing[3],
    marginBottom: theme.spacing[3],
  },
  cancelLink: {
    ...buttonFontStyle(theme, 16, "normal"),
    marginStart: theme.spacing[3],
    color: theme.colors.link,
  },
  infoButton: {
    marginStart: "auto",
  },
  infoIcon: {
    width: 24,
    height: 24,
    tintColor: theme.colors.link,
  },
}))
