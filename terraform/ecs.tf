# ============================================================================
# ecs.tf — ECS cluster and task definition
#
# The task definition says what to run; the EventBridge schedule
# (scheduler.tf) starts one task from it each night. The task runs
# `Rscript R/main.R update`, writes to S3 and exits. The one-time history
# pull is the same task with the command overridden to `init` (README).
# ============================================================================

resource "aws_ecs_cluster" "main" {
  name = var.project_name
  tags = local.common_tags

  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

resource "aws_ecs_cluster_capacity_providers" "main" {
  cluster_name       = aws_ecs_cluster.main.name
  capacity_providers = ["FARGATE"]

  default_capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = 100
    base              = 1
  }
}

resource "aws_ecs_task_definition" "pipeline" {
  family                   = var.project_name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.fargate_cpu
  memory                   = var.fargate_memory
  execution_role_arn       = aws_iam_role.task_execution.arn
  task_role_arn            = aws_iam_role.task.arn
  tags                     = local.common_tags

  ephemeral_storage {
    size_in_gib = var.fargate_ephemeral_storage_gib
  }

  container_definitions = jsonencode([{
    name      = var.project_name
    image     = local.ecr_image_url
    essential = true
    command   = ["update"]

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.pipeline.name
        "awslogs-region"        = var.aws_region
        "awslogs-stream-prefix" = "pipeline"
      }
    }

    environment = concat([
      { name = "TZ", value = "America/Denver" },
      { name = "S3_BUCKET", value = var.s3_bucket_name },
      { name = "WORK_DIR", value = "/data" },
      { name = "CORES", value = tostring(var.container_cores) },
      { name = "CLIM_PERIODS", value = var.clim_periods },
      { name = "PLOT_ROLES", value = var.plot_roles },
      { name = "REFRESH_DAYS", value = tostring(var.refresh_days) },
      { name = "AWS_DEFAULT_REGION", value = var.aws_region },
    ], var.ref_date_url == "" ? [] : [{ name = "REF_DATE_URL", value = var.ref_date_url }])

    secrets = var.use_api_key ? [
      { name = "API_USGS_PAT", valueFrom = aws_secretsmanager_secret.api_key[0].arn }
    ] : []
  }])
}
