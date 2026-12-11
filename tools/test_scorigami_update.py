import datetime as dt
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import patch
import urllib.error
import urllib.parse


spec = importlib.util.spec_from_file_location("updater", Path(__file__).with_name("scorigami-update.py"))
updater = importlib.util.module_from_spec(spec)
spec.loader.exec_module(updater)


def game(game_id, state, **changes):
    return {
        "id": game_id,
        "date": "2026-12-11T01:15:00Z",
        "visitor_team": {"name": "Bills"},
        "home_team": {"name": "Dolphins"},
        "visitor_team_score": 19,
        "home_team_score": 11,
        "status_state": state,
        "status": "Q4 05:13",
        **changes,
    }


class LiveScoreboardTests(unittest.TestCase):
    def setUp(self):
        self.now = dt.datetime(2026, 12, 11, 2, 30, tzinfo=dt.timezone.utc)

    def test_slate_request_covers_both_utc_dates_and_sends_key_in_header(self):
        records = [game(1, "in_progress")]
        with patch.object(updater.urllib.request, "urlopen", return_value=io.BytesIO(
            json.dumps({"data": records}).encode()
        )) as request:
            self.assertEqual(updater.fetch_live_games(self.now, "test-key"), records)
        request.assert_called_once()
        req = request.call_args.args[0]
        self.assertEqual(req.get_header("Authorization"), "test-key")
        self.assertNotIn("test-key", req.full_url)
        url = urllib.parse.urlsplit(req.full_url)
        self.assertEqual((url.scheme, url.netloc, url.path), ("https", "api.balldontlie.io", "/nfl/v1/games"))
        self.assertEqual(urllib.parse.parse_qs(url.query), {
            "dates[]": ["2026-12-10", "2026-12-11"], "per_page": ["100"],
        })

    def test_snapshot_uses_app_format_and_excludes_upcoming_and_old_finals(self):
        records = [
            game(2, "final"),
            game(1, "in_progress", date="2026-12-10T23:00:00Z"),
            game(3, "scheduled"),
            game(4, "final", date="2026-12-10T00:00:00Z"),
            game(5, "in_progress", home_team_score=None),
            game(6, "in_progress", status=None, home_team_score=0),
        ]
        self.assertEqual(updater.normalize_live_games(records, self.now), [
            {"id": "1", "away": "Bills", "home": "Dolphins", "awayScore": 19,
             "homeScore": 11, "status": "Q4 05:13", "final": False, "isLateGame": True},
            {"id": "6", "away": "Bills", "home": "Dolphins", "awayScore": 19,
             "homeScore": 0, "status": "In progress", "final": False, "isLateGame": False},
            {"id": "2", "away": "Bills", "home": "Dolphins", "awayScore": 19,
             "homeScore": 11, "status": "Final", "final": True, "isLateGame": False},
        ])

    def test_dry_run_does_not_replace_the_published_file(self):
        snapshot = {"updatedAt": self.now.timestamp(), "games": []}
        stdout = io.StringIO()
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "live.json"
            output.write_text("previous snapshot", encoding="utf-8")
            with patch.object(updater, "live_snapshot", return_value=snapshot), \
                 patch.object(updater.sys, "argv", ["updater", "--live-output", str(output), "--dry-run"]), \
                 patch.object(updater.sys, "stdout", stdout):
                updater.main()
            self.assertEqual(json.loads(stdout.getvalue()), snapshot)
            self.assertEqual(output.read_text(encoding="utf-8"), "previous snapshot")

    def test_rate_limit_does_not_replace_the_published_file(self):
        error = urllib.error.HTTPError(updater.BALLDONTLIE_GAMES, 429, "rate limited", {}, None)
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "live.json"
            output.write_text("previous snapshot", encoding="utf-8")
            with patch.object(updater, "live_snapshot", side_effect=error), \
                 patch.object(updater.sys, "argv", ["updater", "--live-output", str(output)]):
                with self.assertRaisesRegex(SystemExit, "HTTP 429"):
                    updater.main()
            self.assertEqual(output.read_text(encoding="utf-8"), "previous snapshot")

    def test_push_matching_skips_history_and_recent_finals(self):
        records = updater.normalize_live_games([game(1, "in_progress"), game(2, "final", visitor_team_score=21)], self.now)
        historical = {(19, 13): {"count": 1}, (19, 14): {"count": 1}}
        self.assertEqual(list(updater.push_candidates(records, historical)), [
            ("1", (22, 11), "Bills 19 at Dolphins 11. Bills: a field goal away from 22-11.")
        ])

    def test_live_markers_keep_early_and_unknown_statuses_without_push_alerts(self):
        for status in ("Q1 15:00", "Q2", "Halftime", "End of 3rd", "Q3 00:01", "In progress",
                       "End of 4th", "Final/OT", "4th & 1", "4:00", None):
            with self.subTest(status=status):
                snapshot = updater.normalize_live_games([game(1, "in_progress", status=status)], self.now)
                self.assertEqual(len(snapshot), 1)
                self.assertFalse(snapshot[0]["isLateGame"])
                self.assertEqual(list(updater.push_candidates(snapshot, {})), [])

    def test_push_checks_current_scores_at_start_of_fourth_and_in_overtime(self):
        with tempfile.TemporaryDirectory() as directory:
            database = Path(directory) / "push-alerts.sqlite3"
            sent = []
            for status in ("Q3", "4th Quarter", "Q4 05:13", "OT", "2OT"):
                snapshot = updater.normalize_live_games([
                    game(1, "in_progress", status=status),
                    game(2, "in_progress", status=status, visitor_team_score=19 if status == "Q3" else 22),
                ], self.now)
                updater.send_new_push_alerts(updater.push_candidates(snapshot, {}), database, sent.append)
                if status == "Q3":
                    self.assertEqual(sent, [])
            self.assertEqual([alert.game_id for alert in sent], ["1", "2"])
            self.assertIn("Bills 19 at Dolphins 11", sent[0].body)
            self.assertIn("Bills 22 at Dolphins 11", sent[1].body)

    def test_late_game_display_status_variants(self):
        for status in ("Q4", "4th", "4th 14:59", "14:59 - 4th", "4Q", "Quarter 4", "OT2",
                       "Overtime", "2nd OT 02:15"):
            with self.subTest(status=status):
                self.assertTrue(updater.late_game_status(status))
        snapshot = updater.normalize_live_games([game(1, "in_progress", status="OT")], self.now)
        self.assertEqual(len(list(updater.push_candidates(snapshot, {}))), 1)

    def test_push_dedupes_by_game_across_runs_even_after_score_changes(self):
        sent = []
        with tempfile.TemporaryDirectory() as directory:
            database = Path(directory) / "push-alerts.sqlite3"
            first = updater.PushAlert("1", (22, 11), "19-11")
            updated = updater.PushAlert("1", (25, 11), "22-11")
            other = updater.PushAlert("2", (20, 9), "17-9")
            updater.send_new_push_alerts([first], database, sent.append)
            updater.send_new_push_alerts([updated, other], database, sent.append)
        self.assertEqual(sent, [first, other])

    def test_push_does_not_retry_an_ambiguous_delivery(self):
        with tempfile.TemporaryDirectory() as directory:
            database = Path(directory) / "push-alerts.sqlite3"
            def timeout(alert):
                raise TimeoutError()

            with self.assertRaises(TimeoutError):
                updater.send_new_push_alerts([updater.PushAlert("1", (22, 11), "19-11")], database, timeout)
            updater.send_new_push_alerts([updater.PushAlert("1", (25, 11), "22-11")], database, timeout)

    def test_push_contains_target_score_and_preserves_sound(self):
        messaging = SimpleNamespace(**{name: SimpleNamespace for name in (
            "Message", "Notification", "AndroidConfig", "AndroidNotification", "APNSConfig", "APNSPayload", "Aps",
        )})
        message = updater.build_push_message(messaging, "Watch", "Test", "1", (22, 11))
        self.assertEqual(message.data, {"target_high": "22", "target_low": "11"})
        self.assertEqual(message.apns.payload.aps.sound, "default")


if __name__ == "__main__":
    unittest.main()
