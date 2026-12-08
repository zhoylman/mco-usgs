# R 4.5.3 with CRAN pinned to the image's Posit Package Manager snapshot, as
# mco-snotel's image is, so the plots and the normals package behave the same.
FROM rocker/r-ver:4.5.3@sha256:f5a72ffeea7ed592b2a5990f87101beef8ef3cae0e4ff7327088e80368f0aef9

# One BLAS thread and a fixed kernel: results do not depend on the host CPU.
ENV OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 OPENBLAS_CORETYPE=Nehalem
ENV TZ=America/Denver

# Nimbus Sans (registered as Helvetica by normals::register_plot_fonts()),
# AWS CLI v2 (S3), the libraries sf links (GDAL, GEOS, PROJ, udunits), and the
# shared libraries the snapshot's binary packages need (libuv for fs,
# libwebpmux for ragg). curl and unzip only fetch the CLI.
ARG AWSCLI_VERSION=2.38.1
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      curl unzip ca-certificates tzdata fonts-urw-base35 libuv1t64 libwebpmux3 \
      libgdal-dev libgeos-dev libproj-dev libudunits2-dev && \
    curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64-${AWSCLI_VERSION}.zip" -o /tmp/awscliv2.zip && \
    unzip -q /tmp/awscliv2.zip -d /tmp && \
    /tmp/aws/install && \
    rm -rf /tmp/awscliv2.zip /tmp/aws && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

RUN install2.r --error --skipinstalled --ncpus -1 \
      magrittr dplyr tidyr purrr tibble lubridate fs jsonlite yaml glue \
      arrow httr2 sf dataRetrieval \
      Rcpp RcppArmadillo remotes \
      ggplot2 patchwork gtable scales ragg png systemfonts colorfast fastpng && \
    rm -rf /tmp/downloaded_packages

# The normals package (empirical distributions, percentiles and the shared
# plot helpers), at the commit mco-snotel pins.
ARG NORMALS_SHA=5633296a7aedd101d15059f29ab20ef7fdd0c144
RUN Rscript -e " \
      remotes::install_github('mt-climate-office/normals@${NORMALS_SHA}', \
                              dependencies = NA, upgrade = 'never', build_vignettes = FALSE); \
      got <- packageDescription('normals')\$RemoteSha; \
      if (!identical(got, '${NORMALS_SHA}')) stop('normals installed at ', got, ', not ${NORMALS_SHA}') \
    " && \
    rm -rf /tmp/downloaded_packages

WORKDIR /pipeline
COPY . /pipeline

ENTRYPOINT ["Rscript", "R/main.R"]
CMD ["update"]
