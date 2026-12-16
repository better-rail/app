import { minutesInMs } from "./helpers/utils"
import { directRoute, ride } from "./notifications/mocks"
import { RouteItem } from "../../src/types/rail"
import { Status } from "../../src/types/notification"
import { getAlarmFireDate } from "../../src/utils/alarm-utils"
import { stationDelaysFrom, withoutStationForecasts } from "../../src/utils/station-delay"
import {
  buildGetOffTrainNotifications,
  buildGetOnTrainNotifications,
  buildNextStationNotifications,
  notificationDueAt,
} from "../../src/utils/notify-utils"

// The direct route's train is 2 minutes late, but forecast 5 late at its boarding station (10) and on time at its
// alighting station (30).
const forecastRoute: RouteItem = {
  ...directRoute,
  trains: [{ ...directRoute.trains[0], stationDelays: { 10: 5, 30: 0 } }],
}

describe("station delay forecasts", () => {
  it("reads the rail API's forecasts, rounded", () => {
    expect(stationDelaysFrom([{ stationId: 10, difMin: 4.6 }, { stationId: 30, difMin: 0 }, null as never])).toEqual({
      10: 5,
      30: 0,
    })
    expect(stationDelaysFrom(undefined)).toEqual({})
  })

  it("counts boarding to the boarding station's forecast", () => {
    expect(buildGetOnTrainNotifications(forecastRoute, ride)[0].state).toMatchObject({ delay: 5, status: Status.waitForTrain })
  })

  it("counts arrival to the alighting station's forecast", () => {
    for (const notification of buildGetOffTrainNotifications(forecastRoute, ride)) expect(notification.state.delay).toBe(0)
  })

  it("rings the arrival alarm by the alighting station's forecast", () => {
    const { arrivalTime } = forecastRoute.trains[0]
    expect(getAlarmFireDate(forecastRoute, 0, 3)).toBe(arrivalTime - minutesInMs(3))
  })

  it("never counts an early forecast", () => {
    const early = { ...forecastRoute, trains: [{ ...forecastRoute.trains[0], stationDelays: { 30: -3 } }] }
    expect(buildGetOffTrainNotifications(early, ride)[0].state.delay).toBe(0)
  })

  it("never sends a transit update before the boarding alert", () => {
    const getOn = buildGetOnTrainNotifications(forecastRoute, ride)[0]
    const [firstTransit] = buildNextStationNotifications(forecastRoute, ride)
    expect(notificationDueAt(firstTransit).isAfter(notificationDueAt(getOn))).toBe(true)
    // The device still counts down to the arrival forecast
    expect(firstTransit.state.delay).toBe(0)
  })

  it("never rings the arrival alarm before the forecast departure", () => {
    const { departureTime } = forecastRoute.trains[0]
    expect(getAlarmFireDate(forecastRoute, 0, 30)).toBe(departureTime + minutesInMs(5))
  })

  it("keeps pre-v3 rides on the train's single delay", () => {
    const legacy = withoutStationForecasts(forecastRoute)
    expect(buildGetOnTrainNotifications(legacy, ride)[0].state.delay).toBe(2)
    expect(buildGetOffTrainNotifications(legacy, ride)[0].state.delay).toBe(2)
  })
})
