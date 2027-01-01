import { Alert, Linking, Platform } from "react-native"
import { InAppBrowser } from "react-native-inappbrowser-reborn"
import { translate, userLocale } from "@/i18n"

export const SUPPORT_BETTER_RAIL_URL = "https://buy.stripe.com/9B67sLc1oaw41mN2tQfw400"

export async function openSupportBetterRail(source: "settings" | "live_announcement") {
  if (Platform.OS !== "android") return

  // Stripe carries the utm tags over to the thank-you page
  const url = `${SUPPORT_BETTER_RAIL_URL}?locale=${userLocale}&utm_source=android&utm_content=${source}`
  try {
    // Without showInRecents the tab closes when the rider switches to their bank app to approve the payment
    if (await InAppBrowser.isAvailable()) await InAppBrowser.open(url, { showInRecents: true })
    else await Linking.openURL(url)
  } catch (error) {
    console.error("Failed to open the Better Rail support page", error)
    Alert.alert(translate("common.error") ?? "", translate("settings.supportLinkError") ?? "")
  }
}
