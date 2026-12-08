# normals/

One folder per reference period, built once a year and then frozen.

- `normals_<period>.parquet`: `flavor`, `date`, `site_id`, `n_valid`, `ref_first_year`,
  `ref_last_year`, `mean`, `q0000` … `q1000`. One row per gauge and day of the normals
  year; match on month and day. Quantiles are missing under 10 valid years.
- `reference_<period>.parquet`: `site_id`, `date`, `discharge_cfs`. The record the normals
  were built from; daily percentiles are computed against it.
- `provenance_<period>.json`: role, reference years, method, package version, build time.

The only flavor is `empirical`: the zero-inflated type-7 empirical CDF of the same
calendar day in each reference year (Feb 29 uses Feb 28 where there was none).
