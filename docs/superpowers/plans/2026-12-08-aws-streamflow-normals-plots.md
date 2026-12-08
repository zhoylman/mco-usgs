# USGS Streamflow on AWS: Normals, Percentiles and Plots — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Run the USGS gauge percentile pipeline nightly on Fargate in us-west-2, writing three-period empirical normals, percentiles, a legacy GeoJSON and one seasonal plot per gauge to a new public S3 bucket.

**Architecture:** One R pipeline image with two modes (`init`, `update`). All state lives in the bucket as Parquet; a local working directory mirrors bucket keys, so every stage runs offline in tests and uploads only when a bucket is set. Normals, percentiles and plot furniture come from the `normals` package (the one `mco-snotel` pins), empirical family, calendar-year normals.

**Tech Stack:** R 4.5.3 (rocker), `normals` @ `5633296a7aedd101d15059f29ab20ef7fdd0c144`, arrow, sf, httr2, ggplot2/ragg, AWS CLI v2, Terraform ≥ 1.5 (AWS provider ~> 5.0), Docker (`linux/amd64`).

**Spec:** `docs/superpowers/specs/2026-12-08-aws-streamflow-normals-plots-design.md`

**Reference code (read-only, not dependencies):** `/Users/zachary.hoylman/mco-GHCNd/terraform/` (infrastructure to adapt); `github.com/mt-climate-office/mco-snotel` `R/normals.R`, `R/plot_snotel.R`, `R/stages.R`, `Dockerfile` (how the `normals` package is called); `normals` `docs/API.md` at the pinned commit.

## Global Constraints

- Region `us-west-2`, AWS profile `mco`. Nothing reads, writes or shares state with `mco-snotel` or `mco-GHCNd`.
- Bucket default name `mco-usgs` (Terraform variable), public read, CORS `GET`/`HEAD` from `*`.
- Images build with `--platform linux/amd64`. Docker binary is `/usr/local/bin/docker`.
- `year_type = "cy"` everywhere. Periods for normals year Y end at Y−1.
- `CLIM_PERIODS` default `rolling:30,fixed:1991:2020,full`; roles are `rolling-30`, `fixed-1991-2020`, `full`.
- Flavor is always the string `empirical`. Minimum valid years is a hard 10 for every role.
- Discharge is parameter `00060`, statistic `00003`, in ft³/s. Negative values are missing; zeros are data.
- Gauge key is `site_id` = `"USGS-<number>"` in tables; file names use the same string.
- No per-gauge API request in the nightly path except for gauges new to the active list.
- `bin/run-nightly.sh`, `run.sh` and `logs/` are not modified or deleted.
- No secret, account-specific tfvars or tfstate is committed. Commits happen only when Zach has asked for them; otherwise leave changes staged and say so.
- `terraform apply`, image push and any task run need Zach's go-ahead at the time, with the plan output shown.

## Review Focus

1. A gauge whose current-year record is all `NA` or all zero: it still gets a plot (line absent or at the floor), and the run does not fail.
2. USGS bulk response is empty or errors for one state/bbox chunk: the run keeps yesterday's rows for those gauges and reports the chunk; it does not overwrite the year file with fewer gauges.
3. First run of January: no normals exist for the new year, so the run builds them before percentiles; the manifest is not written until they exist.
4. Feb 29 in a leap year and Dec 31 → Jan 1: the reference for Feb 29 is Feb 28; a 45-day refresh window that crosses New Year rewrites both year files.
5. The reference-date URL is down or returns JSON without `target_date`: the legacy GeoJSON's `time` is yesterday and the run succeeds.

## File Structure

| File | Responsibility |
|------|----------------|
| `Dockerfile` | Pinned R image with fonts, AWS CLI, `normals`. Rewritten from `mco-snotel`'s. |
| `scripts/test.sh` | Build the image and run every `tests/test_*.R` inside it. |
| `config/layout.yml` | Every bucket key template. |
| `R/config.R` | Environment → settings; `parse_clim_periods()`. |
| `R/layout.R` | `layout_key()`, role → period resolution. |
| `R/store.R` | Local mirror + S3 get/put/sync through the AWS CLI. |
| `R/stations.R` | Existing current-conditions call; adds `stations_table()`. |
| `R/waterdata.R` | Water Data API daily-values client. |
| `R/archive.R` | Year files: read, merge, init, nightly refresh. |
| `R/normals.R` | Record matrix, normals and percentiles per period. |
| `R/current.R` | Map percentile from the instantaneous value; legacy GeoJSON. Keeps `percentile_to_color()` (moved from `R/percentiles.R`, which is deleted with `R/history.R`). |
| `R/plot_streamflow.R` | The gauge plot. |
| `R/stages.R` | `stage_*()` functions and the manifest. |
| `R/main.R` | CLI: `init`, `update`. |
| `terraform/*.tf`, `scripts/ecr-push.sh` | Infrastructure, adapted from `mco-GHCNd`. |
| `README.md`, `CONSUMERS.md`, `s3-docs/**/README.md` | Docs and bucket READMEs. |

Tests are plain R scripts using `stopifnot()`, as `tests/test_percentiles.R` is today, run in the image by `scripts/test.sh`.

---

### Task 1: Image and test harness

**Files:**
- Modify: `Dockerfile`, `.dockerignore`
- Create: `scripts/test.sh`, `tests/test_image.R`
- Delete: `tests/test_percentiles.R` (its subject is replaced in Task 6)

**Interfaces:**
- Produces: image tag `mco-usgs:dev`; `scripts/test.sh [file ...]` runs the named tests (default: all `tests/test_*.R`) with the repo mounted at `/pipeline`, exit status non-zero on any failure.

- [ ] **Step 1: Write `tests/test_image.R`**

```r
stopifnot(identical(utils::packageDescription("normals")$RemoteSha,
                    "5633296a7aedd101d15059f29ab20ef7fdd0c144"))
for (p in c("arrow","sf","httr2","dplyr","tidyr","purrr","jsonlite","yaml","ggplot2","ragg","lubridate"))
  stopifnot(requireNamespace(p, quietly = TRUE))
stopifnot(nzchar(Sys.which("aws")))
normals::register_plot_fonts()
cat("PASS image\n")
```

- [ ] **Step 2: Write `scripts/test.sh`** — `docker build --platform linux/amd64 -t mco-usgs:dev .`, then for each test `docker run --rm --platform linux/amd64 -v "$PWD:/pipeline" -w /pipeline --entrypoint Rscript mco-usgs:dev <test>`. Run it: expected to fail on `normals` missing.
- [ ] **Step 3: Rewrite `Dockerfile`** from `mco-snotel`'s: same base image digest, `OPENBLAS`/`OMP` env, `fonts-urw-base35`, AWS CLI, `install2.r` list plus `sf`, `glue`, and the system libraries `sf` needs (`libgdal-dev libgeos-dev libproj-dev libudunits2-dev`); `normals` at the pinned SHA with the SHA check. Drop the snotel-only version pins on `RcppArmadillo`/`fastpng`/`colorfast` checks only if they fail to resolve; keep the packages. `WORKDIR /pipeline`, `COPY . /pipeline`, `ENTRYPOINT ["Rscript", "R/main.R"]`, `CMD ["update"]`.
- [ ] **Step 4: Run `scripts/test.sh tests/test_image.R`** — expected `PASS image`.
- [ ] **Step 5: Commit** (`build: pinned image with normals package and test harness`).

### Task 2: Settings, periods and layout

**Files:**
- Create: `config/layout.yml`, `R/config.R`, `R/layout.R`, `tests/test_layout.R`

**Interfaces:**
- Produces:
  - `settings()` → list: `bucket` (`S3_BUCKET`, `""` = local only), `work_dir` (`WORK_DIR`, default `/data`), `clim_periods` (parsed), `plot_roles` (`PLOT_ROLES`, default `"rolling-30"`), `map_role` (`"rolling-30"`), `refresh_days` (`REFRESH_DAYS`, 45L), `cores` (`CORES`, 1L), `ref_date_url` (`REF_DATE_URL`, default the HHP JSON URL in the spec), `station_limit` (`STATION_LIMIT`, `NA` = all; for tests and smoke runs), `api_key` (`API_USGS_PAT`).
  - `parse_clim_periods(x)` → named list keyed by role, each `list(rule = "rolling", length = 30L)`, `list(rule = "fixed", first = 1991L, last = 2020L)` or `list(rule = "por")`.
  - `role_years(role_spec, year, first_year = NULL)` → integer vector of reference years.
  - `period_key(role_spec, year)` → `"cy1996-2025"`, `"cy1991-2020"`, `"cypor-2025"`.
  - `layout_key(id, ...)` → bucket key string from `config/layout.yml`; error on an unknown id or a missing variable.

- [ ] **Step 1: Write `tests/test_layout.R`**

```r
source("R/config.R"); source("R/layout.R")
p <- parse_clim_periods("rolling:30,fixed:1991:2020,full")
stopifnot(identical(names(p), c("rolling-30", "fixed-1991-2020", "full")))
stopifnot(identical(role_years(p[["rolling-30"]], 2026L), 1996:2025))
stopifnot(identical(role_years(p[["fixed-1991-2020"]], 2026L), 1991:2020))
stopifnot(identical(role_years(p[["full"]], 2026L, first_year = 1902L), 1902:2025))
stopifnot(identical(period_key(p[["rolling-30"]], 2026L), "cy1996-2025"),
          identical(period_key(p[["full"]], 2026L), "cypor-2025"))
stopifnot(identical(layout_key("raw", year = 2026), "raw/streamflow_cy2026.parquet"),
          identical(layout_key("normals_table", period = "cy1996-2025"),
                    "normals/cy1996-2025/normals_cy1996-2025.parquet"),
          identical(layout_key("plot", flavor = "empirical", subject = "USGS-06192500", role = "rolling-30"),
                    "daily/plots/latest/empirical/USGS-06192500_flow_rolling-30_empirical.png"),
          identical(layout_key("latest_manifest"), "daily/latest/manifest.json"))
stopifnot(inherits(try(layout_key("nope"), silent = TRUE), "try-error"),
          inherits(try(parse_clim_periods("weekly:3"), silent = TRUE), "try-error"))
cat("PASS layout\n")
```

- [ ] **Step 2: Run it** — fails (`R/config.R` missing).
- [ ] **Step 3: Write `config/layout.yml`** with ids `subjects`, `raw`, `normals_table`, `reference`, `provenance`, `percentiles`, `latest_copy`, `latest_manifest`, `geojson`, `geojson_realtime`, `plot`, `plot_index`, `cache`, using exactly the templates in the spec's "Bucket layout" block (`{year}`, `{period}`, `{role}`, `{flavor}`, `{subject}`).
- [ ] **Step 4: Implement `R/config.R` and `R/layout.R`.** `role_years`/`period_key` delegate to `normals::period_years()` and `normals::period_key(..., "cy", por = )`.
- [ ] **Step 5: Run the test** — `PASS layout`. Commit (`feat: settings, period rules and bucket layout`).

### Task 3: Local mirror and S3

**Files:**
- Create: `R/store.R`, `tests/test_store.R`

**Interfaces:**
- Consumes: `settings()`.
- Produces (all keys are bucket keys; the local path is `file.path(work_dir, key)`):
  - `store_path(key)` → local path, parent directory created.
  - `store_fetch(key)` → local path if the object exists (downloads when a bucket is set and the local copy is absent), else `NULL`.
  - `store_put(key, content_type = NULL, cache_control = NULL)` → uploads the local file when a bucket is set; no-op otherwise; returns the key.
  - `store_sync_up(prefix, delete = FALSE)` → `aws s3 sync` of a local folder to the same prefix.
  - `write_pq(x, key)` / `read_pq(key, ...)` → Parquet (zstd) at the local path; `read_pq` returns `NULL` when `store_fetch` does.
  - Every AWS CLI failure stops with the command's stderr.

- [ ] **Step 1: Write `tests/test_store.R`** — with `S3_BUCKET=""` and `WORK_DIR=tempdir()`: `write_pq(data.frame(a = 1:3), "x/y.parquet")` then `read_pq("x/y.parquet")$a` is `1:3`; `store_fetch("missing.parquet")` is `NULL`; `store_put("x/y.parquet")` returns `"x/y.parquet"` and calls no process (assert by setting `PATH=""` for the call).
- [ ] **Step 2: Run** — fails. **Step 3: Implement** with `system2("aws", …)`. **Step 4: Run** — `PASS store`. **Step 5: Commit** (`feat: local mirror and S3 store`).

### Task 4: Water Data API client

**Files:**
- Create: `R/waterdata.R`, `tests/test_waterdata.R`, `tests/fixtures/daily_page1.json`, `tests/fixtures/daily_page2.json`

**Interfaces:**
- Produces:
  - `wd_parse_daily(json_list)` → tibble `site_id` (chr), `date` (Date), `discharge_cfs` (dbl), `approval` (chr: `"A"`/`"P"`), from one parsed GeoJSON page of `collections/daily/items`. `value` `null` → `NA`; negative → `NA`.
  - `wd_daily(start, end, site_ids = NULL, bbox = NULL)` → the same tibble for all pages. Follows the response's `next` link until absent. Sends `X-Api-Key` when `settings()$api_key` is set. Retries 429/5xx with backoff (2, 4, 8, 16, 32 s), then stops with the URL (key stripped) and status.
  - `wd_daily_conus(start, end)` → `wd_daily()` over a fixed list of bounding boxes covering CONUS, returning `list(data = tibble, failed = character())` where `failed` names boxes that errored after retries (Review Focus 2).
  - `wd_site_history(site_id)` → whole record for one gauge.

- [ ] **Step 1: Spike (no commit).** With `curl`, measure against `https://api.waterdata.usgs.gov/ogcapi/v0/collections/daily/items` (`parameter_code=00060&statistic_id=00003`): the maximum `limit`, the shape of the paging link, rows/second for a 45-day CONUS window by bbox, and seconds for one long-record gauge's full history (try `USGS-06192500`). Read the rate-limit headers with and without a key. Record the numbers and the chosen box size, `limit` and concurrency in a comment block at the top of `R/waterdata.R`. Save two real consecutive pages (trimmed to ~5 features each, one with a `null` value) as the fixtures.
- [ ] **Step 2: Decide the init source** by the spec's rule: estimated full-record pull for ~8,550 gauges > 12 h through this API → `wd_site_history()` wraps `dataRetrieval::readNWISdv()` (as `R/history.R` does today) and the comment block says so; otherwise it uses this API. Tell Zach which, with the numbers.
- [ ] **Step 3: Write `tests/test_waterdata.R`** (offline): `wd_parse_daily()` on fixture 1 gives the expected columns and types, the `null` row is `NA`, a hand-edited negative value is `NA`, `approval` ∈ `c("A","P")`; binding both fixtures gives the summed row count. One opt-in live check behind `LIVE=1`: `wd_daily(Sys.Date()-3, Sys.Date()-1, site_ids = "USGS-06192500")` returns 1–3 rows.
- [ ] **Step 4: Run** — fails. **Step 5: Implement.** **Step 6: Run** offline and once with `LIVE=1` — `PASS waterdata`. **Step 7: Commit** (`feat: Water Data API daily client`).

### Task 5: Archive — year files, init and nightly refresh

**Files:**
- Create: `R/archive.R`, `tests/test_archive.R`
- Modify: `R/stations.R` (add `stations_table()`)
- Delete: `R/history.R`

**Interfaces:**
- Consumes: `wd_*`, `store_*`, `layout_key("raw", year = )`, `get_active_stations(states)`.
- Produces:
  - `stations_table(stations_sf)` → tibble `site_id`, `name`, `latitude`, `longitude`, `current_cfs`, `current_time`; written to `layout_key("subjects")`.
  - `archive_merge(old, new)` → rows of `old` with every (`site_id`, `date`) present in `new` replaced by `new`'s row; sorted by `site_id`, `date`; no duplicates.
  - `archive_write(x)` → splits by calendar year, merges into each year's file, writes and uploads them; returns the years written.
  - `archive_read(years, columns = NULL)` → bound tibble of those year files (missing years skipped).
  - `archive_init(site_ids)` → for each gauge not in `cache/init_done.txt`, `wd_site_history()`; flush to year files and append to the done list every 200 gauges, so a stopped task resumes.
  - `archive_refresh(site_ids, date = Sys.Date())` → fetches `[date − refresh_days, date − 1]` with `wd_daily_conus()`, keeps `site_ids`, `archive_write()`s it, fetches whole records for gauges absent from the done list, and returns `list(years, n_rows, failed, new_sites)`.

- [ ] **Step 1: Write `tests/test_archive.R`** (stubbing `wd_daily_conus`/`wd_site_history` by redefining them after `source()`):
  - `archive_merge()` replaces a revised provisional value, keeps untouched rows, yields no duplicate keys.
  - A refresh window from 2025-12-10 to 2026-01-23 writes both `raw/streamflow_cy2025.parquet` and `raw/streamflow_cy2026.parquet` (Review Focus 4).
  - When the stub reports one failed box, gauges absent from the new data keep their old rows and `failed` is non-empty (Review Focus 2).
  - `archive_init()` stopped after 200 of 450 fake gauges and rerun fetches only the remaining 250.
- [ ] **Step 2: Run** — fails. **Step 3: Implement.** **Step 4: Run** — `PASS archive`. **Step 5: Commit** (`feat: Parquet archive with resumable init and bulk nightly refresh`).

### Task 6: Normals and percentiles

**Files:**
- Create: `R/normals.R`, `tests/test_normals.R`
- Delete: `R/percentiles.R` (after moving `percentile_to_color()` to `R/current.R` in Task 7; until then leave it)

**Interfaces:**
- Consumes: `archive_read()`, `role_years()`, `period_key()`, `write_pq()`.
- Produces:
  - `flow_record(x)` → `normals::record_matrix(x, "site_id", "date", "discharge_cfs", subjects = sort(unique(x$site_id), method = "radix"))`.
  - `calc_normals(record, year, role_spec, cores)` → `list(normals, years)`; `normals` has `flavor` (`"empirical"`), `date`, `site_id`, `n_valid`, `ref_first_year`, `ref_last_year`, `mean`, `q0000`…`q1000`. Calls `normals::normals_table(..., family = normals::family_empirical(), year_type = "cy", min_valid = 10L, flavors = "empirical", fallback = c(fitted = "none", smoothed = "none"), smoothed_mask = "none")`. For `full`, `years` runs from the earliest year in `record`.
  - `calc_percentiles(record, obs, normals, years)` → `flavor`, `date`, `site_id`, `discharge_cfs`, `flow_ptile` (0–100, 2 decimals), `flow_standardized`; `NULL` when no rows. `obs` has `site_id`, `date`, `discharge_cfs`.
  - `build_normals(year, roles, cores)` → for each role lacking `normals_table` for `year`: read all years before `year`, in gauge chunks of 1,000 (bounds memory for `full`), write `normals_table`, `reference` (the rows used) and `provenance` (`role`, `period`, `reference_years`, `min_valid = 10`, `flavor`, `normals_version`, `built`). Returns the roles built.

- [ ] **Step 1: Write `tests/test_normals.R`** on a synthetic record: gauge `A` has years 1990–2025 where the value on every day of year `y` is `y − 1989` (1…36); gauge `B` has only 2020–2025; gauge `C` is all zero for 1996–2025.
  - `rolling-30` for 2026, gauge `A`, any date: `n_valid == 30`, `q0500` is the type-7 median of 7:36 (`21.5`), `ref_first_year == 1996`.
  - `fixed-1991-2020`: `q0500 == median(2:31)`. `full`: `n_valid == 36`.
  - Gauge `B` has `NA` quantiles in every role (hard minimum 10).
  - Feb 29 of a leap normals year (build for 2028 with data through 2027) uses Feb 28 values: quantiles equal those of Feb 28.
  - `calc_percentiles()`: observing `21.5` at `A` under `rolling-30` gives `flow_ptile == 50`; observing `0` at `C` gives `50` (zero mass midpoint); observing `1000` gives `100`; a negative observation yields no row or `NA`.
  - `build_normals()` run twice builds on the first call and returns `character()` on the second.
- [ ] **Step 2: Run** — fails. **Step 3: Implement.** **Step 4: Run** — `PASS normals`. **Step 5: Commit** (`feat: three-period empirical normals and percentiles`).

### Task 7: Map values and legacy GeoJSON

**Files:**
- Create: `R/current.R`, `tests/test_current.R`
- Delete: `R/percentiles.R`

**Interfaces:**
- Consumes: `calc_percentiles()`, reference tables, `stations_table()` output with geometry.
- Produces:
  - `percentile_to_color(percentile)` — moved unchanged.
  - `reference_date(url)` → `"YYYY-MM-DD"` from the JSON's `target_date`; on any error, non-200, missing or unparseable field: `as.character(Sys.Date() - 1)` with a message.
  - `current_percentiles(stations_sf, role, date = Sys.Date())` → `stations_sf` plus `percentile` (instantaneous `current_value` ranked against `date`'s calendar-day reference for `role`; `NA` with no normal).
  - `write_geojson(result_sf, time, key)` → GeoJSON with exactly the properties `STAID`, `STANAME`, `time`, `value`, `fillColor`, EPSG:4326, uploaded with `content_type = "application/geo+json"`, `cache_control = "public, max-age=300"`.

- [ ] **Step 1: Write `tests/test_current.R`**: existing colour-bin checks (0→`#730000`, 50→`#FFFFFF`, 100→`#303B83`, `NA`→`#7f7f7f`); `reference_date()` on a temp file URL with `{"target_date":"2026-12-06"}` gives that date, and on `{}`, on invalid JSON and on a dead URL gives yesterday (Review Focus 5); `write_geojson()` output read back with `sf` has exactly the five property names and the input row count; a gauge with `NA` percentile is present with `fillColor == "#7f7f7f"`.
- [ ] **Step 2: Run** — fails. **Step 3: Implement.** **Step 4: Run** — `PASS current`. **Step 5: Commit** (`feat: map percentiles and legacy GeoJSON`).

### Task 8: Gauge plot

**Files:**
- Create: `R/plot_streamflow.R`, `tests/test_plot.R`

**Interfaces:**
- Produces: `plot_streamflow(x, station, ref_years, normals_label = "Empirical History")` → the grob returned by `normals::plot_legend_row()`, saved by `normals::plot_save_png()` (1500 × 1000 px). `x`: one gauge's rows for every date of the year with `date`, `discharge_cfs`, `flow_ptile`, `q0010`…`q0990`. `station`: one row of `stations.parquet`.
- Spec values to honour: start from `mco-snotel`'s `plot_snotel()` and change only what streamflow needs —
  - x: Jan 1–Dec 31 of the year, `normals::plot_month_breaks`/`plot_month_labels`.
  - y: `scale_y_log10`, name `Streamflow (ft³/s)`, comma labels. Floor: values and quantiles below `FLOW_FLOOR = 0.01` are drawn at `0.01`; when anything was floored, the caption gains `"flows below 0.01 ft³/s drawn at 0.01"`.
  - title `"Streamflow for {name} ({site_id})"`; subtitle `"{Month DD, YYYY} — {normals::plot_conditions(value, median, ptile)}"`; caption `"Empirical History · USGS {number}"`; legend title `"Historical Conditions {first}–{last}"`.
  - no normals → subtitle `"Too short a record for normals"`, line alone; no current-year data → subtitle `"No data this year"`, bands alone.

- [ ] **Step 1: Write `tests/test_plot.R`**: build `x` for (a) a normal gauge, (b) no normals, (c) all-zero flows and quantiles, (d) no current-year data (Review Focus 1). For each, `plot_streamflow()` returns without error and `plot_save_png()` writes a PNG whose dimensions (read with `png::readPNG`) are 1000 × 1500. For (c), the floored caption text is present in the grob's caption.
- [ ] **Step 2: Run** — fails. **Step 3: Implement.** **Step 4: Run** — `PASS plot`; open the four PNGs and check them by eye against the SNOTEL and HHP examples (bands ordered D4 at bottom to W4 at top, dashed median, haloed black line, logos, legend in two rows). Show Zach one of them. **Step 5: Commit** (`feat: seasonal streamflow plot`).

### Task 9: Stages, manifest and CLI

**Files:**
- Create: `R/stages.R`, `tests/test_pipeline.R`
- Modify: `R/main.R`

**Interfaces:**
- Consumes: everything above.
- Produces:
  - `stage_stations()` → stations sf (limited to `station_limit` when set); writes `stations.parquet`.
  - `stage_archive(stations, mode)` → `archive_init()` or `archive_refresh()`.
  - `stage_normals(year)` → `build_normals()`.
  - `stage_percentiles(year)` → per role: `daily/percentiles/{period}/percentiles_{period}_cy{year}.parquet` and the `daily/latest/percentiles_{role}.parquet` copy.
  - `stage_current(stations)` → both GeoJSONs for `map_role`.
  - `stage_plots(date)` → per plot role: plots in parallel (`parallel::mclapply`, a failed gauge is logged in the index, a dead worker stops the run), `store_sync_up("daily/plots/latest/", delete = TRUE)`, then `index.json` (`date`, `role`, `period`, `flavor`, `n_stations`, `n_plots`, `failed`, `created`) uploaded last.
  - `stage_publish(date)` → `manifest.json` (`layout_version: 1`, `date`, `year`, `updated`, `files`, `normals` role→folder, `plots` role→`daily/plots/latest`, `refresh_failed`), uploaded last of all.
  - `Rscript R/main.R init` → stations, archive init, normals. `Rscript R/main.R update` → stations, refresh, normals (if missing), percentiles, current, plots, publish. `date` for percentiles and plots is the newest date with data in the year file.

- [ ] **Step 1: Write `tests/test_pipeline.R`**: with stubs for `get_active_stations`, `get_conus_states`, `wd_daily_conus`, `wd_site_history` serving 5 synthetic gauges (one short-record, one all-zero), `S3_BUCKET=""`, `WORK_DIR=tempdir()`: run the `init` then `update` sequences. Assert every key in the spec's layout block exists locally; `manifest.json` parses and its `normals` has the three roles; 5 PNGs and `index.json` with `n_plots == 5`; both GeoJSONs have 5 features. Then delete the normals folders and rerun `update` with the clock's year advanced via an injectable `today` argument: normals are rebuilt before the manifest's mtime (Review Focus 3).
- [ ] **Step 2: Run** — fails. **Step 3: Implement.** **Step 4: Run** `scripts/test.sh` (all tests) — all `PASS`.
- [ ] **Step 5: Live smoke run, local only:** `docker run --rm --platform linux/amd64 -e STATION_LIMIT=25 -e CORES=4 -v /private/tmp/usgs-smoke:/data mco-usgs:dev init` then `update`. Expected: 25 plots, a manifest, GeoJSONs with 25 features; note wall time per stage. Show Zach three plots.
- [ ] **Step 6: Commit** (`feat: pipeline stages, manifest and CLI`).

### Task 10: Terraform and image push

**Files:**
- Create: `terraform/{main,variables,locals,vpc,ecr,ecs,iam,s3,scheduler,cloudwatch,secrets,outputs}.tf`, `terraform/terraform.tfvars.example`, `scripts/ecr-push.sh`
- Modify: `.gitignore` (add `terraform/.terraform/`, `terraform/*.tfstate*`, `terraform/terraform.tfvars`)

**Interfaces:**
- Produces: outputs `ecr_repository_url`, `bucket_url`, `cluster_name`, `task_definition_arn`, `subnet_ids`, `security_group_ids`.

- [ ] **Step 1: Copy `mco-GHCNd/terraform/*.tf`** (not its state, lock file or tfvars) and change: `aws_region` default `us-west-2`; `project_name` default `mco-usgs`; `s3_bucket_name` default `mco-usgs`; `schedule_time` default `cron(0 2 * * ? *)` (2 AM Mountain, the current cron hour); container name `mco-usgs`; command `["update"]`; environment `S3_BUCKET`, `WORK_DIR=/data`, `CORES`, `CLIM_PERIODS`, `PLOT_ROLES`, `REFRESH_DAYS`, `REF_DATE_URL`, `TZ=America/Denver`; drop the GHCNd-only variables; `force_destroy = false` on the bucket; task role limited to `s3:GetObject`/`PutObject`/`DeleteObject`/`ListBucket` on this bucket; ephemeral storage 50 GiB; CPU 4096 / memory 16384 to start.
- [ ] **Step 2: Add `secrets.tf`**: an `aws_secretsmanager_secret` `mco-usgs/api-key` (value set by Zach out of band, never in Terraform), passed to the container as secret `API_USGS_PAT`; execution role may read only that secret. Guard with `variable "use_api_key"` (default `true`).
- [ ] **Step 3: Write `scripts/ecr-push.sh`** from `mco-GHCNd`'s with `REGION=us-west-2`, `PROJECT=mco-usgs`, docker at `/usr/local/bin/docker`.
- [ ] **Step 4: `terraform -chdir=terraform init -backend=false && terraform -chdir=terraform validate && terraform -chdir=terraform fmt -check`** — expected `Success! The configuration is valid.`
- [ ] **Step 5: Commit** (`infra: Fargate, schedule, bucket and ECR in us-west-2`).

### Task 11: Deploy and first runs (each step needs Zach's go-ahead)

- [ ] **Step 1:** Zach runs `! aws sso login --profile mco`. Look up us-west-2 VPCs and public subnets (`aws ec2 describe-vpcs` / `describe-subnets --profile mco --region us-west-2`), propose a VPC and subnets, and write `terraform/terraform.tfvars` once Zach confirms. Confirm the bucket name is free.
- [ ] **Step 2:** Zach registers a key at `https://api.waterdata.usgs.gov/signup` and stores it: `aws secretsmanager put-secret-value --secret-id mco-usgs/api-key --secret-string …` (after apply), typed by Zach, not echoed into the session.
- [ ] **Step 3:** `terraform plan`; show Zach the resource list; on approval `terraform apply`.
- [ ] **Step 4:** `scripts/ecr-push.sh`.
- [ ] **Step 5:** Run `init` once: `aws ecs run-task` with command override `["init"]`. Follow the log group; expected final line `init complete: N gauges`. If the task stops early, rerun (it resumes).
- [ ] **Step 6:** Run `update` once by `run-task`. Verify from outside AWS: `curl` the manifest, both GeoJSONs and three plot URLs from the public bucket URL; compare the new GeoJSON with `https://data.climate.umt.edu/share/operational-usgs/usgs_current_percentiles.geojson` — station count within 2 %, and report the correlation and mean absolute difference of `value` (differences are expected; a correlation below ~0.9 is a bug to investigate).
- [ ] **Step 7:** From measured stage times, set `fargate_cpu`/`fargate_memory`/`CORES` and re-apply if they change. Confirm the next scheduled run succeeded the following morning.

### Task 12: Documentation

**Files:**
- Create: `README.md`, `CONSUMERS.md`, `s3-docs/README.md`, `s3-docs/daily/latest/README.md`, `s3-docs/daily/plots/README.md`, `s3-docs/normals/README.md`, `s3-docs/raw/README.md`, `scripts/publish-bucket-readmes.sh`

- [ ] **Step 1:** `README.md`: what the pipeline does, the method (calendar-day zero-inflated type-7 ECDF, three periods, hard 10-year minimum, frozen yearly), how to run tests, deploy and re-run `init`.
- [ ] **Step 2:** `CONSUMERS.md` in the shape of `mco-snotel`'s: base URL, finding the current date from the manifest, the path table, columns of each table, the plot URL rule (`daily/plots/latest/empirical/{site_id}_flow_{role}_empirical.png`, valid for the date in `daily/plots/latest/index.json`), and a "switching the dashboard" note giving the one URL to change in `mco-drought-dashboard/docs/index.html` (`loadUsgsStreamflow()`).
- [ ] **Step 3:** Bucket READMEs and `scripts/publish-bucket-readmes.sh` (uploads `s3-docs/**/README.md` to the matching prefixes with `text/markdown`). Run it after Zach's go-ahead.
- [ ] **Step 4:** Commit (`docs: README, consumer contract and bucket READMEs`).
