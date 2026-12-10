import argparse
import os
import warnings

import numpy as np
import pandas as pd
from sklearn.ensemble import HistGradientBoostingRegressor

warnings.filterwarnings("ignore")
ap = argparse.ArgumentParser()
ap.add_argument("day", nargs="?", default="2025-08-13")
ap.add_argument("--hourly", default=os.path.join("results", "r5_hourly.tsv"))
ap.add_argument("--hour", type=int, help="hour for a custom what-if (0-23)")
ap.add_argument("--rain-mm", type=float, default=None, help="rain in mm for the custom what-if hour")
a = ap.parse_args()

h = pd.read_csv(a.hourly, sep="\t", na_values=["NULL", "\\N", ""], keep_default_na=False)
h.columns = [c.split(".")[-1] for c in h.columns]
h["ts"] = pd.to_datetime(h["obs_hour"])
h = h.sort_values("ts").reset_index(drop=True)
h["date"] = h["ts"].dt.normalize()

daily = h.groupby(["date", "hod", "is_weekend"])["trips"].mean().rename("t").reset_index()
parts = []
for (hod, wk), g in daily.groupby(["hod", "is_weekend"]):
    g = g.set_index("date").sort_index()
    b = g["t"].rolling("28D", closed="left").mean()
    parts.append(pd.DataFrame({"date": b.index, "hod": hod, "is_weekend": wk, "base28": b.values}))
h = h.merge(pd.concat(parts), on=["date", "hod", "is_weekend"], how="left")

def features(df):
    f = df.copy()
    f["hrs_since_wet_c"] = f["hrs_since_wet"].fillna(48).clip(upper=48)
    f["precip_f"] = f["precip_mm"].fillna(-1)
    return f

FEATS = ["base28", "hod", "day_of_week", "is_weekend", "is_holiday", "temp_c", "precip_f",
         "precip_missing", "is_rain", "is_snow", "hrs_since_wet_c", "wind_ms", "rel_humidity_pct", "visibility_km"]
h = features(h)
day = pd.Timestamp(a.day)
month = a.day[:7]

train = h[(h["month"] < month) & h["base28"].notna()]
if len(train) < 500:
    train = h[(h["month"] != month) & h["base28"].notna()]
print(f"Training gradient-boosted trees on {len(train):,} hours ({train['month'].min()} to {train['month'].max()}) ...")
m = HistGradientBoostingRegressor(max_iter=400, learning_rate=0.05, random_state=0)
m.fit(train[FEATS], train["trips"])

d = h[h["date"] == day].sort_values("hod").copy()
if d.empty:
    raise SystemExit(f"No weather hours for {a.day}")
d["model"] = np.clip(m.predict(d[FEATS]), 0, None)

dry = d.copy()
dry["is_rain"] = 0; dry["is_snow"] = 0; dry["precip_f"] = 0.0; dry["precip_missing"] = 0
dry["hrs_since_wet_c"] = 48
d["model_if_dry"] = np.clip(m.predict(dry[FEATS]), 0, None)

pd.set_option("display.width", 140)
show = d[["hod", "cond", "temp_c", "precip_mm", "trips", "base28", "model", "model_if_dry"]].rename(columns={
    "hod": "hour", "trips": "actual", "base28": "baseline", "model": "model", "model_if_dry": "model_if_dry"})
for c in ["baseline", "model", "model_if_dry"]:
    show[c] = show[c].round(0).astype("Int64")
print(f"\n=== {a.day} ({day.day_name()}), trips per hour ===")
print(show.to_string(index=False))

wet = d["cond"].str.startswith("rain") | d["cond"].str.startswith("snow") | (d["hrs_since_wet_c"] <= 3)
if wet.any():
    mae_b = (d.loc[wet, "trips"] - d.loc[wet, "base28"]).abs().mean()
    mae_m = (d.loc[wet, "trips"] - d.loc[wet, "model"]).abs().mean()
    print(f"\nRain-affected hours: {int(wet.sum())}  |  mean error baseline {mae_b:,.0f}  vs  model {mae_m:,.0f} trips/hour")
lost = (d["model_if_dry"] - d["model"]).sum()
print(f"Model estimate of trips lost to the weather that day: {lost:,.0f} "
      f"({100 * lost / d['model_if_dry'].sum():.1f}% of a dry-day estimate of {d['model_if_dry'].sum():,.0f})")

if a.hour is not None:
    r = d[d["hod"] == a.hour].copy()
    mm = a.rain_mm if a.rain_mm is not None else 5.0
    r["is_rain"] = int(mm > 0); r["precip_f"] = mm; r["precip_missing"] = 0
    r["hrs_since_wet_c"] = 0 if mm > 0 else 48
    r_dry = r.copy(); r_dry["is_rain"] = 0; r_dry["precip_f"] = 0.0; r_dry["hrs_since_wet_c"] = 48
    p, p0 = m.predict(r[FEATS])[0], m.predict(r_dry[FEATS])[0]
    print(f"\nWhat-if: {a.day} {a.hour:02d}:00 with {mm:g} mm of rain -> {p:,.0f} trips "
          f"(dry: {p0:,.0f}; change {100 * (p / p0 - 1):+.0f}%)")
