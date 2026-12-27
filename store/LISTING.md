# Ryvo Google Play Store Listing Kit

All copy and asset specs below match the paired-only Ryvo Android app (`com.iamaritrasaha.ryvo`, `1.1.0+11`).

## Store Listing Copy

### App Name (21 / 30 chars)
`Ryvo: Room Controller`

### Short Description (74 / 80 chars)
`Control your Ryvo room switches, LEDs, timers and routines on local Wi-Fi.`

### Full Description (approx. 1,650 / 4,000 chars)
Ryvo turns your Android phone into a fast, private wall plate for your Ryvo Room Controller.

Set up a new board in minutes with Wi-Fi only (no Bluetooth, no PC, and no cloud account):
- Open the app, tap Add device, and scan the QR card included with your board.
- Join the board hotspot automatically (or enter the details manually as a fallback).
- Choose your 2.4 GHz home Wi-Fi network and give your room and switches custom names.

Everyday control over your encrypted local connection:
- Switch all 8 channels with live state sync over local Wi-Fi.
- Keep "All On" protected by an explicit confirmation step.
- Turn on Auto Mode for motion-triggered lighting and temperature-based fan control, using real readings from connected sensors.
- Create countdown timers and multi-step routines saved directly on the board, so schedules keep running even when your phone is closed.
- Customize Relay LED synchronization, brightness, per-relay mapping, and separate ON/OFF colors for the 8-LED WS2812 strip.
- Talk or type to June, Ryvo's specialized home-control assistant, in English, Hindi, or Bengali.

Built for privacy and reliability:
- End-to-end encrypted local control (P-256 ECDH pairing, mutual session auth, AES-256-GCM encryption, and replay protection).
- Pair up to 4 phones per board and revoke access anytime from Settings.
- One-tap firmware updates verified with RSA-3072 signatures and automatic bootloader rollback if an update fails.
- Hold the board's BOOT button for 10 seconds to clear Wi-Fi and paired phones while keeping your setup card valid.
- Relays stay safely OFF on boot, setup, reset, and firmware updates.

Requires a compatible Ryvo Room Controller board (ESP32 rev 3.0+) and a 2.4 GHz Wi-Fi network.

### What's New (Release Notes for 1.1.0, 294 / 500 chars)
- Full Wi-Fi QR onboarding for paired Ryvo boards (no Bluetooth or web login needed).
- Live encrypted control for all 8 switches, Auto Mode, timers, routines, and Relay LEDs.
- June home-control support for Relay LEDs, room state, English, Hindi, and Bengali.
- Signed one-tap firmware updates with automatic rollback protection.

## Recommended Metadata
- **App type / Category**: App / House & Home (or Tools)
- **Tags**: Smart home, Home automation, Wi-Fi switch, Lighting control, IoT
- **Pricing**: Free
- **Content rating**: Everyone / PEGI 3 (no ads, no user-generated public content)
- **Contact**: Add your public support email, website, and privacy policy URL in Play Console before submitting.

## Data Safety Form Guidance (Accurate to Current Code)
- **Cloud account**: None required. Pairing keys, Wi-Fi credentials, names, timers, routines, and LED settings stay between your phone and your board on local Wi-Fi.
- **Camera permission**: Requested only when scanning a board QR setup card. Images are processed on-device by ML Kit barcode scanning and are not uploaded.
- **Wi-Fi / network permissions**: Used to join the board's temporary 2.4 GHz setup hotspot during onboarding and communicate with your paired board over your LAN.
- **Optional voice/AI features**: If a user configures their own Gemini API key in June Voice settings, text/speech requests are sent directly to Google's Gemini API under their key (disclosed in the in-app Voice settings card).
- **Firmware update checks**: The board checks `https://github.com/iamaritrasaha/ryvo/releases/latest/download/manifest.json` over verified HTTPS. No personal data is included.

## Visual Asset Checklist

| Asset | Path | Spec | Status |
| --- | --- | --- | --- |
| App icon (Store) | `store/ryvo-icon-512.png` | `512 x 512` PNG (RGBA, yellow-gold palette) | Ready |
| Feature graphic | `store/feature-graphic.png` | `1024 x 500` PNG (RGB, no alpha) | Ready |
| Phone promo screenshot 1 | `store/playstore/01_control.png` | `1080 x 1920` PNG (RGB) | Ready |
| Phone promo screenshot 2 | `store/playstore/02_june.png` | `1080 x 1920` PNG (RGB) | Ready |
| Phone promo screenshot 3 | `store/playstore/03_routines.png` | `1080 x 1920` PNG (RGB) | Ready |
| Phone promo screenshot 4 | `store/playstore/04_settings.png` | `1080 x 1920` PNG (RGB) | Ready |
| Phone promo screenshot 5 | `store/playstore/05_security.png` | `1080 x 1920` PNG (RGB) | Ready |
| Raw phone screenshots | `store/screenshots/01..04.png` | `1080 x 1920` PNG (RGB) | Kept untouched |
| Android adaptive icons | `app/android/app/src/main/res/mipmap-*/ic_launcher*.png` | `mdpi` to `xxxhdpi` | Updated to yellow-gold |

Note: `store/screenshots/03_timers_routines.png` contains an older capture showing an emdash in the routine subtitle and `v1.1.0` Room Plate text; recapture on a live paired phone before final public Play Store submission if you want screenshots reflecting the latest Relay LED and paired-badge UI.
