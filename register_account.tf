# CommerceLink Transfer shares the app's user pool but has no rights to it, so that it can never give an account a role
# or a store of its choosing. This function is the only thing that creates sign-in accounts for it, and Transfer may
# only invoke it. Switched on by var.transfer, like transfer.tf.

locals {
  register_account_name = "${local.name_prefix}-register-account"
}

data "archive_file" "register_account" {
  count = var.transfer == null ? 0 : 1

  type        = "zip"
  source_file = "${path.module}/lambda/register-account/handler.py"
  output_path = "${path.module}/lambda/register-account.zip"
  # The same checksum on every machine, whatever its umask.
  output_file_mode = "0644"
}

# Made here and not by Lambda on the first call, so that it has a retention.
resource "aws_cloudwatch_log_group" "register_account" {
  count = var.transfer == null ? 0 : 1

  name              = "/aws/lambda/${local.register_account_name}"
  retention_in_days = var.beanstalk_log_retention_in_days
}

resource "aws_iam_role" "register_account" {
  count = var.transfer == null ? 0 : 1

  name = local.register_account_name

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "register_account" {
  count = var.transfer == null ? 0 : 1

  name = local.register_account_name
  role = aws_iam_role.register_account[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "cognito-idp:AdminGetUser",
          "cognito-idp:AdminCreateUser",
          "cognito-idp:AdminSetUserPassword",
          "cognito-idp:AdminDeleteUser",
        ]
        Resource = aws_cognito_user_pool.app.arn
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.register_account[0].arn}:*"
      },
    ]
  })
}

resource "aws_lambda_function" "register_account" {
  count = var.transfer == null ? 0 : 1

  function_name = local.register_account_name
  role          = aws_iam_role.register_account[0].arn
  runtime       = "python3.12"
  handler       = "handler.handler"
  # The client timeouts in handler.py are computed for this value.
  timeout          = 15
  memory_size      = 256
  filename         = data.archive_file.register_account[0].output_path
  source_code_hash = data.archive_file.register_account[0].output_base64sha256

  environment {
    variables = {
      USER_POOL_ID = aws_cognito_user_pool.app.id
    }
  }

  depends_on = [aws_iam_role_policy.register_account, aws_cloudwatch_log_group.register_account]
}

resource "aws_cloudwatch_metric_alarm" "register_account_errors" {
  count = local.transfer_alerts_enabled ? 1 : 0

  alarm_name          = "${local.register_account_name}-errors"
  alarm_description   = "Function ${aws_lambda_function.register_account[0].function_name} has failed, so a registration in Transfer did not go through. The address may now be blocked: see README, section 5c. https://${var.aws_region}.console.aws.amazon.com/lambda/home?region=${var.aws_region}#/functions/${aws_lambda_function.register_account[0].function_name}?tab=monitoring"
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  dimensions          = { FunctionName = aws_lambda_function.register_account[0].function_name }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alert_actions
  ok_actions          = local.alert_actions
}
