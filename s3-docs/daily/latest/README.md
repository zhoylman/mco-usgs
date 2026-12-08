# daily/latest/

The current state, rewritten every night. `manifest.json` is written last and names
everything else: `date` (newest daily mean), `year`, `updated`, `files`, `normals` (role
→ normals folder), `plots` (role → plot folder), `refresh_failed`.

- `percentiles_<role>.parquet`: the year's daily means and percentiles for one period.
  Columns `flavor`, `date`, `site_id`, `discharge_cfs`, `flow_ptile`, `flow_standardized`.
- `usgs_current_percentiles.geojson`: one point per gauge with `STAID`, `STANAME`, `time`,
  `value`, `fillColor`. `value` is the percentile of the latest instantaneous discharge
  against today's distribution (`rolling-30`). `time` is the date of the HHP streamflow
  model's latest percentiles.
- `usgs_current_realtime_percentiles.geojson`: the same, with `time` set to today.
