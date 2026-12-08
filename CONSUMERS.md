# Using MCO USGS streamflow data in an application

For apps that read these data directly in a browser or service.

## Host

Base URL: **`https://mco-usgs.s3.us-west-2.amazonaws.com/`** (the public `mco-usgs`
bucket). Any origin may `GET`; `Content-Range`, `ETag`, `Accept-Ranges` and
`Content-Length` are exposed, so Parquet range requests work from the browser.

## Finding the current date

`GET daily/latest/manifest.json`. It is written last, after everything it names:

| Field | Contents |
|-------|----------|
| `date` | Newest date with a daily mean |
| `year` | The normals (calendar) year in hand |
| `updated` | When it was published (UTC) |
| `files` | The current tables and GeoJSONs under `daily/latest/` |
| `normals` | Role → that role's normals folder, e.g. `normals/cy1996-2025` |
| `plots` | Plotted role → plot folder (`daily/plots/latest`) |
| `refresh_failed` | Date windows the nightly refresh could not fetch (normally empty) |

The run starts at 2 AM Mountain. On January 1 the year in hand is still the old one;
the new year's normals are built on January 2.

## Paths

`{role}` = `rolling-30` | `fixed-1991-2020` | `full`; `{period}` = the role's period for
the year (`cy1996-2025`, `cy1991-2020`, `cypor-2025` in 2026; read it from the manifest's
`normals`); `{flavor}` = `empirical`; `{site_id}` = `USGS-06192500`; `{YYYY}` = calendar year.

| Data | Path |
|------|------|
| Gauges (name, location, latest discharge) | `stations.parquet` |
| Daily mean discharge, every gauge, one calendar year | `raw/streamflow_cy{YYYY}.parquet` |
| Normals, every gauge and day | `normals/{period}/normals_{period}.parquet` |
| The record the normals were built from | `normals/{period}/reference_{period}.parquet` |
| Which years and method were used | `normals/{period}/provenance_{period}.json` |
| Daily means and percentiles, year to date | `daily/percentiles/{period}/percentiles_{period}_cy{YYYY}.parquet` |
| The same for the current year | `daily/latest/percentiles_{role}.parquet` |
| Map layer (legacy fields) | `daily/latest/usgs_current_percentiles.geojson` |
| Map layer stamped with today's date | `daily/latest/usgs_current_realtime_percentiles.geojson` |
| Plots | `daily/plots/latest/{flavor}/{site_id}_flow_{role}_{flavor}.png` |
| Which date the plots show | `daily/plots/latest/index.json` |

## Columns

Discharge is in ft³/s.

- **Stations:** `site_id`, `name`, `latitude`, `longitude`, `current_cfs`, `current_time`.
- **Daily data** (`raw/`): `site_id`, `date`, `discharge_cfs`, `approval` (`A` approved, `P` provisional).
- **Normals:** `flavor`, `date` (in the normals year; match on month and day), `site_id`,
  `n_valid`, `ref_first_year`, `ref_last_year`, `mean`, `q0000` … `q1000` (19 quantiles;
  `q0500` is the median). Quantiles are missing where the gauge has under 10 valid years.
- **Percentiles:** `flavor`, `date`, `site_id`, `discharge_cfs`, `flow_ptile` (0–100, to
  0.01), `flow_standardized` (the normal quantile of the percentile, within ±4).
  `flow_ptile` is missing where there is no normal.
- **Reference:** `site_id`, `date`, `discharge_cfs`.
- **GeoJSON:** `STAID`, `STANAME`, `time`, `value` (percentile, `rolling-30`; null without
  a normal or a current reading), `fillColor`.

## Plots

A gauge's plot is at
`daily/plots/latest/empirical/{site_id}_flow_rolling-30_empirical.png`. The files are
replaced every night; read `date` from `daily/plots/latest/index.json` to label them, and
treat a 404 as "no plot for this gauge today". Send a cache-busting query
(`?d={date}`) if a stale image matters.

## Switching the drought dashboard

`mco-drought-dashboard/docs/index.html`, `loadUsgsStreamflow()`: replace
`https://data.climate.umt.edu/share/operational-usgs/usgs_current_percentiles.geojson`
with `https://mco-usgs.s3.us-west-2.amazonaws.com/daily/latest/usgs_current_percentiles.geojson`.
The fields are the same. For click-to-plot, follow `showSnotelPanel()` with the plot path
above and `STAID` as `{site_id}`.

## Which period

`rolling-30` is the default for display and the one the map and plots use; it is the same
years as the HHP basin climatology. `fixed-1991-2020` matches NOAA's current climate
normals period. `full` uses every year a gauge has. Label the period wherever values are
shown, and note that percentile values differ from the old file-server product, which
pooled ±7 days around the date over all years since 1991.
