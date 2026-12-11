import { test, expect, mock } from "bun:test";
import { buildRoute, MINUTE } from "../../test/fixtures/ride-route";

const route = buildRoute(10 * MINUTE);
const departure = route.trains[0].departureTime;
const getRoutes = mock(async (..._args: unknown[]) => [route]);
mock.module("@/services/api/route-api", () => ({
  RouteApi: class {
    getRoutes = getRoutes;
  },
}));
mock.module("@/models/ride/ride", () => ({
  useRideStore: { getState: () => ({}) },
}));
mock.module("@/utils/ios-helpers", () => ({ autoStartedRide: mock() }));
mock.module("@/utils/storage/background-storage", () => ({
  getRideId: mock(),
  getRideRoute: mock(),
  setRideRoute: mock(),
}));
mock.module("@/services/analytics", () => ({
  trackEvent: mock(),
  setAnalyticsUserProperty: mock(),
  setAnalyticsUserProperties: mock(),
}));

const { findRideRoute } =
  require("./auto-started-ride") as typeof import("./auto-started-ride");

test("keeps the rider's chosen transfer station on the found route", async () => {
  const found = await findRideRoute(1, 3, departure, [100, 200], 2);

  expect(found?.viaStationId).toBe("2");
  expect(getRoutes.mock.calls.at(-1)?.[4]).toEqual({ viaStation: "2" });
});

test("leaves a route without a chosen transfer as is", async () => {
  const found = await findRideRoute(1, 3, departure, [100, 200]);

  expect(found).toBe(route);
  expect(found?.viaStationId).toBeUndefined();
});

test("finds nothing when the trains don't match", async () => {
  expect(await findRideRoute(1, 3, departure, [100, 300], 2)).toBeUndefined();
});
