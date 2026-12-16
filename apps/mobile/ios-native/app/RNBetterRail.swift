import Foundation
import UIKit
import Intents
import WidgetKit
import ActivityKit
import AlarmKit
import AVFoundation

/// A set of common functions to be called from the RN app
@objc(RNBetterRail)
class RNBetterRail: RCTEventEmitter {
  /// Only touched on the main queue, where the preview lives. React calls the observing hooks on its own queue.
  private var hasListeners = false
  private var isInvalidated = false

  @objc override static func requiresMainQueueSetup() -> Bool {
    return true
  }

  override func supportedEvents() -> [String]! {
    return [Self.soundPreviewEndedEvent]
  }

  override func startObserving() {
    DispatchQueue.main.async { [self] in hasListeners = true }
  }

  override func stopObserving() {
    DispatchQueue.main.async { [self] in hasListeners = false }
  }

  /// A reload can drop the module mid-preview, without the screen's cleanup running.
  override func invalidate() {
    super.invalidate()
    DispatchQueue.main.async { [self] in
      isInvalidated = true
      hasListeners = false
      stopSoundPreview()
      if let observer = soundPreviewInterruptionObserver {
        NotificationCenter.default.removeObserver(observer)
        soundPreviewInterruptionObserver = nil
      }
    }
  }
  
  // MARK - Widget methods
  /// This saves the current origin & destination station IDs for use as StationIntent initial values.
  @objc func saveCurrentRoute(_ originId: String, destinationId: String) {
    let currentRoute = [originId, destinationId]
    
    UserDefaults(suiteName: "group.il.co.better-rail")!.set(currentRoute, forKey: "defaultRoute")
  }
  
  @objc func donateRouteIntent(_ originId: String, destinationId: String) {
    let intent = RouteIntent()
    
    let originStation = getStationById(Int(originId)!)!
    let destinationStation = getStationById(Int(destinationId)!)!
    
    intent.origin = INStation(identifier: originId, display: originStation.name)
    intent.destination = INStation(identifier: destinationId, display: destinationStation.name)
    
    let interaction = INInteraction(intent: intent, response: nil)
    interaction.donate { error in
      if let error = error {
        print("Unable to donate INInteraction: \(error)")
      }
    }
  }
  
  @objc func reloadAllTimelines() -> Void {
    if #available(iOS 14.0, *) {
      WidgetCenter.shared.reloadAllTimelines()
    }
  }
  
  // MARK - Live Activities methods
    @objc func monitorActivities() {
    LiveActivitiesController.shared.monitorLiveActivities()
  }

  /// The ride the server started with push-to-start, once it's registered: what JS needs to show it. Nil when none runs.
  @objc func autoStartedRide(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) -> Void {
    Task {
      for activity in Activity<BetterRailActivityAttributes>.activities
      where activity.attributes.scheduleId != nil && activity.activityState == .active {
        guard let rideId = await LiveActivitiesController.tokenRegistry.rideId(activityId: activity.id) else { continue }
        let attributes = activity.attributes
        var ride: [String: Any] = [
          "rideId": rideId,
          "originId": attributes.originStationId,
          "destinationId": attributes.destinationStationId,
          "departureTime": attributes.departureTime,
          "trainNumbers": attributes.trainNumbers,
        ]
        if let viaStationId = attributes.viaStationId { ride["viaStationId"] = viaStationId }
        resolve(ride)
        return
      }
      resolve(nil)
    }
  }

  /// The push-to-start token the server starts recurring rides with, or nil before iOS 17.2 or until iOS issues one.
  /// Waits a few seconds for the first one, which arrives shortly after `monitorActivities`.
  @objc func pushToStartToken(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) -> Void {
    guard #available(iOS 17.2, *), ActivityAuthorizationInfo().areActivitiesEnabled else {
      resolve(nil)
      return
    }
    Task {
      for _ in 0..<20 {
        if let token = UserDefaults.standard.string(forKey: LiveActivitiesController.pushToStartTokenKey) {
          resolve(token)
          return
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
      }
      resolve(nil)
    }
  }
  
  /// data - A JSON representation of a Route
  /// Rejects with a code naming the step that failed, which `toLiveActivityError` in ride-errors.ts maps for reporting.
  @objc func startActivity(_ routeJSON: String, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) -> Void {
    let route: Route
    do {
      route = try JSONDecoder().decode(Route.self, from: routeJSON.data(using: .utf8)!)
    } catch {
      print("Error decoding JSON: \(String(describing: error))")
      reject("invalid_route", "Couldn't decode the route", error)
      return
    }

    // Riders often lock the phone right after tapping start. Without this, iOS suspends the app
    // before the server answers, the request is cut off and the start fails.
    let backgroundTask = BackgroundTask(name: "Start live activity")

    Task {
      defer { backgroundTask.end() }

      let controller = LiveActivitiesController.shared
      let activityId: String

      do {
        activityId = try await controller.startLiveActivity(route: route)
      } catch {
        let nsError = error as NSError
        let code = nsError.domain == "live-activity" && nsError.code == 1002 ? "activities_disabled" : "activity_request"
        reject(code, "Couldn't request the live activity", error)
        return
      }

      let result = await LiveActivitiesController.tokenRegistry.awaitRideId(activityId: activityId, timeout: LiveActivitiesController.rideStartTimeout)
      if case .registered(let rideId) = result {
        resolve(rideId)
        return
      }

      // The server won't be pushing updates to it, so don't leave the activity on screen.
      await controller.endLiveActivity(activityId: activityId)

      var userInfo: [String: Any] = [:]
      let (code, description): (String, String)
      switch result {
      case .failed(.noResponse(let urlErrorCode)):
        (code, description) = ("no_response", "The ride start request got no response.")
        if let urlErrorCode { userInfo["urlErrorCode"] = urlErrorCode.rawValue }
      case .failed(.rejected(let status, let reason)):
        (code, description) = ("server_rejected", "The server didn't start the ride.")
        userInfo["status"] = status
        if let reason { userInfo["reason"] = reason }
      case .timedOut(hadToken: true):
        (code, description) = ("no_response", "Timed out waiting for the server's ride ID.")
      case .timedOut(hadToken: false):
        (code, description) = ("push_token_timeout", "Timed out waiting for the live activity push token.")
      case .ended, .registered:
        (code, description) = ("ended", "The live activity ended before its ride started.")
      }
      userInfo[NSLocalizedDescriptionKey] = description

      reject(code, description, NSError(domain: "live-activity", code: 1001, userInfo: userInfo))
    }
  }
  
  
  @objc func endActivity(_ rideId: String, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) -> Void {
    Task {
      // delete the activity on the device
      await LiveActivitiesController.shared.endLiveActivity(rideId: rideId)
      resolve(true)

      // End it on the server even if this session didn't register it (e.g. the app was relaunched mid-ride).
      _ = try? await ActivityNotificationsAPI.endRide(rideId: rideId)
    }
  }
  
  /// The ride's Live Activity, if it's still there: an empty list means the ride is over. Only this ride's activity
  /// counts, so a recurring ride started by push doesn't keep an earlier ride looking active.
  @objc func isRideActive(_ rideId: String, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) -> Void {
    Task {
      // The registry keeps ride IDs across launches; ActivityKit keeps the activities
      let activityId = await LiveActivitiesController.tokenRegistry.activityId(rideId: rideId)
      let runningActivities = Activity<BetterRailActivityAttributes>.activities.filter { $0.id == activityId }

      let jsonArray = runningActivities.map { activity -> [String: String] in
        let tokenString: String
        if let token = activity.pushToken {
          tokenString = token.map { String(format: "%02x", $0) }.joined()
        } else {
          tokenString = ""
        }

        return ["rideId": activity.id, "token": tokenString]
      }

      do {
        let jsonData = try JSONSerialization.data(withJSONObject: jsonArray, options: .prettyPrinted)
        if let jsonString = String(data: jsonData, encoding: .utf8) {
          resolve(jsonString)
        }
      } catch {
        print(error.localizedDescription)
        reject("error", "error", error)
      }
    }
  }

  @objc func activityAuthorizationInfo(_ emptyString: String, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) -> Void {
    let info = ActivityAuthorizationInfo()
    resolve([
      "areActivitiesEnabled": info.areActivitiesEnabled,
      "frequentPushesEnabled": info.frequentPushesEnabled
    ])
  }
  
  // MARK - Arrival alarm methods
  @objc func arrivalAlarmAuthorization(_ resolve: RCTPromiseResolveBlock, rejecter reject: RCTPromiseRejectBlock) -> Void {
    guard #available(iOS 26.0, *), !ProcessInfo.processInfo.isiOSAppOnMac else {
      resolve("unsupported")
      return
    }

    resolve(alarmAuthorizationName(AlarmManager.shared.authorizationState))
  }

  @objc func requestArrivalAlarmAuthorization(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) -> Void {
    guard #available(iOS 26.0, *), !ProcessInfo.processInfo.isiOSAppOnMac else {
      resolve("unsupported")
      return
    }

    Task {
      do {
        resolve(alarmAuthorizationName(try await AlarmManager.shared.requestAuthorization()))
      } catch {
        reject("error", "Couldn't request alarm authorization", error)
      }
    }
  }

  /// alarm - { rideId, alarmId, stopText, sound, stops: [{ train, title, fireDate (ms) }] }. Resolves with [{ train, fireDate (ms) }], when each will ring.
  @objc func scheduleArrivalAlarm(_ alarm: NSDictionary, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) -> Void {
    guard #available(iOS 26.0, *) else {
      reject("unsupported", "Alarms need iOS 26", nil)
      return
    }

    let stops = (alarm["stops"] as? [NSDictionary])?.compactMap { stop -> ArrivalAlarmStop? in
      guard let train = (stop["train"] as? NSNumber)?.intValue,
            let title = stop["title"] as? String,
            let fireDate = (stop["fireDate"] as? NSNumber)?.doubleValue
      else { return nil }
      return ArrivalAlarmStop(train: train, title: title, fireDate: Date(timeIntervalSince1970: fireDate / 1000))
    }

    guard let rideId = alarm["rideId"] as? String,
          let alarmId = (alarm["alarmId"] as? String).flatMap(UUID.init(uuidString:)),
          let stopText = alarm["stopText"] as? String,
          let stops, !stops.isEmpty
    else {
      reject("invalid", "Invalid arrival alarm", nil)
      return
    }

    let state = ArrivalAlarmState(rideId: rideId, alarmId: alarmId, stopText: stopText, stops: stops, sound: alarm["sound"] as? String)
    Task {
      do {
        let scheduled = try await ArrivalAlarmScheduler.schedule(state)
        resolve(scheduled.stops.map { ["train": $0.train, "fireDate": $0.fireDate.timeIntervalSince1970 * 1000] as [String: Any] })
        await LiveActivitiesController.shared.redrawForArrivalAlarm(rideId: scheduled.rideId)
      } catch {
        reject("error", "Couldn't schedule the arrival alarm", error)
      }
    }
  }

  @objc func updateArrivalAlarmSound(_ rideId: String, alarmId: String, sound: String, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
    guard #available(iOS 26.0, *), let id = UUID(uuidString: alarmId) else {
      resolve(false)
      return
    }
    Task { resolve(await ArrivalAlarmScheduler.update(rideId: rideId, alarmId: id, sound: sound)) }
  }

  /// Applies the `alarm` object of an arrival-alarm push, for when the notification service extension couldn't.
  @objc func moveArrivalAlarm(_ push: NSDictionary, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) -> Void {
    guard #available(iOS 26.0, *), let push = ArrivalAlarmPush(userInfo: ["alarm": push]) else {
      resolve(false)
      return
    }

    Task {
      let moved = await ArrivalAlarmScheduler.move(push)
      resolve(moved)
      if moved {
        await LiveActivitiesController.shared.redrawForArrivalAlarm(rideId: push.rideId)
      }
    }
  }

  @objc func cancelArrivalAlarm() {
    guard #available(iOS 26.0, *) else { return }
    let rideId = ArrivalAlarmStore.load()?.rideId
    ArrivalAlarmScheduler.cancel()
    Task {
      await LiveActivitiesController.shared.redrawForArrivalAlarm(rideId: rideId)
    }
  }

  /// Resolves with { rideId, alarmId, stops: [{ train, fireDate (ms), status }] }, or nil when there's no alarm.
  /// `status` is an ArrivalAlarmStopStatus. Also cancels any AlarmKit alarm the stored alarm doesn't point to.
  @objc func getArrivalAlarm(_ resolve: RCTPromiseResolveBlock, rejecter reject: RCTPromiseRejectBlock) -> Void {
    guard #available(iOS 26.0, *), let alarm = ArrivalAlarmScheduler.current() else {
      resolve(nil)
      return
    }

    resolve([
      "rideId": alarm.state.rideId,
      "sound": alarm.state.sound ?? "default",
      "alarmId": alarm.state.alarmId.uuidString.lowercased(),
      "stops": alarm.state.stops.map {
        [
          "train": $0.train,
          "fireDate": $0.fireDate.timeIntervalSince1970 * 1000,
          "status": (alarm.statuses[$0.train] ?? .unknown).rawValue,
        ] as [String: Any]
      },
    ])
  }

  /// Sent with { previewId } when a preview stops playing, for any reason.
  private static let soundPreviewEndedEvent = "ArrivalAlarmSoundPreviewEnded"

  private var soundPreview: AVAudioPlayer?
  /// The id JS gave the preview playing. The ended event carries it, so JS can tell it from a preview that replaced it.
  private var soundPreviewId: Double?
  private var soundPreviewInterruptionObserver: NSObjectProtocol?

  /// Plays a ringtone once, out loud even on silent like the alarm. Resolves false for the system's sound, which
  /// AlarmKit doesn't let an app play.
  @objc func previewArrivalAlarmSound(_ sound: String, previewId: Double, resolver resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) -> Void {
    DispatchQueue.main.async { [self] in
      stopSoundPreview()
      guard !isInvalidated,
            let fileName = ArrivalAlarmSound.fileName(for: sound),
            let url = Bundle.main.url(forResource: fileName, withExtension: nil)
      else {
        resolve(false)
        return
      }

      do {
        let player = try AVAudioPlayer(contentsOf: url)
        player.delegate = soundPreviewDelegate
        try AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
        try AVAudioSession.sharedInstance().setActive(true)
        guard player.play() else {
          deactivateSoundPreviewSession()
          resolve(false)
          return
        }
        observeSoundPreviewInterruptions()
        soundPreview = player
        soundPreviewId = previewId
        resolve(true)
      } catch {
        deactivateSoundPreviewSession()
        resolve(false)
      }
    }
  }

  @objc func stopArrivalAlarmSoundPreview() {
    DispatchQueue.main.async { [self] in stopSoundPreview() }
  }

  private lazy var soundPreviewDelegate = SoundPreviewDelegate { [weak self] player in
    // A preview that was replaced while its callback was on its way doesn't end the new one.
    guard let self, player === self.soundPreview else { return }
    self.stopSoundPreview()
  }

  /// A call or an alarm pauses the preview without finishing it, so it ends there instead of staying marked as playing.
  private func observeSoundPreviewInterruptions() {
    guard soundPreviewInterruptionObserver == nil else { return }
    soundPreviewInterruptionObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
    ) { [weak self] notification in
      let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
      if type == AVAudioSession.InterruptionType.began.rawValue { self?.stopSoundPreview() }
    }
  }

  private func stopSoundPreview() {
    guard let player = soundPreview else { return }
    player.stop()
    soundPreview = nil
    deactivateSoundPreviewSession()

    if let previewId = soundPreviewId, hasListeners {
      sendEvent(withName: Self.soundPreviewEndedEvent, body: ["previewId": previewId])
    }
    soundPreviewId = nil
  }

  /// Lets the music the preview ducked come back.
  private func deactivateSoundPreviewSession() {
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }

  @available(iOS 26.0, *)
  private func alarmAuthorizationName(_ state: AlarmManager.AuthorizationState) -> String {
    switch state {
    case .authorized: return "authorized"
    case .denied: return "denied"
    default: return "notDetermined"
    }
  }

  @available(iOS 14.0, *)
  @objc func isRunningOnMac(_ resolve: RCTPromiseResolveBlock, rejecter reject: RCTPromiseRejectBlock) -> Void {
    if ProcessInfo.processInfo.isiOSAppOnMac {
      resolve(true)
    } else {
      resolve(false)
    }
  }

  /// Matches native UI direction to the in-app language when it differs from the app's iOS language.
  /// TODO: remove once react-native-screens ships the trait-based header direction fix (#4395, PR #4552).
  @objc func setLayoutDirection(_ isRTL: Bool) {
    guard #available(iOS 17.0, *) else { return }
    DispatchQueue.main.async {
      for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
        scene.traitOverrides.layoutDirection = isRTL ? .rightToLeft : .leftToRight
      }
    }
  }

  @objc func getInstalledWidgets(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) -> Void {
    WidgetCenter.shared.getCurrentConfigurations { result in
      switch result {
      case .success(let widgets):
        var families: [String] = []
        for widget in widgets {
          switch widget.family {
          case .systemSmall:
            families.append("small")
          case .systemMedium:
            families.append("medium")
          case .systemLarge:
            families.append("large")
          case .accessoryCircular:
            families.append("accessoryCircular")
          case .accessoryInline:
            families.append("accessoryInline")
          case .accessoryRectangular:
            families.append("accessoryRectangular")
          default:
            if #available(iOS 27.0, *), widget.family == .systemExtraLargePortrait {
              families.append("extraLargePortrait")
            } else {
              families.append("unknown")
            }
          }
        }
        resolve(families)
      case .failure(let error):
        reject("error", "Failed to get widget configurations", error)
      }
    }
  }
}

/// Keeps the app running in the background until `end()` (or until iOS's time runs out), so work in flight isn't suspended.
private final class BackgroundTask: @unchecked Sendable {
  private let lock = NSLock()
  private var id = UIBackgroundTaskIdentifier.invalid

  init(name: String) {
    let id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    lock.lock()
    self.id = id
    lock.unlock()
  }

  /// Safe to call more than once, and from any thread.
  func end() {
    lock.lock()
    let id = self.id
    self.id = .invalid
    lock.unlock()

    if id != .invalid {
      UIApplication.shared.endBackgroundTask(id)
    }
  }
}

/// Ends the preview once the sound played through.
private final class SoundPreviewDelegate: NSObject, AVAudioPlayerDelegate {
  private let finished: (AVAudioPlayer) -> Void

  init(finished: @escaping (AVAudioPlayer) -> Void) {
    self.finished = finished
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    finished(player)
  }

  func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
    finished(player)
  }
}
