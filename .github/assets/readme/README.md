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

## Hero animation

`hero-bridge.gif` (390 px wide, 12 fps, about 9 seconds, light appearance only), recorded from
`-DemoID standard-plugins` on the same simulator after scrolling to the *Interface* group:

1. *Show an alert*: the page calls `ui.alert` and the app presents a native alert;
2. *Got It*: the call resolves and the result appears in the page console;
3. *Set the title*: `navigation.setTitle` changes the native title;
4. *Add bar buttons*: `navigation.setButtons` adds native bar buttons.

`simctl` writes a frame only when the screen changes and drops the last moments when the recording stops,
so the final state is a screenshot held for 2.6 seconds at the end.

```bash
xcrun simctl io $SIM recordVideo --codec h264 --force raw.mp4   # stop with Ctrl-C
xcrun simctl io $SIM screenshot final.png                       # the screen after the last step
F="[0:v]fps=30,trim=start=1.6,setpts=PTS-STARTPTS,fps=12,scale=390:-2:flags=lanczos[a];\
[1:v]loop=loop=-1:size=1,trim=duration=2.6,fps=12,scale=390:-2:flags=lanczos,setpts=PTS-STARTPTS[b];\
[a][b]concat=n=2:v=1[v]"
ffmpeg -y -i raw.mp4 -i final.png -filter_complex "$F" -map "[v]" -c:v libx264 -crf 12 -pix_fmt yuv420p cut.mp4
ffmpeg -y -i cut.mp4 -vf palettegen=stats_mode=diff palette.png
ffmpeg -y -i cut.mp4 -i palette.png \
  -lavfi "[0:v][1:v]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" -loop 0 hero-bridge.gif
```

`trim=start=1.6` keeps one second of the page before the alert appears; adjust it to your recording.

## Diagrams

`architecture-modules-{light,dark}.svg` and `bridge-call-{light,dark}.svg` are drawn in the style of the Diagram Design
skill for Claude Code, with its default skin. The sources live in
[`source/`](source):

- `diagrams.py` writes the HTML source of each diagram, light and dark, from one description of its nodes and
  connectors. Edit it, run `python3 diagrams.py`, and open the HTML files in a browser to check them.
- `embed-fonts.py` exports the diagram of an HTML file as a standalone SVG. GitHub serves README images with a
  `Content-Security-Policy` that blocks fonts loaded from elsewhere, so the script embeds subsets of the glyphs each
  diagram uses as base64 WOFF2 instead of the skill's Google Fonts `@import`.

```bash
python3 -m venv /tmp/fonts-venv && /tmp/fonts-venv/bin/pip install fonttools brotli
cd .github/assets/readme/source && python3 diagrams.py
FONTS=(--font "Geist:400=Geist-400.woff" --font "Geist:600=Geist-600.woff" --font "Geist Mono:400=GeistMono-400.woff")
for name in architecture-modules bridge-call; do
  /tmp/fonts-venv/bin/python embed-fonts.py $name.html ../$name-light.svg "${FONTS[@]}"
  /tmp/fonts-venv/bin/python embed-fonts.py $name-dark.html ../$name-dark.svg "${FONTS[@]}"
done
```

The fonts are [Geist and Geist Mono](https://github.com/vercel/geist-font) by Vercel, licensed under the
[SIL Open Font License 1.1](https://openfontlicense.org), which allows embedding subsets in documents. The font
files are not part of this repository; download the regular (400) and semibold (600) weights, for example from
Google Fonts.
