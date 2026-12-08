# ============================================================================
# outputs.tf — Values printed after terraform apply
# ============================================================================

output "ecr_repository_url" {
  description = "ECR repo URL (scripts/ecr-push.sh reads it)"
  value       = aws_ecr_repository.app.repository_url
}

output "bucket_url" {
  description = "Public base URL of the bucket"
  value       = "https://${aws_s3_bucket.output.bucket}.s3.${var.aws_region}.amazonaws.com"
}

output "cluster_name" {
  description = "ECS cluster name"
  value       = aws_ecs_cluster.main.name
}

output "task_definition_arn" {
  description = "Task definition ARN (for manual runs)"
  value       = aws_ecs_task_definition.pipeline.arn
}

output "subnet_ids" {
  description = "Subnets the tasks run in (for manual runs)"
  value       = local.resolved_subnet_ids
}

output "security_group_ids" {
  description = "Security groups of the tasks (for manual runs; empty = VPC default)"
  value       = local.fargate_security_group_ids
}

output "cloudwatch_log_group" {
  description = "CloudWatch log group"
  value       = aws_cloudwatch_log_group.pipeline.name
}
