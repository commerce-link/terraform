# Transfer: a separate application that copies marketplace offers between a store's marketplace channels. It signs
# users in through the app's Cognito user pool and reads the app's store data, but runs in its own Beanstalk
# environment on its own domain.
#
# Everything lives in this file, except the function that creates accounts (register_account.tf), and is switched on by
# var.transfer, so that the imported production state of the app resources stays untouched: no app resource is changed,
# renamed or turned into a counted one.

# --- Sign-in -----------------------------------------------------------------------------------------------------

resource "aws_cognito_user_pool_client" "transfer" {
  count = var.transfer == null ? 0 : 1

  name         = "${local.name_prefix}-transfer"
  user_pool_id = aws_cognito_user_pool.app.id

  generate_secret                      = true
  prevent_user_existence_errors        = "ENABLED"
  supported_identity_providers         = ["COGNITO"]
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = var.cognito_allowed_oauth_scopes
  callback_urls                        = ["https://${var.transfer.domain}/login/oauth2/code/cognito"]
  logout_urls                          = ["https://${var.transfer.domain}/logout-success"]

  explicit_auth_flows = [
    "ALLOW_ADMIN_USER_PASSWORD_AUTH",
    "ALLOW_REFRESH_TOKEN_AUTH",
    "ALLOW_USER_SRP_AUTH",
    "ALLOW_USER_AUTH"
  ]

  access_token_validity  = 480
  id_token_validity      = 480
  refresh_token_validity = 5

  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "days"
  }

  depends_on = [aws_cognito_resource_server.app]
}

# With Cognito's managed login every app client needs a style of its own: without one its sign-in page only says
# "Login pages unavailable". This is Cognito's default style.
resource "aws_cognito_managed_login_branding" "transfer" {
  count = var.transfer == null ? 0 : 1

  client_id                   = aws_cognito_user_pool_client.transfer[0].id
  user_pool_id                = aws_cognito_user_pool.app.id
  use_cognito_provided_values = true
}

resource "aws_secretsmanager_secret" "transfer_cognito_client_secret" {
  count = var.transfer == null ? 0 : 1

  name        = "transfer-cognito-client-secret"
  description = "CommerceLink Transfer Cognito OAuth client secret."
}

resource "aws_secretsmanager_secret_version" "transfer_cognito_client_secret" {
  count = var.transfer == null ? 0 : 1

  secret_id     = aws_secretsmanager_secret.transfer_cognito_client_secret[0].id
  secret_string = aws_cognito_user_pool_client.transfer[0].client_secret
}

# --- PIM keys ----------------------------------------------------------------------------------------------------

# Beanstalk reads these two when an instance starts and hands them to the application as environment variables, so a
# key is neither in the code nor in the state. Terraform creates the secrets empty and the values are set by hand
# (README, section 5c). An environment created before that has nothing to read.
locals {
  transfer_pim_secrets = {
    PIM_API_KEY          = { name = "transfer-pim-api-key", description = "API Gateway key CommerceLink Transfer calls PIM with." }
    PIM_TRANSFER_API_KEY = { name = "transfer-pim-transfer-key", description = "x-pim-transfer-key of CommerceLink Transfer, the same value as PIM_TRANSFER_API_KEY of PIM." }
  }
}

resource "aws_secretsmanager_secret" "transfer_pim" {
  for_each = var.transfer == null ? {} : local.transfer_pim_secrets

  name        = each.value.name
  description = each.value.description
}

# --- Captcha key -------------------------------------------------------------------------------------------------

# Read and set the same way as the PIM keys.
resource "aws_secretsmanager_secret" "transfer_captcha" {
  count = var.transfer == null ? 0 : 1

  name        = "transfer-captcha-secret-key"
  description = "Turnstile secret key of the CommerceLink Transfer registration form."
}

# --- Instance role -----------------------------------------------------------------------------------------------

# Transfer gets its own role instead of the app's, which can write every table, secret and parameter. Transfer only
# reads the app's store data and marketplace credentials: it never writes a store and never refreshes the app's
# marketplace tokens. Its write rights cover only its own resources: the Transfer* tables and the channel connections
# it makes itself (transfer-channel-* secrets and parameters).

resource "aws_iam_role" "transfer" {
  count = var.transfer == null ? 0 : 1

  name               = "${local.name_prefix}-transfer"
  assume_role_policy = data.aws_iam_policy_document.app_assume_role.json
}

resource "aws_iam_instance_profile" "transfer" {
  count = var.transfer == null ? 0 : 1

  name = "${local.name_prefix}-transfer"
  role = aws_iam_role.transfer[0].name
}

resource "aws_iam_role_policy_attachment" "transfer_beanstalk_web_tier" {
  count = var.transfer == null ? 0 : 1

  role       = aws_iam_role.transfer[0].name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AWSElasticBeanstalkWebTier"
}

resource "aws_iam_role_policy_attachment" "transfer_cloudwatch_agent" {
  count = var.transfer == null ? 0 : 1

  role       = aws_iam_role.transfer[0].name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/CloudWatchAgentServerPolicy"
}

locals {
  transfer_arn_suffix = "${var.aws_region}:${data.aws_caller_identity.current.account_id}"
}

data "aws_iam_policy_document" "transfer" {
  statement {
    sid       = "DynamoDbReadStores"
    actions   = ["dynamodb:GetItem"]
    resources = ["arn:${data.aws_partition.current.partition}:dynamodb:${local.transfer_arn_suffix}:table/Stores"]
  }

  statement {
    sid     = "DynamoDbTransferTables"
    actions = ["dynamodb:*"]
    resources = [
      "arn:${data.aws_partition.current.partition}:dynamodb:${local.transfer_arn_suffix}:table/Transfer*",
      "arn:${data.aws_partition.current.partition}:dynamodb:${local.transfer_arn_suffix}:table/Transfer*/index/*",
    ]
  }

  statement {
    sid     = "SecretsManagerReadMarketplaceAndClientSecret"
    actions = ["secretsmanager:GetSecretValue"]
    resources = [
      "arn:${data.aws_partition.current.partition}:secretsmanager:${local.transfer_arn_suffix}:secret:*_marketplace-*",
      "arn:${data.aws_partition.current.partition}:secretsmanager:${local.transfer_arn_suffix}:secret:transfer-cognito-client-secret-*",
    ]
  }

  statement {
    sid     = "SecretsManagerReadEnvironmentSecrets"
    actions = ["secretsmanager:GetSecretValue"]
    resources = [
      "arn:${data.aws_partition.current.partition}:secretsmanager:${local.transfer_arn_suffix}:secret:transfer-pim-*",
      "arn:${data.aws_partition.current.partition}:secretsmanager:${local.transfer_arn_suffix}:secret:transfer-captcha-secret-key-*",
    ]
  }

  statement {
    sid       = "SsmReadMarketplaceAccessTokens"
    actions   = ["ssm:GetParameter"]
    resources = ["arn:${data.aws_partition.current.partition}:ssm:${local.transfer_arn_suffix}:parameter/*/*_marketplace/access_token"]
  }

  statement {
    sid = "SecretsManagerTransferChannels"
    actions = [
      "secretsmanager:CreateSecret",
      "secretsmanager:UpdateSecret",
      "secretsmanager:DeleteSecret",
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret",
    ]
    resources = ["arn:${data.aws_partition.current.partition}:secretsmanager:${local.transfer_arn_suffix}:secret:transfer-channel-*"]
  }

  statement {
    sid       = "SsmTransferChannelTokens"
    actions   = ["ssm:PutParameter", "ssm:GetParameter", "ssm:DeleteParameter"]
    resources = ["arn:${data.aws_partition.current.partition}:ssm:${local.transfer_arn_suffix}:parameter/transfer-channel-*/*"]
  }

  # Named literally for the same reason as the queues below.
  statement {
    sid       = "LambdaRegisterAccount"
    actions   = ["lambda:InvokeFunction"]
    resources = ["arn:${data.aws_partition.current.partition}:lambda:${local.transfer_arn_suffix}:function:${local.register_account_name}"]
  }

  # The queues are named literally because this document is not counted and cannot reference the counted resources, so
  # renaming a queue must change both places.
  statement {
    sid = "SqsTransferQueues"
    actions = [
      "sqs:ChangeMessageVisibility",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
      "sqs:GetQueueUrl",
      "sqs:ReceiveMessage",
      "sqs:SendMessage",
    ]
    resources = [
      "arn:${data.aws_partition.current.partition}:sqs:${local.transfer_arn_suffix}:transfer-preview-queue",
      "arn:${data.aws_partition.current.partition}:sqs:${local.transfer_arn_suffix}:transfer-preview-queue-dlq",
      "arn:${data.aws_partition.current.partition}:sqs:${local.transfer_arn_suffix}:transfer-submission-queue",
      "arn:${data.aws_partition.current.partition}:sqs:${local.transfer_arn_suffix}:transfer-submission-queue-dlq",
    ]
  }
}

resource "aws_iam_role_policy" "transfer" {
  count = var.transfer == null ? 0 : 1

  name   = "${local.name_prefix}-transfer"
  role   = aws_iam_role.transfer[0].id
  policy = data.aws_iam_policy_document.transfer.json
}

# --- Queues ------------------------------------------------------------------------------------------------------

# Outside sqs_queues on purpose: the SqsAppQueues statement in iam.tf grants every queue in that map to the app role,
# not to the transfer role, so a queue listed there would stay unreachable for transfer. Retention matches the sqs.tf
# defaults and there are no SSE settings, like sqs.tf; the 900 s visibility timeout is deliberate, not a default.

# The preview step takes minutes per message, so the submission step has a queue of its own: a slow preview must not
# hold up the sends behind it, and each queue gets its own dead-letter queue.
resource "aws_sqs_queue" "transfer_preview_dlq" {
  count = var.transfer == null ? 0 : 1

  name                      = "transfer-preview-queue-dlq"
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "transfer_preview" {
  count = var.transfer == null ? 0 : 1

  name                       = "transfer-preview-queue"
  visibility_timeout_seconds = 900
  message_retention_seconds  = 345600
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.transfer_preview_dlq[0].arn
    maxReceiveCount     = 3
  })
}

resource "aws_sqs_queue" "transfer_submission_dlq" {
  count = var.transfer == null ? 0 : 1

  name                      = "transfer-submission-queue-dlq"
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "transfer_submission" {
  count = var.transfer == null ? 0 : 1

  name                       = "transfer-submission-queue"
  visibility_timeout_seconds = 900
  message_retention_seconds  = 345600
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.transfer_submission_dlq[0].arn
    maxReceiveCount     = 3
  })
}

# --- Alerts ------------------------------------------------------------------------------------------------------

# The same alarms as the app's in alerts.tf, and one on the age of messages: each store's work is a single message at a
# time, so the backlog alarm stays quiet when nothing is being processed.
locals {
  transfer_alerts_enabled = var.alerts_enabled && var.transfer != null
  transfer_alert_queues = local.transfer_alerts_enabled ? {
    preview    = { queue = aws_sqs_queue.transfer_preview[0], dlq = aws_sqs_queue.transfer_preview_dlq[0] }
    submission = { queue = aws_sqs_queue.transfer_submission[0], dlq = aws_sqs_queue.transfer_submission_dlq[0] }
  } : {}
}

resource "aws_cloudwatch_metric_alarm" "transfer_sqs_backlog" {
  for_each = local.transfer_alert_queues

  alarm_name          = "${local.name_prefix}-sqs-backlog-${each.value.queue.name}"
  alarm_description   = "Queue ${each.value.queue.name} has had more than ${var.alerts_sqs_backlog_threshold} visible messages for 5 minutes. ${local.sqs_console_url}/${urlencode(each.value.queue.url)}"
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = each.value.queue.name }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 5
  comparison_operator = "GreaterThanThreshold"
  threshold           = var.alerts_sqs_backlog_threshold
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alert_actions
  ok_actions          = local.alert_actions
}

resource "aws_cloudwatch_metric_alarm" "transfer_sqs_dlq" {
  for_each = local.transfer_alert_queues

  alarm_name          = "${local.name_prefix}-sqs-dlq-${each.value.dlq.name}"
  alarm_description   = "DLQ ${each.value.dlq.name} contains messages that failed processing in ${each.value.queue.name}. The alarm returns to OK only after the DLQ is purged or redriven. ${local.sqs_console_url}/${urlencode(each.value.dlq.url)}"
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = each.value.dlq.name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alert_actions
  ok_actions          = local.alert_actions
}

# A healthy message is at most 15 minutes in delay and 15 minutes in processing; 45 minutes are three visibility timeouts.
resource "aws_cloudwatch_metric_alarm" "transfer_sqs_age" {
  for_each = local.transfer_alert_queues

  alarm_name          = "${local.name_prefix}-sqs-age-${each.value.queue.name}"
  alarm_description   = "The oldest message in queue ${each.value.queue.name} has waited for more than 45 minutes, so Transfer is not processing it. ${local.sqs_console_url}/${urlencode(each.value.queue.url)}"
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateAgeOfOldestMessage"
  dimensions          = { QueueName = each.value.queue.name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 2700
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alert_actions
  ok_actions          = local.alert_actions
}

# EnvironmentHealth values are listed at the app's alarm in alerts.tf.
resource "aws_cloudwatch_metric_alarm" "transfer_environment_health" {
  count = local.transfer_alerts_enabled ? 1 : 0

  alarm_name          = "${local.name_prefix}-transfer-environment-health"
  alarm_description   = "Environment ${aws_elastic_beanstalk_environment.transfer[0].name} has been Degraded or Severe for 5 minutes. https://${var.aws_region}.console.aws.amazon.com/elasticbeanstalk/home?region=${var.aws_region}#/environment/health?environmentId=${aws_elastic_beanstalk_environment.transfer[0].id}"
  namespace           = "AWS/ElasticBeanstalk"
  metric_name         = "EnvironmentHealth"
  dimensions          = { EnvironmentName = aws_elastic_beanstalk_environment.transfer[0].name }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 5
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 20
  treat_missing_data  = "missing"
  alarm_actions       = local.alert_actions
  ok_actions          = local.alert_actions
}

# --- Certificate and DNS -----------------------------------------------------------------------------------------

# A certificate of its own, so the app's production certificates are not reissued to add the transfer domain.
resource "aws_acm_certificate" "transfer" {
  count = var.transfer == null ? 0 : 1

  domain_name       = var.transfer.domain
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true

    precondition {
      condition     = local.route53_zone_id != null
      error_message = "transfer needs route53_zone_name: its certificate is validated and its domain published in that zone."
    }
  }
}

resource "aws_route53_record" "transfer_acm_validation" {
  for_each = var.transfer == null ? {} : {
    for option in aws_acm_certificate.transfer[0].domain_validation_options : option.domain_name => {
      name   = option.resource_record_name
      record = option.resource_record_value
      type   = option.resource_record_type
    }
  }

  allow_overwrite = true
  zone_id         = local.route53_zone_id
  name            = each.value.name
  type            = each.value.type
  ttl             = 60
  records         = [each.value.record]
}

resource "aws_acm_certificate_validation" "transfer" {
  count = var.transfer == null ? 0 : 1

  certificate_arn         = aws_acm_certificate.transfer[0].arn
  validation_record_fqdns = [for record in aws_route53_record.transfer_acm_validation : record.fqdn]
}

resource "aws_route53_record" "transfer" {
  count = var.transfer == null ? 0 : 1

  zone_id = local.route53_zone_id
  name    = var.transfer.domain
  type    = "CNAME"
  ttl     = 300
  records = [aws_elastic_beanstalk_environment.transfer[0].endpoint_url]
}

# --- Beanstalk ---------------------------------------------------------------------------------------------------

# The settings repeat the app environment's on purpose (spec variant A): sharing them would mean reshaping the
# imported app environment.

resource "aws_elastic_beanstalk_application" "transfer" {
  count = var.transfer == null ? 0 : 1

  name        = var.transfer.beanstalk_app_name
  description = "CommerceLink Transfer application"

  appversion_lifecycle {
    delete_source_from_s3 = true
    max_age_in_days       = 0
    max_count             = 50
    service_role          = aws_iam_role.beanstalk_service.arn
  }
}

resource "aws_elastic_beanstalk_environment" "transfer" {
  count = var.transfer == null ? 0 : 1

  name                = var.transfer.beanstalk_environment_name
  application         = aws_elastic_beanstalk_application.transfer[0].name
  solution_stack_name = var.beanstalk_solution_stack_name

  setting {
    namespace = "aws:elasticbeanstalk:environment"
    name      = "EnvironmentType"
    value     = "LoadBalanced"
    resource  = ""
  }

  setting {
    namespace = "aws:elasticbeanstalk:environment"
    name      = "LoadBalancerType"
    value     = "application"
    resource  = ""
  }

  setting {
    namespace = "aws:elasticbeanstalk:environment"
    name      = "ServiceRole"
    value     = aws_iam_role.beanstalk_service.arn
    resource  = ""
  }

  # Off by default for an environment made through the API, and without it there is no EnvironmentHealth to alarm on.
  setting {
    namespace = "aws:elasticbeanstalk:healthreporting:system"
    name      = "SystemType"
    value     = "enhanced"
    resource  = ""
  }

  setting {
    namespace = "aws:autoscaling:launchconfiguration"
    name      = "IamInstanceProfile"
    value     = aws_iam_instance_profile.transfer[0].name
    resource  = ""
  }

  setting {
    namespace = "aws:autoscaling:launchconfiguration"
    name      = "InstanceType"
    value     = var.transfer.instance_type
    resource  = ""
  }

  setting {
    namespace = "aws:ec2:vpc"
    name      = "AssociatePublicIpAddress"
    value     = "false"
    resource  = ""
  }

  dynamic "setting" {
    for_each = var.beanstalk_assign_security_groups ? [aws_security_group.app.id] : []

    content {
      namespace = "aws:autoscaling:launchconfiguration"
      name      = "SecurityGroups"
      value     = setting.value
      resource  = ""
    }
  }

  setting {
    namespace = "aws:autoscaling:asg"
    name      = "MinSize"
    value     = tostring(var.transfer.min_size)
    resource  = ""
  }

  setting {
    namespace = "aws:autoscaling:asg"
    name      = "MaxSize"
    value     = tostring(var.transfer.max_size)
    resource  = ""
  }

  setting {
    namespace = "aws:ec2:vpc"
    name      = "VPCId"
    value     = aws_vpc.this.id
    resource  = ""
  }

  setting {
    namespace = "aws:ec2:vpc"
    name      = "Subnets"
    value     = local.beanstalk_instance_subnets
    resource  = ""
  }

  setting {
    namespace = "aws:ec2:vpc"
    name      = "ELBSubnets"
    value     = local.beanstalk_elb_subnets
    resource  = ""
  }

  dynamic "setting" {
    for_each = var.beanstalk_assign_security_groups ? [aws_security_group.alb.id] : []

    content {
      namespace = "aws:elbv2:loadbalancer"
      name      = "SecurityGroups"
      value     = setting.value
      resource  = ""
    }
  }

  dynamic "setting" {
    for_each = var.beanstalk_managed_security_group ? [aws_security_group.alb.id] : []

    content {
      namespace = "aws:elbv2:loadbalancer"
      name      = "ManagedSecurityGroup"
      value     = setting.value
      resource  = ""
    }
  }

  setting {
    namespace = "aws:elasticbeanstalk:environment:process:default"
    name      = "Port"
    value     = "80"
    resource  = ""
  }

  setting {
    namespace = "aws:elasticbeanstalk:environment:process:default"
    name      = "HealthCheckPath"
    value     = "/env"
    resource  = ""
  }

  # Transfer keeps the sign-in session in instance memory too, so it follows the app's stickiness choice.
  setting {
    namespace = "aws:elasticbeanstalk:environment:process:default"
    name      = "StickinessEnabled"
    value     = tostring(var.beanstalk_stickiness_enabled)
    resource  = ""
  }

  setting {
    namespace = "aws:elasticbeanstalk:command"
    name      = "DeploymentPolicy"
    value     = "Rolling"
    resource  = ""
  }

  # Elastic Beanstalk defaults to a 100% batch, which makes a Rolling deployment take every instance out at once.
  setting {
    namespace = "aws:elasticbeanstalk:command"
    name      = "BatchSizeType"
    value     = "Fixed"
    resource  = ""
  }

  setting {
    namespace = "aws:elasticbeanstalk:command"
    name      = "BatchSize"
    value     = tostring(var.beanstalk_deployment_batch_size)
    resource  = ""
  }

  setting {
    namespace = "aws:elasticbeanstalk:cloudwatch:logs"
    name      = "StreamLogs"
    value     = "true"
    resource  = ""
  }

  setting {
    namespace = "aws:elasticbeanstalk:cloudwatch:logs"
    name      = "RetentionInDays"
    value     = tostring(var.beanstalk_log_retention_in_days)
    resource  = ""
  }

  setting {
    namespace = "aws:elasticbeanstalk:cloudwatch:logs"
    name      = "DeleteOnTerminate"
    value     = "false"
    resource  = ""
  }

  dynamic "setting" {
    for_each = {
      ListenerEnabled    = "true"
      Protocol           = "HTTPS"
      SSLCertificateArns = aws_acm_certificate_validation.transfer[0].certificate_arn
    }

    content {
      namespace = "aws:elbv2:listener:443"
      name      = setting.key
      value     = setting.value
      resource  = ""
    }
  }

  # The client id and the function name are the module's: they belong to the client created above and the account
  # function, so the module's entries come last and win the merge. The transfer variable's validation rejects both keys,
  # so a value set in the environment map fails the plan instead of being dropped without a word.
  dynamic "setting" {
    for_each = merge(var.transfer.environment, {
      COGNITO_CLIENT_ID         = aws_cognito_user_pool_client.transfer[0].id
      REGISTER_ACCOUNT_FUNCTION = local.register_account_name
    })

    content {
      namespace = "aws:elasticbeanstalk:application:environment"
      name      = setting.key
      value     = setting.value
      resource  = ""
    }
  }

  dynamic "setting" {
    for_each = merge(aws_secretsmanager_secret.transfer_pim, {
      TRANSFER_CAPTCHA_SECRET_KEY = aws_secretsmanager_secret.transfer_captcha[0]
    })

    content {
      namespace = "aws:elasticbeanstalk:application:environmentsecrets"
      name      = setting.key
      value     = setting.value.arn
      resource  = ""
    }
  }

  # The first instance already needs the role's rights to read the secrets.
  depends_on = [aws_iam_role_policy.transfer]

  lifecycle {
    # Versions are deployed by tools, and the platform is updated by hand in Beanstalk (managed updates are off);
    # following the variable would roll it back on the next apply.
    ignore_changes = [version_label, solution_stack_name]
  }
}

data "aws_lb_listener" "transfer_http" {
  count = var.transfer == null ? 0 : 1

  load_balancer_arn = aws_elastic_beanstalk_environment.transfer[0].load_balancers[0]
  port              = 80
}

resource "aws_lb_listener_rule" "transfer_http_to_https" {
  count = var.transfer == null ? 0 : 1

  listener_arn = data.aws_lb_listener.transfer_http[0].arn
  priority     = 1

  action {
    type = "redirect"

    redirect {
      host        = "#{host}"
      path        = "/#{path}"
      port        = "443"
      protocol    = "HTTPS"
      query       = "#{query}"
      status_code = "HTTP_301"
    }
  }

  condition {
    host_header {
      values = [var.transfer.domain]
    }
  }
}
