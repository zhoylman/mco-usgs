# USGS streamflow: daily data, normals and percentiles

Daily mean discharge (ft³/s) from every active USGS stream gauge in the contiguous U.S.,
with normals, percentiles and plots, processed by the Montana Climate Office. Updated by
a run that starts at 2 AM Mountain. Source and methods:
[github.com/zhoylman/usgs-percentiles](https://github.com/zhoylman/usgs-percentiles).
Building an app on these data: see `CONSUMERS.md` in that repository.

| Path | Contents |
|------|----------|
| `daily/latest/` | This year's daily means and percentiles for each period, the map GeoJSONs and `manifest.json`. Start here. |
| `stations.parquet` | Active gauges: `site_id`, `name`, `latitude`, `longitude`, `current_cfs`, `current_time`. |
| `raw/streamflow_cy<YYYY>.parquet` | Daily mean discharge for every gauge and day of a calendar year. |
| `normals/<period>/` | A period's normals for every gauge and day, with the record they were built from. |
| `daily/percentiles/<period>/` | Each year's daily means and percentiles. |
| `daily/plots/latest/` | Tonight's seasonal plot for every gauge (PNG). |
| `cache/` | Pipeline state. Not for use. |

`<period>` names the reference years: `cy1996-2025` is calendar 1996 through 2025;
`cypor-2025` is each gauge's whole record through 2025. Roles: `rolling-30` (the 30 years
before the current one), `fixed-1991-2020`, `full`. Percentiles are empirical, from the
same calendar day in each reference year, and need 10 valid years.
