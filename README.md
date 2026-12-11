# Scorigami

Now available at the App Store [here](https://apps.apple.com/app/scorigami/%20id6443999951)!

Scorigami, a term originally coined by sportswriter Jon Bois, refers to the final score of an NFL game that has never occurred.
This iOS app lets you browse every score combination and see which are Scorigamis.

For those final scores that have occurred, you can see how many games ended in that score and when it last happened.
You can also see detailed information of every game score!

Thank you to pro-football-reference.com who provided all the historical data.

Scorigami is a work-in-progress app that was created in order to learn iOS app development with SwiftUI. Would love to get some feedback

## Live scoreboard

The iOS and Android apps read the same `scorigami-live.json` snapshot from `pomace.net`.
The updater needs Python 3.9+ and a BALLDONTLIE key with free NFL access.

### 1. Test from your Mac

In a Bash terminal on your Mac, run this block. Enter the key when prompted. It will
not be echoed, written to disk, or kept in your shell after the command finishes.

```bash
(
  set -e
  IFS= read -rsp 'BALLDONTLIE API key: ' BALLDONTLIE_API_KEY
  printf '\n'
  [ -n "$BALLDONTLIE_API_KEY" ]
  export BALLDONTLIE_API_KEY
  python3 /Users/paul/Xcode/Scorigami/tools/scorigami-update.py \
    --live-output /tmp/scorigami-live.json --dry-run
)
```

This prints JSON without creating the file. An empty `games` array is normal when no
games are active or recently finished.

### 2. Put the live updater on the server

Run these commands on your Mac using the `websites` SSH alias. The separate
filename keeps the existing historical updater and its job untouched.

```bash
ssh websites 'mkdir -p "$HOME/scorigami"'
scp /Users/paul/Xcode/Scorigami/tools/scorigami-update.py \
  websites:scorigami/scorigami-live-update.py
```

### 3. Configure and publish on the server

From your Mac, log in with `ssh websites`. The Mac dry run does not save a key, so
there is no local key file to restore. On the server, run this block if the key
file is missing or contains the wrong key. It replaces `~/scorigami/balldontlie.key`
with the key you enter. If the server file already has the verified key, skip
this block and go straight to the server dry run. Don't put the key in either app
or in source control.

```bash
(
  set -e
  umask 077
  mkdir -p "$HOME/scorigami"
  IFS= read -rsp 'BALLDONTLIE API key: ' key
  printf '\n'
  [ -n "$key" ]
  touch "$HOME/scorigami/balldontlie.key"
  chmod 600 "$HOME/scorigami/balldontlie.key"
  printf '%s\n' "$key" > "$HOME/scorigami/balldontlie.key"
)
```

The live updater writes to its own directory. The site serves the snapshot through
the `scorigami-live.json` link in the document root. If recreating the setup on a new
host, create the writable directory and link once before publishing:

```bash
sudo install -d -o paul -g www-data -m 0755 /var/www/html/pomace/scorigami-live
sudo ln -sT scorigami-live/scorigami-live.json /var/www/html/pomace/scorigami-live.json
```

Still on the server, run a dry run first. If it succeeds, publish the first snapshot:

```bash
python3 "$HOME/scorigami/scorigami-live-update.py" --live-output /var/www/html/pomace/scorigami-live/scorigami-live.json --dry-run
python3 "$HOME/scorigami/scorigami-live-update.py" --live-output /var/www/html/pomace/scorigami-live/scorigami-live.json
```

Verify the JSON at [pomace.net/scorigami-live.json](https://pomace.net/scorigami-live.json).
For a feed-only setup, use this one-minute job in `paul`'s server crontab. Do not
enable two live jobs. The production push-enabled entry is below.

```cron
* * * * * /usr/bin/python3 "$HOME/scorigami/scorigami-live-update.py" --live-output /var/www/html/pomace/scorigami-live/scorigami-live.json >> "$HOME/scorigami/live-update.log" 2>&1
```

If the host uses a different document root or Python path, adjust those paths in the
server commands. The live job makes one provider request per run, never writes
`scores.html` or its applied-game state, and leaves the last snapshot in place if the
provider request fails.

## Push notification setup

Scorigami's Firebase project is `scorigami-1b775`. The Firebase project ID is
independent from the app identifiers. Use the existing published IDs:

| App registration | ID | Local configuration |
| --- | --- | --- |
| iOS | `com.pomace.Scorigami` | `Scorigami/GoogleService-Info.plist` in the iOS repo |
| Android release | `com.scorigami.app` | `app/src/release/google-services.json` in the Android repo |

The local app configuration files come from Firebase **Project settings > General >
Your apps** and are ignored by git. The Android `.debug` variant can run without
Firebase; to test push there, register `com.scorigami.app.debug` and use its config
in `app/src/debug/google-services.json`.

Enable **Push Notifications** on the existing Apple App ID. Upload an APNs
authentication key authorized for that app in Firebase **Project settings > Cloud
Messaging > Apple app configuration**. Use a development key for device testing
from Xcode and a production key for TestFlight or App Store distribution, or a key
authorized for both environments. Keep the Apple `.p8` key and any server credential
out of source control and never paste them into chat.

In both apps, the **Push alerts** switch under **LIVE** asks for system notification
permission only on opt-in. Live markers are shown from kickoff. Push and in-app
alerts only consider the current score in the fourth quarter or overtime; earlier
scores are not replayed. In-app banners can appear once per qualifying score in a
game. Push alerts are limited to one per game and are presented when the app is in
the background. Tapping either alert centers and zooms in on the target score.
The live JSON publishes `isLateGame` for both apps and the push sender. If the
feed's game status cannot be classified, the markers still appear without alerts.

The live updater's `--push-project` flag sends to the public
`scorigami-watch-v1` topic at most once per game. It requires the Firebase Admin
SDK and Application Default Credentials for a service account authorized to send
FCM messages in the Scorigami project. `websites` runs this entry once a minute:

```cron
* * * * * GOOGLE_APPLICATION_CREDENTIALS="$HOME/scorigami/firebase-fcm.json" "$HOME/scorigami/push-venv/bin/python" "$HOME/scorigami/scorigami-live-push.py" --live-output /var/www/html/pomace/scorigami-live/scorigami-live.json --push-project scorigami-1b775 >> "$HOME/scorigami/live-update.log" 2>&1
```

To stop sending push while keeping the feed running, remove `--push-project
scorigami-1b775` from that entry. The JSON feed does not require Firebase.

### Test in-app alerts

Run a Debug build. In **LIVE**, turn on **In-app alerts**, start **Simulate eight
games**, then tap **Done**. The heatmap shows the markers in Q3 and the gold
simulation alert can first appear when the same scores reach Q4. Tap it to zoom
in on the target. The replay does not send push notifications.
