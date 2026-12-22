"""bin/claude-tokens: the card's API value per period.

Run: /usr/bin/python3 -m unittest tests.test_claude_tokens -v
"""
import calendar
import importlib.machinery
import importlib.util
import io
import json
import os
import subprocess
import tarfile
import tempfile
import time
import unittest
from contextlib import contextmanager, redirect_stdout
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
CLI = str(ROOT / "bin" / "claude-tokens")
MODEL = "claude-opus-5-5"


def load_cli():
    loader = importlib.machinery.SourceFileLoader("claude_tokens", CLI)
    spec = importlib.util.spec_from_loader("claude_tokens", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


cli = load_cli()


@contextmanager
def tz(name):
    old = os.environ.get("TZ")
    os.environ["TZ"] = name
    time.tzset()
    try:
        yield
    finally:
        if old is None:
            os.environ.pop("TZ", None)
        else:
            os.environ["TZ"] = old
        time.tzset()


def local(y, mo, d, h=0, mi=0):
    return int(time.mktime((y, mo, d, h, mi, 0, 0, 0, -1)))


def utc_day(date):
    return calendar.timegm(time.strptime(date, "%Y-%m-%d"))


def hours_with(day, tokens, dollars, n=1):
    """n logged hours on a UTC day, splitting the tokens and dollars between them."""
    start = utc_day(day)
    return {str(start + i * 3600): {"m": {MODEL: [0, 0, 0, tokens // n, 1, dollars / n]}, "s": []}
            for i in range(n)}


def archive_with(day, tokens, dollars):
    return {"days": {day: {"m": {MODEL: [0, 0, 0, tokens, 0, dollars]}, "a": [5, 1, 0], "e": 1}}}


class ValueRecordsTest(unittest.TestCase):
    def test_archive_replaces_thin_logged_day(self):
        recs = cli.value_records(hours_with("2026-09-01", 100, 1.0), archive_with("2026-09-01", 1000, 9.0))
        self.assertEqual(sum(d for _, d in recs), 9.0)
        self.assertEqual(recs, [(utc_day("2026-09-01") + 43200, 9.0)])

    def test_logs_kept_when_they_hold_as_much(self):
        recs = cli.value_records(hours_with("2026-09-01", 1000, 10.0), archive_with("2026-09-01", 1000, 9.0))
        self.assertEqual(sum(d for _, d in recs), 10.0)

    def test_archive_fills_days_without_logs(self):
        hours = hours_with("2026-09-02", 500, 4.0)
        recs = cli.value_records(hours, archive_with("2026-09-01", 1000, 9.0))
        self.assertEqual(sorted(d for _, d in recs), [4.0, 9.0])

    def test_no_archive_means_hours_only(self):
        recs = cli.value_records(hours_with("2026-09-01", 300, 3.0, n=3), None)
        self.assertEqual(len(recs), 3)
        self.assertAlmostEqual(sum(d for _, d in recs), 3.0)

    def test_records_are_sorted_by_time(self):
        hours = hours_with("2026-09-03", 500, 4.0)
        recs = cli.value_records(hours, archive_with("2026-09-01", 1000, 9.0))
        self.assertEqual([t for t, _ in recs], sorted(t for t, _ in recs))


class PeriodStartsTest(unittest.TestCase):
    def test_period_starts_local(self):
        with tz("America/Edmonton"):
            now = local(2026, 10, 24, 15, 30)
            s = cli.period_starts(now, None, None)
            self.assertEqual(s["today"], local(2026, 10, 24))
            self.assertEqual(s["week"], local(2026, 10, 19))  # Monday
            self.assertEqual(s["month"], local(2026, 10, 1))
            self.assertEqual(s["ytd"], local(2026, 1, 1))
            self.assertEqual(s["session"], now - 5 * 3600)
            self.assertEqual(s["all"], 0)

    def test_plan_windows_win(self):
        now = local(2026, 10, 24, 15, 30)
        s = cli.period_starts(now, 111, 222)
        self.assertEqual(s["session"], 111)
        self.assertEqual(s["week"], 222)

    def test_period_starts_across_dst(self):
        with tz("America/New_York"):
            now = local(2026, 11, 1, 12, 0)  # clocks go back at 02:00 that morning
            s = cli.period_starts(now, None, None)
            self.assertEqual(s["today"], local(2026, 11, 1))
            self.assertEqual(now - s["today"], 13 * 3600)

    def test_monday_is_its_own_week_start(self):
        with tz("America/Edmonton"):
            now = local(2026, 10, 19, 0, 5)
            self.assertEqual(cli.period_starts(now, None, None)["week"], local(2026, 10, 19))


class SumValueTest(unittest.TestCase):
    def test_sum_value_whole_buckets(self):
        recs = [(1000, 1.0), (4600, 2.0), (8200, 4.0)]
        self.assertEqual(cli.sum_value(recs, 4600, 8200), 2.0)
        self.assertEqual(cli.sum_value(recs, 1001, 9000), 6.0)
        self.assertEqual(cli.sum_value(recs, 0, 1000), 0.0)


def hourly(start, n, dollars, step=3600):
    return {str(start + i * step): {"m": {MODEL: [1, 1, 1, 1, 1, dollars]}, "s": []} for i in range(n)}


class SpreadTest(unittest.TestCase):
    def test_spread_needs_five(self):
        self.assertIsNone(cli.spread([1, 2, 3, 4]))
        self.assertAlmostEqual(cli.spread([2, 4, 4, 4, 5, 5, 7, 9]), 2.0)

    def test_past_days_skip_today_and_empty_days(self):
        with tz("America/New_York"):
            now = local(2026, 10, 24, 15)
            recs = [(local(2026, 10, 20, 9), 2.0), (local(2026, 10, 21, 9), 3.0), (local(2026, 10, 23, 9), 5.0),
                    (local(2026, 10, 24, 9), 7.0)]
            starts = cli.period_starts(now, None, None)
            self.assertEqual(sorted(cli.past_totals(recs, "today", starts, now)), [2.0, 3.0, 5.0])

    def test_past_months_for_long_periods(self):
        with tz("America/New_York"):
            now = local(2026, 10, 24, 15)
            recs = [(local(2026, 7, 3), 10.0), (local(2026, 7, 9), 5.0), (local(2026, 9, 1), 20.0),
                    (local(2026, 10, 2), 99.0)]
            starts = cli.period_starts(now, None, None)
            for key in ("month", "ytd", "all"):
                self.assertEqual(sorted(cli.past_totals(recs, key, starts, now)), [15.0, 20.0], key)

    def test_past_sessions_are_five_hour_windows(self):
        now = 1_000_000_000
        recs = [(now - 4 * 3600, 1.0), (now - 6 * 3600, 2.0), (now - 7 * 3600, 3.0), (now - 11 * 3600, 4.0)]
        starts = {"session": now - 4.5 * 3600}
        # windows end at the session start: [-9.5h, -4.5h) holds 2+3, [-14.5h, -9.5h) holds 4
        self.assertEqual(sorted(cli.past_totals(recs, "session", starts, now)), [4.0, 5.0])


class PaidTest(unittest.TestCase):
    def test_paid_to_is_exclusive(self):
        with tz("America/New_York"):
            billing = {"charges": [
                {"date": "2026-03-04", "amount": 31.0, "from": "2026-03-04", "to": "2026-04-04"},
                {"date": "2026-04-04", "amount": 30.0, "from": "2026-04-04", "to": "2026-05-04"}]}
            self.assertAlmostEqual(cli.paid_between(billing, None, local(2026, 4, 4), local(2026, 4, 5))["paid"], 1.0)
            self.assertAlmostEqual(cli.paid_between(billing, None, local(2026, 3, 4), local(2026, 5, 4))["paid"], 61.0)

    def test_paid_missing_to_is_one_month(self):
        with tz("America/New_York"):
            billing = {"charges": [{"date": "2026-03-04", "amount": 31.0}]}
            self.assertAlmostEqual(cli.paid_between(billing, None, local(2026, 4, 3), local(2026, 4, 4))["paid"], 1.0)
            self.assertIsNone(cli.paid_between(billing, None, local(2026, 4, 4), local(2026, 4, 5))["paid"])

    def test_paid_gap_uses_plan_price(self):
        with tz("America/New_York"):
            self.assertAlmostEqual(cli.paid_between(None, 31.0, local(2026, 10, 5), local(2026, 10, 6))["paid"], 1.0)

    def test_paid_part_day(self):
        with tz("America/New_York"):
            self.assertAlmostEqual(cli.paid_between(None, 31.0, local(2026, 10, 5, 6), local(2026, 10, 5, 12))["paid"], 0.25)

    def test_paid_none_when_nothing_covers(self):
        self.assertIsNone(cli.paid_between(None, None, 0, 86400)["paid"])
        self.assertIsNone(cli.paid_between({"charges": []}, None, 0, 86400)["paid"])


class PeriodsTest(unittest.TestCase):
    def test_periods_shape_and_buddy(self):
        hour = int(time.time()) // 3600 * 3600
        now = hour + 1800
        hours = hourly(hour - 6 * 3600, 6, 2.0)
        buddy = {str(hour): {"m": {"claude-haiku-5-5": [1, 1, 0, 0, 1, 0.5]}, "k": {}, "n": 1}}
        p = cli.periods(hours, None, buddy, None, None, now, None, None)
        self.assertTrue(p["has_buddy"])
        self.assertEqual(p["first"], hour - 6 * 3600)
        self.assertEqual(set(p["list"]), {"session", "today", "week", "month", "ytd", "all"})
        self.assertAlmostEqual(p["list"]["all"]["value"], 12.0)
        self.assertAlmostEqual(p["list"]["all"]["buddy"], 0.5)
        self.assertAlmostEqual(p["list"]["session"]["value"], 8.0)  # hours starting inside the last 5
        for v in p["list"].values():
            self.assertEqual(set(v), {"from", "value", "buddy", "paid", "paid_currency", "spread", "rolling", "missing", "partial", "unpriced", "future_rows"})
            self.assertIsNone(v["paid"])
        self.assertTrue(p["list"]["session"]["rolling"])  # no plan session: the last 5 hours, always moving
        self.assertFalse(p["list"]["today"]["rolling"])
        self.assertFalse(cli.periods(hours, None, None, None, None, now, now - 3600, None)["list"]["session"]["rolling"])

    def test_periods_without_buddy_or_data(self):
        p = cli.periods({}, None, None, None, 100.0, int(time.time()), None, None)
        self.assertFalse(p["has_buddy"])
        self.assertIsNone(p["first"])
        self.assertEqual(p["list"]["all"]["value"], 0)
        self.assertIsNone(p["list"]["all"]["paid"])

    def test_all_time_paid_starts_with_your_data(self):
        with tz("America/New_York"):
            now = local(2026, 10, 24, 12)
            hours = hourly(local(2026, 10, 20, 9), 1, 1.0)
            p = cli.periods(hours, None, None, None, 31.0, now, None, None)
            self.assertAlmostEqual(p["list"]["all"]["paid"], 4.5, places=2)  # Oct 20 00:00 → Oct 24 12:00

    def test_periods_is_fast_on_a_year_of_hours(self):
        now = int(time.time())
        start = now - 9000 * 3600
        hours = hourly(start, 9000, 0.01)
        t0 = time.time()
        cli.periods(hours, None, None, None, 100.0, now, None, None)
        self.assertLess(time.time() - t0, 0.3)

    def test_main_prints_periods(self):
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, "billing.json"), "w") as f:
                json.dump({"charges": [{"date": "2026-01-01", "amount": 100, "from": "2026-01-01", "to": "2027-01-01"}]}, f)
            out = io.StringIO()
            with mock.patch.object(cli, "OUT_DIR", d), mock.patch.object(cli, "TALLY", os.path.join(d, "tokens.json")), \
                    mock.patch.object(cli, "STATE", os.path.join(d, "tokens-state.json")), \
                    mock.patch.object(cli, "log_files", return_value=[]), \
                    mock.patch.object(cli, "desktop_files", return_value=[]), \
                    mock.patch.object(cli, "TASKS_DIR", d), \
                    mock.patch.dict(os.environ, {"BUDDY_TASKS_DIR": d, "BUDDY_AGENT_DIR": d}), \
                    mock.patch("sys.argv", ["claude-tokens", "--session-start", "1792900000", "--plan-price", "100"]), \
                    redirect_stdout(out):
                cli.main()
            res = json.loads(out.getvalue())
            self.assertTrue(res["ok"])
            self.assertEqual(res["periods"]["list"]["session"]["from"], 1792900000)
            self.assertIsNone(res["periods"]["first"])
            saved = json.load(open(os.path.join(d, "tokens.json")))
            self.assertNotIn("periods", saved)


def reply(mid, ts, out=10, session="aaaaaaaa-1111-2222", model=MODEL, inp=1, write=2, read=3, **line):
    return dict({"type": "assistant", "timestamp": ts, "sessionId": session, "message": {
        "id": mid, "model": model, "usage": {
            "input_tokens": inp, "output_tokens": out, "cache_creation_input_tokens": write,
            "cache_read_input_tokens": read}}}, **line)


TS = "2026-10-20T15:30:00.000Z"
HOUR = str(utc_day("2026-10-20") + 15 * 3600)


class ReplyLinesTest(unittest.TestCase):
    """One reply is logged as several lines and only the last has its final output count."""

    def tally(self, *lines, live=None, sessions=None):
        hours, seen = {}, set()
        live = {} if live is None else live
        sessions = {} if sessions is None else sessions
        counted = [cli.tally_line(d, hours, seen, live, sessions) for d in lines]
        return hours, counted, sessions

    def test_a_later_line_tops_up_the_output(self):
        hours, counted, _ = self.tally(reply("msg_1", TS, out=8), reply("msg_1", TS, out=3661))
        self.assertEqual(counted, [True, False])
        m = hours[HOUR]["m"][MODEL]
        self.assertEqual(m[:5], [1, 3661, 2, 3, 1], "one reply, its final output")
        self.assertAlmostEqual(m[5], cli.usage_cost(MODEL, 1, 3661, 2, 3, 0), places=6)

    def test_a_smaller_later_line_changes_nothing(self):
        hours, _, _ = self.tally(reply("msg_1", TS, out=100), reply("msg_1", TS, out=40))
        self.assertEqual(hours[HOUR]["m"][MODEL][1], 100)

    def test_top_up_reaches_a_reply_counted_on_an_earlier_run(self):
        hours, seen, live, sessions = {}, set(), {}, {}
        cli.tally_line(reply("msg_1", TS, out=8), hours, seen, live, sessions)
        live = json.loads(json.dumps(live))  # the saved state, read back on the next run
        self.assertFalse(cli.tally_line(reply("msg_1", TS, out=500), hours, seen, live, sessions))
        self.assertEqual(hours[HOUR]["m"][MODEL][1], 500)

    def test_a_reply_replayed_in_a_resumed_log_is_not_counted_again(self):
        hours, seen, live, sessions = {}, set(), {}, {}
        cli.tally_line(reply("msg_1", TS, out=50), hours, seen, live, sessions)
        cli.tally_line(reply("msg_1", TS, out=50, session="bbbbbbbb-3333"), hours, seen, live, sessions)
        self.assertEqual(hours[HOUR]["m"][MODEL][4], 1)
        self.assertEqual(list(sessions), ["aaaaaaaa"])

    def test_tokens_and_dollars_are_kept_per_session(self):
        _, _, sessions = self.tally(reply("msg_1", TS, out=8), reply("msg_1", TS, out=20),
                                    reply("msg_2", TS, out=10, session="bbbbbbbb-3333"))
        self.assertEqual(sessions["aaaaaaaa"][HOUR][0], 1 + 20 + 2 + 3)
        self.assertEqual(sessions["aaaaaaaa"][HOUR][2], 1)
        self.assertEqual(sessions["bbbbbbbb"][HOUR][0], 1 + 10 + 2 + 3)


class HaikuLongPromptTest(unittest.TestCase):
    def test_prompts_over_100k_use_the_higher_rate(self):
        short = cli.usage_cost("claude-haiku-5-5", 100_000, 1000, 0, 0, 0)
        self.assertAlmostEqual(short, 0.0105)
        self.assertAlmostEqual(cli.usage_cost("claude-haiku-5-5", 100_001, 1000, 0, 0, 0), 0.0525, places=4)
        self.assertAlmostEqual(cli.usage_cost("claude-haiku-5-5", 10, 1000, 0, 200_000, 0), 0.0125, places=3)

    def test_a_top_up_keeps_the_long_prompt_rate(self):
        hours, seen, live, sessions = {}, set(), {}, {}
        line = lambda out: reply("msg_1", TS, out=out, model="claude-haiku-5-5", inp=100_001, write=0, read=0)
        cli.tally_line(line(0), hours, seen, live, sessions)
        cli.tally_line(line(1000), hours, seen, live, sessions)
        self.assertAlmostEqual(hours[HOUR]["m"]["claude-haiku-5-5"][5], 0.0525, places=4)

    def test_other_models_have_no_such_tier(self):
        self.assertAlmostEqual(cli.usage_cost(MODEL, 200_000, 0, 0, 0, 0), 0.8)

    def test_fable_5_2_has_its_own_lower_price(self):
        # $8 / $40 per million, cache reads $0.20; not Fable 5's $10 / $50 / $1.
        self.assertAlmostEqual(cli.usage_cost("claude-fable-5-2", 1_000_000, 1_000_000, 0, 1_000_000, 0), 48.2)
        self.assertAlmostEqual(cli.usage_cost("claude-fable-5-1", 1_000_000, 0, 0, 0, 0), 10.0)


class AuditPeriodsTest(unittest.TestCase):
    def test_future_buckets_are_reported_but_excluded(self):
        with tz("UTC"):
            now = utc_day("2026-10-20") + 3600
            hours = hourly(now - 3600, 1, 2)
            hours.update(hourly(now + 86400, 1, 9))
            buddy = hourly(now + 3600, 1, 7)
            desktop = hourly(now + 7200, 1, 8)
            result = cli.periods(hours, None, buddy, None, None, now, None, None, desktop)
            self.assertEqual(result["future_rows"], 3)
            for period in result["list"].values():
                self.assertEqual(period["value"], 2)
                self.assertEqual(period["buddy"], 0)
                self.assertEqual(period["future_rows"], 3)

    def test_unpriced_archive_uses_history_substitution(self):
        archive = {"days": {"2026-09-01": {"m": {"new-model": [0, 100, 0, 0, 0, 0]}}}}
        hours = {str(utc_day("2026-09-01")): {"m": {"new-model": [0, 10, 0, 0, 0, 0]}}}
        records = cli.unpriced_records(hours, archive)
        self.assertEqual(cli.unpriced_total(records), {"tokens": 100, "models": ["new-model"]})
        self.assertEqual(cli.unpriced_total(records, utc_day("2026-09-02")), {"tokens": 0, "models": []})

    def test_currency_tracks_receipt_and_fallback_days(self):
        with tz("UTC"):
            start, end = utc_day("2026-10-01"), utc_day("2026-10-03")
            for currency in ("$", "US$", "USD", "CAD", "CA$", None):
                billing = {"charges": [{"from": "2026-10-01", "to": "2026-10-02", "amount": 2}]}
                if currency is not None:
                    billing["currency"] = currency
                expected = "mixed" if currency in ("CAD", "CA$") else "$"
                for left, right, amount, label in ((start, start + 86400, 2, currency or "$"),
                                                   (start + 86400, end, 1, "$"),
                                                   (start, end, 3, expected)):
                    with self.subTest(currency=currency, start=left, end=right):
                        self.assertEqual(cli.paid_between(billing, 31, left, right),
                                         {"paid": amount, "paid_currency": label})
                        periods = cli.periods(hourly(left, 1, 4), None, None, billing, 31, right, None, None)
                        self.assertEqual(periods["list"]["all"]["paid_currency"], label)
                self.assertEqual(cli.paid_between(billing, None, start, end),
                                 {"paid": 2, "paid_currency": currency or "$"})
            self.assertEqual(cli.paid_between(None, None, start, end), {"paid": None, "paid_currency": "$"})


class PriceTableTest(unittest.TestCase):
    def test_every_model_and_dated_id(self):
        groups = [
            ((8, 40, .20), ["fable-5-2", "mythos-5-2"]),
            ((10, 50, .25), ["fable-5-1", "mythos-5-1"]),
            ((10, 50, 1), ["fable-5", "mythos-5"]),
            ((4, 20, .20), ["opus-5-6", "opus-5-5"]),
            ((5, 25, .50), ["opus-5", "opus-4-8", "opus-4-7", "opus-4-6", "opus-4-5"]),
            ((15, 75, 1.50), ["opus-4-1", "opus-4"]),
            ((2, 10, .10), ["sonnet-5-6", "sonnet-5-5"]), ((2, 10, .20), ["sonnet-5"]),
            ((3, 15, .30), ["sonnet-4-6", "sonnet-4-5", "sonnet-4"]),
            ((.10, .50, .01), ["haiku-5-5"]), ((1, 5, .10), ["haiku-4-5"]),
        ]
        checked = set()
        for rates, names in groups:
            for name in names:
                model = "claude-" + name
                checked.add(model)
                for suffix in ("", "-20261001", "@20261001", "[1m]", "@20261001[1m]"):
                    with self.subTest(model=model + suffix):
                        self.assertEqual(cli.price_for(model + suffix), rates)
                        self.assertAlmostEqual(cli.usage_cost(model + suffix, 0, 0, 0, 10_000, 0), rates[2] / 100)
        self.assertEqual(checked, set(cli.PRICES))
        for model in ("claude-opus-4-99", "claude-opus-4-10", "claude-sonnet-5-50", "new-model",
                      "claude-sonnet-4-5@2026100", "claude-sonnet-4-5@202610010"):
            self.assertIsNone(cli.price_for(model))

    def test_saved_session_cache_estimate_and_reported_cost(self):
        for logged_cost, expected in ((None, .008), (.005, .005), (.0065, .0065), (.008, .008)):
            for reported in (None, 0, 4.25):
                with self.subTest(logged_cost=logged_cost, reported=reported):
                    usage = {"cacheCreationInputTokens": 1000}
                    if reported is not None:
                        usage["costUSD"] = reported
                    cfg = {"projects": {"project": {"lastSessionId": "session1", "lastModelUsage": {MODEL: usage}}}}
                    hours = {} if logged_cost is None else {
                        str(int(HOUR) - 86400): {"m": {MODEL: [0, 0, 1000, 0, 1, logged_cost]}}}
                    cli.saved_session(cfg, hours, set(), {}, {"session1": HOUR}, set())
                    self.assertEqual(hours[HOUR]["m"][MODEL][5], expected if reported is None else reported)


class RepriceTest(unittest.TestCase):
    def state_with(self, models):
        return {"v": cli.VERSION, "files": {"log.jsonl": 123}, "seen": ["reply1"],
                "file_identities": {"log.jsonl": [1, 2, 3, "hash"]},
                "sessions": {"session1": {HOUR: [100, .25, 1]}},
                "open": {"reply1": [HOUR, MODEL, 10, "session1", False, 20]},
                "buddy_offset": 456, "buddy_identity": ["usage.jsonl", 1, 3],
                "buddy_seen": {"hash": 1}, "buddy_records": {"hash": 1},
                "tally": {source: {HOUR: {"m": json.loads(json.dumps(models)),
                                          "s": ["session1"], "r": 1, "k": {"chat": [100, .25]}, "n": 1}}
                          for source in ("hours", "desktop", "buddy")}}

    def test_aliases_only_costs_change_and_unknowns_stay_unpriced(self):
        models = {}
        newly_priced = ("claude-opus-4-1", "claude-opus-4", "claude-sonnet-4", "claude-mythos-5")
        for suffix in ("", "-20261001", "@20261001", "[1m]", "-20261001[1m]", "@20261001[1m]"):
            models["claude-sonnet-5-5" + suffix] = [10, 20, 0, 10000, 2, .00222]
            for model in newly_priced:
                models[model + suffix] = [10, 20, 0, 10000, 2, 0]
        for model in ("claude-sonnet-5-50", "unknown-model", "claude-opus-4-10"):
            models[model] = [10, 20, 30, 40, 2, 0]
        models["claude-opus-4-1[paid]"] = [10, 20, 30, 40, 2, .75]
        models["claude-mythos-5[empty]"] = [0, 0, 0, 0, 2, 0]
        models[MODEL] = [10, 20, 30, 40, 2, .5]
        state = self.state_with(models)
        before = json.dumps(state, sort_keys=True).encode()
        cli.reprice_state(state)
        self.assertEqual(state["prices"], cli.PRICE_VERSION)
        for source in ("hours", "desktop", "buddy"):
            rows = state["tally"][source][HOUR]["m"]
            for model, row in rows.items():
                if model.startswith("claude-sonnet-5-5") and model != "claude-sonnet-5-50":
                    self.assertEqual(row[5], .00122)
                elif model in models and models[model][5] == 0 and cli.price_for(model):
                    self.assertEqual(row[5], round(cli.usage_cost(model, *row[:4], 0), 6))
                else:
                    self.assertEqual(row, models[model])
            self.assertEqual(cli.unpriced_total(cli.unpriced_records(state["tally"][source], None)),
                             {"tokens": 300, "models": ["claude-opus-4-10", "claude-sonnet-5-50", "unknown-model"]})
        once = json.dumps(state, sort_keys=True).encode()
        cli.reprice_state(state)
        self.assertEqual(json.dumps(state, sort_keys=True).encode(), once)
        # Restoring only the costs and marker proves every other field is byte-identical.
        state.pop("prices")
        for source in ("hours", "desktop", "buddy"):
            for model, row in state["tally"][source][HOUR]["m"].items():
                row[5] = models[model][5]
        self.assertEqual(json.dumps(state, sort_keys=True).encode(), before)

    def test_marker_skips_even_validation_and_old_looking_rows(self):
        state = self.state_with({"claude-sonnet-5-5": [0, 0, 0, 10000, 1, .002]})
        state["prices"] = cli.PRICE_VERSION
        before = json.dumps(state)
        with mock.patch.object(cli, "valid_state", side_effect=AssertionError("marker must return immediately")):
            cli.reprice_state(state)
        self.assertEqual(json.dumps(state), before)

    def test_clamp_zero_and_six_decimal_rounding(self):
        models = {"claude-sonnet-5-5[zero]": [0, 0, 0, 10000, 1, 0],
                  "claude-sonnet-5-5[clamp]": [0, 0, 0, 10000, 1, .00001],
                  "claude-sonnet-5-5[round]": [0, 0, 0, 3, 1, .000002]}
        state = self.state_with(models)
        cli.reprice_state(state)
        rows = state["tally"]["hours"][HOUR]["m"]
        self.assertEqual([row[5] for row in rows.values()], [0, 0, .000002])
        before = json.dumps(state)
        cli.reprice_state(state)
        self.assertEqual(json.dumps(state), before)

    def test_ttl_estimate_matches_saved_session_after_cache_read_correction(self):
        # The zero-price writes participate in the existing estimator, just as for saved_session.
        state = self.state_with({"claude-sonnet-5-5": [0, 0, 10000, 10000, 1, .042],
                                 "claude-opus-4-1": [0, 0, 100, 0, 1, 0]})
        corrected = json.loads(json.dumps(state["tally"]["hours"]))
        corrected[HOUR]["m"]["claude-sonnet-5-5"][5] = .041
        factor = cli.cache_write_factor(corrected)
        self.assertGreater(factor, 1.25)
        self.assertLess(factor, 2)
        cli.reprice_state(state)
        for source in ("hours", "desktop", "buddy"):
            self.assertEqual(state["tally"][source][HOUR]["m"]["claude-opus-4-1"][5],
                             round(cli.usage_cost("claude-opus-4-1", 0, 0, 100, 0, 100 * (factor - 1.25) / .75), 6))

    def test_invalid_state_is_not_changed_or_marked(self):
        for broken in ({"files": []}, {"seen": {}}, {"tally": {"hours": []}},
                       {"tally": {"hours": {HOUR: {"m": {MODEL: [1, 2]}}}}}):
            state = self.state_with({"claude-sonnet-5-5": [0, 0, 0, 10000, 1, .002]})
            state.update(broken)
            before = json.dumps(state)
            cli.reprice_state(state)
            self.assertEqual(json.dumps(state), before)


class MergeHoursTest(unittest.TestCase):
    def test_a_rescan_cannot_lose_hours_whose_logs_are_gone(self):
        old = {"100": {"m": {MODEL: [1, 2, 3, 4, 1, 0.5]}, "s": ["aaaaaaaa"]}}
        self.assertEqual(cli.merge_hours(old, {})["100"]["m"][MODEL], [1, 2, 3, 4, 1, 0.5])

    def test_a_rescan_raises_a_count_but_never_lowers_one(self):
        old = {"100": {"m": {MODEL: [1, 2, 3, 4, 1, 0.5]}, "s": ["aaaaaaaa"]}}
        new = {"100": {"m": {MODEL: [1, 9, 3, 2, 1, 0.75]}, "s": ["bbbbbbbb"]}}
        merged = cli.merge_hours(old, new)["100"]
        self.assertEqual(merged["m"][MODEL], [1, 9, 3, 4, 1, 0.75])
        self.assertEqual(sorted(merged["s"]), ["aaaaaaaa", "bbbbbbbb"])

    def test_recovered_hours_stay_marked(self):
        old = {"100": {"m": {MODEL: [1, 2, 3, 4, 1, 0.5]}, "s": [], "r": 1}}
        self.assertEqual(cli.merge_hours(old, {})["100"]["r"], 1)

    def test_sessions_merge_the_same_way(self):
        merged = cli.merge_sessions({"a": {"100": [5, 1.0, 1]}}, {"a": {"100": [9, 2.0, 1], "200": [1, 0.1, 1]}})
        self.assertEqual(merged, {"a": {"100": [9, 2.0, 1], "200": [1, 0.1, 1]}})


class MissingDaysTest(unittest.TestCase):
    def test_active_days_with_no_token_numbers(self):
        prompts = {str(utc_day("2026-09-10") + 3600): [2, ["a"]], str(utc_day("2026-09-11")): [1, ["b"]]}
        recs = [(utc_day("2026-09-11") + 43200, 5.0)]
        self.assertEqual(cli.missing_days(recs, prompts), [utc_day("2026-09-10") // 86400])

    def test_a_cowork_hour_does_not_hide_a_day_claude_code_lost(self):
        with tz("UTC"):
            now = utc_day("2026-10-15") + 3600
            archive = {"days": {}, "prompts": {str(utc_day("2026-09-10") + 3600): [2, ["a"]]}}
            desktop = hours_with("2026-09-10", 100, 2.0)
            out = cli.periods({}, archive, None, None, None, now, None, None, desktop)["list"]
            self.assertEqual(out["all"]["missing"], 1)

    def test_periods_say_how_many_of_their_days_are_partial(self):
        with tz("UTC"):
            now = utc_day("2026-10-15") + 3600
            hours = hours_with("2026-09-10", 100, 2.0)
            hours.update(hours_with("2026-09-11", 100, 2.0))
            hours.update(hours_with("2026-09-12", 100, 2.0))
            for t, h in hours.items():
                if int(t) // 86400 != utc_day("2026-09-12") // 86400:
                    h["r"] = 1
            archive = {"days": {"2026-09-11": {"m": {MODEL: [0, 0, 0, 1000, 0, 9.0]}, "a": [1, 1, 0], "e": 1}}, "prompts": {}}
            out = cli.periods(hours, archive, None, None, None, now, None, None)["list"]
            self.assertEqual(out["all"]["partial"], 1, "Sep 11 is whole: Claude Code's total replaced it")
            self.assertEqual(out["all"]["missing"], 0)

    def test_periods_say_how_many_of_their_days_are_missing(self):
        with tz("UTC"):
            now = utc_day("2026-10-15") + 3600
            archive = {"days": {"2026-10-01": {"m": {MODEL: [0, 0, 0, 10, 0, 1.0]}, "a": [1, 1, 0]}},
                       "prompts": {str(utc_day("2026-09-10")): [1, []], str(utc_day("2026-10-10")): [1, []]}}
            out = cli.periods({}, archive, None, None, None, now, None, None)["list"]
            self.assertEqual(out["all"]["missing"], 2)
            self.assertEqual(out["month"]["missing"], 1)
            self.assertEqual(out["today"]["missing"], 0)

    def test_today_is_never_missing(self):
        with tz("UTC"):
            now = utc_day("2026-10-15") + 3600
            archive = {"days": {}, "prompts": {str(now): [1, []]}}
            self.assertEqual(cli.periods({}, archive, None, None, None, now, None, None)["list"]["all"]["missing"], 0)


class DesktopValueTest(unittest.TestCase):
    def test_desktop_sessions_add_to_a_day_claude_codes_totals_cover(self):
        desktop = hours_with("2026-09-01", 100, 2.0)
        recs = cli.value_records({}, archive_with("2026-09-01", 1000, 9.0), desktop)
        self.assertEqual(sorted(d for _, d in recs), [2.0, 9.0])


class TaskSessionsTest(unittest.TestCase):
    def test_only_sessions_buddy_started_are_tallied(self):
        sessions = {"aaaaaaaa": {"100": [5, 1.0, 2], "200": [7, 0.5, 1]}, "bbbbbbbb": {"100": [9, 9.0, 9]}}
        self.assertEqual(cli.task_tally(sessions, {"aaaaaaaa"}),
                         {"100": [5, 1.0, 2, ["aaaaaaaa"]], "200": [7, 0.5, 1, ["aaaaaaaa"]]})

    def test_ids_come_from_each_tasks_record(self):
        with tempfile.TemporaryDirectory() as d:
            for name, record in (("one", {"session_id": "aaaaaaaa-1", "session_ids": ["cccccccc-3", "aaaaaaaa-1"]}),
                                 ("two", {"session_id": None}), ("three", {"session_id": "bbbbbbbb-2"})):
                os.mkdir(os.path.join(d, name))
                Path(d, name, "task.json").write_text(json.dumps(record))
            os.mkdir(os.path.join(d, "broken"))
            Path(d, "broken", "task.json").write_text("{not json")
            self.assertEqual(cli.task_session_ids(d), {"aaaaaaaa", "bbbbbbbb", "cccccccc"})

    def test_no_tasks_folder_means_no_ids(self):
        self.assertEqual(cli.task_session_ids("/nonexistent/buddy-tasks"), set())


class RunTest(unittest.TestCase):
    """Whole runs of the script against a made-up home folder."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.out = self.home / "Library" / "Application Support" / "claude-usage-widget"
        self.logs = self.home / ".claude" / "projects" / "-Users-me-work"
        self.logs.mkdir(parents=True)
        self.env = dict(os.environ, HOME=self.tmp.name, BUDDY_TASKS_DIR=str(self.home / "tasks"),
                        BUDDY_AGENT_DIR=str(self.home / "agent"))
        self.env.pop("CLAUDE_CONFIG_DIR", None)

    def write_log(self, path, *lines):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("".join(json.dumps(d) + "\n" for d in lines))

    def run_cli(self, *args, stdin=None):
        r = subprocess.run(["/usr/bin/python3", CLI, *args], env=self.env, capture_output=True, input=stdin)
        self.assertEqual(r.returncode, 0, r.stderr.decode())
        return json.loads(r.stdout)

    def tally(self):
        return json.loads((self.out / "tokens.json").read_text())

    def state(self):
        return json.loads((self.out / "tokens-state.json").read_text())

    def old_price_state(self):
        state = self.state()
        state.pop("prices")
        state["tally"].pop("prices")
        for source in ("hours", "desktop", "buddy"):
            for hour in state["tally"][source].values():
                for model, row in hour["m"].items():
                    if model == "claude-sonnet-5-5":
                        row[5] = round(row[5] + row[3] * .10 / 1e6, 6)
                    elif model == "claude-opus-4-1":
                        row[5] = 0
        return state

    def test_fresh_old_price_and_rebuild_agree_for_all_stored_sources(self):
        lines = [reply("sonnet", TS, model="claude-sonnet-5-5", inp=100, out=200, write=1000, read=10000),
                 reply("opus", TS, model="claude-opus-4-1", inp=100, out=200, write=1000, read=10000)]
        self.write_log(self.logs / "s.jsonl", *lines)
        cowork = (self.home / "Library" / "Application Support" / "Claude" / "local-agent-mode-sessions" /
                  "org" / "user" / "local_1" / ".claude" / "projects" / "s.jsonl")
        self.write_log(cowork, *(reply("desktop_" + line["message"]["id"], TS,
                                      model=line["message"]["model"], inp=100, out=200, write=1000, read=10000)
                                for line in lines))
        self.write_log(self.home / "agent" / "usage.jsonl",
                       {"kind": "chat", "at": TS, "models": {
                           model: [100, 200, 1000, 10000, 0] for model in ("claude-sonnet-5-5", "claude-opus-4-1")}})
        fresh_summary = self.run_cli()
        fresh = self.tally()
        self.assertEqual(self.state()["prices"], cli.PRICE_VERSION)
        self.assertEqual(fresh["prices"], cli.PRICE_VERSION)
        state = self.old_price_state()
        # Keep invented old session totals: the migration cannot split these by model.
        for session in state["sessions"].values():
            for row in session.values():
                row[1] = .123456
        (self.out / "tokens-state.json").write_text(json.dumps(state))
        (self.out / "tokens.json").write_text(json.dumps(state["tally"]))
        protected = ("files", "seen", "sessions", "file_identities", "open", "buddy_offset",
                     "buddy_identity", "buddy_seen", "buddy_records")
        before = json.dumps({key: state[key] for key in protected}, sort_keys=True).encode()
        upgraded_summary = self.run_cli()
        upgraded = self.state()
        self.assertEqual(json.dumps({key: upgraded[key] for key in protected}, sort_keys=True).encode(), before)
        for source in ("hours", "desktop", "buddy"):
            self.assertEqual(upgraded["tally"][source], fresh[source])
        # With no TTL split in retained rows, the estimator clamps to 5-minute writes here,
        # matching these logs; a real mixed-TTL row instead gets the estimated share.
        for period in ("all", "ytd"):
            self.assertEqual(upgraded_summary["periods"]["list"][period]["value"],
                             fresh_summary["periods"]["list"][period]["value"])
        self.run_cli()
        for key, value in upgraded.items():
            if key != "tally":
                self.assertEqual(self.state()[key], value)
        for source in ("hours", "desktop", "buddy"):
            self.assertEqual(self.tally()[source], fresh[source])
        self.run_cli("--rebuild")
        for source in ("hours", "desktop", "buddy"):
            self.assertEqual(self.tally()[source], fresh[source])

    def test_reprice_happens_before_new_replies_and_marker_prevents_repetition(self):
        log = self.logs / "s.jsonl"
        self.write_log(log, reply("old", TS, model="claude-sonnet-5-5", write=0, read=10000))
        self.run_cli()
        fresh_cost = self.tally()["hours"][HOUR]["m"]["claude-sonnet-5-5"][5]
        state = self.old_price_state()
        (self.out / "tokens-state.json").write_text(json.dumps(state))
        with log.open("a") as f:
            f.write(json.dumps(reply("new", TS, model="claude-sonnet-5-5", write=0, read=10000)) + "\n")
        self.run_cli()
        self.assertEqual(self.tally()["hours"][HOUR]["m"]["claude-sonnet-5-5"][5], 2 * fresh_cost)
        state = self.state()
        state["tally"]["hours"][HOUR]["m"]["claude-sonnet-5-5"][5] = 1.0
        (self.out / "tokens-state.json").write_text(json.dumps(state))
        self.run_cli()
        self.assertEqual(self.tally()["hours"][HOUR]["m"]["claude-sonnet-5-5"][5], 1.0)

    def test_unmarked_backup_reprices_after_corrupt_checkpoint(self):
        self.write_log(self.logs / "s.jsonl", reply("old", TS, model="claude-sonnet-5-5", read=10000))
        self.run_cli()
        fresh = self.tally()["hours"]
        old = self.old_price_state()
        for corrupt in ('{broken', '{"files":[],"seen":[]}',
                        '{"files":{},"seen":[],"tally":{"hours":[]}}'):
            with self.subTest(corrupt=corrupt):
                (self.out / "tokens-state.json.bak").write_text(json.dumps(old))
                (self.out / "tokens-state.json").write_text(corrupt)
                self.run_cli()
                self.assertEqual(self.tally()["hours"], fresh)
                self.assertEqual(self.state()["prices"], cli.PRICE_VERSION)
                self.assertEqual(json.loads((self.out / "tokens-state.json.bak").read_text()), old)
                self.run_cli()
                self.assertEqual(self.tally()["hours"], fresh)

    def test_legacy_ui_rows_reprice_once_and_archive_stays_unchanged(self):
        self.out.mkdir(parents=True)
        original = {"hours": {HOUR: {"m": {"claude-sonnet-5-5": [0, 0, 0, 10000, 1, .002]}, "s": []}},
                    "archive": {"days": {"2026-09-01": {"m": {"claude-sonnet-5-5": [0, 0, 0, 10000, 0, .002]}}}}}
        raw_archive = '{"stats":{}, "prompts":{}}\n'
        (self.out / "archive.json").write_text(raw_archive)
        (self.out / "tokens.json").write_text(json.dumps(original))
        (self.out / "tokens-state.json").write_text(json.dumps({"v": cli.VERSION, "files": {}, "seen": []}))
        self.run_cli()
        self.assertEqual(self.tally()["hours"][HOUR]["m"]["claude-sonnet-5-5"][5], .001)
        self.assertEqual(self.tally()["archive"], original["archive"])
        self.assertEqual((self.out / "archive.json").read_text(), raw_archive)
        # Lose both checkpoints: the published copy's own marker must protect its rows.
        (self.out / "tokens-state.json").write_text('{broken')
        (self.out / "tokens-state.json.bak").write_text('{broken')
        self.run_cli()
        self.assertEqual(self.tally()["hours"][HOUR]["m"]["claude-sonnet-5-5"][5], .001)

    def test_invalid_legacy_ui_rows_are_not_repriced_or_marked(self):
        self.out.mkdir(parents=True)
        invalid = json.dumps({"hours": {HOUR: {"m": {"claude-sonnet-5-5": [0, 0, 0, 10000, 1, .002]}, "s": []}},
                              "desktop": []})
        (self.out / "tokens.json").write_text(invalid)
        result = subprocess.run(["/usr/bin/python3", CLI], env=self.env, capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.out / "tokens.json").read_text(), invalid)
        self.assertFalse((self.out / "tokens-state.json").exists())

    def test_replacement_logs_and_append(self):
        for mode in ("equal", "larger", "regrow", "append"):
            with self.subTest(mode=mode):
                self.setUp()
                log = self.logs / "s.jsonl"
                self.write_log(log, reply("msg_1", TS, out=10))
                self.run_cli()
                original_size = log.stat().st_size
                new = reply("msg_2", TS, out=20 if mode == "equal" else 200)
                if mode in ("equal", "larger"):
                    replacement = self.logs / "replacement.tmp"
                    self.write_log(replacement, new)
                    if mode == "equal":
                        self.assertEqual(replacement.stat().st_size, original_size)
                    else:
                        self.assertGreater(replacement.stat().st_size, original_size)
                    os.replace(replacement, log)
                elif mode == "regrow":
                    inode = log.stat().st_ino
                    self.write_log(log, new)
                    self.assertEqual(log.stat().st_ino, inode)
                    self.assertGreater(log.stat().st_size, original_size)
                else:
                    with log.open("a") as f:
                        f.write(json.dumps(new) + "\n")
                self.assertEqual(self.run_cli()["new"], 1)
                row = self.tally()["hours"][HOUR]["m"][MODEL]
                self.assertEqual(row[1], 30 if mode == "equal" else 210)
                self.assertEqual(row[4], 2)
                self.assertEqual(self.run_cli()["new"], 0)

    def test_replacement_replay_dedups_and_tops_up(self):
        log = self.logs / "s.jsonl"
        now = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime())
        self.write_log(log, reply("msg_1", now, out=10))
        self.run_cli()
        replacement = self.logs / "replacement.tmp"
        self.write_log(replacement, reply("msg_1", now, out=30), reply("msg_2", now, out=20))
        os.replace(replacement, log)
        self.run_cli()
        row = next(iter(self.tally()["hours"].values()))["m"][MODEL]
        self.assertEqual((row[1], row[4]), (50, 2))

    def test_empty_scan_resets_offset_before_larger_regrowth(self):
        log = self.logs / "s.jsonl"
        self.write_log(log, *(reply("msg_%d" % n, TS, out=10) for n in range(3)))
        self.assertEqual(self.run_cli()["new"], 3)
        old_size, inode = log.stat().st_size, log.stat().st_ino
        log.write_text("")
        self.assertEqual(self.run_cli()["new"], 0)
        self.assertEqual(self.state()["files"][str(log)], 0)
        self.write_log(log, *(reply("msg_%d" % n, TS, out=10) for n in range(3, 9)))
        self.assertEqual(log.stat().st_ino, inode)
        self.assertGreater(log.stat().st_size, old_size)
        self.assertEqual(self.run_cli()["new"], 6)
        row = self.tally()["hours"][HOUR]["m"][MODEL]
        self.assertEqual((row[1], row[4]), (90, 9))
        self.assertEqual(self.run_cli()["new"], 0)

    def test_old_offsets_gain_identity_without_replaying(self):
        log = self.logs / "s.jsonl"
        self.write_log(log, reply("msg_1", TS, out=10))
        self.run_cli()
        state = self.state()
        state.pop("file_identities")
        state["seen"] = []  # replay would inflate the retained tally
        (self.out / "tokens-state.json").write_text(json.dumps(state))
        before = self.tally()["hours"]
        self.assertEqual(self.run_cli()["new"], 0)
        self.assertEqual(self.tally()["hours"], before)
        self.assertIn(str(log), self.state()["file_identities"])

    def test_short_partial_log_append_does_not_change_identity(self):
        log = self.logs / "s.jsonl"
        log.write_text('{"type":')
        self.run_cli()
        with log.open("a") as f:
            f.write('"ignored"}\n' + json.dumps(reply("msg_1", TS)) + "\n")
        self.assertEqual(self.run_cli()["new"], 1)
        self.assertEqual(self.run_cli()["new"], 0)

    def test_corrupt_archive_preserves_bytes_and_published_history(self):
        self.prompts_file("session1", utc_day("2026-09-01"))
        self.run_cli("--history")
        retained = self.tally()["archive"]
        (self.home / ".claude" / "history.jsonl").unlink()  # sources have already been pruned
        for invalid in ('{broken', '[]', '{"stats":[],"prompts":{}}'):
            with self.subTest(invalid=invalid):
                (self.out / "archive.json").write_text(invalid)
                summary = self.run_cli("--history")
                self.assertEqual((self.out / "archive.json").read_text(), invalid)
                self.assertEqual(self.tally()["archive"], retained)
                self.assertTrue(summary["archive_error"])
                self.assertTrue(self.run_cli("--scan")["archive_error"])
                self.assertEqual((self.out / "archive.json").read_text(), invalid)
                self.assertEqual(self.run_cli()["archive_error"], summary["archive_error"])
        (self.out / "archive.json").write_text('{"stats":{},"prompts":{}}')
        self.assertIsNone(self.run_cli("--history")["archive_error"])

    def test_plain_scan_keeps_imported_archive(self):
        self.prompts_file("session1", utc_day("2026-09-01"))
        self.run_cli("--history")
        before = self.tally()["archive"]
        self.run_cli()
        self.assertEqual(self.tally()["archive"], before)

    def test_state_backup_restores_dedup_and_missing_log_totals(self):
        old = self.logs / "old.jsonl"
        self.write_log(old, reply("msg_1", TS, out=100))
        self.run_cli()
        previous = self.state()
        self.run_cli()
        backup = self.out / "tokens-state.json.bak"
        self.assertEqual(json.loads(backup.read_text()), previous)
        old.unlink()
        for invalid in ('{broken', '[]', '{"files":[],"seen":[]}',
                        '{"files":{},"seen":[],"tally":{"hours":[]}}'):
            with self.subTest(invalid=invalid):
                # Restore the same known checkpoint for each recovery case.
                backup.write_text(json.dumps(previous))
                (self.out / "tokens-state.json").write_text(invalid)
                self.write_log(self.logs / "new.jsonl", reply("msg_2", TS, out=50))
                self.run_cli()
                self.assertEqual(self.tally()["hours"][HOUR]["m"][MODEL][1], 150)
                self.assertEqual(json.loads(backup.read_text()), previous)
                self.write_log(old, reply("msg_1", TS, out=100))
                self.run_cli()
                self.assertEqual(self.tally()["hours"][HOUR]["m"][MODEL][1], 150)
                old.unlink()

    def test_unpriced_summary_combines_all_sources(self):
        now = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime())
        self.write_log(self.logs / "s.jsonl", reply("msg_1", now, model="future-model", out=10))
        cowork = (self.home / "Library" / "Application Support" / "Claude" / "local-agent-mode-sessions" /
                  "org" / "user" / "local_1" / ".claude" / "projects" / "s.jsonl")
        self.write_log(cowork, reply("msg_2", now, model="future-model", out=20))
        agent = self.home / "agent"
        self.env["BUDDY_AGENT_DIR"] = str(agent)
        self.write_log(agent / "usage.jsonl",
                       {"kind": "chat", "at": now, "models": {"unknown": [3, 4, 0, 0, 0]}},
                       {"kind": "chat", "at": now, "models": {"ollama:local": [90, 90, 0, 0, 0]}})
        summary = self.run_cli()
        expected = {"tokens": 49, "models": ["future-model", "unknown"]}
        self.assertEqual(self.tally()["unpriced"], expected)
        self.assertEqual(summary["unpriced"], expected)
        self.assertEqual(summary["periods"]["list"]["today"]["unpriced"], expected)

    def test_a_crash_between_checkpoint_and_ui_save_does_not_double_count(self):
        log = self.logs / "s.jsonl"
        self.write_log(log, reply("msg_1", TS, out=10))
        self.run_cli()
        self.write_log(log, reply("msg_1", TS, out=10), reply("msg_2", TS, out=20))
        script = """
import runpy, sys
module = runpy.run_path(sys.argv[1])
save = module['save']
def interrupted_save(path, obj):
    if path == module['TALLY']:
        raise RuntimeError('simulated crash before UI copy')
    save(path, obj)
module['main'].__globals__['save'] = interrupted_save
module['main']()
"""
        failed = subprocess.run(["/usr/bin/python3", "-c", script, CLI], env=self.env, capture_output=True)
        self.assertNotEqual(failed.returncode, 0)
        self.assertIn(b"simulated crash", failed.stderr)
        self.assertEqual(self.tally()["hours"][HOUR]["m"][MODEL][4], 1, "the UI copy is still old")
        self.assertEqual(self.state()["tally"]["hours"][HOUR]["m"][MODEL][4], 2)
        self.run_cli()
        self.assertEqual(self.tally()["hours"][HOUR]["m"][MODEL][1:5], [30, 4, 6, 2])
        self.assertEqual(self.tally(), self.state()["tally"], "the next run repairs the UI copy")

    def test_a_truncated_buddy_ledger_keeps_old_hours_without_recounting(self):
        agent = self.home / "agent"
        self.env["BUDDY_AGENT_DIR"] = str(agent)
        ledger = agent / "usage.jsonl"
        old = {"kind": "chat", "at": "2026-10-19T09:30:00", "models": {MODEL: [1, 2, 3, 4, 0]}}
        kept = dict(old, at="2026-10-20T09:30:00")
        self.write_log(ledger, old, kept)
        self.run_cli()
        before = self.tally()["buddy"]
        self.write_log(ledger, kept)
        self.run_cli()
        self.assertEqual(self.tally()["buddy"], before)
        self.run_cli()
        self.assertEqual(self.tally()["buddy"], before)

    def test_an_equal_size_replacement_buddy_ledger_is_read_from_the_start(self):
        agent = self.home / "agent"
        self.env["BUDDY_AGENT_DIR"] = str(agent)
        ledger = agent / "usage.jsonl"
        old = {"kind": "chat", "at": "2026-10-19T09:30:00", "models": {MODEL: [1, 2, 3, 4, 0]}}
        self.write_log(ledger, old)
        self.run_cli()
        replacement = agent / "replacement.jsonl"
        self.write_log(replacement, dict(old, at="2026-10-20T09:30:00"))
        self.assertEqual(replacement.stat().st_size, ledger.stat().st_size)
        replacement.replace(ledger)
        self.run_cli()
        self.assertEqual(len(self.tally()["buddy"]), 2)
        self.assertEqual(sum(h["n"] for h in self.tally()["buddy"].values()), 2)

    def test_a_new_same_hour_ledger_record_adds_to_retained_usage(self):
        agent = self.home / "agent"
        self.env["BUDDY_AGENT_DIR"] = str(agent)
        ledger = agent / "usage.jsonl"
        old = {"kind": "chat", "at": "2026-10-20T09:30:00", "models": {MODEL: [1, 20, 3, 4, 0]}}
        self.write_log(ledger, old)
        self.run_cli()
        replacement = agent / "replacement.jsonl"
        self.write_log(replacement, dict(old, models={MODEL: [1, 10, 3, 4, 0]}))
        replacement.replace(ledger)
        self.run_cli()
        hour = next(iter(self.tally()["buddy"].values()))
        self.assertEqual(hour["m"][MODEL][:5], [2, 30, 6, 8, 2])
        self.assertEqual(hour["n"], 2)
        self.run_cli("--rebuild")
        self.assertEqual(next(iter(self.tally()["buddy"].values())), hour)

    def test_a_copied_ledger_replays_each_occurrence_only_once(self):
        agent = self.home / "agent"
        self.env["BUDDY_AGENT_DIR"] = str(agent)
        ledger = agent / "usage.jsonl"
        entry = {"kind": "chat", "at": "2026-10-20T09:30:00", "models": {MODEL: [1, 2, 3, 4, 0]}}
        self.write_log(ledger, entry, entry)
        self.run_cli()
        before = self.tally()["buddy"]
        replacement = agent / "replacement.jsonl"
        self.write_log(replacement, entry, entry)
        replacement.replace(ledger)
        self.run_cli()
        self.assertEqual(self.tally()["buddy"], before)
        self.write_log(replacement, entry)
        replacement.replace(ledger)
        self.run_cli()
        self.assertEqual(self.tally()["buddy"], before)
        with ledger.open("a") as f:
            f.write(json.dumps(entry) + "\n")
        self.run_cli()
        self.assertEqual(self.tally()["buddy"], before, "restoring the old tail is still replay")
        with ledger.open("a") as f:
            f.write(json.dumps(entry) + "\n")
        self.run_cli()
        self.assertEqual(next(iter(self.tally()["buddy"].values()))["n"], 3)
        self.run_cli("--rebuild")
        self.assertEqual(next(iter(self.tally()["buddy"].values()))["n"], 3)

    def test_agent_dir_argument_overrides_environment_and_expands_tilde(self):
        ledger = self.home / "custom-agent" / "usage.jsonl"
        self.write_log(ledger, {"kind": "chat", "at": "2026-10-20T09:30:00", "models": {MODEL: [1, 2, 3, 4, 0]}})
        self.env["BUDDY_AGENT_DIR"] = str(self.home / "unused-agent")
        self.run_cli("--agent-dir", "~/custom-agent")
        self.assertEqual(sum(h["n"] for h in self.tally()["buddy"].values()), 1)

    def test_rebuild_fixes_what_is_on_disk_and_keeps_what_is_gone(self):
        self.out.mkdir(parents=True)
        gone = str(utc_day("2026-08-01"))
        (self.out / "tokens.json").write_text(json.dumps({"hours": {
            gone: {"m": {MODEL: [1, 2, 3, 4, 1, 0.5]}, "s": ["dddddddd"]},
            HOUR: {"m": {MODEL: [1, 8, 2, 3, 1, 0.1]}, "s": ["aaaaaaaa"]}}}))
        (self.out / "tokens-state.json").write_text(json.dumps({"v": cli.VERSION, "files": {}, "seen": ["x", "msg_1"]}))
        self.write_log(self.logs / "s.jsonl", reply("msg_1", TS, out=8), reply("msg_1", TS, out=3661))
        self.run_cli("--rebuild")
        hours = self.tally()["hours"]
        self.assertEqual(hours[gone]["m"][MODEL][:5], [1, 2, 3, 4, 1], "deleted log's tally survives")
        self.assertEqual(hours[HOUR]["m"][MODEL][1], 3661, "output corrected from the log")
        self.assertIn("x", self.state()["seen"])
        backups = list((self.out / "archive").glob("backup-rebuild-*/tokens.json"))
        self.assertEqual(len(backups), 1, "the old numbers are copied first")
        self.assertEqual(json.loads(backups[0].read_text())["hours"][HOUR]["m"][MODEL][1], 8)

    def test_rebuild_takes_the_logs_price_over_a_stored_guess(self):
        self.write_log(self.logs / "s.jsonl", reply("msg_1", TS, out=70))
        self.run_cli()
        right = self.tally()["hours"][HOUR]["m"][MODEL][5]
        state = self.state()
        state["tally"]["hours"][HOUR]["m"][MODEL][5] = right + 1
        for rows in state["sessions"].values():
            rows[HOUR][1] = right + 1
        (self.out / "tokens-state.json").write_text(json.dumps(state))
        self.run_cli("--rebuild")
        self.assertEqual(self.tally()["hours"][HOUR]["m"][MODEL][5], right)
        self.assertEqual([rows[HOUR][1] for rows in self.state()["sessions"].values()], [right])

    def test_rebuild_adds_a_new_reply_to_an_hour_whose_older_log_is_gone(self):
        self.out.mkdir(parents=True)
        (self.out / "tokens.json").write_text(json.dumps({"hours": {
            HOUR: {"m": {MODEL: [1, 100, 2, 3, 1, 0.1]}, "s": ["dddddddd"]}}}))
        (self.out / "tokens-state.json").write_text(json.dumps({"v": cli.VERSION, "files": {}, "seen": ["gone-reply"]}))
        self.write_log(self.logs / "s.jsonl", reply("msg_new", TS, out=50))
        for _ in range(2):  # and a second rebuild changes nothing
            self.run_cli("--rebuild")
            m = self.tally()["hours"][HOUR]["m"][MODEL]
            self.assertEqual(m[1], 150)
            self.assertEqual(m[4], 2)

    def test_rebuild_keeps_buddy_use_its_ledger_no_longer_holds(self):
        self.out.mkdir(parents=True)
        agent = self.home / "agent"
        agent.mkdir()
        self.env["BUDDY_AGENT_DIR"] = str(agent)
        (agent / "usage.jsonl").write_text(json.dumps({"kind": "chat", "at": "2026-10-20T09:30:00", "models": {
            "claude-haiku-5-5": [1, 2, 3, 4, 0]}}) + "\n")
        kept = {"m": {"claude-haiku-5-5": [10, 20, 30, 40, 5, 0.5]}, "k": {"quip": [100, 0.5]}, "n": 5}
        (self.out / "tokens.json").write_text(json.dumps({"hours": {}, "buddy": {"100": kept}}))
        (self.out / "tokens-state.json").write_text(json.dumps({"v": cli.VERSION, "files": {}, "seen": [], "buddy_offset": 9}))
        self.run_cli("--rebuild")
        buddy = self.tally()["buddy"]
        self.assertEqual(buddy["100"]["m"]["claude-haiku-5-5"][:4], [10, 20, 30, 40])
        self.assertEqual(len(buddy), 2, "and the ledger's own hour is there too")

    def test_a_log_with_strange_lines_is_still_read(self):
        path = self.logs / "s.jsonl"
        strange = ['["assistant", "usage"]', '"assistant usage"', '{"type": "assistant", "usage": 1, "message": []}',
                   json.dumps(reply(12345, TS)), json.dumps(reply("msg_bad", TS, out="many"))]
        path.write_text("\n".join(strange) + "\n" + json.dumps(reply("msg_1", TS, out=70)) + "\n")
        self.run_cli()
        self.assertEqual(self.tally()["hours"][HOUR]["m"][MODEL][:5], [1, 70, 2, 3, 1])

    def test_tallies_it_cannot_read_are_left_alone(self):
        self.out.mkdir(parents=True)
        (self.out / "tokens.json").write_text('{"hours": {"1": {"m"')
        (self.out / "tokens-state.json").write_text(json.dumps({"v": cli.VERSION, "files": {}, "seen": ["x"]}))
        self.write_log(self.logs / "s.jsonl", reply("msg_1", TS))
        r = subprocess.run(["/usr/bin/python3", CLI], env=self.env, capture_output=True)
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual((self.out / "tokens.json").read_text(), '{"hours": {"1": {"m"', "a broken file isn't overwritten")
        self.assertEqual(self.state()["seen"], ["x"])

    def test_two_runs_at_once_leave_whole_files(self):
        self.write_log(self.logs / "s.jsonl", *[reply("msg_%d" % i, TS, out=i) for i in range(400)])
        runs = [subprocess.Popen(["/usr/bin/python3", CLI], env=self.env, stdout=subprocess.DEVNULL) for _ in range(4)]
        for run in runs:
            self.assertEqual(run.wait(), 0)
        self.assertEqual(self.tally()["hours"][HOUR]["m"][MODEL][4], 400)
        self.assertEqual(list(self.out.glob("*.tmp")), [])

    def test_an_older_state_upgrades_itself_once(self):
        self.out.mkdir(parents=True)
        log = self.logs / "s.jsonl"
        self.write_log(log, reply("msg_1", TS, out=8), reply("msg_1", TS, out=3661))
        size = log.stat().st_size
        (self.out / "tokens.json").write_text(json.dumps({"hours": {HOUR: {"m": {MODEL: [1, 8, 2, 3, 1, 0.1]}, "s": []}}}))
        (self.out / "tokens-state.json").write_text(json.dumps({"files": {str(log): size}, "seen": []}))
        self.run_cli()
        self.assertEqual(self.tally()["hours"][HOUR]["m"][MODEL][1], 3661)
        self.assertEqual(self.state()["v"], cli.VERSION)
        self.run_cli()
        self.assertEqual(len(list((self.out / "archive").glob("backup-rebuild-*"))), 1)
        self.assertEqual(self.tally()["hours"][HOUR]["m"][MODEL][4], 1, "not counted twice")

    def test_a_first_run_has_nothing_to_back_up(self):
        self.write_log(self.logs / "s.jsonl", reply("msg_1", TS))
        self.run_cli()
        self.assertEqual(list(self.out.glob("archive/backup-*")), [])

    def test_a_scan_spanning_two_runs_tops_up(self):
        log = self.logs / "s.jsonl"
        now = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime())
        self.write_log(log, reply("msg_1", now, out=8))
        self.run_cli()
        with open(log, "a") as f:
            f.write(json.dumps(reply("msg_1", now, out=900)) + "\n")
        self.run_cli()
        row = next(iter(self.tally()["hours"].values()))
        self.assertEqual(row["m"][MODEL][1], 900)
        self.assertEqual(row["m"][MODEL][4], 1)

    def test_desktop_cowork_logs_are_read_apart_from_claude_codes(self):
        cowork = (self.home / "Library" / "Application Support" / "Claude" / "local-agent-mode-sessions" /
                  "org" / "user" / "local_1" / ".claude" / "projects" / "-outputs" / "s.jsonl")
        self.write_log(cowork, reply("msg_9", TS, out=40))
        self.write_log(cowork.parent.parent.parent.parent / "audit.jsonl", reply("msg_9", TS, out=40))
        self.run_cli()
        t = self.tally()
        self.assertEqual(t["hours"], {})
        self.assertEqual(t["desktop"][HOUR]["m"][MODEL][:5], [1, 40, 2, 3, 1])

    def test_import_a_folder_marks_its_hours_recovered(self):
        backup = self.home / "backup"
        self.write_log(backup / "sessions" / "x" / "s.jsonl", reply("msg_1", TS, out=8), reply("msg_1", TS, out=70))
        self.run_cli("--import", str(backup))
        row = self.tally()["hours"][HOUR]
        self.assertEqual(row["r"], 1)
        self.assertEqual(row["m"][MODEL][1], 70)
        self.run_cli("--import", str(backup))
        self.assertEqual(self.tally()["hours"][HOUR]["m"][MODEL][4], 1, "a second import adds nothing")
        self.assertTrue(list(self.out.glob("archive/backup-import-*/tokens.json")))

    def test_importing_again_after_a_rebuild_adds_nothing(self):
        now = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime())
        self.write_log(self.logs / "s.jsonl", reply("msg_1", now, out=10))
        backup = self.home / "backup"
        self.write_log(backup / "s.jsonl", reply("msg_1", now, out=100))
        self.run_cli()
        self.run_cli("--import", str(backup))
        self.run_cli("--rebuild")
        self.run_cli("--import", str(backup))
        self.assertEqual(next(iter(self.tally()["hours"].values()))["m"][MODEL][1], 100)

    def test_import_skips_replies_already_counted(self):
        self.write_log(self.logs / "s.jsonl", reply("msg_1", TS, out=70))
        self.run_cli()
        backup = self.home / "backup"
        self.write_log(backup / "s.jsonl", reply("msg_1", TS, out=70))
        self.run_cli("--import", str(backup))
        row = self.tally()["hours"][HOUR]
        self.assertEqual(row["m"][MODEL][4], 1)
        self.assertNotIn("r", row)

    def test_import_a_tar_from_stdin_reads_numbers_only(self):
        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode="w") as tar:
            body = (json.dumps(reply("msg_1", TS, out=70)) + "\n").encode()
            info = tarfile.TarInfo("old/sessions/s.jsonl")
            info.size = len(body)
            tar.addfile(info, io.BytesIO(body))
        self.run_cli("--import", "-", stdin=buf.getvalue())
        self.assertEqual(self.tally()["hours"][HOUR]["m"][MODEL][1], 70)
        self.assertEqual(sorted(p.name for p in self.home.iterdir() if p.name not in (".claude", "Library", "tasks")), [])

    def saved_cfg(self, session, cost=7.5, model="claude-opus-4-8[1m]"):
        return {"projects": {"/work": {"lastSessionId": session, "lastCost": cost, "lastModelUsage": {model: {
            "inputTokens": 10, "outputTokens": 20, "cacheCreationInputTokens": 30,
            "cacheReadInputTokens": 40, "costUSD": cost}}}}}

    def prompts_file(self, session, stamp):
        (self.home / ".claude" / "history.jsonl").write_text(
            json.dumps({"display": "not kept", "timestamp": stamp * 1000, "sessionId": session}) + "\n")

    def test_a_saved_session_total_lands_on_its_first_prompt(self):
        stamp = utc_day("2026-06-25") + 7200
        self.prompts_file("eeeeeeee-5555", stamp)
        backup = self.home / "backup"
        backup.mkdir()
        (backup / ".claude.json").write_text(json.dumps(self.saved_cfg("eeeeeeee-5555")))
        self.run_cli("--history")
        self.run_cli("--history", "--import", str(backup))
        self.run_cli("--history", "--import", str(backup))
        row = self.tally()["hours"][str(stamp)]
        self.assertEqual(row["r"], 1)
        self.assertEqual(row["m"]["claude-opus-4-8"], [10, 20, 30, 40, 0, 7.5])
        self.assertIn("eeeeeeee", row["s"])

    def test_history_import_dates_saved_totals_on_the_first_run(self):
        stamp = utc_day("2026-06-25") + 7200
        self.prompts_file("eeeeeeee-5555", stamp)
        backup = self.home / "backup"
        backup.mkdir()
        (backup / ".claude.json").write_text(json.dumps(self.saved_cfg("eeeeeeee-5555")))
        first = self.run_cli("--history", "--import", str(backup))
        self.assertEqual(first["imported"]["session_totals"], 1)
        self.assertEqual(self.tally()["hours"][str(stamp)]["m"]["claude-opus-4-8"], [10, 20, 30, 40, 0, 7.5])
        second = self.run_cli("--history", "--import", str(backup))
        self.assertEqual(second["imported"]["session_totals"], 0)

    def test_a_saved_total_is_skipped_when_the_sessions_replies_are_in(self):
        self.prompts_file("aaaaaaaa-1111-2222", utc_day("2026-10-20"))
        self.write_log(self.logs / "s.jsonl", reply("msg_1", TS, out=70))
        backup = self.home / "backup"
        backup.mkdir()
        (backup / ".claude.json").write_text(json.dumps(self.saved_cfg("aaaaaaaa-1111-2222")))
        self.run_cli("--history")
        self.run_cli("--history", "--import", str(backup))
        self.assertEqual(self.tally()["hours"][HOUR]["m"].keys(), {MODEL})
        self.assertEqual(len(self.tally()["hours"]), 1)

    def test_a_saved_total_stays_out_of_a_day_that_is_already_whole(self):
        # a resumed session keeps its replies under its earlier id, so the id alone can't tell
        self.prompts_file("eeeeeeee-5555", utc_day("2026-10-20") + 3600)
        self.write_log(self.logs / "s.jsonl", reply("msg_1", TS, out=70))
        backup = self.home / "backup"
        backup.mkdir()
        (backup / ".claude.json").write_text(json.dumps(self.saved_cfg("eeeeeeee-5555")))
        self.run_cli("--history")
        self.run_cli("--history", "--import", str(backup))
        self.assertEqual(list(self.tally()["hours"]), [HOUR])

    def test_a_saved_total_stays_out_of_a_day_claude_codes_totals_cover(self):
        stamp = utc_day("2026-09-04") + 3600
        self.prompts_file("eeeeeeee-5555", stamp)
        (self.home / ".claude" / "stats-cache.json").write_text(json.dumps({
            "dailyModelTokens": [{"date": "2026-09-04", "tokensByModel": {MODEL: 500}}],
            "dailyActivity": [{"date": "2026-09-04", "messageCount": 3, "sessionCount": 1, "toolCallCount": 0}]}))
        backup = self.home / "backup"
        backup.mkdir()
        (backup / ".claude.json").write_text(json.dumps(self.saved_cfg("eeeeeeee-5555")))
        self.run_cli("--history")
        self.run_cli("--history", "--import", str(backup))
        self.assertEqual(self.tally()["hours"], {})

    def test_a_saved_total_can_join_a_day_only_a_backup_has_filled(self):
        self.prompts_file("eeeeeeee-5555", utc_day("2026-10-20") + 3600)
        backup = self.home / "backup"
        self.write_log(backup / "s.jsonl", reply("msg_1", TS, out=70))
        (backup / ".claude.json").write_text(json.dumps(self.saved_cfg("eeeeeeee-5555")))
        self.run_cli("--history")
        self.run_cli("--history", "--import", str(backup))
        self.assertEqual(len(self.tally()["hours"]), 2)

    def test_a_saved_session_with_no_numbers_leaves_no_empty_hour(self):
        self.prompts_file("eeeeeeee-5555", utc_day("2026-06-25") + 3600)
        backup = self.home / "backup"
        backup.mkdir()
        (backup / ".claude.json").write_text(json.dumps(
            {"projects": {"/work": {"lastSessionId": "eeeeeeee-5555", "lastCost": 0, "lastModelUsage": {}}}}))
        self.run_cli("--history")
        self.run_cli("--history", "--import", str(backup))
        self.assertEqual(self.tally()["hours"], {}, "an empty row would hide a day with no numbers")

    def test_replies_found_after_a_saved_total_are_not_added_on_top(self):
        stamp = utc_day("2026-06-25") + 7200
        self.prompts_file("eeeeeeee-5555", stamp)
        saved, logs = self.home / "saved", self.home / "logs-backup"
        saved.mkdir()
        (saved / ".claude.json").write_text(json.dumps(self.saved_cfg("eeeeeeee-5555")))
        self.write_log(logs / "s.jsonl", reply("msg_7", "2026-06-25T02:30:00.000Z", out=900, session="eeeeeeee-5555"))
        self.run_cli("--history")
        self.run_cli("--history", "--import", str(saved))
        before = self.tally()["hours"]
        self.run_cli("--history", "--import", str(logs))
        self.assertEqual(self.tally()["hours"], before)

    def test_a_saved_total_with_no_date_is_left_out(self):
        backup = self.home / "backup"
        backup.mkdir()
        (backup / ".claude.json").write_text(json.dumps(self.saved_cfg("ffffffff-6666")))
        self.run_cli("--history", "--import", str(backup))
        self.assertEqual(self.tally()["hours"], {})

    def test_task_sessions_are_shown_apart_and_not_added_on_top(self):
        task = self.home / "tasks" / "one"
        task.mkdir(parents=True)
        (task / "task.json").write_text(json.dumps({"session_id": "aaaaaaaa-1111-2222"}))
        self.write_log(self.logs / "s.jsonl", reply("msg_1", TS, out=70),
                       reply("msg_2", TS, out=5, session="bbbbbbbb-3333"))
        self.run_cli()
        t = self.tally()
        self.assertEqual(t["tasks"][HOUR][:3][0], 1 + 70 + 2 + 3)
        self.assertEqual(t["tasks"][HOUR][3], ["aaaaaaaa"])
        self.assertEqual(t["hours"][HOUR]["m"][MODEL][1], 75, "hours still hold every session once")
        self.assertEqual(t["buddy"], {}, "a task session isn't Buddy's own use")



class LineCountTest(unittest.TestCase):
    """Claude Code before 2.1.354 counted every log line in /stats; its old totals are scaled down."""

    def setUp(self):
        self.ct = load_cli()

    def line(self, key, out):
        return {"type": "assistant", "timestamp": "2026-07-28T10:00:00.000Z", "sessionId": "s1",
                "message": {"id": key, "model": MODEL, "usage": {"input_tokens": 1_000_000, "output_tokens": out}}}

    def test_every_line_and_every_reply_are_counted_apart(self):
        hours, lines = {}, {}
        raw = [json.dumps(self.line("reply-1", n)).encode() for n in (10, 10, 40)]
        self.ct.scan_log(raw, hours, set(), {}, {}, lines=lines)
        self.assertEqual(lines["2026-07-28"][MODEL], [3_000_060, 1_000_040])
        row = next(iter(hours.values()))["m"][MODEL]
        self.assertEqual(sum(row[:4]), 1_000_040)

    def test_factor_is_measured_and_bounded(self):
        over = self.ct.line_factor({"d": {"a": [5_000_000, 2_000_000], "b": [90_000_000, 2_000_000], "c": [10, 10]}})
        self.assertEqual(over("a"), 2.5)
        self.assertEqual(over("b"), self.ct.LINE_COUNT_MAX)
        self.assertEqual(over("c"), over("never seen"))
        self.assertEqual(self.ct.line_factor({})("a"), self.ct.LINE_COUNT_DEFAULT)

    def view(self, days, lines, **src):
        base = {"days": days, "life": {}}
        base.update(src)
        return self.ct.archive_view({"stats": {"x": base}, "prompts": {}, "messages": 0}, {}, lines)

    def tokens(self, view, day):
        return sum(sum(row[:4]) for row in view["days"][day]["m"].values())

    def test_old_totals_come_down_and_corrected_ones_stay(self):
        lines = {"2026-08-01": {MODEL: [4_000_000, 2_000_000]}}
        view = self.view({"2026-07-01": {"t": {MODEL: 1000}, "a": [1, 1, 0]},
                          "2026-07-02": {"t": {MODEL: 1000}, "a": [1, 1, 0], "c": [MODEL]}}, lines)
        self.assertAlmostEqual(self.tokens(view, "2026-07-01"), 500, delta=3)
        self.assertAlmostEqual(self.tokens(view, "2026-07-02"), 1000, delta=3)

    def test_a_day_the_logs_cover_whole_is_left_to_the_logs(self):
        lines = {"2026-07-28": {MODEL: [4_000_000, 2_000_000]}, "2026-07-29": {MODEL: [100, 50]}}
        days = {d: {"t": {MODEL: 4_000_000}, "a": [1, 1, 0]} for d in lines}
        view = self.view(days, lines)
        self.assertEqual(view["days"]["2026-07-28"]["m"], {})
        self.assertAlmostEqual(self.tokens(view, "2026-07-29"), 2_000_000, delta=3)

    def test_a_corrected_cache_may_lower_a_total_once_but_pruned_logs_may_not(self):
        keep = self.ct.keep_total
        self.assertEqual(keep(None, 10, False, True), (10, True))
        self.assertEqual(keep(300, 140, False, True), (140, True))   # fixed Claude Code recounted it
        self.assertEqual(keep(300, 300, False, True), (300, False))  # logs gone: still the old kind
        self.assertEqual(keep(300, 20, False, True), (300, False))   # far too low: its logs were pruned
        self.assertEqual(keep(140, 300, True, False), (140, True))   # an older Claude Code can't inflate it again
        self.assertEqual(keep(140, 160, True, True), (160, True))
        self.assertEqual(keep(300, 320, False, False), (320, False))

    def test_fixed_cache_is_recognised(self):
        self.assertFalse(self.ct.counts_replies({"version": 5}))
        self.assertTrue(self.ct.counts_replies({"version": 6}))
        self.assertTrue(self.ct.counts_replies({"version": 5, "countedBefore": "2026-12-01"}))

    def test_a_rescan_keeps_the_fuller_count(self):
        old = {"d1": {MODEL: [30, 10]}, "d2": {MODEL: [30, 10]}}
        self.assertEqual(self.ct.merge_lines(old, {"d2": {MODEL: [50, 20]}}),
                         {"d1": {MODEL: [30, 10]}, "d2": {MODEL: [50, 20]}})

    def test_version_two_prices_new_models_without_repeating_the_sonnet_correction(self):
        def state(done):
            rows = {"claude-opus-5-6": [1_000_000, 0, 0, 0, 1, 0], "claude-sonnet-5-5": [0, 0, 0, 1_000_000, 1, 0.2]}
            return {"v": 2, "prices": done, "files": {}, "seen": [], "tally": {"hours": {"1000": {"m": rows, "s": []}}}}
        s = state(2)
        self.assertTrue(self.ct.valid_state(s))
        self.ct.reprice_state(s)
        rows = s["tally"]["hours"]["1000"]["m"]
        self.assertEqual(rows["claude-opus-5-6"][5], 4.0)
        self.assertEqual(rows["claude-sonnet-5-5"][5], 0.2)
        self.assertEqual(s["prices"], self.ct.PRICE_VERSION)

if __name__ == "__main__":
    unittest.main()
