# SonyMode

A macOS menu bar app for Sony WF-1000XM5 earbuds. Click the current mode to switch between **ANC** (noise cancelling), **AMB** (ambient sound) and **OFF** (both disabled).

The label follows changes made on the earbuds. It disappears when the earbuds disconnect or the mode is unknown. The app preserves the ambient level and voice focus reported by the earbuds.

Tested on Apple Silicon with macOS 15.7.5 and WF-1000XM5 firmware 6.1.0. Other models are not supported. The paired device must be named `WF-1000XM5`.

## Build and run

Install Apple's Command Line Tools if needed (`xcode-select --install`). Run these commands from the repository root.

```sh
app=build/SonyMode.app
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
swiftc SonyMode.swift -o "$app/Contents/MacOS/SonyMode"
codesign --force --sign - "$app"
open "$app"
```

Connect your earbuds in macOS Bluetooth settings and allow Bluetooth access if prompted. SonyMode has no Dock icon. To quit, click the mode and choose **quit**.

For automatic startup, move the built app to Applications and add it to Login Items in System Settings.

## How it works

SonyMode uses AppKit and IOBluetooth to communicate locally over Sony's MDR v2 RFCOMM service. It listens for notifications and rechecks the mode every 15 seconds. It only opens a channel to already connected earbuds.

Unofficial project, unaffiliated with Sony. Protocol reference and credit to [xm-connect](https://github.com/manurrdd/xm-connect/tree/ce37918b1edddf577e36faaa5c104a78592741b4), including its [WF-1000XM5 notes](https://github.com/manurrdd/xm-connect/blob/ce37918b1edddf577e36faaa5c104a78592741b4/docs/devices/WF-1000XM5.md). See [third-party notice](THIRD_PARTY_NOTICES.md).

## License

SonyMode is released under the [MIT License](LICENSE).
