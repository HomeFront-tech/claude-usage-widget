"""Chart aggregation and the page-side demo boundary, exercised with Node."""
import json
import shutil
import subprocess
import unittest
from pathlib import Path

PAGE = (Path(__file__).resolve().parent.parent / "chart.html").read_text(encoding="utf-8")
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
    set textContent(value) { this.children = [String(value)]; },
    get textContent() { return this.children.map(c => typeof c === "string" ? c : c.textContent).join(""); },
    append(...values) { this.children.push(...values); },
    appendChild(value) { this.append(value); return value; },
    insertRow() { return this.appendChild(el()); }, insertCell() { return this.appendChild(el()); },
    setAttribute() {}, addEventListener(type, fn) { this.listeners[type] = fn; },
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
const stats = () => Object.fromEntries(els.stats.children.filter(c => typeof c !== "string")
  .map(c => c.children.map(n => n.textContent)));
const sample = (t, v, reset = NOW + 3600, name = "Current session") => ({t, v:{[name]:v}, r:{[name]:reset}});
const hour = (t, id = "session-a", partial = false) => ({t, m:{"claude-sonnet-4-5":[100,20,30,40,1,.005]}, s:[id], r:partial});
"""


@unittest.skipUnless(shutil.which("node"), "node isn't installed")
class ChartPage(unittest.TestCase):
    def run_js(self, source):
        result = subprocess.run(["node", "-e", source], capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)

    def page(self, checks, init=None, saved=None):
        data = {"points": [], "current": {}, "tokens": {}, "demo": False}
        data.update(init or {})
        script = SCRIPT.replace("/*__INIT__*/null", json.dumps(data))
        self.run_js("const saved = " + json.dumps(saved or {}) + ";\n" + HARNESS + script + checks)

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
        aggregation = SCRIPT[SCRIPT.index("const METRICS ="):SCRIPT.index("function quoteTokens(")]
        self.run_js('''
const assert = require("assert");
const obj = v => v && typeof v === "object" ? v : {};
const RANGES = [{k:"ALL", label:"all time"}, {k:"1D", span:86400, label:"past day"}];
let range = "ALL", metric = "tokens";
const now = Math.floor(Date.now()/3600000)*3600;
const row = (days, tokens) => ({t: now-days*86400, m:{"claude-sonnet-4-5":[tokens,0,0,0,1,0]}, s:[]});
let tokHours = [row(3, 10)], tokDesktop = [row(70, 20), row(40, 30)];
''' + aggregation + '''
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
''')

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
