# Line page redesign: handoff

Work in progress, 28 December 2026. Delete `QA/line-prototype` and the `lineProto` switch before any of this ships.

## Branches

- `fix/partially-cancelled-trains` (e68ecfc4) is PR #1112: partly cancelled trains in the API, iOS and Android, with
  the list version of the line page. All six checks passed on that commit. Not merged. `main` has moved on since.
- `prototype/line-map` (this branch) is that commit plus an iOS-only prototype of a new line page. It has no PR, and
  nothing here is in #1112.

## What was asked for

The nine mockups made earlier were too cluttered. What the requester has said about the page:

- One thing at a time, clear hierarchy, little text, a native iOS look.
- Apple Maps behind, in the tint of the iPhone Duo's inner-screen home map (`RouteMapPane.swift`), at the height it had
  before (300pt, inset, rounded).
- Keep the train number badge. A row names only the destination: no origin, no time.
- "שינוי מסלול", never "ביטול חלקי". No counter beside the title.
- No piled-up station dots on the map (Tel Aviv).
- On the first prototype: the line's page looked fine, but a selected train didn't look like iOS, "doesn't stop at 8
  stations" shouldn't have been collapsed, and a delay shouldn't take a screen of its own.

## The prototype now

![The line's page, train 236, train 238](prototype.png)

`App/Screens/ServiceStatus/LinePrototype.swift`, switched on in `LinePanel.swift` by the launch argument `-lineProto`
(1 is the line's page, a train number opens that train).

- `LinePrototype`: the map, the line's name, and a row per train: cancelled, route change, late. No collapsed rows.
- `TrainPrototype`: pushed with the system's back button. The train's stations in the order it reaches them, on a strip
  like the line page's; those it leaves out are struck through in their place. A delay is one line under the title.
- `LinePrototypeMap`: the line in its colour where the train runs, grey where it doesn't. A station passed without
  calling is still on the way, so the line stays in colour there. This assumes `skippedStationIds` between the train's
  real ends means it passes them, as `skippedOnTheWay` does. An earlier request for a dashed line was replaced by plain
  grey to cut noise; the requester has been told but hasn't answered.

The requester hasn't seen this second version yet, and hasn't approved building it for real.

## Checked, and not

- The app builds, and the three screenshots above are from the simulator. The train pages were opened by the launch
  argument: tapping a row, going back and scrolling the strip to its end were not tried.
- No tests were run on the prototype. The PR's Android UI was compiled in CI but never seen on a device.

## Left to do if approved

- Known flaws: the line covers parts of Apple's city names (Netanya, Tel Aviv, Ashdod).
- Localise the strings (hard-coded Hebrew); "תל אביב" and Lod's label side are special-cased in the map.
- Bring back what the prototype leaves out of the line page: the coloured band, `DisruptionCard` notices, the stations
  strip, and a line with no disruptions. The subtitle is a fixed sentence.
- Not drawn yet: a closed stretch, a train that ends early, replacement trains, added trains, a long list of trains.
- Route the train page through `Router`, tap a station to open its card, VoiceOver, dark mode, the Duo.
- Android, tests, then merge `main` and update #1112.

## Running it

From `apps/ios`, after `xcodegen generate -q`:

    scripts/slot.sh build -- xcodebuild -project BetterRail.xcodeproj -scheme BetterRail -configuration Debug \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/DerivedData -quiet build
    scripts/slot.sh sim -- bash QA/line-prototype/shoot.sh /tmp

`shoot.sh` serves `status.json`, a saved status with trains 233, 235, 236, 238 and 240 on line 2.
