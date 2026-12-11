# Lumen: privacy

## App Privacy answers in App Store Connect

Data collection: "No, we do not collect data from this app."

That gives the "Data Not Collected" label, for the iPad and Mac apps alike. The answer holds because:

- Lumen has no networking code, no analytics, no crash reporting SDK, no ads and no accounts. It has no third-party dependencies.
- Video and audio from the capture card are shown and played on the device only.
- On the iPad, screenshots and recordings are written to the user's photo library with add-only access. Lumen can't read the library.
- On the Mac, screenshots and recordings are saved as files in Pictures/Lumen and Movies/Lumen.
- Settings, saved looks and imported LUTs are kept in the app's local storage on the device.
- Purchases go through StoreKit. Apple handles the transaction, and Lumen only reads whether Lumen Pro is owned.

Both app bundles include `PrivacyInfo.xcprivacy`, which declares no tracking, no collected data, and the one required-reason API it uses (UserDefaults, reason CA92.1).

Privacy policy URL: host the policy below, for example at `https://github.com/jgalea/lumen/blob/main/AppStore/privacy.md`, and paste that URL into App Store Connect.

## Privacy policy

Lumen doesn't collect, store or share any personal data.

This policy covers Lumen for iPad and Lumen for Mac.

Lumen shows the video and plays the audio from a capture card connected to your iPad or Mac. That picture and sound stay on your device and are never sent anywhere.

Lumen asks for these permissions:

- Camera: iPadOS and macOS present capture cards as cameras, so this lets Lumen show the card's video.
- Microphone: lets Lumen play the card's audio and include it in recordings.
- Photos (add only, iPad): lets Lumen save your screenshots and recordings to your photo library. Lumen can't see anything already in your library.

On the Mac, Lumen saves your screenshots to Pictures/Lumen and your recordings to Movies/Lumen.

Your settings, saved looks and imported LUTs are kept on your device.

The Lumen Pro purchase is handled by Apple through the App Store. Lumen receives no payment or personal details, only whether Lumen Pro is unlocked.

Lumen contains no analytics, advertising or tracking, and makes no network connections of its own.

Questions: open an issue at https://github.com/jgalea/lumen/issues.
