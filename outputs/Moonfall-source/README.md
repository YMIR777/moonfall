# Moonfall

Moonfall is a small native macOS sleep timer for NetEase Cloud Music. A timer runs in a per-user `launchd` job, so closing the window does not stop it. While it runs, a system power-management assertion prevents idle system sleep and allows the display to sleep. When the deadline arrives, Moonfall gracefully asks NetEase Cloud Music to quit and releases the assertion.

## Use

Open `Moonfall.app`, choose a duration, and select **开始睡眠计时**. NetEase Cloud Music must already be open. The active screen shows the remaining time and the confirmed sleep-prevention state. **取消计时** stops the background job and restores normal idle sleep behavior. Reopening Moonfall shows the current timer or its last result. An active timer also resumes at the next login after a restart, then finishes at the original deadline.

Keep the Mac connected to power and leave its lid open for the timer to finish. A macOS sleep assertion prevents automatic idle sleep. It cannot override closing the lid, manual sleep, shutdown, or power loss. Keep the app bundle in a stable location while a timer is active.

## Package

The bundled `Open-Moonfall.command` opens the adjacent application bundle. The app uses only Apple frameworks and needs no third-party installation. `Build-Moonfall.command` rebuilds the signed app from the included sources.

## Build and checks

The system Swift compiler builds the app and its background worker:

```sh
./Build-Moonfall.command
```

`TimerEngineChecks.swift` exercises timer completion, launchd persistence, the active no-idle-sleep assertion, and cancellation against an isolated test state directory.
