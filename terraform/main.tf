# ============================================================================
# main.tf — Terraform config and provider
#
# Infrastructure for the nightly USGS streamflow pipeline, adapted from
# mco-GHCNd/terraform. It has its own state and shares nothing with the
# mco-GHCNd or mco-snotel stacks.
#
#   terraform init      download the AWS provider
#   terraform plan      show what would change
#   terraform apply     create or change it
# ============================================================================

terraform {
  required_version = ">= 1.5"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region  = var.aws_region
  profile = var.aws_profile
}
