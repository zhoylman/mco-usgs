# daily/plots/

`latest/<flavor>/<site_id>_flow_<role>_<flavor>.png`: one seasonal streamflow plot per
active gauge, 1500 × 1000 px, replaced every night. `latest/index.json` is written after
the plots and gives the `date` they show, the period, the count and any gauges that
failed. Older plots are not kept.

Bands are the USDM drought (D4–D0) and pluvial (W0–W4) percentile classes of the period's
normals; the dashed line is the median; the black line is this year's daily mean
discharge. The axis is logarithmic, and flows under 0.01 ft³/s are drawn at 0.01.
