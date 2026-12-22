"""Chart aggregation and the page-side demo boundary, exercised with Node."""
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


# Canvas calls and table-driven geometry are recorded without a browser or live data.
HARNESS = r"""
const assert = require("assert");
const NOW = Date.UTC(2025, 11, 3, 12) / 1000;
Date.now = () => NOW * 1000;
const paint = [];
const context = new Proxy({
  measureText(text) { return {width: String(text).length * 6}; },
}, {get(target, key) {
  if (key in target) return target[key];
  return (...args) => paint.push({op:key, args, font:target.font, color:target.strokeStyle});
}, set(target, key, value) { target[key] = value; return true; }});
const els = {};
function el(id = "") {
  return {id, children:[], style:{}, hidden:false, className:"", listeners:{},
    set textContent(value) { this.children = value === "" ? [] : [String(value)]; },
    get textContent() { return this.children.map(c => typeof c === "string" ? c : c.textContent).join(""); },
    append(...values) { this.children.push(...values); },
    appendChild(value) { this.append(value); return value; },
    insertRow() { return this.appendChild(el()); }, insertCell() { return this.appendChild(el()); },
    attributes:{}, setAttribute(k, v) { this.attributes[k] = String(v); }, addEventListener(type, fn) { this.listeners[type] = fn; },
    get clientWidth() { return 900; },
    get clientHeight() {
      // Final table content and footer wrapping both affect the flex plot height.
      return 500 - (els.table && !els.table.hidden ? Math.min(180, els.table.textContent.length) : 0)
        - (els.foot && els.foot.textContent.length > 100 ? 20 : 0);
    },
    getBoundingClientRect() { return {left:0, top:0, width:this.clientWidth, height:this.clientHeight}; },
    getContext() { return context; }, offsetWidth:200, offsetHeight:80,
  };
}
globalThis.document = {getElementById:id => els[id] || (els[id] = el(id)),
  createElement:() => el(), documentElement:{}, addEventListener() {}};
globalThis.window = {devicePixelRatio:2, addEventListener() {}};
globalThis.getComputedStyle = () => ({getPropertyValue:name => name});
globalThis.localStorage = {getItem:key => saved[key], setItem:(key, value) => saved[key] = value};
globalThis.setInterval = () => {};
const timers = [];
globalThis.setTimeout = (fn, delay) => { timers.push({fn, delay}); return timers.length; };
globalThis.clearTimeout = () => {};
const messages = [];
window.webkit = {messageHandlers:{chart:{postMessage:msg => messages.push(msg)}}};
const stats = () => Object.fromEntries(els.stats.children.filter(c => typeof c !== "string")
  .map(c => c.children.map(n => n.textContent)));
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

    def test_ended_series_default_manual_inspection_and_return(self):
        self.page(r"""
view = "limits"; range = "ALL";
points = [sample(NOW - 86400, 12), sample(NOW - 600, 21, NOW + 86400, "Week · all models"),
  sample(NOW, 22, NOW + 86400, "Week · all models")];
current = {fetched_at:NOW, limits:[{label:"Week · all models", pct:22, resets_at:NOW + 86400}]};
render();
assert.equal(series, "Week · all models");
assert.deepEqual(seriesNames(), ["Week · all models", "Current session"]);
const endedTab = els.sub.children.find(c => typeof c !== "string" && c.textContent.startsWith("Session"));
assert(endedTab.textContent.includes("ended"));
endedTab.onclick();
assert.equal(series, "Current session");
assert(els.price.textContent.startsWith("ended "));
assert.equal(els.chg.textContent, "");
assert.equal(stats()["At this pace"], "–");
assert(els.empty.textContent.includes("This series has ended"));
assert(!els.foot.textContent.includes("one every"));
window.onPoint(sample(NOW, 5), {fetched_at:NOW, limits:[{label:"Current session", pct:5, resets_at:NOW+3600}]});
assert(!seriesStates().get("Current session").ended);
assert.equal(els.price.textContent, "5%");
// Six hours exactly isn't ended, and presence in current.limits takes precedence.
points = [sample(NOW-21600, 1), sample(NOW, 2, NOW+86400, "Week · all models")];
current = {limits:[]};
assert(!seriesStates().get("Current session").ended);
points[0].t--;
assert(seriesStates().get("Current session").ended);
current.limits = [{label:"Current session", pct:1}];
assert(!seriesStates().get("Current session").ended);
""", saved={"series": "Current session"})

    def test_endpoint_rates_use_elapsed_time_and_one_reset_window(self):
        self.page(r"""
series = "Current session";
current = {fetched_at:NOW, limits:[{label:series, pct:70, resets_at:NOW+3600}]};
points = [sample(NOW-21600, 10), sample(NOW, 70)];
assert.equal(recentRate(NOW).perHour, 10); // B-02: six hours, not one
quote(build()); assert.equal(stats().Rate, "10.0 pts/hr over 6 h");
assert.equal(build().candles.reduce((n,c) => n+c.burn,0), 0);
// Use the newest point at/before the lookback, rather than the oldest history.
points = [sample(NOW-7200, 1), sample(NOW-3900, 7), sample(NOW-3300, 9), sample(NOW, 20)];
assert.equal(recentRate(NOW).seconds, 3900);
assert.equal(recentRate(NOW).perHour, 12);
// Regular five-minute checks; reset jitter still describes one window.
points = Array.from({length:13}, (_,i)=>sample(NOW-3600+i*300, 10+i, NOW+3600+(i%2)*30));
assert.equal(recentRate(NOW).perHour, 12);
assert.equal(recentRate(NOW).seconds, 3600);
quote(build()); assert.equal(stats().Rate, "12.0 pts/hr over 1 h");
points = [sample(NOW-1800, 10), sample(NOW, 16)];
assert.equal(recentRate(NOW).perHour, 12);
quote(build()); assert.equal(stats().Rate, "12.0 pts/hr over 30 min");
points[0].t++; assert.equal(recentRate(NOW), null);
points = [sample(NOW-3600, 90, NOW-60), sample(NOW, 10)];
assert.equal(recentRate(NOW), null); // reset between endpoints
points = [sample(NOW-3600, 10, NOW+7200), sample(NOW, 20)];
assert.equal(recentRate(NOW), null);
points = [sample(NOW-3600, 10, 0), sample(NOW, 20, 0)];
assert.equal(recentRate(NOW), null); // legacy checks without identity
points = [sample(NOW, 20)]; assert.equal(recentRate(NOW), null);
points = [sample(NOW-3600, 20), sample(NOW, 10)];
assert.equal(recentRate(NOW).perHour, 0); // server correction, no reset
points = [sample(NOW-4501, 10), sample(NOW-901, 20)];
assert.equal(recentRate(NOW), null);
""")

    def test_weekly_endpoint_pace_includes_overnight_gap(self):
        self.page(r"""
series = "Week · all models";
const reset = NOW+72*3600, start = NOW-(14+8+.25)*3600;
current = {fetched_at:NOW, limits:[{label:series, pct:58.6, resets_at:reset}]};
points = Array.from({length:169}, (_,i)=>sample(start+i*300, 48+10*i/168, reset, series));
points.push(...Array.from({length:4}, (_,i)=>sample(NOW-900+i*300, 58+.2*i, reset, series)));
const rate = recentRate(NOW);
assert.equal(rate.seconds, 22.25*3600);
assert(Math.abs(rate.perHour-10.6/22.25)<1e-9);
quote(build()); assert.equal(stats()["At this pace"], "93% at reset");
assert.equal(stats().Rate, "0.5 pts/hr over 22.3 h");
points = [sample(NOW-7200, 10, reset, series), sample(NOW, 12, reset, series)];
assert.equal(recentRate(NOW).perHour, 1);
points[0].t++; assert.equal(recentRate(NOW), null);
quote(build()); assert.equal(stats()["At this pace"], "not enough recent checks");
""")

    def test_limit_gaps_split_candles_and_average_and_have_hover_span(self):
        self.page(r"""
view = "limits"; range = "1M"; series = "Current session";
current = {fetched_at:NOW, limits:[{label:series, pct:35, resets_at:NOW+3600}]};
points = [sample(NOW-10*3600, 5), sample(NOW-10*3600+300, 6),
  sample(NOW-2*3600, 30), sample(NOW-2*3600+300, 31), sample(NOW,35)];
render();
const split = B.candles.find(c => c.parts.length > 1);
assert(split);
assert.equal(split.parts[1].o, 30); // never carries the pre-gap close
assert.equal(split.parts[0].c, 6);
assert(B.gaps.some(g => g.to-g.from > 6*3600));
assert(paint.some(p => p.op === "fillText" && p.args[0] === "no checks"));
const at = NOW-6*3600;
hover = {x:G.left+(at-B.start)/(B.n*B.bucket)*G.plotW, y:G.top+40};
draw();
assert(els.legend.textContent.startsWith("no checks · "));
assert(els.legend.textContent.includes(" – "));
const c = v => ({c:v, parts:[{}]});
const ma = movingAverage([c(1),c(2),c(3),c(null),c(8),c(9),c(10)], 8);
assert.deepEqual(ma, [null,null,2,null,null,null,9]);
range="1D";
points=[...Array.from({length:5},(_,i)=>sample(NOW-8*3600+i*1800,i)),
  ...Array.from({length:5},(_,i)=>sample(NOW-2*3600+i*1800,10+i))];
paint.length=0; render();
assert.equal(paint.filter(p=>p.op==="moveTo" && p.color==="--ma").length,2);
// A gap stays visible even if only the final sample is inside the selected range.
points=[sample(NOW-2*86400,2),sample(NOW,4)]; render();
assert(els.empty.hidden);
assert(B.gaps.length);
points = [sample(NOW-1800, 2), sample(NOW, 4)];
assert.equal(build().gaps.length, 0);
points[0].t--;
assert.equal(build().gaps.length, 1);
""")

    def test_reset_labels_never_collide_and_dense_ticks_remain(self):
        self.page(r"""
const layout = resetLayout([0,10,45,90], x=>x, 0, 300, 30);
assert.equal(layout.ticks.length, 4);
for (let i=1; i<layout.labels.length; i++) assert(layout.labels[i]-layout.labels[i-1]>=38);
const dense = resetLayout(Array.from({length:50}, (_,i)=>i*5), x=>x, 0, 300, 30);
assert.equal(dense.ticks.length, 50);
assert.equal(dense.labels.length, 0);
assert.equal(dense.summary, "50 resets");
series = "Current session";
points = [sample(NOW-600, 2, NOW-100), sample(NOW-300, 3, NOW-90), sample(NOW,4,NOW-80)];
assert.equal(build().resets.length,1);
""")

    def test_stale_usage_badge_expired_reset_and_recovery(self):
        self.page(r"""
view = "limits"; series = "Current session";
points = [sample(NOW-1800,10),sample(NOW,11)];
current = {fetched_at:NOW-901, limits:[{label:series,pct:11,resets_at:NOW+3600}]};
render();
assert(!els.freshness.hidden);
assert(els.freshness.textContent.startsWith("last checked "));
assert.equal(stats()["At this pace"], "not enough recent checks");
current.fetched_at = NOW; render();
assert(els.freshness.hidden);
assert.notEqual(stats()["At this pace"], "not enough recent checks");
current.limits[0].resets_at = NOW-1; render();
assert.equal(stats().Resets, "reset passed");
assert.equal(stats()["At this pace"], "not enough recent checks");
assert.equal(untilText(NOW,NOW), "reset passed");
assert(!staleAt(NOW-900,NOW)); assert(staleAt(NOW-901,NOW));
delete current.fetched_at; render();
assert.equal(els.freshness.textContent,"last checked unknown");
view="tokens"; tokHours=[hour(NOW)]; tokMeta={updated:NOW-7200}; render();
assert(els.foot.textContent.includes("token data 2 hr ago"));
tokMeta.updated=NOW; render(); assert(!els.foot.textContent.includes("ago"));
""")

    def test_billing_exclusive_end_and_api_plan_fallback(self):
        self.page(r"""
current = {};
billing = normBilling({charges:[
  {date:"2025-10-01",from:"2025-10-01",to:"2025-11-01",plan:"Standard",amount:10},
  {date:"2025-11-01",from:"2025-11-01",to:"2025-12-01",plan:"Expanded",amount:20}]});
assert.equal(planOn(localDay("2025-11-01")-1).plan,"Standard");
assert.equal(planOn(localDay("2025-11-01")).plan,"Expanded");
assert.equal(planOn(localDay("2025-11-01")+43200).plan,"Expanded");
assert.equal(planOn(localDay("2025-12-01")),null);
// Local midnight boundaries also work across daylight-saving transitions.
billing = normBilling({charges:[{date:"2025-03-08",to:"2025-03-10",plan:"Standard"}]});
assert(planOn(localDay("2025-03-10")-1));
assert.equal(planOn(localDay("2025-03-10")),null);
current = {plan:"max"};
assert.equal(planOn(NOW).plan,"Max · from Claude");
view="history"; tokHours=[hour(NOW)]; render();
assert(TK.bars.every(b=>b.plan));
assert(els.table.textContent.includes("Max · from Claude"));
const december = els.table.children.find(c=>typeof c!=="string").children.find(row => row.children[0]?.textContent.includes("Dec"));
assert.equal(december.children[2].textContent,"–");
assert(!stats().Plan.includes("renews"));
billing = normBilling({}); render();
assert(els.legend.textContent.includes("Plan"));
assert(!els.legend.textContent.includes("Payment"));
""")

    def test_live_plan_fallback_does_not_fill_receipt_lapses(self):
        self.page(r"""
current = {plan:"max"};
billing = normBilling({charges:[
  {date:"2025-09-01",to:"2025-09-14",plan:"Max 5x",amount:10},
  {date:"2025-11-01",to:"2025-12-01",plan:"Max 5x",amount:10}]});
assert.equal(planOn(localDay("2025-08-01")),null);
assert.equal(planOn(localDay("2025-09-14")),null);
assert.equal(planOn(localDay("2025-10-01")),null);
assert.equal(planOn(localDay("2025-12-01")-1).plan,"Max 5x");
assert.equal(planOn(localDay("2025-12-01")).plan,"Max · from Claude");
view="history"; tokHours=[hour(localDay("2025-08-01")),hour(NOW)]; render();
const rows = els.table.children.find(c=>typeof c!=="string").children;
assert.equal(rows.find(r=>r.children[0].textContent.includes("Sep")).children[1].textContent,"Max 5x · 13 of 30 days");
assert.equal(rows.find(r=>r.children[0].textContent.includes("Aug")).children[1].textContent,"None");
assert(TK.bars.filter(b=>b.t>=localDay("2025-10-01") && b.t<localDay("2025-10-20")).every(b=>!b.plan));
// The latest coverage end wins even when receipts are entered out of coverage order.
billing=normBilling({charges:[
  {date:"2025-09-01",to:"2025-12-01",plan:"Expanded"},
  {date:"2025-10-01",to:"2025-11-01",plan:"Standard"}]});
assert(!planOn(localDay("2025-11-15")).inferred);
billing=normBilling({}); render();
assert(TK.bars.every(b=>b.plan.inferred));
assert.equal(planOn(localDay("2025-08-01")).plan,"Max · from Claude");
""")

    def test_history_legend_wrap_reserves_height_and_keeps_payment(self):
        self.page(r"""
view="history"; tokHours=[hour(NOW)]; current={plan:"max"};
billing=normBilling({charges:[{date:"2025-12-01",to:"2026-01-01",plan:"An expanded plan with a long name"}]});
// Model the browser's measured legend rows at wide and narrow widths.
for (const height of [18,36,54]) {
  $("legend").offsetHeight=height; render();
  assert.equal(els.legend.className,"legend wrapping");
  assert(els.legend.textContent.endsWith("PlanPayment"));
  assert(!els.legend.textContent.includes("An expanded plan"));
  assert.equal(TK.geo.top,height+16);
  assert(TK.geo.top>=8+els.legend.offsetHeight+8);
}
view="limits"; render(); assert.equal(els.legend.className,"legend");
""")
        self.assertIn(".legend.wrapping { white-space: normal; overflow: visible; line-height: 18px; }", PAGE)
        self.assertIn(".legend.wrapping .key { white-space: nowrap; }", PAGE)

    def test_cadence_controls_gaps_staleness_and_pace_freshness(self):
        self.page(r"""
series="Current session";
current={fetched_at:NOW,limits:[{label:series,pct:20,resets_at:NOW+3600}]};
for (const cadence of [undefined,300,600,900,1800,0,-1,"bad"]) {
  INIT.cadence=cadence;
  const seconds=typeof cadence==="number" && cadence>0 ? cadence : 300;
  const gap=Math.max(1800,2.5*seconds), stale=Math.max(900,3*seconds);
  assert(!staleAt(NOW-stale,NOW)); assert(staleAt(NOW-stale-1,NOW));
  points=[sample(NOW-gap,10),sample(NOW,20)];
  assert.equal(build().gaps.length,0);
  assert(ratePair(points[0],points[1]));
  points[0].t--; assert.equal(build().gaps.length,1);
  assert(!ratePair(points[0],points[1]));
  points=[sample(NOW-gap,10)]; assert.equal(build().gaps.length,0);
  points[0].t--; assert.equal(build().gaps.length,1); // trailing gap
  points=[sample(NOW-stale-3600,10),sample(NOW-stale,20)];
  assert(recentRate(NOW)); points[1].t--; assert.equal(recentRate(NOW),null);
}
INIT.cadence=1800; view="limits";
points=Array.from({length:5},(_,i)=>sample(NOW-7200+i*1800,10+i));
current.fetched_at=NOW-1800; render();
assert(els.freshness.hidden); assert.equal(B.gaps.length,0);
assert.equal(stats().Rate,"2.0 pts/hr over 1 h");
assert.notEqual(stats()["At this pace"],"not enough recent checks");
view="tokens"; tokHours=[hour(NOW)]; tokMeta={updated:NOW-1800}; render();
assert(!els.foot.textContent.includes("ago"));
""")

    def test_cowork_only_code_only_mixed_and_empty_draw_and_footer(self):
        self.page(r"""
view="tokens";
for (const [code, desktop, expected] of [[[],[hour(NOW)],190],[[hour(NOW)],[],190],[[hour(NOW)],[hour(NOW)],380]]) {
  tokHours=code; tokDesktop=desktop; paint.length=0; render();
  assert.equal(TK.totals.slice(0,4).reduce((a,b)=>a+b),expected);
  assert(els.empty.hidden);
  assert(paint.some(p=>p.op==="roundRect"));
  assert(els.foot.textContent.includes("Code / Cowork"));
  assert(els.foot.textContent.includes("since "));
}
tokHours=[]; tokDesktop=[]; render();
assert(!els.empty.hidden); assert(els.empty.textContent.includes("No Claude Code or Cowork logs"));
tokDesktop=[hour(NOW-10*86400)]; range="1D"; render();
assert(els.empty.textContent.includes("Nothing in this range"));
""")

    def test_history_sessions_are_global_distinct_plus_stats_only_estimates(self):
        self.page(r"""
view="history";
tokHours=[hour(localDay("2024-12-31")+43200), hour(localDay("2025-01-01")+43200), hour(NOW,"session-b")];
archive = {days:{"2025-02-01":{m:{},a:[0,4,0]}, "2025-01-01":{m:{},a:[0,9,0]}}};
render();
assert.equal(TK.sessionTotal,6); // two known ids + four stats-only; mixed January stats excluded
assert(TK.sessionsEstimated);
assert.equal(stats().Sessions,"≈6");
const table=els.table.children.find(c=>typeof c!=="string");
assert.equal(table.children[table.children.length-1].children[4].textContent,"≈6");
archive={}; render(); assert.equal(stats().Sessions,"2");
// Replaced token totals must retain the identities from their original hour.
archive={days:{"2025-01-01":{m:{"claude-sonnet-4-5":[999,0,0,0,1,1]},a:[0,9,0]}}};
render(); assert.equal(TK.sessionTotal,2);
""")

    def test_partial_tokens_qualify_selected_range_headline_and_value(self):
        self.page(r"""
view="tokens"; range="1D";
tokHours=[hour(NOW,"session-a",true),hour(NOW-86400*10,"session-b")];
render();
assert(TK.partial); assert(TK.bars.some(b=>b.partial));
assert(els.price.textContent.startsWith("≥"));
assert(stats()["API value"].startsWith("≥"));
assert(els.foot.textContent.includes("includes recovered hours"));
metric="cost"; render(); assert(els.price.textContent.startsWith("≥"));
tokHours[0].r=false; tokHours[1].r=true; render();
assert(!TK.partial); assert(!els.price.textContent.startsWith("≥"));
assert(!els.foot.textContent.includes("includes recovered hours"));
range="ALL"; render(); assert(TK.partial);
""")

    def test_loaded_limit_history_weekly_busiest_and_cadence_copy(self):
        self.page(r"""
view="limits"; range="ALL"; points=[sample(NOW-86400,1),sample(NOW,2)]; render();
assert(els.since.textContent.includes("since ")); assert(!els.since.textContent.includes("all time"));
assert(els.foot.textContent.includes("one every 5 minutes"));
INIT.cadence=600; render(); assert(els.foot.textContent.includes("one every 10 minutes"));
view="tokens"; tokHours=[hour(NOW-200*86400),hour(NOW)]; render();
assert(TK.bk.size>86400); assert(stats().Busiest.startsWith("week of "));
view="history"; render(); assert(stats().Busiest.startsWith("week of "));
hmetric="prompts"; render(); assert(els.since.textContent.includes("per week"));
""")

    def test_large_histories_do_not_spread_into_argument_lists(self):
        self.page(r"""
tokHours=Array.from({length:180000},(_,i)=>hour(NOW-i*3600));
const h=buildHistory();
assert.equal(h.totals[0],180000*100);
assert.equal(h.sessionTotal,1);
range="ALL"; const t=buildTokens();
assert.equal(t.totals[0],180000*100);
TK=h; drawTokens();
""")

    def test_canvas_geometry_and_fonts_match_after_table_layout(self):
        self.page(r"""
tokHours=[hour(NOW)];
for (const scale of [1, 2]) for (const next of ["tokens","history","tokens","limits","history"]) {
  window.devicePixelRatio=scale;
  view=next; paint.length=0; render();
  assert.equal(cv.height,els.wrap.clientHeight*window.devicePixelRatio);
  assert.equal(cv.width,els.wrap.clientWidth*window.devicePixelRatio);
  if (view!=="limits") {
    const axis=paint.find(p=>p.op==="fillText");
    assert.equal(axis.font,"11px -apple-system, sans-serif");
  }
}
""")
        self.assertIn("padding-top: 32px", PAGE)
        self.assertIn("padding: 0 16px 8px", PAGE)

    def test_demo_renders_all_views_with_fresh_limit_data(self):
        self.page(r"""
for (const next of ["tokens", "history", "limits"]) {
  view=next; render();
  assert(els.foot.textContent.startsWith("Demo data"));
}
assert.equal(current.fetched_at,NOW);
assert(els.freshness.hidden);
""", init={"demo": True})

    def test_model_value_keeps_nonzero_sub_cent_amounts_visible(self):
        self.page(r"""
assert.equal(money(0),"$0.00");
assert.equal(money(.0001),"<$0.01");
assert.equal(money(.0099),"<$0.01");
assert.equal(money(.01),"$0.01");
view="tokens"; tokHours=[hour(NOW)]; render();
assert(els.table.textContent.includes("<$0.01"));
""")

    def test_all_includes_earlier_and_desktop_only_history(self):
        self.page(r"""
range = "ALL";
const now = NOW;
const row = (days, tokens) => ({t: now-days*86400, m:{"claude-sonnet-4-5":[tokens,0,0,0,1,0]}, s:[]});
tokHours = [row(3, 10)]; tokDesktop = [row(70, 20), row(40, 30)];
let result = buildTokens();
assert.equal(result.totals[0], 60);
assert(result.bk.starts[0] <= now-70*86400);
tokHours = [];
result = buildTokens();
assert.equal(result.totals[0], 50);
assert(result.bk.starts[0] <= now-70*86400);
range = "1D";
assert.equal(buildTokens().hasPrev, true);
tokDesktop = [];
assert.equal(buildTokens().hasPrev, false);
""")

    def test_window_totals_against_independent_raw_fixture_count(self):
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
                      "all": first, "1D": now - 23 * 3600, "5D": now - 118 * 3600}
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
view="tokens"; tokHours=fixture.hours; tokDesktop=fixture.desktop; archive={days:fixture.days};
for (const hidden of [false,true]) for (const [key, want] of Object.entries(expected)) {
  hideCacheReads=hidden; tokenWindow=key.length===2 && key.endsWith("D") ? "" : key;
  if (!tokenWindow) range=key;
  for (const m of ["tokens","cost","output","replies"]) {
    metric=m; render();
    assert.equal(TK.from,want.from);
    TK.totals.forEach((v,i)=>assert(Math.abs(v-want.totals[i])<1e-9, key+" field "+i));
    const total=m==="tokens" ? want.totals.slice(0,4).reduce((a,b)=>a+b,0)-(hidden?want.totals[3]:0)
      : want.totals[m==="cost"?5:m==="output"?1:4];
    assert.equal(els.price.children[0].replace(/^[≥≈]/,""),m==="cost"?money(total):big(total));
    for (const [i,label] of ["Input","Output","Cache write","Cache read","Replies"].entries())
      assert.equal(stats()[label].replace(/^[≥≈]/,""),big(want.totals[i]));
    assert.equal(stats()["API value"].replace(/^[≥≈]/,""),money(want.totals[5]));
    const column=m==="tokens"?tokenLabel():m==="cost"?"API value":m==="output"?"Output":"Replies";
    assert(Math.abs(tableExport.rows.reduce((n,r)=>n+r[tableExport.headers.indexOf(column)],0)-total)<1e-9);
    assert(Math.abs(TK.bars.reduce((n,b)=>n+b.total,0)-total)<1e-9);
    if (tokenWindow) {
      const tile=els.totals.children[TOKEN_WINDOWS.findIndex(w=>w.k===key)];
      assert.equal(tile.attributes["aria-pressed"],"true");
      const tokens=want.totals.slice(0,4).reduce((a,b)=>a+b,0)-(hidden?want.totals[3]:0);
      assert.equal(tile.children[1].children[0].replace(/^[≥≈]/,""),big(tokens)+" tokens");
      assert.equal(tile.children[2].textContent.replace(/^[≥≈]/,""),money(want.totals[5])+" API value");
    }
  }
}
els.ranges.children[0].onclick(); assert.equal(tokenWindow,""); assert.equal(saved.range,"1D");
assert(els.totals.children.every(b=>b.attributes["aria-pressed"]==="false"));
els.totals.children[0].onclick(); assert.equal(saved.tokenWindow,"today");
assert(els.ranges.children.every(b=>b.className!=="on"));
view="limits"; render(); assert(els.totals.hidden);
"""
            with self.subTest(zone=zone):
                self.page(checks, tz=zone)

    def test_reviewer_p2_p6_remainders_preserve_hours_replies_and_sessions(self):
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
view="tokens";
for (const key of ["today",""]) {
  if (p2 && key==="today") continue;
  tokenWindow=key; range="1D"; metric="tokens"; render();
  assert(TK.partial); assert(els.price.textContent.startsWith("≥"));
  const inside=tokHours.filter(h=>h.t>=TK.from&&h.t<=TK.to);
  assert.equal(TK.totals[4],inside.reduce((n,h)=>n+h.m.model[4],0));
  assert.equal(TK.sessions.size,inside.length);
  assert.equal(TK.bars.filter(b=>b.total).length,inside.length);
  assert.equal(TK.bars.reduce((n,b)=>n+b.sess.size,0),inside.length);
}
range="5D"; tokenWindow=""; metric="replies"; render();
assert.equal(TK.totals[4],p2?73:50);
assert(!els.price.textContent.startsWith("≈"));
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
view="history"; render();
// Before the remainder fix, this entire daily row belonged to November in all three zones.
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

    def test_previous_coverage_requires_code_and_suppresses_headline(self):
        self.page(r"""
view="tokens"; metric="tokens"; tokenWindow="30d";
const row=(n)=>({t:NOW-n*86400,m:{model:[10,20,30,40,1,.01]},s:[]});
tokHours=Array.from({length:25},(_,i)=>row(i));
tokDesktop=Array.from({length:91},(_,i)=>row(i)); render();
assert(!TK.fullPrev); assert.equal(els.chg.textContent,"");
assert(!stats()["Cache hit"].includes("vs before")); assert(!stats()["Blended rate"].includes("vs before"));
tokDesktop=[]; tokHours=Array.from({length:40},(_,i)=>row(i));
for (const key of ["30d",""]) {
  tokenWindow=key; range="1M"; render();
  assert(!TK.fullPrev); assert.equal(els.chg.textContent,"");
}
tokHours=Array.from({length:91},(_,i)=>row(i)); tokenWindow="30d"; render();
assert(TK.fullPrev); assert(els.chg.textContent.includes("vs the 30 days before"));
""")

    def test_bucket_markers_and_archive_type_estimates(self):
        self.page(r"""
view="tokens"; tokenWindow="7d";
tokHours=[{t:NOW,m:{model:[1000,2000,3000,4000,20,.1]},s:[]},hour(NOW-86400,"partial",true)];
render(); assert(TK.partial); assert(els.price.textContent.startsWith("≥"));
assert(!stats().Busiest.includes("≥"));
tokHours=[hour(NOW-86400)];
archive={days:{"2025-12-02":{m:{"claude-sonnet-4-5":[1000,200,300,400,0,.2]},e:1}}};
for (const m of ["tokens","output","replies"]) {
  metric=m; render();
  for (const label of ["Input","Output","Cache write","Cache read"]) assert(stats()[label].startsWith("≈"));
  assert(!stats().Replies.startsWith("≈"));
  assert.equal(els.price.textContent.startsWith("≈"),m==="output");
  const cells=els.table.children[0].children[1].children;
  assert(!cells[1].textContent.startsWith("≈"));
  for (const i of [2,3,4,5]) assert(cells[i].textContent.startsWith("≈"));
  assert(!cells[6].textContent.startsWith("≈"));
}
hideCacheReads=true; metric="tokens"; render(); assert(els.price.textContent.startsWith("≈"));
const head=els.table.children[0].children[0].children;
assert.equal(head.at(-2).textContent,"Share"); assert.equal(head.at(-2).title,"Share of tokens excl. cache reads");
view="history"; render();
for (const r of els.table.children[0].children.slice(1)) if (r.children[6].textContent!=="–")
  assert(r.children[6].textContent.startsWith("≈"));
""")

    def test_tiles_cache_totals_only_and_redraw_does_no_aggregation(self):
        self.page(r"""
view="tokens"; tokenWindow="7d"; tokHours=[hour(NOW),hour(NOW-86400)];
const original=aggregateTokens, boundsOriginal=tokenBounds;
let calls=[], requested=[];
aggregateTokens=(b,...args)=>{calls.push(b);return original(b,...args);};
tokenBounds=(...args)=>{requested.push(args);return boundsOriginal(...args);};
render(); assert.equal(calls.length,7);
assert(calls.slice(2).every(b=>b.bk===null)); assert(requested.slice(1).every(args=>args[3]===true));
calls=[]; requested=[]; metric="output"; render(); assert.equal(calls.length,2);
calls=[]; redraw(); els.wrap.listeners.mousemove({clientX:100,clientY:100});
assert.equal(calls.length,0);
tokenWindow="month"; render(); assert.equal(calls.length,2);
calls=[]; hideCacheReads=true; render(); assert.equal(calls.length,7);
calls=[]; Date.now=()=> (NOW+60)*1000; render(); assert.equal(calls.length,7);
calls=[]; tokHours=[...tokHours,hour(NOW-3600)]; render(); assert.equal(calls.length,7);
// Empty redraws must not rebuild records either.
tokHours=[]; tokDesktop=[]; archive={}; render();
historyRecords=()=>{throw new Error("redraw rebuilt records");}; redraw();
""")

    def test_polished_labels_deltas_and_focus_order(self):
        self.page(r"""
view="tokens"; tokHours=Array.from({length:100},(_,i)=>hour(NOW-i*86400));
for (const [key,span] of [["today","12 h"],["7d","7 days"],["month","3 days"],["30d","30 days"]]) {
  tokenWindow=key; render();
  assert(els.chg.textContent.includes("the "+span+" before"));
  assert.equal(els.since.textContent.includes(":"),key==="today");
}
Date.now=()=> (NOW-5*3600)*1000;
for (const [key,span] of [["7d","7 days"],["month","3 days"],["30d","30 days"]]) {
  tokenWindow=key; render(); assert(els.chg.textContent.includes("the "+span+" before"));
}
Date.now=()=> (NOW+3*3600)*1000; tokenWindow="today"; render();
assert(els.chg.textContent.includes("the 15 h before"));
Date.now=()=>NOW*1000;
tokenWindow=""; range="5D"; render(); assert(els.chg.textContent.includes("previous equal-length window"));
for (const hidden of [false,true]) {
  hideCacheReads=hidden; tokenWindow="7d"; render();
  for (const tile of els.totals.children) {
    assert.equal(tile.children.length,3); assert(tile.children[1].textContent.includes("tokens"));
    assert(!tile.children[2].textContent.includes("US$"));
    assert.equal(tile.children[1].textContent.includes("excl. cache reads"),hidden);
  }
}
const base={totals:[20,40,40,140,1,.00048],previous:{totals:[10,30,20,70,1,.00013]},fullPrev:true};
let eff=Object.fromEntries(efficiencyStats(base).map(r=>r.slice(0,2)));
assert.equal(eff["Cache hit"],"70% · no change vs before");
assert.equal(eff["Blended rate"],"$2.00 / M tokens · +$1.00 vs before");
base.previous.totals=[20,40,40,140,1,.0004799];
eff=Object.fromEntries(efficiencyStats(base).map(r=>r.slice(0,2)));
assert(eff["Blended rate"].includes("no change")); assert(!eff["Blended rate"].includes("+<$"));
base.totals=[20,40,40,140,1,.00048]; base.previous.totals=[19.2,40,39.2,141.6,1,.0004752];
eff=Object.fromEntries(efficiencyStats(base).map(r=>r.slice(0,2)));
assert(eff["Cache hit"].includes("−0.8 pts vs before"));
assert(eff["Blended rate"].includes("+$0.02 vs before"));
setStats(efficiencyStats(base));
const rate=els.stats.children.find(d=>d.children[0].textContent==="Blended rate");
assert(rate.title.includes("including cache reads")); assert.equal(rate.children[1].children.at(-1).className,"before");
// A daily archive origin uses dates even if local noon is shifted.
tokHours=[]; archive={days:{"2025-06-01":{m:{model:[1,2,3,4,0,.01]},e:1}}};
tokenWindow="all"; render(); assert(!els.since.textContent.includes(":"));
""")
        positions = [PAGE.index('id="' + name + '"') for name in
                     ["views", "sub", "cacheControl", "ranges", "totals"]]
        self.assertEqual(positions, sorted(positions))
        self.assertLess(PAGE.index('id="wrap"'), PAGE.index('id="copyControl"'))
        self.assertLess(PAGE.index('id="copyControl"'), PAGE.index('id="tip"'))
        self.assertIn('.copy { position: absolute;', PAGE)
        self.assertIn('.totals button { height: 78px;', PAGE)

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

    def test_gauges_show_limits_clock_and_ended_windows(self):
        self.page(r"""
const g=els.gauges; assert.equal(g.hidden,false); assert.equal(g.children.length,3);
const text=i=>g.children[i].children[0].textContent, track=i=>g.children[i].children[1].children;
assert(text(0).includes("24%")); assert.equal(track(0)[0].style.width,"24%"); assert.equal(track(0)[1].style.left,"80%");
assert.equal(g.children[1].className,"hot"); assert.equal(track(1)[1].style.left,"50%");
assert(text(2).includes("just reset")); assert(!text(2).includes("60%")); assert.equal(track(2).length,0);
g.children[1].listeners.click(); assert.equal(view,"limits"); assert.equal(series,"Week · all models");
current={}; render(); assert.equal(els.gauges.hidden,true);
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
assert.equal(tokenWindow,""); assert.equal(range,"5D");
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
""", saved={"range":"5D"}, tz="America/Denver")
        self.page('assert.equal(tokenWindow,"month"); assert(hideCacheReads);',
                  saved={"range":"ALL","tokenWindow":"month","hideCacheReads":"true"})

    def test_hidden_cache_series_table_metric_shares_and_stable_ties(self):
        self.page(r"""
view="tokens"; tokenWindow="today";
const long="claude-a-very-long-neutral-model-name";
tokHours=[{t:NOW,m:{"heavy-cache":[1,2,3,9000,1,1],
  [long]:[100,200,300,0,3,5],"zero-b":[0,0,0,0,0,0],"zero-a":[0,0,0,0,0,0]},s:[]}];
render(); assert.equal(tokenRows(TK)[0][0],"heavy-cache");
const cost=TK.totals[5]; els.cacheReads.onclick();
assert(hideCacheReads); assert.equal(saved.hideCacheReads,"true");
assert.equal(els.cacheReads.attributes["aria-pressed"],"true");
assert(!TK.seriesList.some(s=>s.name==="Cache read"));
assert.equal(TK.bars.reduce((n,b)=>n+b.total,0),606);
assert.equal(TK.totals[5],cost);
assert(els.price.textContent.includes("excl. cache reads"));
assert(els.footR.textContent.includes("API value still includes them"));
assert(!tableExport.headers.includes("Cache read"));
assert.equal(tokenRows(TK)[0][0],long);
metric="cost"; render();
assert.equal(tokenRows(TK)[0][0],long);
assert.deepEqual(tokenRows(TK).slice(-2).map(r=>r[0]),["zero-a","zero-b"]);
assert.equal(tableExport.rows[0][tableExport.headers.indexOf("Share")],5/6*100);
const table=els.table.children.find(c=>typeof c!=="string");
assert.equal(table.children[1].children[0].title,long);
hideCacheReads=false; render(); assert.equal(tokenRows(TK)[0][0],long);
assert.equal(TK.bars.reduce((n,b)=>n+b.total,0),cost);
tokHours=[{t:NOW,m:{"zero-b":[1,0,0,0,1,0],"zero-a":[1,0,0,0,1,0]},s:[]}]; render();
assert.equal(tableExport.rows[0][tableExport.headers.indexOf("Share")],null);
assert(!els.table.textContent.includes("NaN"));
""")

    def test_efficiency_uses_raw_tokens_and_only_complete_previous_windows(self):
        self.page(r"""
view="tokens"; tokenWindow="today";
const from=tokenBounds("today",NOW,tokenData()).from, span=NOW-from;
tokHours=[hour(from-span-3600),{t:from-3600,m:{"model":[10,30,20,70,1,.00013]},s:[]},
  {t:NOW,m:{"model":[20,40,40,140,1,.00048]},s:[]}];
render(); assert(TK.fullPrev);
assert(stats()["Cache hit"].startsWith("70%"));
assert(stats()["Cache hit"].includes("vs before"));
const label="Blended rate";
assert(stats()[label].startsWith("$2.00"));
const before=stats(); hideCacheReads=true; render();
assert.equal(stats()[label],before[label]); assert.equal(stats()["Cache hit"],before["Cache hit"]);
tokHours.shift(); render(); assert(!TK.fullPrev); assert(!stats()[label].includes("vs before"));
tokHours.unshift(hour(from-span-3600)); tokHours[1].r=true; render();
assert(!TK.fullPrev); assert(!stats()[label].includes("vs before"));
tokenWindow="all"; render(); assert(!TK.fullPrev);
tokHours=[]; tokDesktop=[hour(NOW,"desktop",true)]; render(); assert(TK.partial);
assert(els.price.textContent.startsWith("≥"));
tokHours=[]; tokDesktop=[]; archive={}; render();
assert.equal(stats()[label],"–"); assert.equal(stats()["Cache hit"],"–");
assert(els.totals.children.every(c=>c.children[1].textContent==="–"));
assert(els.price.textContent.startsWith("–"));
""")

    def test_copy_tables_raw_safe_visible_data_and_confirmation(self):
        self.page(r"""
view="tokens"; tokenWindow="today";
tokHours=[{t:NOW,m:{"=danger\tmodel\nα":[101,20,30,40,1,.00512345]},s:["private-session"],r:true}];
render(); els.copyTable.onclick();
assert.equal(messages.length,1); assert.equal(messages[0].type,"copy");
const text=messages[0].text;
const parsed=text.split("\n").map(r=>r.split("\t"));
assert.deepEqual(parsed[1],tableExport.headers);
assert.equal(parsed[2][parsed[1].indexOf("tokens")],"191");
assert.equal(parsed[2][parsed[1].indexOf("API value")],"0.00512345");
const visible=els.table.children[0].children[1].children;
assert.equal(visible[6].textContent,"≥191"); assert.equal(visible[7].textContent,"100%");
assert(parsed.every(row=>row===parsed[0]||row.length===parsed[1].length));
assert(text.startsWith("unit\ttokens; US$ at list prices"));
assert(text.includes("Window start\tWindow end\tModel"));
assert(text.includes("'"+"=danger model α")); assert(text.includes("0.00512345"));
assert(text.includes("2025-12-03T00:00:00.000Z"));
assert(text.includes("≥ partial")); assert(!text.includes("private-session"));
assert.equal(els.copyTable.textContent,"Copied"); assert.equal(timers.at(-1).delay,2000);
timers.at(-1).fn(); assert.equal(els.copyTable.textContent,"Copy");
for (const value of ["=SUM(1)","+cmd","-cmd","@cmd"]) assert(tsvCell(value).startsWith("'"));
for (const value of [-12,2.125,"-12.2","+1e3"]) assert(!tsvCell(value).startsWith("'"));
view="history";
billing=normBilling({currency:"US$",charges:[{date:"2025-12-01",to:"2026-01-01",plan:"@Example",amount:12.345}]});
render(); els.copyTable.onclick();
const history=messages.at(-1).text;
assert(history.includes("'@Example")); assert(history.includes("12.345"));
assert(history.includes("0.00512345")); assert(history.includes("All time"));
assert(history.includes("≥ partial")); assert(!history.includes("private-session"));
assert.equal(tableExport.rows.length,TK.months.length+1);
view="limits"; render(); assert(els.copyControl.hidden);
""")

    def test_new_elements_demo_and_wrapping_layout(self):
        self.page(r"""
view="tokens";
for (const w of TOKEN_WINDOWS) {
  tokenWindow=w.k; render();
  assert(els.totals.children.every(c=>c.children[1].textContent!=="–"));
  assert.notEqual(stats()["Cache hit"],"–");
  assert.notEqual(stats()["Blended rate"],"–");
  assert(tableExport.rows.length);
}
""", init={"demo":True})
        self.assertIn('role="group" aria-label="Token totals by window"', PAGE)
        self.assertIn('.totals { display: flex; flex-wrap: wrap;', PAGE)
        self.assertIn('flex: 1 1 120px', PAGE)

    def test_features_work_independently(self):
        self.page(r"""
view="tokens"; range="1D"; tokenWindow="month"; hideCacheReads=true;
tokHours=[hour(NOW),hour(NOW-86400*2)];
for (const only of Object.keys(FEATURES)) {
  for (const key of Object.keys(FEATURES)) FEATURES[key]=key===only;
  render();
  assert.equal(els.totals.hidden,only!=="totals");
  assert.equal(els.cacheControl.hidden,only!=="cacheReads");
  assert.equal(els.copyControl.hidden,only!=="copy");
  assert.equal(!!stats()["Cache hit"],only==="efficiency");
  assert.equal(TK.totals[0],only==="totals"?200:100);
  assert.equal(TK.bars.reduce((n,b)=>n+b.total,0),only==="totals"?380:only==="cacheReads"?150:190);
  els.copyTable.onclick();
}
assert.equal(messages.length,1);
""")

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


if __name__ == "__main__":
    unittest.main()
