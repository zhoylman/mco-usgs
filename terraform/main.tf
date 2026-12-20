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

  # Shared state bucket (the same as mco-GHCNd and the other MCO stacks). The
  # key is also this stack's Stack tag. Auth comes from the environment
  # (AWS_PROFILE=mco). Moving an existing local state here: README, "State".
  backend "s3" {
    bucket       = "mco-terraform-state"
    key          = "mco-usgs/terraform.tfstate"
    region       = "us-west-2"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region  = var.aws_region
  profile = var.aws_profile

  # Cost tags (mco-aws asset catalog). common_tags is unchanged.
  default_tags {
    tags = {
      Stack     = "mco-usgs"
      IndexCode = var.index_code
    }
  }
}
