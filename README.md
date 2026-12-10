# Rain Check: Rain Day Planner for NYC Citi Bike

Beckham Joe Roshan Francis Xavier (bf2568), Group 11, CSCI-GA 2436 Realtime and Big Data Analytics, Fall 2026.

This repository holds the analytics code of the Rain Check project and the Rain Day Planner, a web page that applies the results to a rain forecast. The project joins 45.7 million Citi Bike trips from 2025 with hourly NOAA weather from Central Park. Profiling and cleaning were done with MapReduce, and the analytics with Hive on NYU Dataproc.

![Rain Day Planner](docs/planner.png)

## Rain Day Planner

Open `index.html` in a browser, or use the GitHub Pages link of this repository. The page has two views.

- **Plan a forecast.** The user enters a month, a day type and the start, length and intensity of the rain. The page estimates hourly trips with and without the rain, the trips lost, the hours until demand returns to within 5% of normal, and the stations where rebalancing can wait or should come first.
- **Check against a real 2025 day.** The page applies the same estimates to the recorded weather of 130 rainy days in 2025 and draws them against the actual trip counts.

The estimates use the Hive results for 2025. The effects of rain were measured on the same year, so the check view is a fit to known data and not an out-of-sample test. The out-of-sample test is the model in `analytics/analyze_results.py`, trained on January to July and tested on August.

## Main results (2025)

| Condition | Change in trips vs. comparable normal hours |
|---|---|
| Rain | −49.8% |
| Snow | −47.7% |
| 1–12 hours after rain | −12.6% |
| Hot (29 °C or more) | −5.1% |

Demand stays within 5% of normal from the ninth hour after rain ends (members 8 hours, casual riders 11 hours). Full results are in `results/summary.txt`.

## Repository layout

| Path | Content |
|---|---|
| `index.html` | Rain Day Planner (self-contained page) |
| `analytics/raincheck_analytics.hql` | Hive tables and result queries |
| `analytics/run_analytics.sh` | Runs the Hive script with beeline and exports the result tables |
| `analytics/analyze_results.py` | Charts and the demand model (RQ5) on the exported tables |
| `demo/demo.sh` | Step-by-step demo of the Hive tables on Dataproc |
| `demo/predict_demo.py` | Model prediction for one day, with a what-if option |
| `results/` | Exported result tables, charts and summary |
| `docs/Rain_Check_Presentation.pdf` | Symposium slides |

## How to run

On the Dataproc master node, with the cleaned data in `/user/<netid>_nyu_edu/raincheck/clean`:

```
cd analytics
DB=<netid>_nyu_edu bash run_analytics.sh
python3 analyze_results.py results
```

The MapReduce profiling and cleaning code was submitted with the data ingestion checkpoint.

## Data sources

- Citi Bike System Data, 2025 trip histories: https://citibikenyc.com/system-data
- NOAA hourly observations, station USW00094728 (New York Central Park): https://www.ncei.noaa.gov/
