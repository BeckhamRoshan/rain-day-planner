#!/usr/bin/env bash
set -uo pipefail

DB="${DB:-bf2568_nyu_edu}"
DAY="${DAY:-2025-08-13}"
HIVE_URL="${HIVE_URL:-jdbc:hive2://localhost:10000}"

q() {
  beeline -u "$HIVE_URL" --silent=true --showHeader=true --outputformat=table \
    --hiveconf hive.resultset.use.unique.column.names=false \
    -e "USE $DB; $1" 2>/dev/null | grep -v -E '^\s*$'
}
step() { echo; echo "=================================================================="; echo " $1"; echo "=================================================================="; }
pause() { read -r -p "  [Enter] next step " _; }

step "1. Tables built in Hive from the MapReduce output (database $DB)"
q "SHOW TABLES;"
pause

step "2. Scale check: trips in the clean data and trips matched to a weather hour"
q "SELECT * FROM r0_sanity;"
pause

step "3. RQ1: each weather condition vs comparable normal hours (whole of 2025)"
q "SELECT cond_group AS weather, hours, actual_trips, expected_trips, pct_change
   FROM r1_conditions ORDER BY pct_change;"
pause

step "4. One day hour by hour: $DAY, actual trips vs the expected count for that hour"
q "SELECT substr(r.obs_hour, 12, 5) AS hour, r.cond AS weather, r.temp_c, r.precip_mm,
          r.trips AS actual, CAST(round(s.rate) AS INT) AS expected,
          round(100 * (r.trips / s.rate - 1), 1) AS pct_vs_expected
   FROM r5_hourly r
   JOIN seg_rate s ON s.seg_type = 'system' AND s.seg = 'all'
    AND s.month = r.month AND s.hod = r.hod AND s.wk = r.is_weekend
   WHERE substr(r.obs_hour, 1, 10) = '$DAY'
   ORDER BY hour;"
pause

step "5. Live aggregation: busiest stations on $DAY trips per rain hour vs per dry daytime hour"
q "SELECT n.station_name,
          round(sum(CASE WHEN w.is_rain = 1 THEN c.trips ELSE 0 END) / max(d.n_rain), 1) AS trips_per_rain_hour,
          round(sum(CASE WHEN w.cond IN ('normal', 'hot') AND w.obs_hour_of_day BETWEEN 7 AND 22
                         THEN c.trips ELSE 0 END) / max(d.n_dry), 1) AS trips_per_dry_hour
   FROM cb_station_hour c
   JOIN wx_class w ON c.hour_key = w.hour_key
   JOIN station_names n ON c.start_station_id = n.start_station_id
   CROSS JOIN (SELECT sum(CASE WHEN is_rain = 1 THEN 1 ELSE 0 END) AS n_rain,
                      sum(CASE WHEN cond IN ('normal', 'hot') AND obs_hour_of_day BETWEEN 7 AND 22
                               THEN 1 ELSE 0 END) AS n_dry
               FROM wx_class WHERE obs_date = '$DAY') d
   WHERE w.obs_date = '$DAY'
   GROUP BY n.station_name
   ORDER BY trips_per_dry_hour DESC
   LIMIT 10;"
pause

step "6. RQ4: Rain Recovery Gap, % below expected k hours after rain ends"
q "SELECT hours_after,
          max(CASE WHEN seg = 'all'    THEN gap_pct END) AS all_riders,
          max(CASE WHEN seg = 'member' THEN gap_pct END) AS member,
          max(CASE WHEN seg = 'casual' THEN gap_pct END) AS casual
   FROM r4_recovery
   WHERE seg IN ('all', 'member', 'casual')
   GROUP BY hours_after ORDER BY hours_after;"
pause

step "7. RQ5: demand model on $DAY (Python on the 8,606-row Hive output)"
python3 predict_demo.py "$DAY"
echo
echo "Custom what-if, e.g.:  python3 predict_demo.py $DAY --hour 8 --rain-mm 8"
