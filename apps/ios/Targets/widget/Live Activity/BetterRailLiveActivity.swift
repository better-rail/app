import ActivityKit
import BetterRailActivity
import BetterRailKit
import SwiftUI
import WidgetKit

struct BetterRailLiveActivity: Widget {
  func deepLinkURL(_ trainNumbers: [Int]) -> URL? {
    let urlParam = trainNumbers.map(String.init).joined(separator: ",")
    return URL(string: "liveactivity://?trains=\(urlParam)")
  }

  var body: some WidgetConfiguration {
    // Opts the activity into the Apple Watch Smart Stack card; without it watchOS falls
    // back to the minimal Dynamic Island view.
    configuration.supplementalActivityFamilies([.small])
  }

  private var configuration: some WidgetConfiguration {
      ActivityConfiguration(for: BetterRailActivityAttributes.self) { context in
        LiveActivityContentView(vm: ActivityViewModel(context: context))
          .widgetURL(deepLinkURL(context.attributes.trainNumbers))

      } dynamicIsland: { context in
      let vm = ActivityViewModel(context: context)
      return DynamicIsland {
          DynamicIslandExpandedRegion(.leading, priority: 10) {
            LeadingView(vm: vm)
              .dynamicIsland(verticalPlacement: .belowIfTooWide)
              .padding(.leading, 4)
          }
          DynamicIslandExpandedRegion(.trailing) {
            VStack {
              Spacer()
              TimeInformation(vm: vm, placement: .dynamicIsland)
            }.padding(.trailing, 4).padding(.bottom, 4)
          }
          DynamicIslandExpandedRegion(.bottom) {
            RideInformationBar(vm: vm, placement: .dynamicIsland)
          }
        } compactLeading: {
          CompactLeadingView(vm: vm, tintColor: vm.tintColor)
        } compactTrailing: {
          CompactTrailingView(vm: vm, tintColor: vm.tintColor)
        } minimal: {
          CircularProgressView(vm: vm, content: .time, tintColor: vm.tintColor)
        }
        .widgetURL(deepLinkURL(context.attributes.trainNumbers))
        .keylineTint(vm.tintColor)
        .compactMarginsFollowingIsland()
    }
  }
}

// The compact slots beside the camera cutout are only as wide as the system proposes, and
// the iPhone 18 Pro's narrower island (and any island limited in width, e.g. landscape on
// iOS 27) proposes far less than older models. Content that overflows the slot gets
// truncated to "…" and pushed against the rounded ends, so each compact view offers
// progressively narrower layouts and lets the system pick the first one that fits.
// The padding is part of the measured size, so it also holds in RTL layouts.
//
// When the island is limited in width (landscape, iPhone Duo, or an iPhone 18 Pro showing
// two or more Live Activities), the system proposes a 28 × 28 pt slot per compact view and
// Apple asks for content that fits a 28 pt circle. On an iPhone 18 Pro showing three
// activities, the narrow layouts above sat against the rounded ends and were clipped by
// the curve. Centring in the 28 pt circle wasn't enough either, because the hardware puts
// the circle partly past the pill's end, so in this mode each view keeps its content on the
// camera side of the slot (see `limitedWidthCompactSlot(outerEdge:)`).

struct CompactLeadingView: View {
  var vm: ActivityViewModel
  var tintColor: Color

  var body: some View {
    DynamicIslandWidthReader { isLimitedInWidth in
      if isLimitedInWidth {
        ring(size: 16).limitedWidthCompactSlot(outerEdge: .leading)
      } else {
        ViewThatFits(in: .horizontal) {
          ring(size: 20).padding(.horizontal, 6)
          ring(size: 18).padding(.horizontal, 4)
          ring(size: 16).padding(.horizontal, 2)
        }
        .compactOuterMargin(outerEdge: .leading)
      }
    }
  }

  private func ring(size: CGFloat) -> some View {
    CircularProgressView(vm: vm, content: .icon, tintColor: tintColor)
      .frame(width: size, height: size)
  }
}

struct CompactTrailingView: View {
  var vm: ActivityViewModel
  var tintColor: Color

  private var endDate: Date { vm.statusEndDate }

  var body: some View {
    DynamicIslandWidthReader { isLimitedInWidth in
      if isLimitedInWidth {
        // Just the number, shrunk if needed to stay in the visible part of the slot (e.g. "120").
        // A stale arrival time ("14:36", ~43 pt at full size) needs the whole 19 pt and a
        // smaller scale to fit without truncating.
        label(showUnit: false)
          .minimumScaleFactor(vm.isStale ? 0.4 : 0.5)
          .padding(.horizontal, vm.isStale ? 0 : 1)
          .limitedWidthCompactSlot(outerEdge: .trailing)
      } else {
        ViewThatFits(in: .horizontal) {
          label(showUnit: true).padding(.horizontal, 6)
          label(showUnit: true).padding(.horizontal, 3)
          label(showUnit: false).padding(.horizontal, 3)
        }
        .compactOuterMargin(outerEdge: .trailing)
      }
    }
    .lineLimit(1)
    .foregroundColor(tintColor)
  }

  /// - Parameter showUnit: Adds "min" to the minutes, and AM/PM to a stale arrival time.
  @ViewBuilder
  private func label(showUnit: Bool) -> some View {
    if vm.isStale {
      Text(WidgetEnvironment.time(endDate, showPeriod: showUnit))
    } else {
      let minutes = String(vm.minutesLeft)
      Group {
        if showUnit {
          Text("\(minutes) min")
        } else {
          Text(minutes)
        }
      }
      .accessibilityLabel(vm.status == .waitForTrain ? "time left depart" : "time left arrival")
      .contentTransition(.numericText())
    }
  }
}

/// The width of a limited-width compact view's content, kept against the camera-side edge
/// of its slot.
///
/// The island clips each compact view to its slot, and the slot can be wider than the view
/// asks for. A narrower view gets aligned within the slot by the widget's layout direction,
/// so with a Hebrew app on an English phone it landed against the outer edge and was cut
/// (the iPhone 18 Pro simulator reproduces this with two activities).
private let limitedWidthContentWidth: CGFloat = 19
/// Extra room between the content and the camera-side edge, which separates the ring from
/// the minutes when the system puts both slots next to each other.
private let limitedWidthInnerGap: CGFloat = 2
private let limitedWidthSlotSize: CGFloat = 28

private extension View {
  /// Replaces the outer content margin that `compactMarginsFollowingIsland()` removes.
  func compactOuterMargin(outerEdge: HorizontalEdge) -> some View {
    modifier(CompactOuterMargin(outerEdge: outerEdge))
  }

  /// Keeps the content in the part of a limited-width slot that stays visible, i.e. against
  /// the edge away from the pill's rounded end. `outerEdge` is the slot's side facing that
  /// end: `.leading` for the compact leading view, `.trailing` for the compact trailing one.
  func limitedWidthCompactSlot(outerEdge: HorizontalEdge) -> some View {
    modifier(LimitedWidthCompactSlot(outerEdge: outerEdge))
  }
}

/// The island orders its compact slots in the system language's direction, while the widget
/// lays out in Better Rail's own language (iOS Settings → Better Rail → Language). With an
/// English phone and a Hebrew app they disagree, so edges are mapped to the island's.
///
/// The view fills its whole slot and places the content itself (see `limitedWidthContentWidth`).
private struct LimitedWidthCompactSlot: ViewModifier {
  let outerEdge: HorizontalEdge
  @Environment(\.layoutDirection) private var layoutDirection

  func body(content: Content) -> some View {
    // The camera-side edge, in the widget's own layout direction.
    let innerIsLeading = widgetEdge(outerEdge == .leading ? .trailing : .leading, in: layoutDirection) == .leading
    return content
      .frame(width: limitedWidthContentWidth)
      .padding(innerIsLeading ? .leading : .trailing, limitedWidthInnerGap)
      .frame(
        minWidth: 0, idealWidth: limitedWidthSlotSize, maxWidth: .infinity,
        idealHeight: limitedWidthSlotSize, maxHeight: limitedWidthSlotSize,
        alignment: innerIsLeading ? .leading : .trailing
      )
  }
}

/// The system's default compact content margins (7 pt on the pill's outer ends) follow the
/// widget's direction, so a Hebrew app on an English phone got them on the camera side instead,
/// which also spread the limited-width slots apart. That case sets them itself.
private let compactOuterMarginLength: CGFloat = 7
private let compactMarginsMismatchIsland = systemLayoutDirection.map { system in
  // The localization the widget resolved to, which can differ from the first preferred language.
  let widgetIsRTL = Locale.Language(identifier: Bundle.main.preferredLocalizations.first ?? "en").characterDirection == .rightToLeft
  return system != (widgetIsRTL ? .rightToLeft : .leftToRight)
} ?? false

private extension DynamicIsland {
  func compactMarginsFollowingIsland() -> DynamicIsland {
    guard compactMarginsMismatchIsland else { return self }
    return contentMargins(.horizontal, 0, for: .compactLeading)
      .contentMargins(.horizontal, 0, for: .compactTrailing)
  }
}

private struct CompactOuterMargin: ViewModifier {
  let outerEdge: HorizontalEdge
  @Environment(\.layoutDirection) private var layoutDirection

  func body(content: Content) -> some View {
    if compactMarginsMismatchIsland {
      content.padding(widgetEdge(outerEdge, in: layoutDirection) == .leading ? .leading : .trailing, compactOuterMarginLength)
    } else {
      content
    }
  }
}

/// Maps an edge of the island's layout to the widget's own layout direction.
private func widgetEdge(_ islandEdge: HorizontalEdge, in layoutDirection: LayoutDirection) -> HorizontalEdge {
  if (systemLayoutDirection ?? layoutDirection) == layoutDirection { return islandEdge }
  return islandEdge == .leading ? .trailing : .leading
}

/// The system language's direction, read from the global domain because the extension's own
/// preferred languages follow Better Rail's per-app language.
private let systemLayoutDirection: LayoutDirection? = {
  let languages = CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
  guard let language = languages?.first else { return nil }
  return Locale.Language(identifier: language).characterDirection == .rightToLeft ? .rightToLeft : .leftToRight
}()

/// Passes `isDynamicIslandLimitedInWidth` to its content. The value only exists on iOS 27+,
/// where the island can render compact views with a reduced width.
struct DynamicIslandWidthReader<Content: View>: View {
  @ViewBuilder var content: (_ isLimitedInWidth: Bool) -> Content

  var body: some View {
    if #available(iOS 27.0, *) {
      LimitedWidthEnvironmentReader(content: content)
    } else {
      content(false)
    }
  }
}

@available(iOS 27.0, *)
private struct LimitedWidthEnvironmentReader<Content: View>: View {
  @Environment(\.isDynamicIslandLimitedInWidth) private var isLimitedInWidth
  var content: (Bool) -> Content

  var body: some View {
    content(isLimitedInWidth)
  }
}

#Preview("Lock screen", as: .content, using: BetterRailActivityAttributes(activityStartDate: .now, route: .sample())) {
  BetterRailLiveActivity()
} contentStates: {
  BetterRailActivityAttributes.ContentState(delay: 2, nextStationId: 2300, status: .waitForTrain)
  BetterRailActivityAttributes.ContentState(delay: 2, nextStationId: 2800, status: .inTransit)
  BetterRailActivityAttributes.ContentState(delay: 6, nextStationId: 3700, status: .inExchange)
}

#Preview("Island", as: .dynamicIsland(.expanded), using: BetterRailActivityAttributes(activityStartDate: .now, route: .sample())) {
  BetterRailLiveActivity()
} contentStates: {
  BetterRailActivityAttributes.ContentState(delay: 2, nextStationId: 2800, status: .inTransit)
}

