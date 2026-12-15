# README assets

Images used by [`README.md`](../../../README.md) and [`README.zh-CN.md`](../../../README.zh-CN.md). Every
asset can be regenerated from this repository; the commands below are the ones that produced the current
files.

## Screenshots

`screen-<name>-light.png` and `screen-<name>-dark.png`, 400 px wide, taken from the example app
([`Example/`](../../../Example)) on an iPhone 16 Pro simulator with iOS 18.3. All pages are bundled with the app
or served by its local HTTP server, so no network access is needed.

| File | Launch argument | Screen |
|---|---|---|
| `screen-catalog-*` | none | Home screen with the demo catalog |
| `screen-bridge-*` | `-DemoID bridge-basics` | A successful call and an `invalid_params` failure |
| `screen-access-*` | `-DemoID access-control` | A call refused with `not_authorized` |
| `screen-swiftui-*` | `-DemoID swiftui-container` | `HybridWebContainer` with page-defined toolbar buttons |

```bash
SIM=<simulator UDID>
xcodebuild build -project Example/HybridWebDemo.xcodeproj -scheme HybridWebDemo \
  -destination "id=$SIM" -derivedDataPath .build/readme-dd CODE_SIGNING_ALLOWED=NO
xcrun simctl install $SIM .build/readme-dd/Build/Products/Debug-iphonesimulator/HybridWebDemo.app

xcrun simctl status_bar $SIM override --time 9:41 --batteryState charged --batteryLevel 100 \
  --wifiBars 3 --cellularMode active --cellularBars 4 --operatorName ""
xcrun simctl ui $SIM appearance light          # or dark
xcrun simctl launch $SIM com.example.HybridWebDemo -DemoID bridge-basics
# tap through the demo until the screen above is shown, then:
xcrun simctl io $SIM screenshot raw.png
ffmpeg -y -i raw.png -vf scale=400:-2:flags=lanczos screen-bridge-light.png

xcrun simctl status_bar $SIM clear
```
