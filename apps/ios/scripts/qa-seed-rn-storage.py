"""Adds what the RN app's UI can't create without production writes to its AsyncStorage `root`, for the simulator
upgrade rehearsal (apps/ios/QA/upgrade.md): vouchers with a phone, recurring rides, tip history, a stored ride route and
an arrival alarm sound (picking one in the UI plays a preview). Run only while the RN app is terminated.

    python3 -I apps/ios/scripts/qa-seed-rn-storage.py <RCTAsyncLocalStorage_V1 dir>

RN keeps train times as Israel's wall clock read in the device's zone (`timezoneCorrection`), so they're written that way.
"""

import json
import os
import sys
import uuid
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

ISRAEL = ZoneInfo("Asia/Jerusalem")
DEVICE = ZoneInfo(os.path.realpath("/etc/localtime").split("zoneinfo/")[-1])
ROOT_FILE = "63a9f0ea7bb98050796b649e85481845"  # md5("root")


def legacy_millis(israel_wall_clock):
    """Israel wall-clock time as RN stores it: the same wall clock read in the device's zone."""
    return int(israel_wall_clock.replace(tzinfo=DEVICE).timestamp() * 1000)


def iso(israel_wall_clock):
    return israel_wall_clock.strftime("%Y-%m-%dT%H:%M:%S")


def voucher(code, train, departure, minutes, origin, destination, passengers, phone, created):
    arrival = departure + timedelta(minutes=minutes)
    return {
        "confirmationCode": code, "trainNumber": train, "departureDate": departure.strftime("%Y-%m-%d"),
        "departureTime": legacy_millis(departure), "arrivalTime": legacy_millis(arrival),
        "fromStationId": origin, "toStationId": destination, "passengers": passengers, "phone": phone,
        "createdAt": created,
    }


def ride_route(departure):
    arrival = departure + timedelta(minutes=61)
    stop1 = departure + timedelta(minutes=21)
    stop2 = departure + timedelta(minutes=42)
    train = {
        "originStationId": 3700, "originStationName": "Tel Aviv - Savidor Center",
        "destinationStationId": 2300, "destinationStationName": "Haifa - Hof HaKarmel",
        "arrivalTime": legacy_millis(arrival), "arrivalTimeString": iso(arrival),
        "departureTime": legacy_millis(departure), "departureTimeString": iso(departure),
        "originPlatform": 3, "destinationPlatform": 2, "trainNumber": 151,
        "stopStations": [
            {"arrivalTime": legacy_millis(stop1), "arrivalTimeString": iso(stop1),
             "departureTime": legacy_millis(stop1 + timedelta(minutes=1)),
             "departureTimeString": iso(stop1 + timedelta(minutes=1)), "stationId": 3500,
             "stationName": "Herzliya", "platform": 1},
            {"arrivalTime": legacy_millis(stop2), "arrivalTimeString": iso(stop2),
             "departureTime": legacy_millis(stop2 + timedelta(minutes=1)),
             "departureTimeString": iso(stop2 + timedelta(minutes=1)), "stationId": 3100,
             "stationName": "Hadera - West", "platform": 2},
        ],
        "lastStop": "Nahariya", "isLastStopChanged": False, "isCancelled": False, "originCancelled": False,
        "destinationCancelled": False, "originPlatformChanged": False, "destinationPlatformChanged": False,
        "delay": 2, "trainPosition": None, "etaDiffTimes": [], "routeStations": [], "visaWagonData": None,
    }
    return {
        "delay": 2, "isExchange": False, "duration": "01:01",
        "departureTime": legacy_millis(departure), "departureTimeString": iso(departure),
        "arrivalTime": legacy_millis(arrival), "arrivalTimeString": iso(arrival),
        "isMuchLonger": False, "isMuchShorter": False, "isCancelled": False, "trains": [train],
    }


def main(storage_dir):
    path = os.path.join(storage_dir, ROOT_FILE)
    with open(path) as f:
        root = json.load(f)
    now = datetime.now(timezone.utc)
    israel_now = now.astimezone(ISRAEL).replace(tzinfo=None, second=0, microsecond=0)
    today = israel_now.replace(hour=0, minute=0)
    created = int(now.timestamp() * 1000)
    phone = "0501234567"

    root["vouchers"] = {
        "vouchers": [
            voucher("QA-JLM-1001", 117, today + timedelta(days=2, hours=8, minutes=5), 33, 3700, 680, 2, phone, created),
            voucher("QA-JLM-1002", 138, today + timedelta(days=2, hours=17, minutes=40), 34, 680, 3700, 2, phone, created),
        ],
        "phone": phone,
    }
    root["recurringRides"] = {
        "rides": [
            {"id": str(uuid.uuid4()), "originId": 3700, "destinationId": 2300, "departureTime": "07:39",
             "days": [0, 1, 2, 3, 4], "leadMinutes": 15, "mode": "auto", "enabled": True, "skipDates": []},
            {"id": str(uuid.uuid4()), "originId": 2300, "destinationId": 3700, "viaStationId": 3500,
             "departureTime": "17:12", "days": [0, 2, 4], "leadMinutes": 10, "mode": "notify", "enabled": False,
             "skipDates": [(today + timedelta(days=3)).strftime("%Y-%m-%d")]},
            {"id": str(uuid.uuid4()), "originId": 3700, "destinationId": 680, "departureTime": "08:05", "days": [],
             "date": (today + timedelta(days=2)).strftime("%Y-%m-%d"), "leadMinutes": 20, "mode": "auto",
             "enabled": True, "skipDates": []},
        ]
    }
    settings = root.setdefault("settings", {})
    settings["totalTip"] = 24.8
    settings["recordedTipTransactionIds"] = ["2000000812345678", "2000000898765432"]
    settings["arrivalAlarmSound"] = "road"
    ride = root.setdefault("ride", {})
    ride["id"] = "qa-" + str(uuid.uuid4())
    ride["route"] = ride_route(israel_now - timedelta(minutes=10))
    ride["rideCount"] = 12

    with open(path, "w") as f:
        json.dump(root, f, ensure_ascii=False, separators=(",", ":"))
    print(f"seeded {path} (device zone {DEVICE.key})")


if __name__ == "__main__":
    main(sys.argv[1])
