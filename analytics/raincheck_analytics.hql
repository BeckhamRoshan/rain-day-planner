SET hive.exec.dynamic.partition.mode=nonstrict;
SET hive.auto.convert.join=true;
SET mapreduce.map.memory.mb=4096;
SET mapreduce.reduce.memory.mb=4096;

CREATE DATABASE IF NOT EXISTS ${hivevar:DB};
USE ${hivevar:DB};

DROP TABLE IF EXISTS cb_trips;
CREATE EXTERNAL TABLE cb_trips (
  ride_id STRING, rideable_type STRING, member_casual STRING,
  started_at STRING, ended_at STRING, start_date STRING,
  start_hour INT, day_of_week INT, is_weekend INT, duration_min DOUBLE,
  start_station_id STRING, start_station_name STRING,
  end_station_id STRING, end_station_name STRING,
  start_lat DOUBLE, start_lng DOUBLE, end_lat DOUBLE, end_lng DOUBLE,
  outside_nyc_flag INT, missing_end_station_flag INT, long_trip_flag INT)
ROW FORMAT DELIMITED FIELDS TERMINATED BY '\t'
STORED AS TEXTFILE
LOCATION '${hivevar:BASE}/clean/citibike';

DROP TABLE IF EXISTS wx_hours;
CREATE EXTERNAL TABLE wx_hours (
  obs_hour STRING, obs_date STRING, obs_hour_of_day INT, day_of_week INT,
  is_weekend INT, source_obs_time_lst STRING, report_type STRING,
  temp_c DOUBLE, precip_mm DOUBLE, precip_trace INT, precip_missing INT,
  rain_intensity STRING, temp_category STRING, wind_ms DOUBLE,
  rel_humidity_pct DOUBLE, visibility_km DOUBLE, weather_codes STRING,
  is_rain INT, is_snow INT, suspect_flag INT)
ROW FORMAT DELIMITED FIELDS TERMINATED BY '\t'
STORED AS TEXTFILE
LOCATION '${hivevar:BASE}/clean/noaa';

DROP TABLE IF EXISTS holidays;
CREATE TABLE holidays AS
SELECT stack(11,
  '2025-01-01','2025-01-20','2025-02-17','2025-05-26','2025-06-19',
  '2025-07-04','2025-09-01','2025-10-13','2025-11-11','2025-11-27',
  '2025-12-25') AS hdate;

DROP TABLE IF EXISTS wx_step;
CREATE TABLE wx_step STORED AS ORC AS
SELECT w.*,
       substr(w.obs_hour, 1, 13)                        AS hour_key,
       substr(w.obs_date, 1, 7)                         AS month,
       CASE WHEN w.is_rain = 1 OR w.is_snow = 1 THEN 1 ELSE 0 END AS wet,
       CASE WHEN h.hdate IS NULL THEN 0 ELSE 1 END      AS is_holiday
FROM wx_hours w
LEFT JOIN holidays h ON w.obs_date = h.hdate;

DROP TABLE IF EXISTS wx_class;
CREATE TABLE wx_class STORED AS ORC AS
SELECT t.*,
       CASE
         WHEN is_holiday = 1 THEN 'holiday'
         WHEN is_snow = 1    THEN 'snow'
         WHEN is_rain = 1 THEN
           CASE rain_intensity
             WHEN 'light'    THEN 'rain_light'
             WHEN 'moderate' THEN 'rain_moderate'
             WHEN 'heavy'    THEN 'rain_heavy'
             ELSE 'rain_unmeasured'
           END
         WHEN hrs_since_wet BETWEEN 1 AND 12 THEN
           concat('after_', lpad(cast(hrs_since_wet AS STRING), 2, '0'), '_', wet_end_tod)
         WHEN temp_category = 'hot' THEN 'hot'
         ELSE 'normal'
       END AS cond
FROM (
  SELECT s.*,
         CAST((unix_timestamp(s.obs_hour) - s.last_wet_ts) / 3600 AS INT) AS hrs_since_wet,
         CASE
           WHEN s.last_wet_ts IS NULL THEN NULL
           WHEN CAST(from_unixtime(s.last_wet_ts, 'H') AS INT) BETWEEN 5 AND 11 THEN 'am'
           WHEN CAST(from_unixtime(s.last_wet_ts, 'H') AS INT) BETWEEN 12 AND 18 THEN 'pm'
           ELSE 'night'
         END AS wet_end_tod
  FROM (
    SELECT x.*,
           max(CASE WHEN x.wet = 1 THEN unix_timestamp(x.obs_hour) END)
             OVER (ORDER BY x.obs_hour ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
             AS last_wet_ts
    FROM wx_step x
  ) s
) t;

DROP VIEW IF EXISTS cond_map;
CREATE VIEW cond_map AS
SELECT DISTINCT cond,
       CASE WHEN cond LIKE 'rain%'  THEN 'rain'
            WHEN cond LIKE 'after%' THEN 'after_rain'
            ELSE cond END                                        AS cond_group,
       CASE WHEN cond LIKE 'after%' THEN CAST(substr(cond, 7, 2) AS INT) END AS after_k,
       CASE WHEN cond LIKE 'after%' THEN substr(cond, 10) END              AS after_tod
FROM wx_class;

DROP TABLE IF EXISTS cell_hours;
CREATE TABLE cell_hours STORED AS ORC AS
SELECT month, obs_hour_of_day AS hod, is_weekend AS wk, cond, count(*) AS n_hours
FROM wx_class
GROUP BY month, obs_hour_of_day, is_weekend, cond;

DROP TABLE IF EXISTS cb_station_hour;
CREATE TABLE cb_station_hour STORED AS ORC AS
SELECT substr(started_at, 1, 13) AS hour_key,
       start_station_id, member_casual, rideable_type,
       count(*)                  AS trips
FROM cb_trips
GROUP BY substr(started_at, 1, 13), start_station_id, member_casual, rideable_type;

DROP TABLE IF EXISTS station_names;
CREATE TABLE station_names STORED AS ORC AS
SELECT start_station_id, max(start_station_name) AS station_name,
       avg(start_lat) AS lat, avg(start_lng) AS lng, count(*) AS trips_2025
FROM cb_trips
GROUP BY start_station_id;

DROP TABLE IF EXISTS seg_cell_trips;
CREATE TABLE seg_cell_trips STORED AS ORC AS
SELECT seg_type, seg, month, hod, wk, cond, sum(trips) AS trips
FROM (
  SELECT j.month, j.hod, j.wk, j.cond, j.trips, e.seg_type, e.seg
  FROM (
    SELECT w.month, w.obs_hour_of_day AS hod, w.is_weekend AS wk, w.cond,
           c.member_casual, c.rideable_type, c.start_station_id, c.trips
    FROM cb_station_hour c
    JOIN wx_class w ON c.hour_key = w.hour_key
  ) j
  LATERAL VIEW stack(5,
      'system',  'all',
      'rider',   j.member_casual,
      'bike',    j.rideable_type,
      'rider_bike', concat(j.member_casual, '/', j.rideable_type),
      'station', j.start_station_id) e AS seg_type, seg
) u
GROUP BY seg_type, seg, month, hod, wk, cond;

DROP TABLE IF EXISTS seg_rate;
CREATE TABLE seg_rate STORED AS ORC AS
SELECT t.seg_type, t.seg, t.month, t.hod, t.wk,
       t.trips / h.n_hours AS rate
FROM seg_cell_trips t
JOIN cell_hours h
  ON t.month = h.month AND t.hod = h.hod AND t.wk = h.wk AND h.cond = 'normal'
WHERE t.cond = 'normal';

DROP TABLE IF EXISTS seg_expected;
CREATE TABLE seg_expected STORED AS ORC AS
SELECT r.seg_type, r.seg, h.cond, sum(r.rate * h.n_hours) AS expected
FROM seg_rate r
JOIN cell_hours h ON r.month = h.month AND r.hod = h.hod AND r.wk = h.wk
WHERE h.cond <> 'holiday'
GROUP BY r.seg_type, r.seg, h.cond;

DROP TABLE IF EXISTS seg_actual;
CREATE TABLE seg_actual STORED AS ORC AS
SELECT t.seg_type, t.seg, t.cond, sum(t.trips) AS actual
FROM seg_cell_trips t
JOIN cell_hours n
  ON t.month = n.month AND t.hod = n.hod AND t.wk = n.wk AND n.cond = 'normal'
WHERE t.cond <> 'holiday'
GROUP BY t.seg_type, t.seg, t.cond;

DROP TABLE IF EXISTS seg_effect;
CREATE TABLE seg_effect STORED AS ORC AS
SELECT coalesce(a.seg_type, e.seg_type) AS seg_type,
       coalesce(a.seg, e.seg)           AS seg,
       coalesce(a.cond, e.cond)         AS cond,
       coalesce(a.actual, 0)            AS actual,
       coalesce(e.expected, 0)          AS expected
FROM seg_actual a
FULL OUTER JOIN seg_expected e
  ON a.seg_type = e.seg_type AND a.seg = e.seg AND a.cond = e.cond;

DROP TABLE IF EXISTS cond_hours;
CREATE TABLE cond_hours STORED AS ORC AS
SELECT h.cond, sum(h.n_hours) AS n_hours
FROM cell_hours h
JOIN cell_hours n ON h.month = n.month AND h.hod = n.hod AND h.wk = n.wk AND n.cond = 'normal'
WHERE h.cond <> 'holiday'
GROUP BY h.cond;

DROP TABLE IF EXISTS r1_conditions;
CREATE TABLE r1_conditions AS
SELECT m.cond_group,
       sum(ch.n_hours)                                   AS hours,
       round(sum(e.actual))                              AS actual_trips,
       round(sum(e.expected))                            AS expected_trips,
       round(sum(e.actual) / sum(ch.n_hours), 1)         AS actual_per_hour,
       round(sum(e.expected) / sum(ch.n_hours), 1)       AS expected_per_hour,
       round(100 * (sum(e.actual) / sum(e.expected) - 1), 1) AS pct_change
FROM seg_effect e
JOIN cond_map m    ON e.cond = m.cond
JOIN cond_hours ch ON e.cond = ch.cond
WHERE e.seg_type = 'system'
GROUP BY m.cond_group;

DROP TABLE IF EXISTS r1_rain_intensity;
CREATE TABLE r1_rain_intensity AS
SELECT e.cond, ch.n_hours AS hours,
       round(e.actual) AS actual_trips, round(e.expected) AS expected_trips,
       round(100 * (e.actual / e.expected - 1), 1) AS pct_change
FROM seg_effect e
JOIN cond_hours ch ON e.cond = ch.cond
WHERE e.seg_type = 'system' AND (e.cond LIKE 'rain%' OR e.cond IN ('snow', 'hot'));

DROP TABLE IF EXISTS r2_station_rain;
CREATE TABLE r2_station_rain AS
SELECT e.seg AS station_id, s.station_name, s.lat, s.lng, s.trips_2025,
       round(sum(e.actual))   AS rain_actual,
       round(sum(e.expected)) AS rain_expected,
       round(sum(e.expected) - sum(e.actual)) AS trips_lost,
       round(100 * (sum(e.actual) / sum(e.expected) - 1), 1) AS pct_change
FROM seg_effect e
JOIN cond_map m ON e.cond = m.cond AND m.cond_group = 'rain'
LEFT JOIN station_names s ON e.seg = s.start_station_id
WHERE e.seg_type = 'station'
GROUP BY e.seg, s.station_name, s.lat, s.lng, s.trips_2025
HAVING sum(e.expected) >= 200;

DROP TABLE IF EXISTS r3_segments;
CREATE TABLE r3_segments AS
SELECT e.seg_type, e.seg, m.cond_group,
       round(sum(e.actual)) AS actual_trips, round(sum(e.expected)) AS expected_trips,
       round(100 * (sum(e.actual) / sum(e.expected) - 1), 1) AS pct_change
FROM seg_effect e
JOIN cond_map m ON e.cond = m.cond
WHERE e.seg_type IN ('rider', 'bike', 'rider_bike')
GROUP BY e.seg_type, e.seg, m.cond_group;

DROP TABLE IF EXISTS r4_recovery;
CREATE TABLE r4_recovery AS
SELECT e.seg_type, e.seg, m.after_k AS hours_after,
       round(sum(e.actual)) AS actual_trips, round(sum(e.expected)) AS expected_trips,
       round(100 * (1 - sum(e.actual) / sum(e.expected)), 1) AS gap_pct
FROM seg_effect e
JOIN cond_map m ON e.cond = m.cond AND m.cond_group = 'after_rain'
WHERE e.seg_type IN ('system', 'rider', 'bike')
GROUP BY e.seg_type, e.seg, m.after_k;

DROP TABLE IF EXISTS r4_recovery_tod;
CREATE TABLE r4_recovery_tod AS
SELECT m.after_tod AS rain_ended, m.after_k AS hours_after,
       sum(ch.n_hours) AS hours,
       round(sum(e.actual)) AS actual_trips, round(sum(e.expected)) AS expected_trips,
       round(100 * (1 - sum(e.actual) / sum(e.expected)), 1) AS gap_pct
FROM seg_effect e
JOIN cond_map m    ON e.cond = m.cond AND m.cond_group = 'after_rain'
JOIN cond_hours ch ON e.cond = ch.cond
WHERE e.seg_type = 'system'
GROUP BY m.after_tod, m.after_k;

DROP TABLE IF EXISTS r4_station_recovery;
CREATE TABLE r4_station_recovery AS
SELECT e.seg AS station_id, s.station_name,
       round(sum(e.actual)) AS actual_trips, round(sum(e.expected)) AS expected_trips,
       round(100 * (1 - sum(e.actual) / sum(e.expected)), 1) AS gap_pct_k1_3
FROM seg_effect e
JOIN cond_map m ON e.cond = m.cond AND m.cond_group = 'after_rain' AND m.after_k <= 3
LEFT JOIN station_names s ON e.seg = s.start_station_id
WHERE e.seg_type = 'station'
GROUP BY e.seg, s.station_name
HAVING sum(e.expected) >= 100;

DROP TABLE IF EXISTS r5_hourly;
CREATE TABLE r5_hourly AS
SELECT w.obs_hour, w.month, w.obs_hour_of_day AS hod, w.day_of_week, w.is_weekend,
       w.is_holiday, w.cond, w.temp_c, w.precip_mm, w.precip_missing, w.wind_ms,
       w.rel_humidity_pct, w.visibility_km, w.is_rain, w.is_snow, w.hrs_since_wet,
       coalesce(t.trips, 0)   AS trips,
       coalesce(t.member, 0)  AS member_trips,
       coalesce(t.casual, 0)  AS casual_trips,
       coalesce(t.ebike, 0)   AS ebike_trips
FROM wx_class w
LEFT JOIN (
  SELECT hour_key, sum(trips) AS trips,
         sum(CASE WHEN member_casual = 'member' THEN trips ELSE 0 END) AS member,
         sum(CASE WHEN member_casual = 'casual' THEN trips ELSE 0 END) AS casual,
         sum(CASE WHEN rideable_type = 'electric_bike' THEN trips ELSE 0 END) AS ebike
  FROM cb_station_hour GROUP BY hour_key
) t ON w.hour_key = t.hour_key;

DROP TABLE IF EXISTS r0_sanity;
CREATE TABLE r0_sanity AS
SELECT 'normal_effect_max_abs_pct' AS check_name,
       round(max(abs(100 * (actual / expected - 1))), 4) AS value
FROM seg_effect WHERE cond = 'normal' AND expected > 0
UNION ALL
SELECT 'trips_in_clean_table', count(*) FROM cb_trips
UNION ALL
SELECT 'trips_matched_to_weather_hour', sum(trips) FROM r5_hourly
UNION ALL
SELECT 'weather_hours', count(*) FROM wx_class
UNION ALL
SELECT 'normal_hours', count(*) FROM wx_class WHERE cond = 'normal';
