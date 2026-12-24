# Project context for Claude Code

Both targets build with Xcode 27.3, and the app installs and launches on an
iPhone with iOS 27.3 (checked 2026-12-19). `swift test` passes in
`Packages/CollagenKinetics`. It hasn't been used with a real probe yet.

If a command-line device build fails with a missing `.mobileprovision` file
right after Apple issues a new profile, run the same build again.

`BrisketCollagen.xcodeproj` is the source of truth for targets, settings and
packages. It's a plain Xcode project on purpose, so don't bring in XcodeGen or
another project generator. `App`, `Shared` and `Widgets` are synced folders:
files added there join their targets without editing the project file.

This repository is public. Keep names, emails, team IDs, device names and IDs,
and home-folder paths out of files and commits. Signing details belong in
`Config/Local.xcconfig`, which git ignores; `Config/Signing.xcconfig` has the
placeholders and includes it.

## Releases

`Config/TestFlight.plist` holds the upload options; the README has the commands.
Exporting with it uploads to Apple, so only run that when asked. The version and
build number live in the project-level build settings, and both `Info.plist`
files read them from there, because the app and widget versions must match.

`App/PrivacyInfo.xcprivacy` declares `UserDefaults` and no data collection.
`ITSAppUsesNonExemptEncryption` is false: neither the app nor its packages do
their own encryption. Update both if a change makes them untrue.

## What it is

An iPhone app that reads a Combustion Predictive Thermometer over BLE and
integrates first-order Arrhenius kinetics at each in-meat sensor to estimate
collagen conversion in brisket and other tough cuts. The coldest in-meat sensor decides when it's done.

## Decisions already made

- **Thermometer only.** The app doesn't use other Combustion devices, such as
  the Giant Grill Gauge or the Engine. The conversion integral only needs meat
  temperatures, and the probe's handle sensor covers ambient. Boosters,
  Displays and the Giant Grill Gauge only pass on the thermometer's readings, over
  Bluetooth. No WiFi:
  Combustion's cloud has no documented API, and there is no local-network mode.
- **Cooking method it's built around:** Chris Young's brisket. Steam it for a few
  hours, then smoke it until the collagen is converted. Total cook is under 8 hours, so the
  Live Activity's 8-hour iOS limit shouldn't trigger. The restart-notification
  path is only a fallback.
- **Probe stays out of its charger** between steaming and smoking. Docking it
  starts a new probe session, and `CookSession` starts a new cook for it (the old
  one is already saved).
  A possible follow-up is joining consecutive sessions into one cook.
- **Cuts only differ in their target** (`CutProfile`), since k₉₀ and the target
  trade off exactly. Kinetics stay global. Ratings calibrate only their own cut.
  Lean cuts and chicken are left out on purpose: they're done at a temperature.
- Conversion approaches 100 % without reaching it, so "done" is a calibrated
  target, not 100 %.

## Layout

- `BrisketCollagen.xcodeproj` targets: `BrisketCollagen` (app) and
  `CollagenWidgets` (WidgetKit extension for the Live Activity). Swift 5
  language mode, iOS 17. Each target's `Info.plist` is in its folder.
- `Packages/CollagenKinetics`: pure Swift with no SDK dependency, and tested.
  - `KineticParameters`: k(T) = k₉₀·exp[−(Ea/R)(1/T − 1/T₉₀)].
  - `CollagenIntegrator`: trapezoid-averaged rate, in steps of at most a minute
    (across a gap, the temperature follows a straight line), accumulated as equivalent
    seconds at 90 °C per sensor. Conversion = 1 − exp(−k₉₀·eq). ETA comes
    from `TemperatureTrend`, and so does `coreForecast`: the coldest in-meat
    temperature and the least conversion up to a given time, integrated the
    same way, so it reaches the target at the ETA. The graph draws it as a
    dotted line.
  - `TemperatureTrend`: per-sensor forecast from a line fit over the last 20 min,
    relaxing exponentially to min(median handle temperature, 100 °C). Only the
    slope is fitted, because fitting the ceiling too is unstable. No ETA until
    `CollagenIntegrator.forecastWarmUp` (5 min) of readings. `ForecastTests`
    backtests it against simulated cooks; it hasn't been checked on a real one.
  - `TargetRule`: a cook is done as soon as the percent shown (rounded) is the
    target, so 49.5 % counts as 50 %. Use it instead of `conversion >= target`.
    `CookActivityAttributes` has its own copy, because the widget doesn't link the package.
  - `ProbeRemoval`: notices when the probe is taken out (to wrap the meat) and when
    it's back, from how fast T1–T4 change. `CollagenIntegrator` pauses until then
    and bridges the time. Its thresholds come from simulated cooks with a guessed
    sensor delay of 40 s (tried up to 180 s), not from a real probe.
  - `CutProfile`: the built-in cuts and their targets, plus custom ones.
  - `CookTracker`: turns the probe's whole log into one cook (samples, integral,
    graph points), appending or rebuilding. A cook is a window (`start`, `end`)
    on the log, which is how ending and starting over work without docking.
  - `LogDownload`: whether the log is all in. On connecting, the SDK gives the
    newest reading first and the older ones after it, so a percentage worked out
    before that is wrong. The app shows none, and sends no alerts, until then.
  - `ActiveCook`: what's remembered per probe across restarts (session, window,
    saved cook's ID, sent alerts). `CookAlerts` decides when to alert.
  - `CookTiming.swift`: the clock rules, which take `now` as an argument so tests
    can step through a long cook: `AutosaveSchedule`, `StartDateEstimate` and
    `LiveActivityUpdates` (when the activity needs an update).
  - `CookArchive`: the saved cooks' JSON files, and their CSV.
  - `GraphPoint`: a sample with its % converted.
  - `SimulatedCook`: a made-up cook from a heat conduction model. The simulated
    probe plays one, and `ForecastTests` uses it for the backtests.
  - `Calibration`: suggests a cut's target from its rated cooks (tough / perfect /
    overdone). `Juiciness` (dry / juicy) is a separate rating that it ignores on
    purpose: water loss follows temperature more than conversion.
    `CookRecord`s without a `cutID` predate cuts and count as brisket.
  - `NextCook`: the "Next time" advice on a rated cook: `Calibration.suggestion`
    (the target, or a first guess from one-sided ratings) and what to try for dry
    meat. It suggests only targets, not kinetics, and never applies anything
    itself.
- `App/`
  - `CookSession`: connects a probe's `temperatureLogs.last` to the package's
    `CookTracker`, and sends the alerts, Live Activity updates and saves. Keep
    logic that doesn't need the SDK in the package, where it has tests. It saves
    the running cook every 5 min into the same `CookRecord` the person later
    rates, so screens that edit a record must change only their own fields.
    Time = sequence number × sample period. The probe has no clock, so `startDate` (time 0 as a
    clock time) is the earliest "now − newest sample time" seen; arrival is
    only ever late. Saved cooks keep it as `CookRecord.startDate`; older ones
    have nil and the graph falls back to elapsed time (`TimeAxis`). Day names
    come from `Units.clock` and only show when the graph crosses midnight.
  - `LiveActivityController`: starts, updates and ends the activity, and handles the 8-hour end.
  - `AppModel`, `CookStore`: settings, cuts, and each probe's chosen
    cut, name and `ActiveCook` in UserDefaults, and saved cooks as JSON in
    Documents/Cooks. `AppModel` resumes a running cook when its probe turns up.
    The probe can't store a name (only an ID 1–8 and a color code), so names
    are app-side, keyed by `storageID`.
  - `BluetoothStatus`: its own `CBCentralManager`, only for the on/off and
    permission state, which the SDK doesn't expose. The Simulator always reports
    "unsupported".
  - Views: `ProbeListView`, `CookView`, `SettingsView`, `CooksView`, `CutsView`.
    `ProbeListView` shows each probe as a `ProbeRow`. That uses
    `AppModel.currentSession(for:)`, not `session(for:)`, because the latter starts
    a cook. With two or more cooks, `CookOverview` (in the package) works out when
    the last one is done.
    `CookRecordView` shows a saved cook: from Cooks, and as the summary in
    `EndCookView` after saving.
    `CookView` redraws every couple of seconds, and a redrawn open menu drops
    taps, so menus there go in an `Equatable` view like `CutMenu`.
  - `CookGraphCard`: the headline and graph in
    one card, Stocks-style. The big %, status line and temperatures show the
    latest reading, or the time under the finger while dragging. It redraws
    with every sample.
  - `TemperatureChart`: the Swift Charts graph in that card, of
    `CookSession.graphPoints` or a saved cook's samples (one a minute, thinned
    to 500 points), each with its % converted. Progress shows as shading under
    the core line, markers at half the target and the target, and the core
    forecast (`CookSession.coreForecast`, redone once a minute). Ambient is T8,
    the same sensor the forecast uses. It's `Equatable`, with the selection
    passed in as a value, so it only redraws when a point is added or the
    finger moves.
- `Shared/`: `CookActivityAttributes`, `SparklineView` (the small graph, for the
  Live Activity and the first screen), `ProgressGradient` (the smooth shading in
  both graphs) and `Units`, compiled into both targets.
  The activity state carries a `Sparkline` (at most 40 graph points and 12
  forecast points, as integers) so the Live Activity can draw the card's graph
  and stay well under ActivityKit's 4 KB limit. A tap on the activity opens its
  probe's cook: `CookActivityAttributes.url` goes to `onOpenURL` in `ProbeListView`,
  maybe before that probe has turned up.

## Package pin

The Combustion SDK is pinned to a commit on its `develop` branch. The newest
release, 1.0.0 (2023), silently drops every reading that comes through a Display,
Booster or Giant Grill Gauge with current firmware: it looks for the hop count at
byte 34 of the probe status, but newer firmware sends a longer message with it at
byte 52. Go back to a release once there is one that reads those. When moving the
pin, check that `Probe.uniqueIdentifier` isn't used to store anything: its format
changed after 1.0.0, so the app uses its own `probe.storageID`.

## Combustion SDK notes (combustion-ios-ble, MIT)

- The README is out of date. Use `DeviceManager.shared.devices` (published)
  and `getProbes()`, not `probes`.
- `probe.connect()` keeps reconnecting and downloads the stored log.
- With `enableMeatNet()` (which can't be undone), the SDK connects by itself to
  every probe and repeater it finds. Once a repeater passes on a probe's status, it
  drops the direct connection, so `connectionState` says disconnected while
  readings arrive: use `probe.connectionLabel` (`App/ProbeConnection.swift`) or
  `probe.route` (`App/ProbeRoute.swift`), which also says through which device. A
  "Disconnect" button wouldn't last. Its way back to a direct connection needs
  advertisements, which iOS holds back in the background, so `connectIfSilent()`
  and `CookSession.repeaterLost()` ask for one too. Checked with a real
  Display and Giant Grill Gauge in the foreground, not with a Booster or a locked
  phone.
- `LoggedProbeDataPoint`: `sequenceNum`, `temperatures.values` (8 values in °C,
  T1 is the tip, T8 is the handle), `virtualSurface` (rawValue 0…3 → T4…T7).
  In-meat sensors are taken as T1 through the virtual surface sensor.
- `SessionInformation.sessionID` is internal, so the app uses
  `ProbeTemperatureLog.id` and `temperatureLogs.last` instead.
- `samplePeriod` is in milliseconds.
- Debug builds can call `DeviceManager.shared.addSimulatedProbe()`. Its
  temperatures are random and the app can't set them, so
  `App/SimulatedReadings.swift` swaps in `SimulatedCook.steamThenSmoke` as the
  log is read, by sequence number: one log point a second becomes one minute of
  cooking. `probe.virtualTemperatures` is still random there, so use
  `probe.coreTemperature`.

## Parameter provenance (starting guesses, not brisket data)

- k₉₀ = ln(5)/9.5 ≈ 0.169 /h, a first-order fit to ~80 % of collagen
  dissolved after 9.5 h at 90 °C in beef semitendinosus (Fareh, Massey
  University MEng thesis, 2018).
- Ea = 75 kJ/mol, from the rule of thumb that the rate doubles every ~10 °C.
  Literature values for collagen *denaturation* (hundreds of kJ/mol) describe
  the fast shrinkage step, not the slow dissolving that tenderizes brisket.
- Pork and lamb shoulder default to a 40 % target. The direction (younger animals,
  less cross-linked collagen) is sound; the size is a guess.
- Brisket's target defaults to 50 %, roughly what a typical long smoke reaches under these
  constants. It's a placeholder until cooks are rated, and an even rougher one
  for steam-then-smoke.
- For a fixed Ea, k₉₀ and the target trade off exactly, so only the target
  needs calibrating. Fitting Ea needs cooks with different temperature profiles.
  Saved cooks keep per-minute samples and export as CSV for that.
