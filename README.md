# iTunes Scrobbler
An alternative scrobbler for Music.app on macOS 26 (Tahoe) and later.

I switched this fork to [ListenBrainz](https://listenbrainz.org/) because Last.fm started requiring a paid Pro subscription to create new API keys. [Last.fm’s API announcement](https://support.last.fm/t/api-keys-will-require-pro-from-1st-december/121030)

## Features

 - Scrobbles from Music.app (iTunes on legacy builds)
 - Designed for macOS 26 with the Liquid Glass material system
 - Event-driven player monitoring – no background polling loop
 - Single Apple Event per state change (≈3× fewer AppleEvents than before)
 - CPU efficient and lightweight on memory
 - Has a database to store every scrobble before sending to ListenBrainz
 - Modern `SMAppService` "Open at Login" integration
 - Can see and manipulate the scrobbles in cache
 - You can disable sending the scrobbles and store them all in the cache
 - Supports now playing, including clearing it when Music pauses or stops
 - Stores your ListenBrainz token in macOS Keychain
 - It's open source :)

## Connect ListenBrainz
Choose **Connect ListenBrainz** from the menu bar. Open [ListenBrainz settings](https://listenbrainz.org/settings/), copy your user token, and paste it into the app. Listens submitted to ListenBrainz are public.

If you have plays queued from an older version, **Send Queued Listens** lets you choose whether to include them. Plays collected after the upgrade can sync automatically.

## Found an error or a crash?
Look for the logs at `/Users/<YOUR_USER>/Library/Logs/iTunesScrobbler/`, grab the latest file (the pattern of them are always `iTunes Scrobbler.yyyy.MM.dd.log`). Then fill an issue [here][3].

## Build and verify
Run `brisk build --project "iTunes Scrobbler.xcodeproj" --scheme "iTunes Scrobbler"` on a Mac with Xcode and the macOS 27 SDK. The app runs on macOS 26 and later. Run `make check` for local checks and tests.

  [3]: https://github.com/plyght/iTunes-Scrobbler/issues/new
