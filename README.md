# Field Notes

A small Flutter app for recording shop visits when a field agent has poor or no signal. A visit is saved on the device before the app attempts to sync it.

## Run it

Install Flutter and start an Android emulator (or connect a phone), then run these commands from the project folder:

```sh
flutter pub get
flutter run
```

To run the retry test:

```sh
flutter test
```

To run in a browser instead, use `flutter run -d chrome`.

## Using the app

- Tap **Log a visit** to enter a shop name, outcome, and optional note.
- The visit is written to local device storage immediately and remains after app restarts.
- The Wi-Fi icon in the top bar toggles the local sync stub online/offline so you can exercise the offline flow.
- When online, pending visits are sent to an idempotent fake endpoint. Failed or pending visits remain on the device and can be retried.
- The home screen shows today's visits and a sync state for each one.

The endpoint is intentionally a local stub; it does not contact a real server. The online/offline toggle is for demonstrating the behavior, not a network connectivity detector.

## What I would do next

I would replace the stub with a real API and a durable outbox that uses server acknowledgements and retry backoff. I would also add integration coverage for persistence across a full app restart and test the interface at small phone sizes.
