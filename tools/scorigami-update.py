#!/usr/bin/env python3
"""
scorigami-update.py -- keep /var/www/html/pomace/scores.html current without
scraping pro-football-reference.

The served scores.html is the source of truth: we parse it, apply the finished
games from ESPN's public scoreboard API, and write it back in the same markup
the Scorigami SwiftUI app already parses.

First run:   ./scorigami-update.py --seed      (records what's already counted)
Every run:   ./scorigami-update.py             (applies new finals)
Safe check:  ./scorigami-update.py --dry-run
Live feed:   ./scorigami-update.py --live-output /var/www/html/pomace/scorigami-live.json
             Reads BALLDONTLIE_API_KEY or ~/scorigami/balldontlie.key.
             Run once a minute to publish the app's separate live snapshot.
Live check:  ./scorigami-update.py --live-output /tmp/scorigami-live.json --dry-run

Python 3.9+, standard library only.
"""

import argparse
import datetime as dt
import json
import os
import re
import shutil
import sqlite3
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from contextlib import closing
from typing import NamedTuple
from zoneinfo import ZoneInfo

SCORES_HTML = "/var/www/html/pomace/scores.html"
STATE_DIR = os.path.expanduser("~/scorigami")
STATE_FILE = os.path.join(STATE_DIR, "applied.json")
BACKUP_DIR = os.path.join(STATE_DIR, "backups")
KEEP_BACKUPS = 10
PUSH_TOPIC = "scorigami-watch-v1"
PUSH_STATE_FILE = os.path.join(STATE_DIR, "push-alerts.sqlite3")
SCORING_PLAYS = ((2, "a safety"), (3, "a field goal"), (6, "a touchdown with no conversion"),
                 (7, "a touchdown and extra point"), (8, "a touchdown and two-point conversion"))

ESPN = ("https://site.api.espn.com/apis/site/v2/sports/football/nfl/scoreboard"
        "?dates={season}&seasontype={stype}&week={week}")
ESPN_NOW = "https://site.api.espn.com/apis/site/v2/sports/football/nfl/scoreboard"
BALLDONTLIE_GAMES = "https://api.balldontlie.io/nfl/v1/games"
BALLDONTLIE_KEY_FILE = os.path.join(STATE_DIR, "balldontlie.key")
EASTERN = ZoneInfo("America/New_York")
LATE_GAME_STATUS = re.compile(
    r"\b(?:q\s*4|(?:quarter|qtr)\s*4|4\s*q(?:tr)?|"
    r"4th(?:\s+(?:quarter|qtr)|(?=\s*(?:\d{1,2}:|[-,)]|$)))|"
    r"(?:[1-9]\d*\s*)?ot(?:\s*\d+)?|overtime)\b", re.IGNORECASE,
)
PERIOD_NOT_ACTIVE = re.compile(r"\b(?:end|ended|final|halftime|delayed|suspended)\b", re.IGNORECASE)

# ESPN abbreviation -> Pro-Football-Reference boxscore code (used in the href
# the app shows; PFR keys the URL on the HOME team).
PFR_CODE = {
    "ARI": "crd", "ATL": "atl", "BAL": "rav", "BUF": "buf", "CAR": "car",
    "CHI": "chi", "CIN": "cin", "CLE": "cle", "DAL": "dal", "DEN": "den",
    "DET": "det", "GB": "gnb", "HOU": "htx", "IND": "clt", "JAX": "jax",
    "KC": "kan", "LAC": "sdg", "LAR": "ram", "LV": "rai", "MIA": "mia",
    "MIN": "min", "NE": "nwe", "NO": "nor", "NYG": "nyg", "NYJ": "nyj",
    "PHI": "phi", "PIT": "pit", "SF": "sfo", "SEA": "sea", "TB": "tam",
    "TEN": "oti", "WSH": "was",
}

ROW_RE = re.compile(r"<tr[ >].*?</tr>", re.S)
CELL_RE = {
    "pts_win":  re.compile(r'data-stat="pts_win"[^>]*>\s*(\d+)\s*<'),
    "pts_lose": re.compile(r'data-stat="pts_lose"[^>]*>\s*(\d+)\s*<'),
    "counter":  re.compile(r'data-stat="counter"[^>]*>\s*(\d+)\s*<'),
}
LAST_RE = re.compile(
    r'data-stat="last_game"[^>]*?csk="([0-9-]+)"[^>]*>\s*<a href="([^"]+)">(.*?)</a>', re.S)


# ---------------------------------------------------------------- read

def load_html(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def parse_scores(html):
    """-> {(win, lose): {"count": int, "date": "YYYY-MM-DD",
                         "href": str, "text": str}}"""
    body = html
    m = re.search(r"<tbody\b.*?(?:</tbody>|</table>)", html, re.S)
    if m:
        body = m.group(0)
    table = {}
    for row in ROW_RE.findall(body):
        try:
            w = int(CELL_RE["pts_win"].search(row).group(1))
            l = int(CELL_RE["pts_lose"].search(row).group(1))
            c = int(CELL_RE["counter"].search(row).group(1))
        except AttributeError:
            continue
        lg = LAST_RE.search(row)
        table[(w, l)] = {
            "count": c,
            "date": lg.group(1) if lg else "",
            "href": lg.group(2) if lg else "",
            "text": lg.group(3).strip() if lg else "",
        }
    return table


# ---------------------------------------------------------------- fetch

def fetch(url, *, api_key=None):
    req = urllib.request.Request(url, headers={
        "User-Agent": "scorigami-update/1.0 (+https://pomace.net)",
        "Accept": "application/json",
    })
    if api_key:
        req.add_unredirected_header("Authorization", api_key)
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def current_week():
    d = fetch(ESPN_NOW)
    season = d.get("season", {})
    return (int(season.get("year")), int(season.get("type", 2)),
            int(d.get("week", {}).get("number", 1)))


def load_live_api_key():
    key = os.environ.get("BALLDONTLIE_API_KEY", "").strip()
    if not key:
        try:
            with open(BALLDONTLIE_KEY_FILE, encoding="utf-8") as fh:
                key = fh.read().strip()
        except FileNotFoundError:
            pass
    if not key:
        raise ValueError(f"Set BALLDONTLIE_API_KEY or place the key in {BALLDONTLIE_KEY_FILE}.")
    if not re.fullmatch(r"[!-~]+", key):
        raise ValueError("The BALLDONTLIE API key must be a single value without spaces.")
    return key


def fetch_live_games(now, api_key):
    day = now.astimezone(dt.timezone.utc).date()
    query = urllib.parse.urlencode([
        ("dates[]", (day - dt.timedelta(days=1)).isoformat()),
        ("dates[]", day.isoformat()),
        ("per_page", 100),
    ])
    payload = fetch(f"{BALLDONTLIE_GAMES}?{query}", api_key=api_key)
    if not isinstance(payload, dict) or not isinstance(payload.get("data"), list):
        raise ValueError("Unexpected BALLDONTLIE games response.")
    return payload["data"]


def normalize_live_games(records, now):
    games = []
    for record in records:
        if not isinstance(record, dict) or record.get("status_state") not in ("in_progress", "final"):
            continue
        final = record["status_state"] == "final"
        try:
            if final:
                kickoff = dt.datetime.fromisoformat(record["date"].replace("Z", "+00:00"))
                if kickoff < now - dt.timedelta(hours=16):
                    continue
            game_id = record["id"]
            away, home = record["visitor_team"]["name"], record["home_team"]["name"]
            away_score, home_score = record["visitor_team_score"], record["home_team_score"]
        except (AttributeError, KeyError, TypeError, ValueError):
            continue
        if type(game_id) is not int or not all(isinstance(team, str) and team.strip() for team in (away, home)):
            continue
        if not all(type(score) is int and 0 <= score <= 150 for score in (away_score, home_score)):
            continue
        status = record.get("status")
        detail = status.strip() if isinstance(status, str) else ""
        games.append({
            "id": str(game_id),
            "away": away,
            "home": home,
            "awayScore": away_score,
            "homeScore": home_score,
            "status": "Final" if final else (detail or "In progress"),
            "final": final,
            "isLateGame": not final and late_game_status(detail),
        })
    games.sort(key=lambda game: game["final"])
    return games


def late_game_status(status):
    # NFL game records expose a display status, not a structured current period.
    return LATE_GAME_STATUS.search(status) is not None and PERIOD_NOT_ACTIVE.search(status) is None


def live_snapshot():
    key = load_live_api_key()
    records = fetch_live_games(dt.datetime.now(dt.timezone.utc), key)
    now = dt.datetime.now(dt.timezone.utc)
    return {"updatedAt": now.timestamp(), "games": normalize_live_games(records, now)}


class PushAlert(NamedTuple):
    game_id: str
    target: tuple[int, int]
    body: str


def can_send_watch_alert(game):
    return not game["final"] and game.get("isLateGame") is True


def push_candidates(games, historical_scores):
    def scores(away, home):
        return max(away, home), min(away, home)

    seen = {score for score, entry in historical_scores.items() if entry["count"] > 0}
    seen.update(scores(game["awayScore"], game["homeScore"]) for game in games if game["final"])
    for game in games:
        if not can_send_watch_alert(game):
            continue
        away, home = game["awayScore"], game["homeScore"]
        targets = []
        for points, play in SCORING_PLAYS:
            for team, (high, low) in ((game["away"], scores(away + points, home)),
                                      (game["home"], scores(away, home + points))):
                if (high, low) not in seen:
                    targets.append((points, high, low, team, play))
        if targets:
            _, high, low, team, play = min(targets)
            body = f'{game["away"]} {away} at {game["home"]} {home}. {team}: {play} away from {high}-{low}.'
            yield PushAlert(game["id"], (high, low), body)


def send_new_push_alerts(alerts, state_file, send):
    """Claim each game before sending so overlapping runs or ambiguous failures can't resend it."""
    with closing(sqlite3.connect(state_file)) as db:
        db.execute("CREATE TABLE IF NOT EXISTS push_claims (game_id TEXT PRIMARY KEY)")
        for alert in alerts:
            with db:
                claim = db.execute("INSERT OR IGNORE INTO push_claims (game_id) VALUES (?)", (alert.game_id,))
            if claim.rowcount:
                send(alert)


def build_push_message(messaging, title, body, game_id=None, target=None):
    collapse_id = f"scorigami-{game_id}" if game_id is not None else None
    apns_headers = {"apns-expiration": str(int(dt.datetime.now(dt.timezone.utc).timestamp()) + 120)}
    if collapse_id:
        apns_headers["apns-collapse-id"] = collapse_id
    return messaging.Message(
        topic=PUSH_TOPIC,
        data={"target_high": str(target[0]), "target_low": str(target[1])} if target is not None else None,
        notification=messaging.Notification(title=title, body=body),
        android=messaging.AndroidConfig(
            ttl=dt.timedelta(minutes=2),
            notification=messaging.AndroidNotification(
                channel_id="scorigami_watch", tag=collapse_id, default_sound=True,
            ),
        ),
        apns=messaging.APNSConfig(
            headers=apns_headers, payload=messaging.APNSPayload(aps=messaging.Aps(sound="default")),
        ),
    )


def publish_push_alerts(games, scores_file, project_id):
    if not any(can_send_watch_alert(game) for game in games):
        return
    historical = parse_scores(load_html(scores_file))
    if not any(entry["count"] > 0 for entry in historical.values()):
        raise ValueError("No historical scores available for push matching.")
    alerts = list(push_candidates(games, historical))
    if not alerts:
        return

    import firebase_admin
    from firebase_admin import messaging

    app = firebase_admin.initialize_app(options={"projectId": project_id, "httpTimeout": 15})

    def send(alert):
        messaging.send(build_push_message(messaging, "Scorigami watch", alert.body, alert.game_id, alert.target), app=app)

    send_new_push_alerts(alerts, PUSH_STATE_FILE, send)


def finished_games(season, stype, week):
    """-> list of dicts for games that are actually final."""
    out = []
    for ev in fetch(ESPN.format(season=season, stype=stype, week=week)).get("events", []):
        status = ev.get("status", {}).get("type", {})
        if not status.get("completed") or status.get("state") != "post":
            continue
        comp = ev["competitions"][0]
        sides = {}
        for c in comp["competitors"]:
            sides[c["homeAway"]] = {
                "abbr": c["team"]["abbreviation"],
                "name": c["team"]["displayName"],
                "score": int(c["score"]),
            }
        if "home" not in sides or "away" not in sides:
            continue
        kick = dt.datetime.fromisoformat(ev["date"].replace("Z", "+00:00"))
        out.append({
            "id": str(ev["id"]),
            "date": kick.astimezone(EASTERN).date(),
            "home": sides["home"],
            "away": sides["away"],
        })
    return out


# ---------------------------------------------------------------- apply

def describe(game):
    """PFR renders the winner first: 'Winner vs. Loser, Month D, YYYY'.
    A tie keeps away-then-home order, which is what PFR does too."""
    h, a = game["home"], game["away"]
    first, second = (a, h) if a["score"] >= h["score"] else (h, a)
    when = game["date"].strftime("%B %-d, %Y")
    return f'{first["name"]} vs. {second["name"]}, {when}'


def boxscore_href(game):
    code = PFR_CODE.get(game["home"]["abbr"], game["home"]["abbr"].lower())
    return f'/boxscores/{game["date"].strftime("%Y%m%d")}0{code}.htm'


def apply_game(table, game):
    """-> ('new'|'bump', (w, l))"""
    w = max(game["home"]["score"], game["away"]["score"])
    l = min(game["home"]["score"], game["away"]["score"])
    key = (w, l)
    entry = table.get(key)
    iso = game["date"].isoformat()
    kind = "bump"
    if entry is None:
        entry = {"count": 0, "date": "", "href": "", "text": ""}
        table[key] = entry
        kind = "new"
    entry["count"] += 1
    if iso >= entry["date"]:                      # keep the most recent
        entry["date"] = iso
        entry["href"] = boxscore_href(game)
        entry["text"] = describe(game)
    return kind, key


# ---------------------------------------------------------------- write

def render(table):
    rows = sorted(table.items(), key=lambda kv: (-kv[1]["count"], -kv[0][0], -kv[0][1]))
    total = sum(v["count"] for v in table.values())
    out = []
    out.append("<!DOCTYPE html>")
    out.append('<html lang="en">')
    out.append("<head>")
    out.append('<meta charset="utf-8">')
    out.append("<title>All Game Scores in Pro Football History</title>")
    out.append(f"<!-- generated {dt.datetime.now().isoformat(timespec='seconds')} "
               "by scorigami-update.py -->")
    out.append("</head>")
    out.append("<body>")
    out.append('<table class="sortable stats_table" id="games">')
    out.append(f"<caption>{total:,} Games Table</caption>")
    out.append("<thead>")
    out.append("<tr>")
    for label, stat in (("Rk", "ranker"), ("Score", "game_score"), ("PtsW", "pts_win"),
                        ("PtsL", "pts_lose"), ("PtTot", "points_total"),
                        ("PD", "points_diff"), ("Count", "counter"),
                        (" ", "all_games"), ("Last Game", "last_game")):
        out.append(f'<th scope="col" data-stat="{stat}">{label}</th>')
    out.append("</tr>")
    out.append("</thead>")
    out.append("<tbody>")
    for rank, ((w, l), v) in enumerate(rows, start=1):
        out.append("<tr >")
        out.append(f'<th scope="row" class="right " data-stat="ranker" >{rank}</th>')
        out.append(f'<td class="right " data-stat="game_score" >{w}-{l}</td>')
        out.append(f'<td class="right " data-stat="pts_win" >{w}</td>')
        out.append(f'<td class="right " data-stat="pts_lose" >{l}</td>')
        out.append(f'<td class="right " data-stat="points_total" >{w + l}</td>')
        out.append(f'<td class="right " data-stat="points_diff" >{w - l}</td>')
        out.append(f'<td class="right " data-stat="counter" >{v["count"]}</td>')
        out.append('<td class="center " data-stat="all_games" >'
                   f'<a href="/boxscores/game_scores_find.cgi?pts_win={w}&amp;'
                   f'pts_lose={l}">all games</a></td>')
        out.append(f'<td class="right " data-stat="last_game" csk="{v["date"]}" >'
                   f'<a href="{v["href"]}">{v["text"]}</a></td>')
        out.append("</tr>")
    out.append("</tbody>")
    out.append("</table>")
    out.append("</body>")
    out.append("</html>")
    return "\n".join(out) + "\n"


def write_atomic(path, text):
    d = os.path.dirname(path) or "."
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".scores-", suffix=".html")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(text)
        os.chmod(tmp, 0o644)
        os.replace(tmp, path)          # same filesystem -> atomic, keeps serving
    except Exception:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


def backup(path):
    os.makedirs(BACKUP_DIR, exist_ok=True)
    stamp = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    shutil.copy2(path, os.path.join(BACKUP_DIR, f"scores-{stamp}.html"))
    old = sorted(os.listdir(BACKUP_DIR))[:-KEEP_BACKUPS]
    for f in old:
        os.unlink(os.path.join(BACKUP_DIR, f))


def load_state():
    try:
        with open(STATE_FILE, encoding="utf-8") as fh:
            return set(json.load(fh).get("applied", []))
    except FileNotFoundError:
        return None


def save_state(ids):
    os.makedirs(STATE_DIR, exist_ok=True)
    with open(STATE_FILE, "w", encoding="utf-8") as fh:
        json.dump({"updated": dt.datetime.now().isoformat(timespec="seconds"),
                   "applied": sorted(ids)}, fh, indent=1)


# ---------------------------------------------------------------- main

def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--file", default=SCORES_HTML)
    ap.add_argument("--live-output", metavar="PATH",
                    help="write live JSON only; never modify historical scores or state")
    ap.add_argument("--push-project", metavar="PROJECT_ID",
                    help="optionally send push alerts through this Firebase project after publishing live JSON")
    ap.add_argument("--season", type=int)
    ap.add_argument("--seasontype", type=int, choices=(1, 2, 3))
    ap.add_argument("--week", type=int)
    ap.add_argument("--weeks-back", type=int, default=1,
                    help="also re-check this many prior weeks for late finals")
    ap.add_argument("--seed", action="store_true",
                    help="record current finals as already counted; changes no counts")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()
    if args.push_project and not args.live_output:
        ap.error("--push-project requires --live-output")

    if args.live_output:
        try:
            live = live_snapshot()
            snapshot = json.dumps(live, separators=(",", ":")) + "\n"
        except urllib.error.HTTPError as e:
            sys.exit(f"Live update failed: BALLDONTLIE returned HTTP {e.code}.")
        except (OSError, ValueError) as e:
            sys.exit(f"Live update failed: {e}")
        if args.dry_run:
            print(snapshot, end="")
        else:
            write_atomic(args.live_output, snapshot)
            if args.push_project:
                try:
                    publish_push_alerts(live["games"], args.file, args.push_project)
                except Exception as e:
                    sys.exit(f"Live JSON published, but push failed ({type(e).__name__}). Check the Firebase setup.")
        return

    if args.season and args.week:
        season, stype, week = args.season, args.seasontype or 2, args.week
    else:
        season, stype, week = current_week()

    weeks = [w for w in range(week - args.weeks_back, week + 1) if w >= 1]
    games = []
    for w in weeks:
        try:
            games.extend(finished_games(season, stype, w))
        except Exception as e:
            print(f"warn: week {w} fetch failed: {e}", file=sys.stderr)
    games.sort(key=lambda g: g["date"])
    print(f"{season} seasontype {stype} weeks {weeks}: {len(games)} completed game(s)")

    applied = load_state()
    if applied is None:
        if not args.seed:
            sys.exit(f"no state file at {STATE_FILE}.\n"
                     "Run once with --seed first so already-counted games aren't "
                     "double counted.")
        applied = set()

    if args.seed:
        save_state(applied | {g["id"] for g in games})
        print(f"seeded {len(games)} game id(s); scores.html untouched")
        return

    fresh = [g for g in games if g["id"] not in applied]
    if not fresh:
        print("nothing new")
        return

    table = parse_scores(load_html(args.file))
    print(f"loaded {len(table)} distinct scores, {sum(v['count'] for v in table.values()):,} games")

    gami = []
    for g in fresh:
        kind, key = apply_game(table, g)
        tag = "SCORIGAMI" if kind == "new" else "         "
        print(f"  {tag}  {key[0]}-{key[1]}  {describe(g)}")
        if kind == "new":
            gami.append(key)

    if args.dry_run:
        print(f"dry run: {len(fresh)} game(s) not written")
        return

    backup(args.file)
    write_atomic(args.file, render(table))
    save_state(applied | {g["id"] for g in fresh})
    print(f"wrote {args.file}: {len(table)} distinct scores, "
          f"{sum(v['count'] for v in table.values()):,} games, "
          f"{len(gami)} new scorigami")


if __name__ == "__main__":
    main()
