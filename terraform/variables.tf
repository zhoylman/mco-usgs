# ============================================================================
# variables.tf — Input variables (set the required ones in terraform.tfvars)
# ============================================================================

# ---- AWS configuration -------------------------------------------------------

variable "aws_region" {
  description = "AWS region to deploy into"
  type        = string
  default     = "us-west-2"
}

variable "aws_profile" {
  description = "AWS CLI profile name (from ~/.aws/config)"
  type        = string
  default     = "mco"
}

variable "project_name" {
  description = "Name used for all resources (ECR, ECS, IAM, logs)"
  type        = string
  default     = "mco-usgs"
}

# ---- Networking --------------------------------------------------------------
# Fargate tasks need subnets with internet access (public subnets with a
# public IP, or private subnets behind a NAT gateway).

variable "vpc_id" {
  description = "VPC where Fargate tasks run"
  type        = string
}

variable "subnet_ids" {
  description = "Subnets for Fargate tasks. If empty, every subnet in the VPC"
  type        = list(string)
  default     = []
}

variable "assign_public_ip" {
  description = "Give tasks a public IP (needed in public subnets without NAT)"
  type        = bool
  default     = true
}

variable "extra_security_group_ids" {
  description = "Security groups for the tasks (the VPC default if empty)"
  type        = list(string)
  default     = []
}

# ---- S3 storage --------------------------------------------------------------

variable "s3_bucket_name" {
  description = "Public bucket for every pipeline input and output (created here)"
  type        = string
  default     = "mco-usgs"
}

# ---- Scheduling --------------------------------------------------------------

variable "schedule_time" {
  description = "Nightly run (EventBridge cron)"
  type        = string
  default     = "cron(0 2 * * ? *)" # 2 AM, the hour the old cron ran
}

variable "schedule_state" {
  description = "ENABLED or DISABLED. Starts DISABLED: enable it only after `init` has finished and one manual `update` has been timed"
  type        = string
  default     = "DISABLED"

  validation {
    condition     = contains(["ENABLED", "DISABLED"], var.schedule_state)
    error_message = "schedule_state must be ENABLED or DISABLED."
  }
}

variable "schedule_timezone" {
  description = "Timezone of the schedule (follows DST)"
  type        = string
  default     = "America/Denver"
}

# ---- Fargate compute ---------------------------------------------------------

variable "fargate_cpu" {
  description = "CPU units for the task (1024 = 1 vCPU)"
  type        = number
  default     = 4096
}

variable "fargate_memory" {
  description = "Memory in MiB for the task"
  type        = number
  default     = 16384
}

variable "fargate_ephemeral_storage_gib" {
  description = "Ephemeral disk in GiB (the archive, the frozen records and the plots)"
  type        = number
  default     = 50
}

# ---- Container environment ---------------------------------------------------

variable "container_cores" {
  description = "Plotting workers"
  type        = number
  default     = 4
}

variable "clim_periods" {
  description = "Reference periods, mco-GHCNd syntax"
  type        = string
  default     = "rolling:30,fixed:1991:2020,full"
}

variable "plot_roles" {
  description = "Periods plotted every night (comma-separated roles)"
  type        = string
  default     = "rolling-30"
}

variable "refresh_days" {
  description = "Trailing days of daily values refetched every night"
  type        = number
  default     = 45
}

variable "ref_date_url" {
  description = "HHP latest-percentiles JSON whose target_date stamps the legacy GeoJSON (empty: the pipeline's default)"
  type        = string
  default     = ""
}

variable "use_api_key" {
  description = "Pass the USGS Water Data API key (Secrets Manager, <project>/api-key) to the task"
  type        = bool
  default     = true
}

variable "log_retention_days" {
  description = "CloudWatch log retention in days"
  type        = number
  default     = 90
}

variable "index_code" {
  description = "University index code central IT bills this stack's AWS costs to (mco-aws catalog/index-codes.yml)"
  type        = string
  default     = "MFR044"
}
