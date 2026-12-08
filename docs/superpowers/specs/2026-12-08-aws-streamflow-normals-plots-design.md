# USGS streamflow percentiles on AWS, with normals and per-gauge plots

Design, 2026-12-08. Supersedes the hosting and percentile sections of
`2026-03-13-usgs-percentiles-design.md`.

## Intent

The nightly USGS gauge percentiles are computed by a cron job on an old file server
(`bin/run-nightly.sh`) and pushed by rsync to `data.climate.umt.edu/share/operational-usgs/`.
The MCO drought dashboard (`mco-drought-dashboard`, `docs/index.html`,
`loadUsgsStreamflow()`) reads one GeoJSON from there and colors a dot per gauge.

Zach wants this product off the file server and on AWS, the way the GHCNd station product
is, and wants each gauge to have a seasonal plot the dashboard can open on click, the way
SNOTEL stations do. Once the AWS run is trusted, the old cron is shut down.

## Goals

1. A scheduled Fargate task in **us-west-2** runs the pipeline nightly with no dependence
   on the file server.
2. Outputs go to a **new, separate public S3 bucket**. Nothing in the `mco-snotel` bucket,
   repo or infrastructure is touched.
3. Percentiles are computed against **three reference periods**, following `mco-GHCNd`'s
   `CLIM_PERIODS` convention: rolling 30 years, fixed 1991–2020, and full record.
4. Percentiles are **empirical, by calendar day** (the same day of year in each reference
   year; no ±7-day pooling). The design must leave room to add a parametric flavor later.
5. One **seasonal plot per gauge**, in the `mco-snotel` plot convention, with a log
   discharge axis as in the HHP basin plot
   (`data.climate.umt.edu/share/hhp_v2_test/hhp-kgml-test/plots/huc10/huc4=0102/huc10-0102000102.png`).
   Only the latest night's plots are kept.
6. The bucket is laid out like `data2.climate.umt.edu/snotel/` (layout v1): stations table,
   raw daily data, normals by period, daily percentiles, `daily/latest/manifest.json`,
   plots with a completion marker, a `README.md` per folder.
7. The dashboard can switch with a one-line URL change: the bucket also carries
   `usgs_current_percentiles.geojson` with today's fields (`STAID`, `STANAME`, `time`,
   `value`, `fillColor`).

## Non-goals

- Changing `mco-drought-dashboard`. That is a follow-up in that repo (new URL, click opens
  the plot). This design only fixes the contract it will read.
- Parametric or smoothed normals for streamflow. Empirical only for now.
- Dated plot archives, plot backfill tooling, shadow runs, freshness alarms, CI image
  builds. `mco-snotel` has these; they can come later.
- A CloudFront / `data2.climate.umt.edu` front. The bucket is read directly, as GHCNd's is.
- Alaska, Hawaii and territories. Stations stay CONUS-only, as today.

## Anti-goals

- Writing to, reading from, or sharing Terraform state with `mco-snotel` or `mco-GHCNd`.
- Per-station API requests every night (the reason the original package was slow).
- Turning off the old cron as part of this work. Zach does that after cutover.

## What exists today (and what changes)

| Today | After |
|-------|-------|
| `init` pulls 1991→init-day history per station with `readNWISdv`, once, to RDS files on the server. `update` never appends. | History lives in the bucket as Parquet and is refreshed nightly in bulk. |
| Percentile = share of values within ±7 days of today's day of year, all cached years, ≥10 values. One reference, record length ignored. | Zero-inflated type-7 empirical CDF of the same calendar day across the period's years, per period, with a minimum number of valid years. |
| Reference date read from a file mounted from the server (`target_date` in the HHP KGML `huc10-current-percentiles_latest.json`). | `target_date` from the public copy of the same file, `https://data.climate.umt.edu/share/hhp_v2_test/hhp-kgml-test/huc10-current-percentiles_latest.json` (the URL the dashboard reads; it gave 2026-12-06 on 2026-12-08). On any failure, yesterday. The URL is an environment variable. `current_flow_percentile_time.txt`, which commit `6e4fa68` used, is stale (06-28-2026) and is not used. *Builder's call:* this keeps one soft dependency on the file share, only for the legacy file's `time` field, because that field exists to line the gauges up with the HHP basins. |
| Output rsynced to `fcfc-mcoapps`. | Output written to S3. `bin/run-nightly.sh` and `run.sh` are left in place until cutover. |

Percentile values on the map will change, because the method changes. That is accepted.

## Constraints

- AWS account and profile: the `mco` SSO profile, as `mco-GHCNd` uses. Region us-west-2.
  A VPC and subnets in us-west-2 with outbound internet are needed; the builder looks them
  up with the AWS CLI and confirms with Zach before `terraform apply`.
- Docker runs locally on this Mac (Apple silicon), at `/usr/local/bin/docker`. Images must
  be built `--platform linux/amd64`.
- USGS legacy NWIS web services are being retired. Both the legacy state-wide daily-values
  service and `api.waterdata.usgs.gov/ogcapi/v0/collections/daily` answered on 2026-12-08.
- The existing 8,500 RDS files are on the server, not on this Mac, and start in 1991.

## Approaches

**Daily data refresh.**
(a) One request per station per night: simple, about 8,500 requests, slow and rate-limited.
(b) Bulk trailing-window fetch for all stations (by state or bounding box) merged into the
stored record. **Chosen (Zach: "yes").** Use the new Water Data API; legacy only as a
fallback if the builder finds the new API cannot do it.

**Normals.**
(a) Keep the ±7-day pooled empirical method and derive bands from it.
(b) Follow the SNOTEL procedure through the `normals` package, empirical flavor only,
same calendar day, with defined periods. **Chosen (Zach: "follow normal procedure …
empirical is fine … just the julian day").**
(c) Fitted/smoothed gamma, as SNOTEL defaults to: not validated for streamflow; deferred.

**Plots.**
(a) PNG per gauge per night, latest only. **Chosen.**
(b) Dated plot folders as SNOTEL keeps: roughly 300 GB a year at 8,500 gauges; rejected.
(c) Ship quantiles and draw in the browser: not what was asked.

**Hosting.**
(a) Add a prefix to the `mco-snotel` bucket: rejected outright by Zach.
(b) New public bucket in us-west-2, GHCNd-style Terraform. **Chosen.**

## Design

### Reference periods

Calendar-year normals (`year_type = "cy"` in the `normals` package). For normals year Y
(the current calendar year):

| Role (GHCNd label) | Reference years | Y = 2026 | Period key |
|--------------------|-----------------|----------|------------|
| `rolling-30` | Y−30 … Y−1 | 1996–2025 | `cy1996-2025` |
| `fixed-1991-2020` | 1991–2020 | 1991–2020 | `cy1991-2020` |
| `full` | each gauge's first year … Y−1 | varies | `cypor-2025` |

Configured by a `CLIM_PERIODS` environment variable with GHCNd's syntax
(`rolling:30,fixed:1991:2020,full`), mapped onto `normals::period_years()` rules.

*Builder's call so far, for Zach to check:* periods end at Y−1 (complete years, frozen for
the year, as SNOTEL does) where GHCNd's rolling period includes the current year. This
keeps the plot bands from moving during the year.

### Normals

- Built with the `normals` package pinned at the commit `mco-snotel` pins
  (`5633296a…`), `family_empirical()`, `flavors = "empirical"`.
- A day's reference values are that calendar day in each reference year (Feb 29 uses
  Feb 28). Negative discharge is treated as missing. Zeros are real (ephemeral streams) and
  handled by the zero-inflated ECDF.
- Minimum valid years per day: 10 (`normals::min_valid_years(n, cap = 10)`), the SNOTEL
  rule. *Builder's call:* GHCNd requires 30; that would drop most gauges from
  `rolling-30` gaps and all young gauges, so 10 is used. A gauge-day below the minimum has
  no normal and no percentile for that period. For `full` the minimum is a hard 10 years
  for every gauge (what `mco-snotel` does), not the smaller of 10 and the gauge's own
  record length: a 4-year gauge gets no normals in any period.
- *Builder's call:* a gauge that joins the active list mid-year has its record fetched at
  once but gets normals at the next yearly build, not before. Its daily means are
  published and its plot shows the line alone until then. (HHP's basin climatology,
  1996–2025, is the same years as `rolling-30`.)
- Normals are built once per calendar year and frozen, together with the record they were
  built from. There is no separate yearly schedule: the nightly run builds any period whose
  normals for the current year are missing (first deploy, and the first run of January),
  then carries on.
- The flavor is carried in table columns and file names (`empirical`) so a parametric
  flavor can be added without a layout change.

### Daily percentiles

- For every gauge and every day of the current year with a daily mean, the percentile of
  that value against each period's normals (`normals::percentiles_table()`, 2 decimals).
- The map value keeps today's behavior: the latest instantaneous discharge from the USGS
  current-conditions endpoint, ranked against today's calendar-day distribution. The legacy
  GeoJSON uses the `rolling-30` period. `fillColor` uses the existing
  `percentile_to_color()` bins.

### Data

- **Stations:** the current-conditions OData call and CONUS filter in `R/stations.R`,
  unchanged in substance, plus station metadata written to `stations.parquet`.
- **One-time history build:** an `init` mode, run once as a Fargate task, pulls each
  gauge's whole daily-mean discharge record (parameter 00060, statistic 00003), not just
  1991 onward, so `full` means the full record. It is resumable and writes to the bucket as
  it goes. The first plan task is a spike to measure how long this takes through the new
  API and pick the request shape and concurrency. A Water Data API key (free, registered
  by Zach at `api.waterdata.usgs.gov/signup`) is stored in AWS Secrets Manager, passed to
  the task as `API_USGS_PAT`, and never written to the repo. If the full-record pull
  through the new API would take more than about 12 hours, `init` uses
  `dataRetrieval::readNWISdv` (the legacy service the repo uses today) for the one-time
  pull only; the nightly refresh uses the new API either way.
- **Nightly refresh:** fetch a trailing window (default 45 days, configurable) of daily
  means for all gauges in bulk and replace those days in the current year's file, since
  USGS revises provisional values. Gauges new to the active list get their whole record
  fetched then.

### Bucket layout

New bucket, default name `mco-usgs` (variable), public read, CORS `GET`/`HEAD`
from any origin. Paths mirror SNOTEL layout v1:

```
README.md
stations.parquet
raw/streamflow_cy{YYYY}.parquet                      daily means, every gauge
normals/{period}/normals_{period}.parquet            every gauge, day; flavor column
normals/{period}/reference_{period}.parquet          the frozen record
normals/{period}/provenance_{period}.json
daily/percentiles/{period}/percentiles_{period}_cy{YYYY}.parquet
daily/latest/manifest.json
daily/latest/percentiles_{role}.parquet
daily/latest/usgs_current_percentiles.geojson        legacy fields, time = reference date
daily/latest/usgs_current_realtime_percentiles.geojson   legacy fields, time = today
daily/plots/latest/{flavor}/{station}_flow_{role}_{flavor}.png
daily/plots/latest/index.json                        completion marker: date, period, count
cache/                                               pipeline state, not for use
```

`manifest.json` carries `layout_version`, `date`, `year`, `updated`, `files`, `normals`
(role → folder) and `plots` (role → folder), as SNOTEL's does. It is written last. Plot
file names carry no date, so each night overwrites the last; the marker says which date
they show. Paths live in one layout config file, not scattered through the code. Each
folder gets a `README.md`, and the repo gets a `CONSUMERS.md` describing the contract.

### Plots

One 1500 × 1000 px PNG per gauge for the `rolling-30` period (which periods are plotted is
configurable), drawn with the `normals` plot helpers so frame, legend, fonts, logos and
palette match SNOTEL:

- X: January to December of the current year, monthly gridlines.
- Y: discharge in ft³/s on a log₁₀ axis. Zero flows cannot be drawn on a log axis; the
  builder picks and documents the treatment (for example a floor at a small positive
  value, labelled).
- Bands: USDM classes D4–D0 and W0–W4 from the normals' quantiles (2, 5, 10, 20, 30, 70,
  80, 90, 95, 98, with the outer classes running to the 1st and 99th), median dashed.
- This year's daily means as a black line with a white halo.
- Title: gauge name and ID. Subtitle: date and a conditions sentence
  (`normals::plot_conditions()`). Caption: "Empirical History", USGS site number.
  Legend title: "Historical Conditions 1996–2025".
- A gauge with no normals gets its line alone and a "Too short a record for normals"
  subtitle, as SNOTEL does.

Plotting runs in parallel across the task's cores.

### Infrastructure

Terraform in `terraform/`, adapted from `mco-GHCNd/terraform/` with its own local state:
ECR repository, ECS cluster and Fargate task definition, task and execution IAM roles
(task role limited to this bucket), EventBridge Scheduler nightly schedule
(`America/Denver`), CloudWatch log group, the S3 bucket. `scripts/ecr-push.sh` builds and
pushes the image from this Mac. Schedule time, CPU and memory are variables; the builder
sets defaults from measured run time (start at 4 vCPU / 16 GB, as GHCNd and SNOTEL use),
keeping the current early-morning Mountain run time unless measurement says otherwise.

The Dockerfile follows `mco-snotel`'s (pinned R, fonts, AWS CLI, `normals` at a pinned
SHA) since the plots depend on that stack.

### Cutover

1. `terraform apply`, push image, run `init` once, then a manual nightly run.
2. Compare the new GeoJSON with the server's for station coverage and sanity (values will
   differ by method).
3. Zach points the dashboard at the new URL and adds the click-to-plot panel (follow-up).
4. Zach disables the old cron.

## Left to the builder

- Request shape, paging, concurrency and retry policy against the Water Data API.
- Internal module layout in `R/`, and how much of the current code survives.
- In-memory strategy for the full-record reference (it is large for `full`).
- Zero-flow treatment on the log axis; y-axis limits.
- Tests: period resolution, calendar-day reference selection, percentile values on a small
  synthetic record, layout keys, GeoJSON fields.
- README and bucket README wording.
