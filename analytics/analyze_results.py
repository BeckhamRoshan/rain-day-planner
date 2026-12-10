import os
import sys

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
from sklearn.ensemble import HistGradientBoostingRegressor
from sklearn.metrics import mean_absolute_error

RES = sys.argv[1] if len(sys.argv) > 1 else "results"
OUT = os.path.join(RES, "charts")
os.makedirs(OUT, exist_ok=True)
SUMMARY = []

BLUE, ORANGE, AQUA, GRAY, INK, INK2 = "#257de0", "#f47230", "#00b894", "#b4b4b4", "#191919", "#666666"
plt.rcParams.update({
    "font.family": "DejaVu Sans", "font.size": 13, "axes.edgecolor": "#cccccc",
    "axes.labelcolor": INK2, "xtick.color": INK2, "ytick.color": INK2,
    "axes.spines.top": False, "axes.spines.right": False, "axes.grid": True,
    "grid.color": "#ececec", "grid.linewidth": 0.8, "axes.axisbelow": True,
    "figure.dpi": 200, "savefig.bbox": "tight", "legend.frameon": False,
})

def load(name):
    df = pd.read_csv(os.path.join(RES, f"{name}.tsv"), sep="\t",
                     na_values=["NULL", "\\N", ""], keep_default_na=False)
    df.columns = [c.split(".")[-1] for c in df.columns]
    return df

def say(line=""):
    print(line)
    SUMMARY.append(line)

def save(fig, name):
    fig.savefig(os.path.join(OUT, name), transparent=False, facecolor="white")
    plt.close(fig)

san = load("r0_sanity")
say("== Sanity ==")
for _, r in san.iterrows():
    say(f"  {r['check_name']}: {r['value']}")

c = load("r1_conditions").set_index("cond_group")
ri = load("r1_rain_intensity").set_index("cond")
say("\n== RQ1: system demand vs comparable normal hours ==")
say(c.to_string())
say(ri.to_string())

labels = {"rain": "Rain", "snow": "Snow", "hot": "Hot (29 °C+)", "after_rain": "1–12 h after rain"}
order = [k for k in ["rain", "snow", "after_rain", "hot"] if k in c.index]
vals = [c.loc[k, "pct_change"] for k in order]
fig, ax = plt.subplots(figsize=(7.5, 4.2))
bars = ax.barh([labels[k] for k in order][::-1], vals[::-1], color=BLUE, height=0.55)
for b, v, k in zip(bars, vals[::-1], order[::-1]):
    ax.text(v - 1 if v < 0 else v + 1, b.get_y() + b.get_height() / 2,
            f"{v:+.0f}%  ({int(c.loc[k, 'hours']):,} h)", va="center",
            ha="right" if v < 0 else "left", color=INK, fontsize=12)
ax.axvline(0, color="#999999", lw=1)
lo = min(vals + [0])
ax.set_xlim(lo * 1.6 if lo < 0 else -5, max(vals + [0]) + 15)
ax.set_xlabel("Change in trips vs. comparable normal hours (%)")
ax.grid(axis="y", visible=False)
save(fig, "rq1_conditions.png")

rorder = [k for k in ["rain_light", "rain_moderate", "rain_heavy"] if k in ri.index]
if rorder:
    fig, ax = plt.subplots(figsize=(6.5, 3.8))
    v = [ri.loc[k, "pct_change"] for k in rorder]
    names = ["Light\n< 2.5 mm/h", "Moderate\n2.5–7.6 mm/h", "Heavy\n> 7.6 mm/h"][:len(rorder)]
    bars = ax.bar(names, v, color=BLUE, width=0.55)
    for b, x, k in zip(bars, v, rorder):
        ax.text(b.get_x() + b.get_width() / 2, x - 1.5, f"{x:+.0f}%\n{int(ri.loc[k, 'hours'])} h",
                ha="center", va="top", color="white", fontsize=12, fontweight="bold")
    ax.axhline(0, color="#999999", lw=1)
    ax.set_ylabel("Change in trips (%)")
    ax.grid(axis="x", visible=False)
    save(fig, "rq1_rain_intensity.png")

st = load("r2_station_rain").sort_values("pct_change")
say(f"\n== RQ2: stations with >= 200 expected rain-hour trips: {len(st)} ==")
say(f"  median station change: {st['pct_change'].median():+.1f}%  "
    f"(IQR {st['pct_change'].quantile(.25):+.1f}% to {st['pct_change'].quantile(.75):+.1f}%)")
say("  Most sensitive (largest % drop):")
say(st.head(10)[["station_name", "rain_expected", "rain_actual", "pct_change"]].to_string(index=False))
say("  Least sensitive:")
say(st.tail(10)[["station_name", "rain_expected", "rain_actual", "pct_change"]].to_string(index=False))
say("  Most trips lost (absolute):")
say(st.sort_values("trips_lost", ascending=False).head(10)[["station_name", "trips_lost", "pct_change"]].to_string(index=False))

top, bot = st.head(8), st.tail(8)
fig, axes = plt.subplots(1, 2, figsize=(12, 4.6), sharex=True)
for ax, d, col, ttl in [(axes[0], top, ORANGE, "Most sensitive"), (axes[1], bot, BLUE, "Least sensitive")]:
    d = d.iloc[::-1] if ttl == "Most sensitive" else d
    nm = [str(s)[:28] for s in d["station_name"]]
    ax.barh(nm, d["pct_change"], color=col, height=0.6)
    for y, v in enumerate(d["pct_change"]):
        ax.text(v - 1, y, f"{v:.0f}%", va="center", ha="right", fontsize=11, color=INK)
    ax.set_title(ttl, loc="left", fontsize=14, color=INK)
    ax.grid(axis="y", visible=False)
    ax.axvline(0, color="#999999", lw=1)
axes[0].set_xlim(min(st["pct_change"].min() * 1.25, -10), 0)
fig.supxlabel("Change in trips during rain vs. comparable normal hours (%)", color=INK2, fontsize=12)
fig.tight_layout()
save(fig, "rq2_stations.png")

fig, ax = plt.subplots(figsize=(6, 6.5))
sc = ax.scatter(st["lng"], st["lat"], c=st["pct_change"], cmap="Blues_r", s=9,
                vmin=st["pct_change"].quantile(.05), vmax=st["pct_change"].quantile(.95))
cb = fig.colorbar(sc, ax=ax, shrink=0.7)
cb.set_label("Change during rain (%)")
ax.set_aspect(1.32)
ax.set_xticks([]); ax.set_yticks([]); ax.grid(False)
for s in ax.spines.values():
    s.set_visible(False)
save(fig, "rq2_station_map.png")

sg = load("r3_segments")
say("\n== RQ3: segments ==")
pv = sg.pivot_table(index="seg", columns="cond_group", values="pct_change")
say(pv.to_string())
segs = [s for s in ["member", "casual", "classic_bike", "electric_bike"] if s in pv.index]
conds = [k for k in ["rain", "snow", "after_rain", "hot"] if k in pv.columns]
fig, ax = plt.subplots(figsize=(8.5, 4.4))
w = 0.8 / len(segs)
cols = [BLUE, ORANGE, AQUA, "#f2a600"]
segname = {"member": "Member", "casual": "Casual", "classic_bike": "Classic bike", "electric_bike": "E-bike"}
for i, s in enumerate(segs):
    x = np.arange(len(conds)) + (i - (len(segs) - 1) / 2) * w
    ax.bar(x, [pv.loc[s, k] for k in conds], width=w * 0.92, color=cols[i], label=segname[s])
ax.set_xticks(np.arange(len(conds)), [labels[k] for k in conds])
ax.axhline(0, color="#999999", lw=1)
ax.set_ylabel("Change in trips (%)")
ax.grid(axis="x", visible=False)
ax.legend(ncol=4, loc="lower center", bbox_to_anchor=(0.5, 1.0))
save(fig, "rq3_segments.png")

rc = load("r4_recovery")
say("\n== RQ4: Rain Recovery Gap (gap_pct = % below expected, k hours after rain ends) ==")
pv4 = rc.pivot_table(index="hours_after", columns="seg", values="gap_pct")
say(pv4.to_string())

def recover_hour(series, thr=5.0):
    s = series.sort_index()
    for k in s.index:
        if (s.loc[k:] <= thr).all():
            return int(k)
    return None

for s in pv4.columns:
    say(f"  {s}: gap first stays <= 5% from hour {recover_hour(pv4[s])}")

fig, ax = plt.subplots(figsize=(8, 4.4))
for s, col, nm in [("all", INK, "All riders"), ("member", BLUE, "Member"), ("casual", ORANGE, "Casual")]:
    if s in pv4.columns:
        ax.plot(pv4.index, pv4[s], color=col, lw=2.2, marker="o", ms=5, label=nm)
ax.axhspan(-5, 5, color="#f0f0f0", zorder=0)
ax.axhline(0, color="#999999", lw=1)
ax.set_xlabel("Hours after rain ended")
ax.set_ylabel("Rain Recovery Gap (% below expected)")
ax.set_xticks(range(1, 13))
ax.legend()
save(fig, "rq4_recovery.png")

tod = load("r4_recovery_tod")
pvt = tod.pivot_table(index="hours_after", columns="rain_ended", values="gap_pct")
say("  By time rain ended:")
say(pvt.to_string())
fig, ax = plt.subplots(figsize=(8, 4.2))
for s, col, nm in [("am", BLUE, "Rain ended 5–11 am"), ("pm", ORANGE, "Rain ended 12–6 pm"), ("night", AQUA, "Rain ended at night")]:
    if s in pvt.columns:
        ax.plot(pvt.index, pvt[s], color=col, lw=2.2, marker="o", ms=5, label=nm)
ax.axhspan(-5, 5, color="#f0f0f0", zorder=0)
ax.axhline(0, color="#999999", lw=1)
ax.set_xlabel("Hours after rain ended"); ax.set_ylabel("Gap (% below expected)")
ax.set_xticks(range(1, 13)); ax.legend()
save(fig, "rq4_recovery_tod.png")

srec = load("r4_station_recovery").sort_values("gap_pct_k1_3")
say(f"\n  Station gap in first 3 h after rain (>= 100 expected trips): {len(srec)} stations, "
    f"median {srec['gap_pct_k1_3'].median():.1f}%")
say("  Slowest to recover:")
say(srec.tail(8)[["station_name", "expected_trips", "gap_pct_k1_3"]].to_string(index=False))
say("  Fastest to recover:")
say(srec.head(8)[["station_name", "expected_trips", "gap_pct_k1_3"]].to_string(index=False))

h = load("r5_hourly")
h["ts"] = pd.to_datetime(h["obs_hour"])
h = h.sort_values("ts").reset_index(drop=True)
h["date"] = h["ts"].dt.normalize()

daily = h.groupby(["date", "hod", "is_weekend"])["trips"].mean().rename("t").reset_index()
base = []
for (hod, wk), g in daily.groupby(["hod", "is_weekend"]):
    g = g.set_index("date").sort_index()
    b = g["t"].rolling("28D", closed="left").mean()
    base.append(pd.DataFrame({"date": b.index, "hod": hod, "is_weekend": wk, "base28": b.values}))
h = h.merge(pd.concat(base), on=["date", "hod", "is_weekend"], how="left")
h["hrs_since_wet_c"] = h["hrs_since_wet"].fillna(48).clip(upper=48)
h["precip_f"] = h["precip_mm"].fillna(-1)
feats = ["base28", "hod", "day_of_week", "is_weekend", "is_holiday", "temp_c", "precip_f",
         "precip_missing", "is_rain", "is_snow", "hrs_since_wet_c", "wind_ms", "rel_humidity_pct", "visibility_km"]
TEST = "2025-08"
d = h.dropna(subset=["base28"])
train = d[d["month"] < TEST]
test = d[d["month"] == TEST]
m = HistGradientBoostingRegressor(max_iter=400, learning_rate=0.05, random_state=0)
m.fit(train[feats], train["trips"])
pred = np.clip(m.predict(test[feats]), 0, None)
mae_base = mean_absolute_error(test["trips"], test["base28"])
mae_model = mean_absolute_error(test["trips"], pred)
wet = (test["is_rain"] == 1) | (test["is_snow"] == 1) | (test["hrs_since_wet_c"] <= 3)
mae_base_w = mean_absolute_error(test.loc[wet, "trips"], test.loc[wet, "base28"]) if wet.any() else float("nan")
mae_model_w = mean_absolute_error(test.loc[wet, "trips"], pred[wet.values]) if wet.any() else float("nan")
say("\n== RQ5: hourly system demand, train Jan–Jul 2025, test Aug 2025 ==")
say(f"  test hours: {len(test)} (rain or <= 3 h after rain: {int(wet.sum())})")
say(f"  MAE baseline (28-day same hour/day-type average): {mae_base:.1f} trips/h")
say(f"  MAE weather + time model:                         {mae_model:.1f} trips/h  "
    f"({100 * (1 - mae_model / mae_base):.0f}% lower)")
say(f"  Rain-affected hours only: baseline {mae_base_w:.1f} vs model {mae_model_w:.1f}")
say(f"  mean trips/h in test month: {test['trips'].mean():.1f}")

fig, ax = plt.subplots(figsize=(7, 3.8))
x = np.arange(2)
ax.bar(x - 0.2, [mae_base, mae_base_w], 0.38, color=GRAY, label="Historical-average baseline")
ax.bar(x + 0.2, [mae_model, mae_model_w], 0.38, color=BLUE, label="Weather + time model")
for xi, v in zip(list(x - 0.2) + list(x + 0.2), [mae_base, mae_base_w, mae_model, mae_model_w]):
    ax.text(xi, v, f"{v:.0f}", ha="center", va="bottom", fontsize=12, color=INK)
ax.set_xticks(x, ["All hours", "Rain-affected hours"])
ax.set_ylabel("Mean absolute error (trips/hour)")
ax.grid(axis="x", visible=False)
ax.legend(loc="upper left")
save(fig, "rq5_model.png")

wk = test[(test["ts"] >= test["ts"].min()) & (test["ts"] < test["ts"].min() + pd.Timedelta(days=7))]
pw = pred[: len(wk)]
fig, ax = plt.subplots(figsize=(11, 3.6))
for _, r in wk[wk["is_rain"] == 1].iterrows():
    ax.axvspan(r["ts"], r["ts"] + pd.Timedelta(hours=1), color="#dbe8f8", lw=0)
ax.plot(wk["ts"], wk["trips"], color=INK, lw=1.6, label="Actual")
ax.plot(wk["ts"], wk["base28"], color=GRAY, lw=1.6, ls="--", label="Baseline")
ax.plot(wk["ts"], pw, color=BLUE, lw=1.6, label="Model")
ax.set_ylabel("Trips per hour")
ax.legend(ncol=3, loc="upper left")
save(fig, "rq5_week.png")

open(os.path.join(RES, "summary.txt"), "w").write("\n".join(SUMMARY) + "\n")
print(f"\nCharts in {OUT}/, summary in {RES}/summary.txt")
