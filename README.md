# MCO USGS streamflow

Daily mean discharge from every active USGS stream gauge in the contiguous U.S., with
streamflow normals, percentiles and a seasonal plot per gauge, built by the Montana
Climate Office. It runs nightly at 2 AM Mountain on AWS (ECS Fargate, us-west-2) and
writes to the public bucket `mco-usgs`. The bucket layout, normals procedure and plots
follow [mco-snotel](https://github.com/mt-climate-office/mco-snotel); the reference
periods follow [mco-GHCNd](https://github.com/zhoylman/mco-GHCNd).

- **Data:** `https://mco-usgs.s3.us-west-2.amazonaws.com/`. Each folder has a `README.md`
  (sources in [`s3-docs/`](s3-docs/)).
- **Using the data in an app:** [CONSUMERS.md](CONSUMERS.md).

## Pipeline

```
Nightly (Rscript R/main.R update)
  1  active CONUS gauges and their latest discharge (USGS current conditions)   stations.parquet
  2  refetch the last 45 days of daily means for every gauge, in bulk, and
     replace those days of the archive (USGS revises provisional values)        raw/streamflow_cy{YYYY}.parquet
  3  build the year's normals if they are missing (the year's first run)        normals/{period}/
  4  percentiles of the year's daily means, every period                        daily/percentiles/{period}/, daily/latest/
  5  map layer: latest instantaneous discharge against today's distribution     daily/latest/usgs_current*_percentiles.geojson
  6  one seasonal plot per gauge (rolling-30)                                   daily/plots/latest/
  7  manifest, last                                                             daily/latest/manifest.json

Once (Rscript R/main.R init)
  pull every active gauge's whole daily record, then build the year's normals
```

Daily values come from the USGS [Water Data API](https://api.waterdata.usgs.gov/)
(`collections/daily`, parameter 00060, statistic 00003, ft³/s). The nightly refresh is
about 14 requests for all gauges together; only a gauge new to the active list is
fetched on its own.

## Normals

**Reference periods** (`CLIM_PERIODS`, mco-GHCNd syntax). Normals are for a calendar year
Y, and every period ends at Y − 1:

| Role | Reference years | 2026 | Period key |
|------|-----------------|------|------------|
| `rolling-30` | the 30 years before Y | 1996–2025 | `cy1996-2025` |
| `fixed-1991-2020` | 1991–2020 | 1991–2020 | `cy1991-2020` |
| `full` | each gauge's whole record before Y | varies | `cypor-2025` |

**Method.** A day's reference values are the same calendar day in each reference year
(Feb 29 uses Feb 28 where there was none). There is no pooling of neighboring days. The
distribution is the zero-inflated type-7 empirical CDF from the
[`normals`](https://github.com/mt-climate-office/normals) package (`family_empirical()`),
so a dry day on an often-dry stream ranks in the middle of the zero mass. Negative
discharge is treated as missing. The only flavor is `empirical`; a parametric flavor
would be a second value of the `flavor` column.

**Minimum record.** A gauge-day needs 10 valid years, in every period, or it has no
normal and no percentile. Such a gauge still has its daily means published, a gray dot
on the map and a plot of its line alone.

**Frozen for the year.** Normals are built once, on the first run that has a day of data
in the new year (January 2), together with the record they were built from
(`normals/{period}/reference_{period}.parquet`). Daily percentiles are computed against
that frozen record, so USGS revisions to past years do not move the bands mid-year. A
gauge that joins the active list mid-year gets normals at the next yearly build.

**Map value.** `usgs_current_percentiles.geojson` ranks each gauge's latest instantaneous
discharge against today's calendar-day distribution for `rolling-30`. Its `time` is the
date of the HHP streamflow model's latest percentiles (read from that model's public
JSON, falling back to yesterday); `usgs_current_realtime_percentiles.geojson` is the
same with today's date.

## Figures

One 1500 × 1000 px PNG per gauge: the year's normal classes in the USDM drought (D4–D0)
and pluvial (W0–W4) percentiles, the median dashed, and this year's daily means, on a
log discharge axis from January to December. `R/plot_streamflow.R` is mco-snotel's
`plot_snotel()` for discharge; the frame, legend, logos and palette are the `normals`
package's `plot_*()` helpers. Flows under 0.01 ft³/s, zero included, are drawn at 0.01
and the caption says so. Only the latest night's plots are kept;
`daily/plots/latest/index.json` says which date they show.

## Repository

```
R/main.R             CLI: init | update
R/pipeline.R         loads the modules; run_pipeline()
R/config.R           settings from the environment; CLIM_PERIODS
R/layout.R           bucket keys (config/layout.yml) and period years
R/store.R            local mirror of the bucket; S3 through the AWS CLI
R/stations.R         active gauges (USGS current conditions), CONUS filter
R/waterdata.R        Water Data API daily-values client
R/archive.R          year files: init, nightly refresh
R/normals.R          normals and percentiles (normals package)
R/current.R          map percentiles, legacy GeoJSON
R/plot_streamflow.R  the gauge plot
R/stages.R           stage functions, plot index, manifest
config/layout.yml    every bucket key
tests/               one script per module, plus the whole pipeline offline
terraform/           AWS infrastructure (adapted from mco-GHCNd)
scripts/             test.sh, ecr-push.sh, publish-bucket-readmes.sh
s3-docs/             README.md for each bucket folder
bin/, run.sh         the old cron job on the file server (to be retired)
```

## Running

Everything runs in the Docker image (R 4.5.3, the `normals` package at a pinned commit).

```bash
scripts/test.sh                      # build the image, run every test (offline)
SKIP_BUILD=1 scripts/test.sh tests/test_normals.R
LIVE=1 API_USGS_PAT=... scripts/test.sh tests/test_waterdata.R   # also hits the API

# A local run on 25 gauges, no AWS: files land in ./data
docker run --rm --platform linux/amd64 -e STATION_LIMIT=25 -e API_USGS_PAT=... \
  -v "$PWD/data:/data" mco-usgs:dev init
docker run --rm --platform linux/amd64 -e STATION_LIMIT=25 -e API_USGS_PAT=... \
  -v "$PWD/data:/data" mco-usgs:dev update
```

| Variable | Default | Meaning |
|----------|---------|---------|
| `S3_BUCKET` | none | Bucket to read and write. Unset: local files only. |
| `WORK_DIR` | `/data` | Local mirror of the bucket. |
| `CLIM_PERIODS` | `rolling:30,fixed:1991:2020,full` | Reference periods. |
| `PLOT_ROLES` | `rolling-30` | Periods plotted every night. |
| `REFRESH_DAYS` | `45` | Trailing days refetched every night. |
| `CORES` | `1` | Plotting workers. |
| `API_USGS_PAT` | none | Water Data API key (1,000 requests an hour with one). |
| `REF_DATE_URL` | the HHP latest-percentiles JSON | Source of the legacy GeoJSON's `time`. |
| `STATION_LIMIT` | all | Only the first N gauges (tests, smoke runs). |
| `RUN_DATE` | today | Run as if on this day. |

## Deploying

```bash
aws sso login --profile mco
export AWS_PROFILE=mco                                         # the state backend reads it
cd terraform && cp terraform.tfvars.example terraform.tfvars   # set vpc_id, subnet_ids
terraform init && terraform apply
aws secretsmanager put-secret-value --profile mco --region us-west-2 \
  --secret-id mco-usgs/api-key --secret-string "$API_USGS_PAT"
cd .. && scripts/ecr-push.sh                                   # pushes :latest, which the task runs
```

The first deploy needs the whole record before the nightly run can work. Run `init` once
as a Fargate task (it resumes where it stopped if rerun), then `update`:

```bash
cd terraform
run() { aws ecs run-task --profile mco --region us-west-2 --launch-type FARGATE \
  --cluster "$(terraform output -raw cluster_name)" \
  --task-definition "$(terraform output -raw task_definition_arn)" \
  --network-configuration "awsvpcConfiguration={subnets=[$(terraform output -json subnet_ids | tr -d '[]\" ')],assignPublicIp=ENABLED}" \
  --overrides "{\"containerOverrides\":[{\"name\":\"mco-usgs\",\"command\":[\"$1\"]}]}"; }
run init      # about 4-5 hours: a few thousand API requests, paced under 1,000 an hour
run update    # refuses to start until init has reported `init complete`
```

The nightly schedule is created **disabled** (`schedule_state`). Once `init` has finished
and a manual `update` has run cleanly (note how long it took), set
`schedule_state = "ENABLED"` in `terraform.tfvars` and apply again.

Logs are in CloudWatch, `/ecs/mco-usgs`.

### State

Terraform state lives in the shared bucket, `s3://mco-terraform-state/mco-usgs/terraform.tfstate`,
with S3 native locking, like the other MCO stacks. Every resource is tagged `Stack = "mco-usgs"`
and `IndexCode` (default `MFR044`), the cost tags of the
[mco-aws asset catalog](https://github.com/mt-climate-office/mco-aws/tree/main/catalog).

A stack first applied before this backend has its state in a local `terraform/terraform.tfstate`.
Move it once, from the machine that has that file:

```bash
cd terraform
AWS_PROFILE=mco terraform init -migrate-state   # answer "yes" to copy the local state to S3
AWS_PROFILE=mco terraform plan                  # expect only the two new tags, no replacements
```

Keep the local file until a plan from the bucket looks right, then delete it.
