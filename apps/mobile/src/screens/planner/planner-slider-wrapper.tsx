import { Gesture, GestureDetector } from "react-native-gesture-handler"
import { isRTL } from "@/i18n"
import Animated, {
  runOnJS,
  useAnimatedStyle,
  useSharedValue,
  withSequence,
  withSpring,
  withTiming,
} from "react-native-reanimated"
import { trackEvent } from "@/services/analytics"

interface FlingGestureWrapperProps {
  children: React.ReactNode
  onFling: () => void
  /** Scroll the content (the classic form); a full-screen layout sits still and skips the nudge */
  scrollable?: boolean
}

/**
 * A wrapper that allows the user to fling the screen to trigger an action
 */
export function FlingGestureWrapper(props: FlingGestureWrapperProps) {
  const { children, onFling, scrollable = true } = props
  const slideOffset = useSharedValue(0)

  const animatedStyle = useAnimatedStyle(() => {
    return {
      transform: [{ translateX: slideOffset.value }],
    }
  })

  const gesture = Gesture.Pan().onEnd((e) => {
    const direction = isRTL ? -1 : 1

    // Only trigger if the velocity is high enough and in the correct direction
    if (Math.abs(e.velocityX) > 800 && Math.sign(e.velocityX) === direction) {
      if (scrollable) {
        slideOffset.value = withSequence(
          withTiming(direction * 12, { duration: 100 }),
          withSpring(0, { damping: 10, stiffness: 100 }),
        )
      }
      runOnJS(onFling)()
      runOnJS(trackEvent)("switch_stations_fling")
    }
  })

  return (
    <GestureDetector gesture={gesture}>
      {scrollable ? (
        <Animated.ScrollView style={animatedStyle}>{children}</Animated.ScrollView>
      ) : (
        <Animated.View style={{ flex: 1 }}>{children}</Animated.View>
      )}
    </GestureDetector>
  )
}
