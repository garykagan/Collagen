# Collagen — brisket collagen tracker for the Combustion thermometer

Reads every sensor of a Combustion Predictive Thermometer and integrates
first-order Arrhenius kinetics at each one. The coldest in-meat sensor decides
when the meat is done.

It's built around brisket, and also has pork shoulder, lamb shoulder, beef chuck
and short ribs. You can add your own cuts. It suits tough cuts cooked slowly until
tender, not lean or quick ones such as chicken breast. "Done" means tender, not
safe to eat, so check safe temperatures separately.

## Build

To run it in the Simulator, open `BrisketCollagen.xcodeproj` and run.

To run it on an iPhone, first create `Config/Local.xcconfig` with your own
signing details. Git ignores this file.

```
DEVELOPMENT_TEAM = ABCDE12345
BUNDLE_ID_PREFIX = com.yourname
```

Don't pick a team in Xcode's Signing & Capabilities tab, because that writes it
into the project file. Xcode also has to be recent enough for the phone's iOS
version: Xcode 26.0 can't run on an iPhone with iOS 27.3.

Bluetooth doesn't work in the Simulator, but Debug builds have an **Add
simulated probe** button. It plays a brisket that is steamed for 3 hours, smoked,
wrapped after 4.5 hours (the probe comes out for 4 minutes), and then rested, at
one minute of cooking per second. It reaches the default 50 %
target after about 6 minutes. To play the cook again from the start, add another
simulated probe. It only runs while the app is open.

The model has its own tests that run without the app:

```sh
cd Packages/CollagenKinetics && swift test
```

## TestFlight

This needs a paid Apple Developer membership, and an app record in App Store
Connect with the bundle ID `<BUNDLE_ID_PREFIX>.brisketcollagen`.

In Xcode, set the destination to **Any iOS Device**, choose **Product >
Archive**, then **Distribute App > TestFlight & App Store**. Or from the
command line:

```sh
xcodebuild archive -project BrisketCollagen.xcodeproj -scheme BrisketCollagen \
  -destination 'generic/platform=iOS' -archivePath build/Collagen.xcarchive
xcodebuild -exportArchive -archivePath build/Collagen.xcarchive \
  -exportOptionsPlist Config/TestFlight.plist -exportPath build/export \
  -allowProvisioningUpdates
```

The second command uploads the build to Apple. If it fails with "Copy failed",
Homebrew's `rsync` is getting in the way: put
`PATH=/usr/bin:/bin:/usr/sbin:/sbin` in front of it.

The version and build number are
`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in the project's build
settings, shared by the app and the widget. Raise the version for a new
release; the upload raises the build number itself if it's already taken.

TestFlight builds don't have the simulated probe, so testers need a Combustion
thermometer to see anything past the first screen.

## How it works

- **Data:** the app reads the SDK's per-session temperature log, not live
  readings. Each point has a sequence number, so time = sequence × sample
  period. When the phone gets back in range, `connect()` downloads the missed
  points and the integral is rebuilt with no gaps. Until they're in, the card
  shows the download instead of a percentage, and there are no alerts, because
  the hours in between are missing. If some readings never arrive, the
  temperature is taken to change in a straight line across the gap.
- **Boosters and Displays:** the app also gets readings, and the stored log,
  through a Combustion Booster, Display or Giant Grill Gauge over Bluetooth
  (MeatNet), so the phone only has to be near one of those. The cook screen then
  says "Through MeatNet", and the info button there says through which device. It
  switches between that and a direct connection by itself. It doesn't use their WiFi: that goes through
  Combustion's cloud, which has no documented access for other apps.
- **Starting and ending a cook:** a cook starts with the first reading after the
  probe leaves its charger. **End cook and rate it** stops the counting, the
  alerts and the Live Activity. After you save the rating, a summary shows the graph,
  the results and what to change next time; the same screen opens later from Cooks.
  After that, **Start a new cook** starts from zero
  without docking the probe, and **Continue this cook** undoes the end.
- **Saving:** once the coldest sensor in the meat has reached 40 °C, the app
  saves the running cook every 5 minutes and when it goes to the background, so
  docking the probe or closing the app doesn't lose it. It shows as "In
  progress" in Cooks. After a restart, the app carries on with a running cook
  as soon as it finds the probe.
- **Which sensors count:** T1 (the tip) through the virtual surface sensor,
  which Combustion picks as the outermost sensor still in the meat. The cook
  screen's Thermometer section shows them as "In the meat: T1–T4", to check the
  probe is deep enough.
- **Model:** k(T) = k₉₀ · exp[−(Ea/R)(1/T − 1/T₉₀)]. Each step uses the rate
  averaged across the step, and conversion is 1 − exp(−∫k dt).
- **Equal to (equivalent time):** ∫k dt / k₉₀, shown as "Equal to: 4.2 h at
  90 °C", the time at 90 °C that gives the same collagen breakdown. It depends
  only on Ea, so it's the number to compare between cooks. Food science calls
  this a cook value; the row's info button explains it in plain words.
- **Done in:** a forecast. Each in-meat sensor follows its own trend over the
  last 20 minutes and levels off at the cooker temperature (the handle sensor),
  or at 100 °C if that's lower, since wet meat can't get much hotter than
  boiling. The same kinetics then run along those curves until the slowest
  sensor reaches the target. That's as soon as the percent shown is the target:
  49.5 % shows as 50 %, and counts as it. With under 5 minutes of data there is no trend, so
  there's no estimate yet: the card counts down to it, and the graph shows a
  placeholder until its first minute. In simulated cooks (heat conduction, a stall, pit
  cycling, sensor noise) with 1–3 hours left, it was typically off by 1–6 minutes,
  against 30–60 for holding temperatures. Those cooks are idealized, so
  expect worse from real ones. It can't foresee a change of cooker, wrapping,
  or the end of a stall.
- **Taking the probe out:** to wrap the meat, for example. When T1–T4 all drop by
  10 °C or more within a minute, the app takes it that the probe is out, and pauses.
  It continues when the readings are stable again, and counts the time in between,
  because the meat stayed hot. Put the probe back in the same place. After 30
  minutes out, that time doesn't count. Don't put the probe in its charger: that
  starts a new cook. The app doesn't notice a probe that is left lying in a hot cooker.
- **Cuts:** pick the cut on the cook screen. Each has its own target, and its
  ratings only calibrate that target. **Cooks > Cuts and targets** edits targets
  and adds custom cuts, which start from an existing cut's target. The choice is
  remembered per probe.
- **Ratings:** rate the tenderness and juiciness of a cook when you end it, or
  any time later in Cooks. Only the tenderness calibrates the target, because
  meat can be tender and still dry. A saved cook also shows how long it was
  recorded, and its highest core temperature, to see if the hotter cooks were the drier ones.
- **Next time:** a rated cook suggests what to change. For the tenderness, that's
  the cut's target. For dry meat, it's a core 5 °C cooler, with how much longer
  that takes, unless the meat was overdone (change the target first) or never got
  above 85 °C (look for another cause). The 5 °C and 85 °C are rules of thumb. The
  target only changes when you tap the button.
- **Probe names:** name a probe in the cook screen's Thermometer section ("Point
  end"). The name is kept on the phone by serial number, because the probe
  itself can't store one, so Combustion's app won't show it. Clear it to go back
  to the serial number.
- **First screen:** each probe with a cook shows a small copy of its cook card: the
  percent converted, the done time, a small graph, and the core, surface and ambient
  temperatures. With two or more cooks, a line at the top says when the last one is
  done, and which one that is. A probe without a cook shows only its temperatures:
  the app starts to follow a cook when you tap it.
- **Headline and graph:** the cook screen and each saved cook open with one
  card, like the Stocks app: a big "% converted", a status line ("Done in
  approximately 1 hr, 40 min (at 6:05 PM)", or when the target was reached),
  the current temperatures, then a graph of the temperatures over time, one
  point a minute. **Overview** shows core (the coldest sensor in the meat),
  surface (the outermost one in the meat) and ambient (T8, the handle); **All
  sensors** shows T1 to T8. In Overview the area under the core line goes from
  grey to green as the collagen converts, and during a cook a dotted line
  forecasts the core temperature up to the estimated done time, when that's no
  more than 12 hours away. Markers show where the cook reached half the target
  and the target (dashed while it's still an estimate). Drag along the graph and
  the three lines at the top show that time instead, or the forecast after
  "Now". Times are clock times, and the graph starts at the first reading the
  phone has. On a cook that crosses midnight, times also say their day ("11:30 PM
  yesterday"), and the weekday shows under the first tick of each new day. Cooks saved by earlier builds have no start time, so they show
  hours and minutes since the probe left its charger instead.
- **Alerts:** a local notification at 30 minutes or less to go, and another at
  the target, each once per cook. Background Bluetooth is on, so these work with the phone locked
  while it's in range of the probe, a Booster or a Display.
- **Live Activity:** the `CollagenWidgets` extension shows a small copy of the cook
  card on the Lock Screen and in the expanded Dynamic Island: the probe's name and
  the cut, the percent converted and the target, when it's done, a small graph of the core with its
  shading and dotted forecast, and the core, surface and ambient temperatures.
  The finish shows as a self-running countdown and a clock time when it's
  within 12 hours, and as an approximate time when it's further off. It starts when you open a cook and
  updates whenever the percent ticks over, you rename the probe, the finish time moves by more than 2 min
  (or 5 % of the time left, if that's more), a temperature changes by a degree (at most
  every 30 s), or every 5 min. Tap it to open that probe's cook. If no data arrives for 10 min it shows "Out of range". Turn it
  off per cook with the toggle on the cook screen. Ending the cook ends it.
- **The 8-hour limit:** iOS ends any Live Activity after 8 hours, and only a
  foreground app can start a new one. When that happens mid-cook, the app
  posts a notification. Tap it to open the app, which starts a fresh Live
  Activity. Swiping the Live Activity away turns it off for that cook.

## The parameters are starting guesses

| Parameter | Default | Where it comes from |
|---|---|---|
| k at 90 °C | 0.169 /h | A first-order fit to one endpoint: ~80 % of collagen dissolved after 9.5 h at 90 °C in beef semitendinosus (Fareh, *The Characterisation of Key Processes in Sous Vide Meat Cooking*, Massey University, 2018). Brisket collagen is more cross-linked. |
| Ea | 75 kJ/mol | The rule of thumb that the rate doubles every ~10 °C. Published values for collagen *denaturation* run to hundreds of kJ/mol, but denaturation is the fast shrinkage step, not the slow dissolving that makes brisket tender. |
| Target, brisket | 50 % | What a typical smoke reaches under the defaults: in at ~5 °C, a stall at 65–72 °C, pulled at ~94 °C, then rested. |
| Target, beef chuck and short ribs | 50 % | Copied from brisket. |
| Target, pork and lamb shoulder | 40 % | A guess. The animals are younger, so their collagen is less cross-linked and turns tender sooner, but how much sooner isn't measured here. |

**Calibrating:** for a fixed Ea, k₉₀ and the target trade off exactly. Only
their combination, the equivalent time at 90 °C, matters, so calibrating the target is
enough. End each cook, rate its tenderness as tough / perfect / overdone, and the cut's
screen suggests a target from the cooks of that cut. That's the median equivalent time of your perfect cooks, or
halfway between your toughest and most overdone if you have no perfect ones
yet. With only tough or only overdone cooks, it's a first guess: 20 % more or less
equivalent time than that cook, and never the wrong way from the current target. Ea only shows up when you compare cooks at different pit temperatures.
Saved cooks keep their per-minute samples and a CSV export, so you can fit Ea
offline later.

**Known limits:**

- A single first-order step overstates progress below about 60 °C, where
  collagen hasn't shrunk yet. That matters for long sous-vide cooks, not for
  smoking.
- The probe measures one line through the meat. The point and the flat can
  differ.
- At most 3 devices can connect to the probe at once.
