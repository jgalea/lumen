# Lumen: privacy

## App Privacy answers in App Store Connect

Data collection: "No, we do not collect data from this app."

That gives the "Data Not Collected" label. The answer holds because:

- Lumen has no networking code, no analytics, no crash reporting SDK, no ads and no accounts. It has no third-party dependencies.
- Video and audio from the capture card are shown and played on the iPad only.
- Screenshots and recordings are written to the user's photo library with add-only access. Lumen can't read the library.
- Settings and saved looks are kept in the app's local preferences on the iPad.
- Purchases go through StoreKit. Apple handles the transaction, and Lumen only reads whether Lumen Pro is owned.

The app bundle includes `PrivacyInfo.xcprivacy`, which declares no tracking, no collected data, and the one required-reason API it uses (UserDefaults, reason CA92.1).

Privacy policy URL: host the policy below, for example at `https://github.com/jgalea/lumen/blob/main/AppStore/privacy.md`, and paste that URL into App Store Connect.

## Privacy policy

Lumen doesn't collect, store or share any personal data.

Lumen shows the video and plays the audio from a capture card connected to your iPad. That video and audio stay on your iPad and are never sent anywhere.

Lumen asks for these permissions:

- Camera: iPadOS presents capture cards as cameras, so this lets Lumen show the card's video.
- Microphone: lets Lumen play the card's audio and include it in recordings.
- Photos (add only): lets Lumen save your screenshots and recordings to your photo library. Lumen can't see anything already in your library.

Your settings and saved looks are kept on your iPad.

The Lumen Pro purchase is handled by Apple through the App Store. Lumen receives no payment or personal details, only whether Lumen Pro is unlocked.

Lumen contains no analytics, advertising or tracking, and makes no network connections of its own.

Questions: open an issue at https://github.com/jgalea/lumen/issues.
