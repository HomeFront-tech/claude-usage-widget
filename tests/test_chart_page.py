"""The usage window's counting, words and demo boundary, exercised with Node on a stand-in page."""
import json
import os
import shutil
import subprocess
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

PAGE = (Path(__file__).resolve().parent.parent / "chart.html").read_text(encoding="utf-8")
NOW = datetime(2025, 12, 3, 12, tzinfo=timezone.utc).timestamp()
SCRIPT = PAGE.rsplit("<script>", 1)[1].rsplit("</script>", 1)[0]


# The page writes HTML text into a few elements: enough of a browser to keep that text and send clicks.
HARNESS = r"""
const assert = require("assert");
const NOW = Date.UTC(2025, 11, 3, 12) / 1000;
Date.now = () => NOW * 1000;
const els = {}, on = {};
function el(id = "") {
  return {id, style:{}, dataset:{}, hidden:false, className:"", textContent:"", innerHTML:"", scrollTop:0,
    offsetWidth:200, offsetHeight:80, clientWidth:1200, focus() {}, getBoundingClientRect:() => ({left:0, top:0})};
}
globalThis.document = {getElementById:id => els[id] || (els[id] = el(id)), querySelectorAll:() => [], activeElement:null,
  addEventListener(type, fn) { on[type] = fn; }};
globalThis.innerHeight = 1000;
globalThis.window = {innerWidth:1280, innerHeight:1000, addEventListener() {}};
globalThis.localStorage = {getItem:key => saved[key], setItem:(key, value) => saved[key] = value};
globalThis.setInterval = () => {};
const timers = [];
globalThis.setTimeout = (fn, delay) => { timers.push({fn, delay}); return timers.length; };
globalThis.clearTimeout = () => {};
const messages = [];
window.webkit = {messageHandlers:{chart:{postMessage:msg => messages.push(msg)}}};
const plain = html => html.replace(/<[^>]*>/g, "\u0001").replace(/&#(\d+);/g, (_, n) => String.fromCharCode(n))
  .replace(/\u0001+/g, "|").trim();
const html = () => els.page.innerHTML, text = () => plain(html());
const hero = () => plain(/<div class="hero">(.*?)<small>/s.exec(html())[1]).replace(/\|/g, "");
const factIn = (name, part = 1) => { // [value, line under it] of a labelled figure
  const m = new RegExp("<div><span>" + name + "</span><b[^>]*>(.*?)</b>(?:<small>(.*?)</small>)?").exec(html());
  return m ? plain(m[part] || "") : undefined; };
const kind = name => { const m = new RegExp("<span>" + name + "<small>.*?<em>(.*?)</em>").exec(html()); return m && plain(m[1]); };
const cells = () => [...html().matchAll(/<tr[^>]*>(.*?)<\/tr>/gs)].map(r => [...r[1].matchAll(/<t[dh][^>]*>(.*?)<\/t[dh]>/gs)]
  .map(c => plain(c[1]).replace(/\|/g, "")));
const bare = s => s.replace(/^[≥≈]/, "");
const go = (p, more = {}) => { page = p; if (more.period) period = more.period; if (more.metric) metric = more.metric; render(); };
const sample = (t, v, reset = NOW + 3600, name = "Current session") => ({t, v:{[name]:v}, r:{[name]:reset}});
const hour = (t, id = "session-a", partial = false) => ({t, m:{"claude-sonnet-4-5":[100,20,30,40,1,.005]}, s:[id], r:partial});
"""


@unittest.skipUnless(shutil.which("node"), "node isn't installed")
class ChartPage(unittest.TestCase):
    def run_js(self, source, tz=None):
        result = subprocess.run(["node", "-e", source], capture_output=True, text=True, timeout=30,
                                env=dict(os.environ, TZ=tz or "UTC"))
        self.assertEqual(result.returncode, 0, result.stderr)

    def page(self, checks, init=None, saved=None, tz=None):
        data = {"points": [], "current": {}, "tokens": {}, "demo": False}
        data.update(init or {})
        script = SCRIPT.replace("/*__INIT__*/null", json.dumps(data))
        self.run_js("const saved = " + json.dumps(saved or {}) + ";\n" + HARNESS + script + checks, tz=tz)

    def test_ended_limit_is_never_the_default_but_can_be_looked_at(self):
        self.page(r"""
points = [sample(NOW - 86400, 12), sample(NOW - 600, 21, NOW + 86400, "Week · all models"),
  sample(NOW, 22, NOW + 86400, "Week · all models")];
current = {fetched_at:NOW, limits:[{label:"Week · all models", pct:22, resets_at:NOW + 86400}]};
go("limits");
assert.equal(series, "Week · all models");
assert.deepEqual(seriesNames(), ["Week · all models", "Current session"]);
assert(text().includes("No longer reported by Claude"));
act("limit", "Current session");
assert.equal(series, "Current session");
assert(text().includes("Session, ended Dec 2"));
assert.equal(factIn("Used"), undefined);
window.onPoint(sample(NOW, 5), {fetched_at:NOW, limits:[{label:"Current session", pct:5, resets_at:NOW+3600}]});
assert(!seriesStates().get("Current session").ended);
assert.equal(factIn("Used"), "5%");
// Six hours exactly isn't ended, and presence in current.limits takes precedence.
points = [sample(NOW-21600, 1), sample(NOW, 2, NOW+86400, "Week · all models")];
current = {limits:[]};
assert(!seriesStates().get("Current session").ended);
points[0].t--;
assert(seriesStates().get("Current session").ended);
current.limits = [{label:"Current session", pct:1}];
assert(!seriesStates().get("Current session").ended);
""", saved={"series": "Current session"})

    def test_speed_uses_elapsed_time_and_one_window(self):
        self.page(r"""
const S = "Current session", rate = () => recentRate(NOW, S);
series = S; current = {fetched_at:NOW, limits:[{label:S, pct:70, resets_at:NOW+3600}]};
points = [sample(NOW-21600, 10), sample(NOW, 70)];
assert.equal(rate().perHour, 10); // six hours, not one
go("limits"); assert.equal(factIn("Speed"), "10.0% an hour"); assert.equal(factIn("Speed", 2), "over the last 6 hours");
// Use the newest point at/before the lookback, rather than the oldest history.
points = [sample(NOW-7200, 1), sample(NOW-3900, 7), sample(NOW-3300, 9), sample(NOW, 20)];
assert.equal(rate().seconds, 3900); assert.equal(rate().perHour, 12);
// Regular five-minute checks; reset jitter still describes one window.
points = Array.from({length:13}, (_,i)=>sample(NOW-3600+i*300, 10+i, NOW+3600+(i%2)*30));
assert.equal(rate().perHour, 12); assert.equal(rate().seconds, 3600);
render(); assert.equal(factIn("Speed", 2), "over the last hour");
points = [sample(NOW-1800, 10), sample(NOW, 16)];
assert.equal(rate().perHour, 12); render(); assert.equal(factIn("Speed", 2), "over the last 30 min");
points[0].t++; assert.equal(rate(), null);
points = [sample(NOW-3600, 90, NOW-60), sample(NOW, 10)]; assert.equal(rate(), null); // reset between
points = [sample(NOW-3600, 10, NOW+7200), sample(NOW, 20)]; assert.equal(rate(), null);
points = [sample(NOW-3600, 10, 0), sample(NOW, 20, 0)]; assert.equal(rate(), null); // no identity
points = [sample(NOW, 20)]; assert.equal(rate(), null);
points = [sample(NOW-3600, 20), sample(NOW, 10)]; assert.equal(rate().perHour, 0); // server correction
points = [sample(NOW-4501, 10), sample(NOW-901, 20)]; assert.equal(rate(), null);
""")

    def test_weekly_speed_includes_the_night(self):
        self.page(r"""
series = "Week · all models";
const reset = NOW+72*3600, start = NOW-(14+8+.25)*3600;
current = {fetched_at:NOW, limits:[{label:series, pct:58.6, resets_at:reset}]};
points = Array.from({length:169}, (_,i)=>sample(start+i*300, 48+10*i/168, reset, series));
points.push(...Array.from({length:4}, (_,i)=>sample(NOW-900+i*300, 58+.2*i, reset, series)));
const rate = recentRate(NOW, series);
assert.equal(rate.seconds, 22.25*3600);
assert(Math.abs(rate.perHour-10.6/22.25)<1e-9);
go("limits"); assert.equal(factIn("At this speed"), "About 93% by then");
points = [sample(NOW-7200, 10, reset, series), sample(NOW, 12, reset, series)];
assert.equal(recentRate(NOW, series).perHour, 1);
points[0].t++; assert.equal(recentRate(NOW, series), null);
render(); assert.equal(factIn("At this speed"), "–"); assert.equal(factIn("Speed", 2), "Not enough recent checks");
""")

    def test_limit_that_will_fill_up_says_when(self):
        self.page(r"""
series = "Current session"; const reset = NOW+3*3600;
current = {fetched_at:NOW, limits:[{label:series, pct:80, resets_at:reset}]};
points = [sample(NOW-3600, 60, reset), sample(NOW, 80, reset)];
go("limits"); assert.equal(factIn("At this speed"), "Full by Wed 1:00 PM".replace("Wed 1:00 PM", dayClock(NOW+3600)));
assert.equal(LW.aim.t, NOW+3600); assert(LW.aim.full);
current.limits[0].pct = 100; points[1].v[series] = 100; render(); assert(text().includes("Used up"));
""")

    def test_windows_split_on_resets_and_gaps_are_dashed(self):
        self.page(r"""
series = "Current session";
const r1 = NOW-10*3600, r2 = NOW+3600, at = (t, v, r) => sample(t, v, r);
points = [at(r1-4*3600, 5, r1), at(r1-4*3600+300, 6, r1+20), at(r1-60, 40, r1), at(r1+600, 0, 0),
  at(NOW-3*3600, 3, r2), at(NOW-600, 31, r2), at(NOW, 35, r2)];
current = {fetched_at:NOW, limits:[{label:series, pct:35, resets_at:r2}]};
let all = limitWindows(series);
assert.deepEqual(all.map(w => w.peak), [40, 35]); assert.deepEqual(all.map(w => w.floor), [false, false]);
go("limits");
assert.equal(LW.from, r2-5*3600); assert.equal(LW.to, r2);
const paths = [...html().matchAll(/<path d="([^"]*)" stroke="var\(--full-ok\)" stroke-width="([\d.]+)"/g)];
assert.equal(paths.find(p => p[2]==="1.5")[1].split("M").length-1, 1); // one stretch without checks
assert.equal(paths.find(p => p[2]==="2.5")[1].split("M").length-1, 2); // solid line on both sides of it
// The last check came well before the window ended: a floor, said with ≥.
points = [at(r1-4*3600, 5, r1), at(r1-3*3600, 40, r1), at(NOW, 35, r2)];
assert.deepEqual(limitWindows(series).map(w => w.floor), [true, false]);
render(); assert(html().includes("≥40%")); assert(TIPS.past(0).includes("may have gone higher"));
""")

    def test_old_numbers_say_so_and_recover(self):
        self.page(r"""
series = "Current session"; page = "limits";
points = [sample(NOW-1800,10),sample(NOW,11)];
current = {fetched_at:NOW-901, limits:[{label:series,pct:11,resets_at:NOW+3600}]};
render();
assert.equal(els.fresh.className, "old"); assert(els.fresh.textContent.startsWith("Last checked "));
assert.equal(outlook(current.limits[0], NOW)[0], "");
current.fetched_at = NOW; render();
assert.equal(els.fresh.className, ""); assert(els.fresh.textContent.startsWith("Updated "));
assert.equal(outlook(current.limits[0], NOW)[0], "About 13% by then");
current.limits[0].resets_at = NOW-1; render();
assert(text().includes("Just reset")); assert(!/class="top".*?11%/.test(html()));
assert.equal(untilText(NOW,NOW), "reset passed");
assert(!staleAt(NOW-900,NOW)); assert(staleAt(NOW-901,NOW));
delete current.fetched_at; render(); assert.equal(els.fresh.textContent,"Not checked yet");
tokHours=[hour(NOW)]; tokMeta={updated:NOW-7200}; go("tokens"); assert(text().includes("last read 2 hr ago"));
tokMeta={updated:NOW}; render(); assert(!text().includes("ago"));
""")

    def test_billing_end_is_exclusive_and_the_plan_falls_back(self):
        self.page(r"""
current = {};
billing = normBilling({charges:[
  {date:"2025-10-01",from:"2025-10-01",to:"2025-11-01",plan:"Standard",amount:10},
  {date:"2025-11-01",from:"2025-11-01",to:"2025-12-01",plan:"Expanded",amount:20}]});
assert.equal(planOn(localDay("2025-11-01")-1).plan,"Standard");
assert.equal(planOn(localDay("2025-11-01")).plan,"Expanded");
assert.equal(planOn(localDay("2025-12-01")),null);
billing = normBilling({charges:[{date:"2025-03-08",to:"2025-03-10",plan:"Standard"}]});
assert(planOn(localDay("2025-03-10")-1)); assert.equal(planOn(localDay("2025-03-10")),null);
current = {plan:"max"}; assert.equal(planOn(NOW).plan,"Max · from Claude");
tokHours=[hour(NOW)]; go("history");
assert(TK.bars.every(b=>b.plan)); assert.equal(factIn("Plan"),"Max · from Claude"); assert.equal(factIn("Plan",2),"");
assert.equal(cells().find(r=>r[0]==="Dec 2025")[2],"–");
billing = normBilling({charges:[{date:"2025-12-01",to:"2026-01-01",plan:"Max 5x",amount:100}]}); render();
assert.equal(factIn("Plan"),"Max 5x"); assert.equal(factIn("Plan",2),"Renews Jan 1"); assert(text().includes("$100.00 paid in 1 payment"));
""")

    def test_live_plan_does_not_fill_receipt_lapses(self):
        self.page(r"""
current = {plan:"max"};
billing = normBilling({charges:[
  {date:"2025-09-01",to:"2025-09-14",plan:"Max 5x",amount:10},
  {date:"2025-11-01",to:"2025-12-01",plan:"Max 5x",amount:10}]});
for (const d of ["2025-08-01","2025-09-14","2025-10-01"]) assert.equal(planOn(localDay(d)),null);
assert.equal(planOn(localDay("2025-12-01")).plan,"Max · from Claude");
tokHours=[hour(localDay("2025-08-01")),hour(NOW)]; go("history");
assert.equal(cells().find(r=>r[0]==="Sep 2025")[1],"Max 5x · 13 of 30 days");
assert.equal(cells().find(r=>r[0]==="Aug 2025")[1],"None");
billing=normBilling({charges:[{date:"2025-09-01",to:"2025-12-01",plan:"Expanded"},{date:"2025-10-01",to:"2025-11-01",plan:"Standard"}]});
assert(!planOn(localDay("2025-11-15")).inferred); // the latest coverage end wins
""")

    def test_check_interval_sets_gaps_and_staleness(self):
        self.page(r"""
const S="Current session";
current={fetched_at:NOW,limits:[{label:S,pct:20,resets_at:NOW+3600}]};
for (const cadence of [undefined,300,600,900,1800,0,-1,"bad"]) {
  INIT.cadence=cadence;
  const seconds=typeof cadence==="number" && cadence>0 ? cadence : 300, stale=Math.max(900,3*seconds);
  assert.equal(gapAfter(),Math.max(1800,2.5*seconds));
  assert(!staleAt(NOW-stale,NOW)); assert(staleAt(NOW-stale-1,NOW));
  points=[sample(NOW-stale-3600,10),sample(NOW-stale,20)];
  assert(recentRate(NOW,S)); points[1].t--; assert.equal(recentRate(NOW,S),null);
}
INIT.cadence=600; points=[sample(NOW,1)]; go("limits"); assert(text().includes("checks every 10 minutes"));
""")

    def test_code_cowork_both_and_neither(self):
        self.page(r"""
page="tokens"; period="today";
for (const [code, desktop, expected] of [[[],[hour(NOW)],190],[[hour(NOW)],[],190],[[hour(NOW)],[hour(NOW)],380]]) {
  tokHours=code; tokDesktop=desktop; render();
  assert.equal(sum4(TK.totals),expected); assert.equal(hero(),String(expected)); assert(html().includes('class="cols"'));
}
tokHours=[]; tokDesktop=[]; for (const p of ["tokens","overview"]) { go(p); assert(text().includes("No Claude Code or Cowork logs found")); }
tokDesktop=[hour(NOW-10*86400)]; go("tokens"); assert(text().includes("Nothing in this period"));
go("overview"); assert(text().includes("Nothing yet today"));
""")

    def test_history_counts_each_session_once_plus_daily_only_estimates(self):
        self.page(r"""
tokHours=[hour(localDay("2024-12-31")+43200), hour(localDay("2025-01-01")+43200), hour(NOW,"session-b")];
archive = {days:{"2025-02-01":{m:{},a:[0,4,0]}, "2025-01-01":{m:{},a:[0,9,0]}}};
go("history");
assert.equal(TK.sessionTotal,6); // two known ids + four daily-only; January's stats aren't added to its known id
assert.equal(factIn("Sessions"),"≈6"); assert.equal(cells().at(-1)[4],"≈6");
archive={}; render(); assert.equal(factIn("Sessions"),"2");
archive={days:{"2025-01-01":{m:{"claude-sonnet-4-5":[999,0,0,0,1,1]},a:[0,9,0]}}};
render(); assert.equal(TK.sessionTotal,2); // replaced token totals keep the hour's session
""")

    def test_partial_hours_mark_only_their_own_period(self):
        self.page(r"""
tokHours=[hour(NOW,"session-a",true),hour(NOW-86400*10,"session-b")]; go("tokens",{period:"today"});
assert(TK.partial); assert(hero().startsWith("≥")); assert(factIn("API value").startsWith("≥"));
assert(text().includes("≥ means at least"));
go("tokens",{metric:"cost"}); assert(hero().startsWith("≥"));
tokHours[0].r=false; tokHours[1].r=true; tokHours=[...tokHours]; render();
assert(!TK.partial); assert(!hero().startsWith("≥")); assert(!text().includes("≥ means at least"));
go("tokens",{period:"all"}); assert(TK.partial);
""")

    def test_very_long_histories(self):
        self.page(r"""
tokHours=Array.from({length:180000},(_,i)=>hour(NOW-i*3600));
const h=buildHistory(); assert.equal(h.totals[0],180000*100); assert.equal(h.sessionTotal,1);
const a=buildTokens("all"); assert.equal(a.totals[0],180000*100); assert.equal(a.bk.size,7*86400);
tokHours=tokHours.slice(0,24*300); go("tokens",{period:"all"}); assert(html().includes("Busiest week"));
assert(TIPS.tokens(3).includes("Week of ")); go("history"); assert(TK.bars.length>=300);
""")

    def test_demo_draws_every_page_with_fresh_limits(self):
        self.page(r"""
for (const next of ["overview","tokens","limits","history"]) { go(next); assert(text().includes("Demo data")); assert(!/NaN|undefined|Infinity/.test(html()), next); }
assert.equal(current.fetched_at,NOW); assert.equal(els.fresh.textContent,"Demo data");
for (const w of TOKEN_WINDOWS) for (const m of METRICS) { go("tokens",{period:w.k,metric:m.k}); assert(tableExport.rows.length); assert(!/NaN|undefined|Infinity/.test(html())); }
""", init={"demo": True})

    def test_tiny_values_stay_visible(self):
        self.page(r"""
assert.equal(money(0),"$0.00"); assert.equal(money(.0001),"<$0.01"); assert.equal(money(.0099),"<$0.01"); assert.equal(money(.01),"$0.01");
tokHours=[hour(NOW)]; go("tokens",{period:"today"}); assert.equal(cells()[1].at(-1),"<$0.01");
""")

    def test_all_time_reaches_back_to_cowork_only_days(self):
        self.page(r"""
const row = (days, tokens) => ({t: NOW-days*86400, m:{"claude-sonnet-4-5":[tokens,0,0,0,1,0]}, s:[]});
tokHours = [row(3, 10)]; tokDesktop = [row(70, 20), row(40, 30)];
let r = buildTokens("all"); assert.equal(r.totals[0], 60); assert(r.bk.starts[0] <= NOW-70*86400);
tokHours = []; r = buildTokens("all"); assert.equal(r.totals[0], 50);
""")

    def test_every_total_matches_an_independent_count(self):
        now = int(datetime(2025, 12, 3, 12, tzinfo=timezone.utc).timestamp())
        # Reviewer p2 and p6 shapes, plus a UTC archive day on the local month edge.
        hours = [{"t": now - 2 * 86400 + (i - 4) * 3600,
                  "m": {"model-a": [100, 50, 200, 1000, 7, .01]}, "s": ["a" + str(i)]}
                 for i in range(10)]
        hours += [{"t": now - 86400 - 12 * 3600 + i * 3600,
                   "m": {"model-b": [10, 10, 10, 70, 2, .01]}, "s": ["b" + str(i)]}
                  for i in range(24)]
        hours += [{"t": now - 3600, "m": {"model-a": [100, 50, 200, 1000, 3, .01]}, "s": ["today"]},
                  {"t": now - 80 * 86400, "m": {"model-a": [5, 6, 7, 8, 1, .001]}, "s": []},
                  {"t": now - 3 * 86400 + 10 * 3600,
                   "m": {"model-a": [10, 20, 30, 40, 2, .01]}, "s": ["edge"]}]
        desktop = [{"t": now - 86400, "m": {"desktop": [11, 12, 13, 14, 1, .02]}, "s": []}]
        days = {"2025-12-01": {"m": {"model-a": [1500, 700, 3000, 20000, 0, .3]}, "e": 1},
                "2025-12-02": {"m": {"model-b": [400, 400, 400, 2800, 0, .4]}, "e": 1},
                "2025-11-30": {"m": {"model-a": [200, 200, 200, 400, 0, .2]}, "e": 1}}
        records = hours + desktop
        for date, daily in days.items():
            start = int(datetime.fromisoformat(date).replace(tzinfo=timezone.utc).timestamp())
            logged = {}
            for row in hours:
                if start <= row["t"] < start + 86400:
                    for model, values in row["m"].items():
                        acc = logged.setdefault(model, [0] * 6)
                        for i, value in enumerate(values):
                            acc[i] += value
            if sum(sum(v[:4]) for v in logged.values()) < .99 * sum(sum(v[:4]) for v in daily["m"].values()):
                rest = {model: [max(0, v - logged.get(model, [0] * 6)[i]) if i != 4 else 0
                                for i, v in enumerate(values)] for model, values in daily["m"].items()}
                records.append({"t": start + 43200, "m": rest})
        for zone, offset in [("UTC", 0), ("America/Phoenix", -7), ("Australia/Brisbane", 10)]:
            local = datetime.fromtimestamp(now, timezone(timedelta(hours=offset)))
            midnight = local.replace(hour=0, minute=0, second=0)
            first = min(row["t"] for row in records)
            bounds = {"today": midnight.timestamp(), "7d": (midnight - timedelta(days=6)).timestamp(),
                      "month": midnight.replace(day=1).timestamp(), "30d": (midnight - timedelta(days=29)).timestamp(),
                      "all": first}
            expected = {}
            for key, start in bounds.items():
                total = [0] * 6
                for row in records:
                    if start <= row["t"] <= now:
                        for values in row["m"].values():
                            for i, value in enumerate(values):
                                total[i] += value
                expected[key] = {"from": start, "totals": total}
            checks = "const fixture=" + json.dumps({"hours": hours, "desktop": desktop, "days": days}) + ";\n"
            checks += "const expected=" + json.dumps(expected) + ";\n"
            checks += r"""
page="tokens"; tokHours=fixture.hours; tokDesktop=fixture.desktop; archive={days:fixture.days};
for (const hidden of [false,true]) for (const [key, want] of Object.entries(expected)) {
  hideCacheReads=hidden; period=key;
  const tokens=want.totals.slice(0,4).reduce((a,b)=>a+b,0)-(hidden?want.totals[3]:0);
  for (const m of ["tokens","cost","output","replies"]) {
    metric=m; render();
    assert.equal(TK.from,want.from);
    TK.totals.forEach((v,i)=>assert(Math.abs(v-want.totals[i])<1e-9, key+" field "+i));
    const total=m==="tokens" ? tokens : want.totals[m==="cost"?5:m==="output"?1:4];
    assert.equal(bare(hero()),m==="cost"?money(total):big(total));
    for (const [i,label] of ["Input","Output","Cache write","Cache read"].entries())
      if (i<3 || !hidden) assert.equal(bare(kind(label)),big(want.totals[i])); else assert.equal(kind(label),null);
    assert.equal(bare(factIn("Replies")),big(want.totals[4])); assert.equal(bare(factIn("API value")),money(want.totals[5]));
    const column={tokens:"Tokens",cost:"API value",output:"Output",replies:"Replies"}[m];
    assert(Math.abs(tableExport.rows.reduce((n,r)=>n+r[tableExport.headers.indexOf(column)],0)-total)<1e-9);
    assert(Math.abs(TK.bars.reduce((n,b)=>n+b.total,0)-total)<1e-9);
  }
  go("overview");
  if (key==="today") assert.equal(bare(hero()),big(tokens));
  else assert(html().includes(`data-val="${key}"`) && new RegExp(`data-val="${key}"><span>[^<]*</span><b>[≥≈]?${big(tokens).replace(".","\\.")}</b><small>[≥≈]?${money(want.totals[5]).replace(/[.$]/g,"\\$&")} API value`).test(html()), key);
  page="tokens";
}
"""
            with self.subTest(zone=zone):
                self.page(checks, tz=zone)

    def test_remainders_preserve_hours_replies_and_sessions(self):
        for zone, probe in [("UTC", "p2"), ("Australia/Brisbane", "p6")]:
            self.page("const probe=" + json.dumps(probe) + ";" + r"""
const y=Math.floor(NOW/86400)*86400-86400;
const p2=probe==="p2", row=p2?[100,50,200,1000,7,.01]:[10,10,10,70,2,.01];
tokHours=Array.from({length:p2?10:24},(_,i)=>({t:y+(i+(p2?8:0))*3600,m:{model:row},s:["s"+i]}));
tokHours.push({t:NOW-3600,m:{model:p2?[100,50,200,1000,3,.01]:row},s:["today"]});
const daily=p2?[1500,700,3000,20000,0,.3]:[400,400,400,2800,0,.4];
archive={days:{"2025-12-02":{m:{model:daily},e:1}}};
const original=JSON.stringify(archive), data=tokenData();
const full=aggregateTokens({from:y,to:y+86400-.001},data,METRICS[0],data.slots);
for (const k of [0,1,2,3,5]) assert(Math.abs(full.totals[k]-daily[k])<1e-9);
assert.equal(full.totals[4],p2?70:48); assert.equal(full.sessions.size,p2?10:24);
assert(!full.partial); assert(full.costEstimated); assert.equal(JSON.stringify(archive),original);
page="tokens";
if (!p2) {
  period="today"; metric="tokens"; render();
  assert(TK.partial); assert(hero().startsWith("≥"));
  const inside=tokHours.filter(h=>h.t>=TK.from&&h.t<=TK.to);
  assert.equal(TK.totals[4],inside.reduce((n,h)=>n+h.m.model[4],0));
  assert.equal(TK.sessions.size,inside.length);
  assert.equal(TK.bars.filter(b=>b.total).length,inside.length);
  assert.equal(TK.bars.reduce((n,b)=>n+b.sess.size,0),inside.length);
}
go("tokens",{period:"7d",metric:"replies"});
assert.equal(TK.totals[4],p2?73:50); assert(!hero().startsWith("≈"));
// Remainders are per model and field, clamped at zero, and don't mutate source arrays.
tokHours=[{t:y,m:{a:[90,20,0,0,4,.1],b:[5,0,0,0,2,.01]},s:[]}];
archive={days:{"2025-12-02":{m:{a:[80,40,50,300,0,.5],c:[3,4,5,6,0,.02]},e:1}}};
const rest=historyRecords().recs.find(r=>r.src==="stats");
assert.deepEqual(rest.m.a,[0,20,50,300,0,.4]);
assert.deepEqual(rest.m.c,[3,4,5,6,0,.02]);
assert(historyRecords().recs.some(r=>r.m.b));
""", tz=zone)

    def test_history_monthly_allocation_stays_unchanged_at_timezone_edges(self):
        for zone in ["UTC", "America/Phoenix", "Australia/Brisbane"]:
            self.page(r"""
const edge=Date.UTC(2025,10,30)/1000;
tokHours=[{t:edge+23*3600,m:{a:[10,20,30,40,7,.01]},s:["edge"]},
  {t:NOW,m:{a:[1,2,3,4,1,.001]},s:["today"]}];
archive={days:{"2025-11-30":{m:{a:[100,200,300,400,0,.1]},e:1}}};
go("history");
// This entire daily row belongs to November in all three zones.
const november=TK.months.find(m=>new Date(m.t*1000).getMonth()===10);
const december=TK.months.find(m=>new Date(m.t*1000).getMonth()===11);
assert.deepEqual(november.tok,[100,200,300,400,0,.1]);
assert.deepEqual(december.tok,[1,2,3,4,1,.001]);
assert.equal(TK.promptTotal,0); assert.equal(TK.sessionTotal,2);
assert.equal(november.sessions,new Date((edge+23*3600)*1000).getMonth()===10?1:0);
assert.equal(december.sessions,new Date((edge+23*3600)*1000).getMonth()===10?1:2);
assert.equal(tableExport.rows.find(r=>r[2].startsWith("Nov"))[7],1000);
assert.equal(tableExport.rows.find(r=>r[2].startsWith("Dec"))[7],10);
assert.equal(tableExport.rows.at(-1)[7],1010);
""", tz=zone)

    def test_comparison_needs_a_fully_recorded_time_before(self):
        self.page(r"""
const row=(n)=>({t:NOW-n*86400,m:{model:[10,20,30,40,1,.01]},s:[]});
tokHours=Array.from({length:25},(_,i)=>row(i)); tokDesktop=Array.from({length:91},(_,i)=>row(i));
go("tokens",{period:"30d",metric:"tokens"});
assert(!TK.fullPrev); assert.equal(compare(TK),""); assert.equal(factIn("Found in cache",2),"");
tokDesktop=[]; tokHours=Array.from({length:40},(_,i)=>row(i)); render(); assert(!TK.fullPrev); assert.equal(compare(TK),"");
tokHours=Array.from({length:91},(_,i)=>row(i)); render();
assert(TK.fullPrev); assert(text().includes("the 30 days before"));
for (const [key,span] of [["today","12 hours"],["7d","7 days"],["month","3 days"]]) { go("tokens",{period:key}); assert(TK.fullPrev); }
const T=(now,before,key="7d")=>({M:METRICS[0],totals:[now,0,0,0,0,0],prevTotal:before,fullPrev:true,key,from:NOW-7*86400,to:NOW});
assert.equal(compare(T(150,100)),"50% more than the 7 days before"); assert.equal(compare(T(50,100)),"50% less than the 7 days before");
assert.equal(compare(T(100,100)),"Same as the 7 days before"); assert.equal(compare(T(500,100)),"5.0 times the 7 days before");
assert.equal(compare(T(25,100)),"4.0 times less than the 7 days before"); assert.equal(compare(T(3000,100)),"");
""")

    def test_daily_totals_mark_only_what_they_estimate(self):
        self.page(r"""
page="tokens"; period="7d"; tokHours=[hour(NOW-86400)];
archive={days:{"2025-12-02":{m:{"claude-sonnet-4-5":[1000,200,300,400,0,.2]},e:1}}};
for (const m of ["tokens","output","replies"]) {
  metric=m; render();
  for (const label of ["Input","Output","Cache write","Cache read"]) assert(kind(label).startsWith("≈"));
  assert(!factIn("Replies").startsWith("≈")); assert.equal(hero().startsWith("≈"),m==="output");
  const row=cells()[1]; assert(!row[1].startsWith("≈"));
  for (const i of [2,3,4,5]) assert(row[i].startsWith("≈")); assert(!row[6].startsWith("≈"));
}
hideCacheReads=true; go("tokens",{metric:"tokens"}); assert(hero().startsWith("≈"));
assert(html().includes('title="Share of tokens without cache reads"'));
go("history"); for (const r of cells().slice(1)) if (r[6]!=="–") assert(r[6].startsWith("≈"));
""")

    def test_records_are_the_real_bests(self):
        self.page(r"""
const at=(d,h=12)=>{const x=new Date(NOW*1000);x.setHours(h,0,0,0);x.setDate(x.getDate()-d);return x.getTime()/1000;};
const H=(t,tok,cost,replies,ids)=>({t,m:{"claude-opus-5-6":[tok,0,0,0,replies,cost]},s:ids});
tokHours=[H(at(9),900,1,4,["a"]), H(at(5),300,9,2,["a","b","c"]), H(at(4,9),500,2,30,["a"]), H(at(4,10),450,2,1,["b"]), H(at(3),1,0,1,["a"])];
archive={}; go("history");
const get=()=>Object.fromEntries(records(tokenData()).map(r=>[r.k,r]));
let r=get();
assert.equal(r.tokens.value,"950"); assert.equal(r.tokens.when,fullDay(at(4))); // two hours of one day beat one big hour
assert.equal(r.hour.value,"900"); assert.equal(r.cost.value,"$9.00"); assert.equal(r.sessions.value,"3"); assert.equal(r.replies.value,"31");
assert.equal(r.run.value,"3 days"); assert(!r.run.when.includes("still")); assert(!r.prompts);
assert(html().includes("Most sessions in a day")); page="overview"; render(); assert(html().includes("Your records"));
// an estimated day can't win; a daily total can, marked as about for its value
const iso=(d)=>new Date(at(d)*1000).toISOString().slice(0,10);
archive={days:{[iso(20)]:{m:{x:[99999,0,0,0,0,99]},e:2},[iso(15)]:{m:{x:[5000,0,0,0,0,50]},a:[0,12,0]}}}; render(); r=get();
assert.equal(r.tokens.value,"5.0K"); assert.equal(r.cost.value,"≈$50.00"); assert.equal(r.sessions.value,"≈12");
tokHours=[H(at(1),1,1,1,["a"]),H(at(0,0),7e4,1,1,["a"])]; archive={}; render(); r=get();
assert.equal(r.tokens.when,"Today"); assert(r.run.when.includes("still going"));
tokHours=[]; assert.deepEqual(records(tokenData()),[]);
""")

    def test_overview_totals_are_worked_out_once(self):
        self.page(r"""
tokHours=[hour(NOW),hour(NOW-86400)]; page="overview";
const original=aggregateTokens; let calls=0; aggregateTokens=(...a)=>{calls++;return original(...a);};
render(); assert.equal(calls,9); calls=0; render(); assert.equal(calls,4); // two charts, each with the time before
calls=0; hideCacheReads=true; render(); assert.equal(calls,9);
calls=0; tokHours=[...tokHours,hour(NOW-3600)]; render(); assert.equal(calls,9);
""")

    def test_data_blocks_are_parsed_and_a_broken_line_is_skipped(self):
        # chart.lua leaves tokens and points out of INIT and fills these blocks instead
        script = SCRIPT.replace("/*__INIT__*/null", json.dumps({"demo": False, "current": {}}))
        blocks = r"""
document.getElementById("tokensData").textContent='{"hours":{"1764763200":{"m":{"claude-opus-5-6":[1,2,3,4,1,0.5]},"s":["a\\u003cb"]}}}';
document.getElementById("pointsData").textContent='{"t":5,"v":{"Current session":7}}\n{"t":6,"v":{bad}}\n{"t":9,"v":{"Curre';
"""
        self.run_js("const saved = {};\n" + HARNESS + blocks + script + r"""
assert.equal(points.length,1); assert.equal(points[0].v["Current session"],7);
assert.equal(tokHours.length,1); assert.equal(tokHours[0].s[0],"a<b");
""")

    def test_limit_cards_show_use_clock_and_reset(self):
        self.page(r"""
const list=[...html().matchAll(/<button class="card limit ([^"]*)".*?<\/button>/gs)];
assert.equal(list.length,3);
assert(list[0][0].includes("width:24%")); assert(list[0][0].includes("left:80.0%")); assert(plain(list[0][0]).includes("Resets in 1 hr 0 min"));
assert.equal(list[1][1],"hot"); assert(list[1][0].includes("left:50.0%"));
assert(plain(list[1][0]).includes("Resets ")); assert(!plain(list[1][0]).includes("Resets in"));
assert(plain(list[2][0]).includes("Just reset")); assert(!list[2][0].includes("60%")); assert(!list[2][0].includes("<u"));
act("limit","Week · all models"); assert.equal(page,"limits"); assert.equal(series,"Week · all models"); assert.equal(saved.series,series);
current={}; go("overview"); assert(!html().includes("card limit"));
""", init={"current": {"limits": [
            {"label": "Current session", "pct": 24, "severity": "normal", "resets_at": NOW + 3600},
            {"label": "Week · all models", "pct": 93, "severity": "normal", "resets_at": NOW + 3.5 * 86400},
            {"label": "Week · Fable", "pct": 60, "severity": "normal", "resets_at": NOW - 5}]}})

    def test_family_colours_stay_put_whatever_the_ranking(self):
        self.page(r"""
const h=(id,n)=>({m:{[id]:[n,0,0,0,1,0]}});
const a=modelSlots([h("claude-opus-5-6",1),h("claude-opus-5-5",900),h("claude-sonnet-5-6",5),h("claude-mythos-5-2",3)]);
const b=modelSlots([h("claude-opus-5-6",900),h("claude-opus-5-5",1),h("claude-sonnet-5-6",5),h("claude-mythos-5-2",3)]);
assert.deepEqual(a.map,b.map);
assert.equal(a.map["claude-opus-5-6"].slot,"--opus-0"); assert.equal(a.map["claude-opus-5-5"].slot,"--opus-1");
assert.equal(a.map["claude-mythos-5-2"].slot,"--mythos-0");
assert.deepEqual(Object.keys(a.map),["claude-opus-5-6","claude-opus-5-5","claude-sonnet-5-6","claude-mythos-5-2"]);
""")

    def test_local_windows_dst_edges_and_old_saved_ranges(self):
        self.page(r"""
assert.equal(period,"30d"); // the old window's 1M
const data=tokenData();
for (const date of ["2025-03-09T12:00:00-06:00","2025-11-02T12:00:00-07:00","2025-01-01T12:00:00-07:00"]) {
  const now=Date.parse(date)/1000;
  const today=tokenBounds("today",now,data), month=tokenBounds("month",now,data);
  assert.equal(new Date(today.from*1000).getHours(),0);
  assert.equal(new Date(month.from*1000).getDate(),1);
  assert.equal(new Date(month.from*1000).getHours(),0);
  const week=tokenBounds("7d",now,data), thirty=tokenBounds("30d",now,data);
  assert.equal(week.bk.starts.length,7); assert.equal(thirty.bk.starts.length,30);
  for (const t of week.bk.starts) assert.equal(new Date(t*1000).getHours(),0);
  assert.equal(week.bk.indexOf(week.from-1),-1); assert.equal(week.bk.indexOf(now+1),-1);
  const before=tokenBounds("7d",now+86400,data);
  if (date.includes("03-09")) assert(before.bk.starts.some((t,i,a)=>i && t-a[i-1]===23*3600));
  if (date.includes("11-02")) assert(before.bk.starts.some((t,i,a)=>i && t-a[i-1]===25*3600));
}
const bounds=tokenBounds("today",NOW,data);
tokHours=[hour(bounds.from-3600),hour(bounds.from),hour(NOW),hour(NOW+3600)];
assert.equal(buildTokens("today").totals[0],200);
""", saved={"range":"1M"}, tz="America/Denver")
        self.page('assert.equal(period,"month"); assert(hideCacheReads);',
                  saved={"range":"ALL","tokenWindow":"month","hideCacheReads":"true"})

    def test_leaving_cache_reads_out(self):
        self.page(r"""
const long="claude-a-very-long-neutral-model-name"; page="tokens"; period="today";
tokHours=[{t:NOW,m:{"heavy-cache":[1,2,3,9000,1,1],[long]:[100,200,300,0,3,5],"zero-b":[0,0,0,0,0,0],"zero-a":[0,0,0,0,0,0]},s:[]}];
render(); assert.equal(tokenRows(TK)[0][0],"heavy-cache"); assert(html().includes('aria-checked="true"'));
const cost=TK.totals[5]; act("cache");
assert(hideCacheReads); assert.equal(saved.hideCacheReads,"true"); assert(html().includes('aria-checked="false"'));
assert.equal(TK.bars.reduce((n,b)=>n+b.total,0),606); assert.equal(TK.totals[5],cost);
assert(text().includes("tokens without cache reads")); assert(text().includes("not out of API value"));
assert(!tableExport.headers.includes("Cache read")); assert.equal(tokenRows(TK)[0][0],long);
act("metric","cost"); assert.equal(tokenRows(TK)[0][0],long);
assert.deepEqual(tokenRows(TK).slice(-2).map(r=>r[0]),["zero-a","zero-b"]);
assert.equal(tableExport.rows[0][tableExport.headers.indexOf("Share")],5/6*100);
assert(html().includes(`title="${long}"`));
tokHours=[{t:NOW,m:{"zero-b":[1,0,0,0,1,0],"zero-a":[1,0,0,0,1,0]},s:[]}]; render();
assert.equal(tableExport.rows[0][tableExport.headers.indexOf("Share")],null); assert(!html().includes("NaN"));
""")

    def test_cache_share_and_price_use_raw_tokens_and_a_complete_time_before(self):
        self.page(r"""
page="tokens"; period="today";
const from=tokenBounds("today",NOW,tokenData()).from, span=NOW-from;
tokHours=[hour(from-span-3600),{t:from-3600,m:{"model":[10,30,20,70,1,.00013]},s:[]},{t:NOW,m:{"model":[20,40,40,140,1,.00048]},s:[]}];
render(); assert(TK.fullPrev);
assert.equal(factIn("Found in cache"),"70%"); assert.equal(factIn("Found in cache",2),"Same as before");
assert.equal(factIn("Price per million"),"$2.00"); assert.equal(factIn("Price per million",2),"$1.00 more than before");
hideCacheReads=true; render(); assert.equal(factIn("Price per million"),"$2.00"); assert.equal(factIn("Found in cache"),"70%");
tokHours=tokHours.slice(1); render(); assert(!TK.fullPrev); assert.equal(factIn("Price per million",2),"");
tokHours=[hour(from-span-3600),...tokHours]; tokHours[1].r=true; render(); assert(!TK.fullPrev);
const base={totals:[20,40,40,140,1,.00048],previous:{totals:[19.2,40,39.2,141.6,1,.0004752]},fullPrev:true};
assert.deepEqual(efficiencyStats(base),[["Found in cache","70%","0.8% less than before"],["Price per million","$2.00","$0.02 more than before"]]);
base.previous.totals=[20,40,40,140,1,.0004799]; assert.equal(efficiencyStats(base)[1][2],"Same as before");
base.totals=[0,0,0,0,0,0]; assert.deepEqual(efficiencyStats(base).map(r=>r[1]),["–","–"]);
""")

    def test_copy_tables_raw_safe_visible_data_and_confirmation(self):
        self.page(r"""
page="tokens"; period="today";
tokHours=[{t:NOW,m:{"=danger\tmodel\nα":[101,20,30,40,1,.00512345]},s:["private-session"],r:true}];
render(); act("copy");
assert.equal(messages.length,1); assert.equal(messages[0].type,"copy");
const copied=messages[0].text;
const parsed=copied.split("\n").map(r=>r.split("\t"));
assert.deepEqual(parsed[1],tableExport.headers);
assert.equal(parsed[2][parsed[1].indexOf("Tokens")],"191");
assert.equal(parsed[2][parsed[1].indexOf("API value")],"0.00512345");
assert.equal(cells()[1][6],"≥191"); assert.equal(cells()[1][7],"100%");
assert(parsed.every(row=>row===parsed[0]||row.length===parsed[1].length));
assert(copied.startsWith("unit\ttokens; US$ at list prices"));
assert(copied.includes("Window start\tWindow end\tModel"));
assert(copied.includes("'"+"=danger model α")); assert(copied.includes("0.00512345"));
assert(copied.includes("2025-12-03T00:00:00.000Z"));
assert(copied.includes("≥ partial")); assert(!copied.includes("private-session"));
assert.equal(els.copy.textContent,"Copied"); assert.equal(timers.at(-1).delay,2000);
timers.at(-1).fn(); assert.equal(els.copy.textContent,"Copy table");
for (const value of ["=SUM(1)","+cmd","-cmd","@cmd"]) assert(tsvCell(value).startsWith("'"));
for (const value of [-12,2.125,"-12.2","+1e3"]) assert(!tsvCell(value).startsWith("'"));
page="history";
billing=normBilling({currency:"US$",charges:[{date:"2025-12-01",to:"2026-01-01",plan:"@Example",amount:12.345}]});
render(); act("copy");
const history=messages.at(-1).text;
assert(history.includes("'@Example")); assert(history.includes("12.345"));
assert(history.includes("0.00512345")); assert(history.includes("All time"));
assert(history.includes("≥ partial")); assert(!history.includes("private-session"));
assert.equal(tableExport.rows.length,TK.months.length+1);
go("limits"); assert(!html().includes("Copy table"));
""")

    def test_names_from_logs_and_billing_cannot_add_markup(self):
        self.page(r"""
const bad='x"><img src=q onerror=alert(1)>';
tokHours=[{t:NOW,m:{[bad]:[10,20,30,40,1,.01]},s:["s"]}];
points=[sample(NOW-600,5,NOW+3600,bad),sample(NOW,9,NOW+3600,bad)];
current={fetched_at:NOW,plan:bad,limits:[{label:bad,pct:9,resets_at:NOW+3600}],breakdown:[{name:bad,pct:50}]};
billing=normBilling({currency:"$",charges:[{date:"2025-12-01",plan:bad,amount:1}],events:[{date:"2025-12-02",text:bad}]});
for (const p of ["overview","tokens","limits","history"]) { go(p,{period:"7d"}); assert(!html().includes("<img"),p); }
for (const [name,tip] of Object.entries(TIPS)) if (name!=="line") for (let i=0;i<200;i++) { let out=""; try { out=tip(i); } catch (e) { break; } assert(!out.includes("<img"),name); }
""")

    def test_choices_are_remembered_and_bad_ones_ignored(self):
        self.page(r"""
assert.equal(page,"overview"); assert.equal(period,"7d"); assert.equal(metric,"tokens");
tokHours=[hour(NOW)]; act("metric","cost"); act("open","30d"); assert.equal(page,"tokens"); assert.equal(period,"30d"); assert.equal(metric,"tokens");
assert.deepEqual([saved.page,saved.period,saved.metric],["tokens","30d","tokens"]);
act("page","history"); act("hmetric","prompts"); assert.equal(saved.hmetric,"prompts");
const before=html(); act("constructor","x"); assert.equal(html(),before);
on.click({target:{closest:()=>({dataset:{act:"page",val:"limits"}})}}); assert.equal(page,"limits");
on.keydown({key:"Escape"}); assert.deepEqual(messages.at(-1),{type:"close"});
assert.equal(window.onVisible(true),1); assert.equal(window.onVisible(false),1);
""", saved={"page": "moon", "period": "nope", "metric": "x", "hmetric": "y"})

    def test_demo_ignores_live_sample(self):
        handler = next(line for line in SCRIPT.splitlines() if line.startswith("window.onPoint ="))
        self.run_js('''
const assert = require("assert");
const window = {}, INIT = {demo:true}, points = [];
const obj = v => v;
let current = {plan:"demo"}, rendered = 0;
function render() { rendered++; }
''' + handler + '''
window.onPoint({t:123, v:{session:98}, r:{}}, {plan:"real"});
assert.equal(points.length, 0);
assert.equal(current.plan, "demo");
assert.equal(rendered, 0);
INIT.demo = false;
window.onPoint({t:123, v:{session:98}, r:{}}, {plan:"real"});
assert.equal(points.length, 1);
assert.equal(current.plan, "real");
assert.equal(rendered, 1);
''')

    def test_the_window_draws_its_own_top(self):
        self.assertEqual(PAGE.count("<!--__FRAME__-->"), 1)
        for word in ("candle", "canvas", "padding-top: 32px"):
            self.assertNotIn(word, PAGE)


if __name__ == "__main__":
    unittest.main()
