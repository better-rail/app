import { useState } from "react"
import { Alert, Platform, PlatformColor, View } from "react-native"
import { StyleSheet } from "react-native-unistyles"
import { Screen, Text } from "@/components"
import { SettingBox } from "./components/settings-box"
import { getVersion, getBuildNumber } from "react-native-device-info"
import { translate, userLocale } from "@/i18n"
import { useRouter } from "expo-router"
import { settingsStyles } from "./settings-styles"
import { useIsBetaTester } from "@/hooks"
import { useRoutePlanStore } from "@/models"
import { shareApp } from "./helpers/app-share-sheet"
import { openSupportBetterRail } from "@/utils/helpers/open-support-better-rail"
import { openStoreReviewPage } from "@/utils/helpers/store-review-helpers"
import { trackEvent } from "@/services/analytics"
import { requestPinAndroidWidget, WidgetFamily } from "@/utils/widget-helpers"
import { WidgetPreviewModal } from "./components/widget-preview-modal"
import { SocialLinks } from "./components/social-links"
import { scheduleTestArrivalAlarm } from "@/models/ride/arrival-alarm"
import { isArrivalAlarmSupported } from "@/utils/arrival-alarm-native"
import { labelFontStyle } from "@/theme/theme-fonts"

export function SettingsScreen() {
  const router = useRouter()
  const isBetaTester = useIsBetaTester()
  const [showWidgetModal, setShowWidgetModal] = useState(false)

  const pinWidget = async (family: WidgetFamily) => {
    const { origin, destination } = useRoutePlanStore.getState()
    const pinned = await requestPinAndroidWidget({ originId: origin?.id, destinationId: destination?.id, family })
    trackEvent("widget_pin_requested", { source: "settings", supported: pinned, family })
    if (!pinned) {
      Alert.alert(translate("settings.addWidgetManualTitle") ?? "", translate("settings.addWidgetManualMessage") ?? "")
    }
  }

  const handleAddAndroidWidget = () => {
    setShowWidgetModal(true)
  }

  return (
    <Screen
      testID="settings-screen"
      style={styles.root}
      preset="scroll"
      unsafe={true}
      statusBar={Platform.select({ ios: "light-content" })}
    >
      <View style={settingsStyles.group}>
        <SettingBox
          testID="settings-language"
          first
          title={translate("settings.language") ?? ""}
          icon="💬"
          chevron
          onPress={() => router.push("/settings/language")}
        />
        <SettingBox
          testID="settings-appearance"
          title={translate("settings.uiSettings") ?? ""}
          icon="🎨"
          chevron
          onPress={() => router.push("/settings/ui-settings")}
        />
        <SettingBox
          testID="settings-service-status"
          title={translate("settings.serviceStatus") ?? ""}
          icon="🚦"
          chevron
          onPress={() => {
            trackEvent("service_status_icon_pressed", { source: "settings" })
            router.push("/service-status")
          }}
        />
        <SettingBox
          testID="settings-station-alerts"
          last
          title={translate("stationAlerts.settingsTitle") ?? ""}
          icon="🔔"
          chevron
          onPress={() => {
            trackEvent("station_alerts_settings_pressed")
            router.push("/settings/notifications")
          }}
        />
      </View>

      <View style={settingsStyles.group}>
        <SettingBox
          testID="settings-live"
          first
          last
          title={translate("settings.live") ?? ""}
          icon="🚆"
          chevron
          onPress={() => router.push("/settings/live")}
        />
      </View>

      <View style={settingsStyles.group}>
        {Platform.OS === "ios" ? (
          <SettingBox
            first
            last
            title={translate("settings.tipJar") ?? ""}
            icon="💖"
            chevron
            onPress={() => router.push("/settings/tip-jar")}
          />
        ) : (
          <SettingBox
            first
            last
            title={translate("settings.supportBetterRail") ?? ""}
            icon="💖"
            externalLink
            onPress={() => {
              trackEvent("support_better_rail_press", { source: "settings" })
              openSupportBetterRail()
            }}
          />
        )}
      </View>

      {Platform.OS === "ios" && userLocale !== "ar" && (
        <View style={settingsStyles.group}>
          <SettingBox
            first
            last
            title={translate("settings.widget") ?? ""}
            icon="📱"
            onPress={() => router.push("/widget-onboarding")}
          />
        </View>
      )}

      {Platform.OS === "android" && (
        <View style={settingsStyles.group}>
          <SettingBox first last title={translate("settings.addWidget") ?? ""} icon="📱" onPress={handleAddAndroidWidget} />
        </View>
      )}

      <View style={settingsStyles.group}>
        <SettingBox first title={translate("settings.share") ?? ""} icon="🕺" onPress={shareApp} />
        <SettingBox
          title={Platform.select({ ios: translate("settings.rateIOS"), android: translate("settings.rateAndroid") }) ?? ""}
          icon="⭐️"
          onPress={openStoreReviewPage}
        />
        <SettingBox
          testID="settings-about"
          last
          title={translate("settings.about") ?? ""}
          icon="ℹ️"
          chevron
          onPress={() => router.push("/settings/about")}
        />
      </View>

      {__DEV__ && isArrivalAlarmSupported() && (
        <View style={settingsStyles.group}>
          <SettingBox first last title="Test arrival alarms (10s, 40s)" icon="⏰" onPress={() => scheduleTestArrivalAlarm(10)} />
        </View>
      )}

      <Text
        style={[
          styles.versionText,
          isBetaTester && { fontFamily: "System", fontWeight: "500", color: PlatformColor("systemOrange") },
        ]}
      >
        Better Rail {isBetaTester && "Beta "}v{getVersion()} (Build {getBuildNumber()})
      </Text>

      <SocialLinks />

      {Platform.OS === "android" && showWidgetModal && (
        <WidgetPreviewModal visible={showWidgetModal} onClose={() => setShowWidgetModal(false)} onPin={pinWidget} />
      )}
    </Screen>
  )
}

const styles = StyleSheet.create((theme) => ({
  // Screen paints the page color; a background here (the scroll content) misses live theme switches
  root: {
    flex: 1,
    paddingTop: theme.spacing[4],
    paddingHorizontal: theme.spacing[4],
  },
  versionText: {
    ...labelFontStyle(theme, 16),
    textAlign: "center",
    color: theme.colors.dim,
  },
}))
