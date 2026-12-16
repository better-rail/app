import { useEffect } from "react"
import { View } from "react-native"
import Animated, {
  cancelAnimation,
  useAnimatedStyle,
  useReducedMotion,
  useSharedValue,
  withDelay,
  withRepeat,
  withTiming,
} from "react-native-reanimated"
import { StyleSheet } from "react-native-unistyles"

// Each bar bounces between its low and full height, out of step with the others. Still bars when motion is reduced.
const BARS = [
  { low: 0.35, delay: 0, duration: 420 },
  { low: 0.5, delay: 160, duration: 340 },
  { low: 0.25, delay: 80, duration: 480 },
]

/** A small equalizer that shows a sound is playing. Decorative: the row tells screen readers. */
export function PlayingIndicator({ testID }: { testID?: string }) {
  return (
    <View testID={testID} style={styles.root}>
      {BARS.map((bar, index) => (
        <Bar key={index} {...bar} />
      ))}
    </View>
  )
}

function Bar({ low, delay, duration }: (typeof BARS)[number]) {
  const reduceMotion = useReducedMotion()
  const scale = useSharedValue(reduceMotion ? 1 - low / 2 : low)

  useEffect(() => {
    if (reduceMotion) return
    scale.set(withDelay(delay, withRepeat(withTiming(1, { duration }), -1, true)))
    return () => cancelAnimation(scale)
  }, [reduceMotion, scale, delay, duration])

  const animatedStyle = useAnimatedStyle(() => ({ transform: [{ scaleY: scale.get() }] }))
  return <Animated.View style={[styles.bar, animatedStyle]} />
}

const styles = StyleSheet.create((theme) => ({
  root: {
    flexDirection: "row",
    alignItems: "flex-end",
    gap: 2,
    height: 14,
    marginEnd: theme.spacing[3],
  },
  bar: {
    width: 3,
    height: "100%",
    borderRadius: 1.5,
    backgroundColor: theme.colors.accentText,
    transformOrigin: "bottom",
  },
}))
