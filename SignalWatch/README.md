# Signal Watch

This directory contains the embedded watchOS app sources and config for Signal.

Current structure:

- The watch target lives in `Signal.xcodeproj` as `SignalWatch`.
- The watch app is embedded into the main `Signal` iPhone app via `Embed Watch Content`.
- The source files stay under `SignalWatch/SignalWatchApp` to keep the new code isolated.
- The iPhone integration remains narrow: a small Watch Connectivity bridge reports Signal registration state.

To build the full paired flow from the main project:

```sh
DEVELOPER_DIR=$HOME/Applications/Xcode-26.3.0.app/Contents/Developer \
xcodebuild -workspace Signal.xcworkspace -scheme Signal \
  -configuration Debug \
  -destination 'id=<booted-iphone-simulator-udid>' build
```

For real-device install, override the bundle-id settings in `SignalWatch.xcconfig`
through the existing `SIGNAL_BUNDLEID_PREFIX` project setting if needed.
