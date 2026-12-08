# raw/

`streamflow_cy<YYYY>.parquet`: daily mean discharge for every gauge and day of a calendar
year, from the USGS Water Data API (parameter 00060, statistic 00003). Columns `site_id`
(`USGS-06192500`), `date`, `discharge_cfs` (ft³/s; missing where USGS reports none) and
`approval` (`A` approved, `P` provisional). The last 45 days are refetched every night,
since USGS revises provisional values.
