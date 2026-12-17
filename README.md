<p align="center">
  <img src="iOS/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="128" alt="Pulsr icon">
</p>

<h1 align="center">Pulsr</h1>

<p align="center">
  <b>Recovery, Strain and Sleep coaching for the Apple Watch you already own.</b><br>
  Open source · no subscription · no extra hardware · your data never leaves your iPhone.
</p>

---

Pulsr turns the heart rate, HRV, sleep stages, respiratory rate and workouts your Apple Watch already records into daily scores you can act on — wrapped in an iOS 26 Liquid Glass interface.

<p align="center">
  <img src="docs/screenshots/app/today-dark.png" width="200" alt="Today, dark">
  <img src="docs/screenshots/app/today-light.png" width="200" alt="Today, light">
  <img src="docs/screenshots/app/recovery-dark.png" width="200" alt="Recovery">
  <img src="docs/screenshots/app/trends-dark.png" width="200" alt="Trends">
  <img src="docs/screenshots/app/watch-recovery.png" width="150" alt="Apple Watch">
</p>

The recovery orb is a Metal shader: ribbons of light inside a glowing volume that beats at a resting heart rhythm and changes colour with your recovery zone. The design prototype lives in [`docs/design/pulsr-iris.html`](docs/design/pulsr-iris.html).

## Features

| | |
|---|---|
| **Recovery orb** | A living, beating orb whose colour follows your recovery zone, in light and dark mode. |
| **Recovery** 0–100 % | Overnight HRV, resting heart rate, respiratory rate and sleep, compared with *your own* 30-day baseline. Green / yellow / red, with a strain target for the day. |
| **Strain** 0–21 | Cardiovascular load from minute-by-minute heart rate (Banister TRIMP), heart-rate zones, strength time, steps, per-workout strain. |
| **Sleep** | Sleep need for tonight (goal + yesterday's strain + sleep debt), performance, consistency, efficiency, restorative sleep, stage hypnogram, recommended bedtime. |
| **Stress Monitor** | 0–3 stress estimate through the day from heart rate relative to your resting baseline. |
| **Health Monitor** | HRV, RHR, respiratory rate, blood oxygen and wrist temperature vs. your personal normal range. |
| **Healthspan / Body Age** | An estimate from VO₂ max, RHR, HRV, sleep and activity, with what moves it up or down. |
| **Body** | Weight, body fat, lean mass and BMI from a smart scale, read from Apple Health, with 30 / 90 / 180-day trends. Import the scale app's CSV export to add muscle mass, body water, bone mass and more. |
| **Training** | Build gym routines (e.g. a Chest day) with exercises you reorder by dragging, log sets, reps, load and rest for any day, and see each session next to the workout your Apple Watch recorded with the Workout app (duration, calories, heart rate, strain). On the watch: follow a routine set by set and get a rest alarm between sets. |
| **Journal & Recovery Impact** | Log daily behaviors (alcohol, late caffeine, reading in bed, sauna…) and see how each one changes your next-day recovery. |
| **Reminders** | Optional local notifications: log your journal at 22:00 (and yesterday's at 11:00) and weigh in after 3 and 7 days without a weigh-in. Each can be turned off in Settings. |
| **Coach** | Ask questions about your data. Runs on Apple's **on-device** model (Apple Intelligence) — no API key, nothing sent to a server. Offline fallback on other devices. |
| **Apple Watch app** | Recovery, Strain and Sleep at a glance on your wrist, plus your gym routines and a rest timer. |
| **Trends** | 7 / 30-day Strain & Recovery, HRV, RHR and sleep charts. |
| **Demo mode** | Realistic synthetic data so you can try everything in the Simulator or without a watch. |

## How it works with your Apple Watch

There is nothing to pair. The watch writes its measurements to Apple Health; Pulsr asks for **read-only** access and calculates everything locally. Wear the watch to bed (with Sleep Focus / a sleep schedule) to get Recovery and Sleep scores. Scores improve over the first 7 nights while Pulsr learns your baseline.

## Install it on your own iPhone

Pulsr is not on the App Store — you build it yourself with Xcode. It takes about 10 minutes.

**You need:** a Mac with **Xcode 26+** (free, Mac App Store) · iPhone on **iOS 26+** · Apple Watch on **watchOS 26+** · an Apple ID (a free one works).

1. Clone the repo
   ```bash
   git clone https://github.com/calebemachado/pulsrIOS.git && cd pulsrIOS
   ```
2. Set your signing identity
   ```bash
   cp Config/Local.xcconfig.example Config/Local.xcconfig
   ```
   Edit `Config/Local.xcconfig`: set `BUNDLE_ID_PREFIX` to something unique (e.g. `com.yourname`) and `DEVELOPMENT_TEAM` to your Team ID (Xcode → Settings → Accounts → your Apple ID).
3. Open `Pulsr.xcodeproj`, connect your iPhone, pick it as the run destination and press **Run** (⌘R).
4. On the iPhone: enable **Settings → Privacy & Security → Developer Mode**, and trust your developer certificate in **Settings → General → VPN & Device Management**. Do the same Developer Mode step on the watch (Settings → Privacy & Security on the watch).
5. Open Pulsr → **Connect Apple Health** → allow all categories.

The watch app installs automatically alongside the iPhone app (or from the Watch app on your iPhone → *Available Apps*).

> **Free Apple ID:** apps signed with a free account expire after 7 days — just press Run in Xcode again. A paid Apple Developer account ($99/yr) extends this to a year.

## Project layout

```
Shared/        Models, ScoreEngine (all formulas), HealthKit + demo data sources, theme, orb
iOS/           SwiftUI app — Today, details, Trends, Training, Journal, Coach, Settings; Shaders/Orb.metal
Watch/         watchOS app
Tests/         Unit tests for ScoreEngine and the gym log (⌘U in Xcode)
docs/          ALGORITHMS.md — every formula explained; design/ prototypes; screenshots/
project.yml    XcodeGen spec (the .xcodeproj is generated from it and committed)
```

The app follows the device language: English and Brazilian Portuguese (`Shared/Localizable.xcstrings`; English text is the key, wrapped with `L("…")` or `.loc` where SwiftUI does not localize automatically).

Run with the `-demo` launch argument to see demo data in the Simulator.

If you add or move files, regenerate the project with [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen && xcodegen`.

## Privacy

- Read-only HealthKit access; Pulsr never writes to Apple Health.
- No accounts, analytics, trackers or network calls.
- Your profile (name, age, sex, sleep goal, max heart rate) is sent from the iPhone to your own paired Apple Watch so both show the same scores. It goes device to device, not through a server.
- The Coach uses Apple's on-device Foundation Models framework.
- Journal answers are stored in a local file on your iPhone.
- Gym routines and logged sessions are stored in a local file on your iPhone. Routines go from the iPhone to your own paired Apple Watch, and sets you log on the watch come back to the iPhone, device to device. Linking a session to an Apple Watch workout only reads what is already in Apple Health; Pulsr does not start workouts or write anything.
- The watch app asks to send notifications the first time you use the rest timer; they are local alarms scheduled on the watch for the end of each rest, nothing is sent anywhere.
- Reminders (journal at 22:00 and 11:00, weigh-in after 3 and 7 days) are local notifications scheduled on the iPhone itself; nothing is sent anywhere. Pulsr asks Apple Health for background delivery of new weights only so Health can wake the app when a weight is saved, to avoid a wrong weigh-in reminder; it still only reads.
- A scale CSV you import is parsed on the device and kept in a local file; you can remove it in Settings.

## Roadmap

- [ ] Watch complications and iPhone widgets
- [ ] Menstrual cycle phase insights (HealthKit cycle data)
- [ ] Guided breathing when stress is high
- [ ] CSV export
- [ ] Localization (Русский first)
- [ ] Recovery-guided training plans

Contributions welcome — open an issue or a pull request.

## Disclaimer

Pulsr is a wellness project, **not a medical device**, and does not diagnose, treat or prevent any condition. Scores are estimates. Pulsr is an independent open-source project and is not affiliated with or endorsed by Apple or any wearable company.

## License

[MIT](LICENSE)
