#!/usr/bin/env bash
set -euo pipefail

HIVE_URL="${HIVE_URL:-jdbc:hive2://localhost:10000}"
DB="${DB:-${USER%%_*}_raincheck}"
BASE="${BASE:-/user/$USER/raincheck}"
OUT="${OUT:-results}"
mkdir -p "$OUT"

BL=(beeline -u "$HIVE_URL" --silent=true --hivevar DB="$DB" --hivevar BASE="$BASE"
    --hiveconf hive.resultset.use.unique.column.names=false)

echo "[1/2] Building tables in database $DB (input: $BASE/clean) ..."
time "${BL[@]}" -f raincheck_analytics.hql 2>&1 | tee "$OUT/hive_run.log"

echo "[2/2] Exporting result tables to $OUT/ ..."
for t in r0_sanity r1_conditions r1_rain_intensity r2_station_rain r3_segments \
         r4_recovery r4_recovery_tod r4_station_recovery r5_hourly; do
  "${BL[@]}" --outputformat=tsv2 --showHeader=true \
    -e "USE $DB; SELECT * FROM $t;" > "$OUT/$t.tsv"
  echo "  $t: $(($(wc -l < "$OUT/$t.tsv") - 1)) rows"
done

echo
echo "Sanity check (normal_effect_max_abs_pct must be 0):"
cat "$OUT/r0_sanity.tsv"
echo
echo "Done. Zip the folder and send it:  zip -r results.zip $OUT"
