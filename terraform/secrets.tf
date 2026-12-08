# ============================================================================
# secrets.tf — The USGS Water Data API key
#
# Terraform creates the secret but never holds its value. Set it once, by hand:
#   aws secretsmanager put-secret-value --profile mco --region us-west-2 \
#     --secret-id mco-usgs/api-key --secret-string "$API_USGS_PAT"
# The task receives it as the environment variable API_USGS_PAT.
# ============================================================================

resource "aws_secretsmanager_secret" "api_key" {
  count       = var.use_api_key ? 1 : 0
  name        = "${var.project_name}/api-key"
  description = "USGS Water Data API key (api.waterdata.usgs.gov) for the ${var.project_name} pipeline"
  tags        = local.common_tags
}

resource "aws_iam_role_policy" "task_execution_secret" {
  count = var.use_api_key ? 1 : 0
  name  = "read-api-key"
  role  = aws_iam_role.task_execution.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "secretsmanager:GetSecretValue"
      Resource = aws_secretsmanager_secret.api_key[0].arn
    }]
  })
}
