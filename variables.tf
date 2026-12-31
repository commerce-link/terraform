variable "project_name" {
  description = "Project name used for resource names."
  type        = string
  default     = "commerce-link"
}

variable "environment" {
  description = "Deployment environment name."
  type        = string
  default     = "prod"
}

variable "aws_region" {
  description = "AWS region for all regional resources."
  type        = string
  default     = "eu-central-1"
}

variable "tags" {
  description = "Additional tags applied to all supported resources."
  type        = map(string)
  default     = {}
}

variable "vpc_cidr" {
  description = "CIDR block for the CommerceLink VPC."
  type        = string
  default     = "10.42.0.0/16"
}

variable "az_count" {
  description = "Number of Availability Zones to use."
  type        = number
  default     = 3

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count must be 2 or 3."
  }
}

variable "beanstalk_solution_stack_name" {
  description = "Elastic Beanstalk solution stack the Java application environment is created with. Later platform updates are left to managed platform updates."
  type        = string
  default     = "64bit Amazon Linux 2023 v4.12.8 running Corretto 21"
}

variable "beanstalk_instance_type" {
  description = "EC2 instance type for Elastic Beanstalk."
  type        = string
  default     = "t3.medium"
}

variable "beanstalk_min_size" {
  description = "Minimum Elastic Beanstalk autoscaling capacity."
  type        = number
  default     = 1
}

variable "beanstalk_max_size" {
  description = "Maximum Elastic Beanstalk autoscaling capacity."
  type        = number
  default     = 1
}

variable "beanstalk_stickiness_enabled" {
  description = "Enable ALB sticky sessions (lb_cookie) on the default process. Needed when more than one instance serves the dashboard, because HTTP sessions live in instance memory."
  type        = bool
  default     = false
}

variable "beanstalk_deployment_batch_size" {
  description = "Fixed number of instances a Rolling deployment updates at a time; the remaining instances keep serving traffic."
  type        = number
  default     = 1

  validation {
    condition     = var.beanstalk_deployment_batch_size >= 1 && floor(var.beanstalk_deployment_batch_size) == var.beanstalk_deployment_batch_size
    error_message = "beanstalk_deployment_batch_size must be a whole number of at least 1."
  }
}

variable "beanstalk_cname_prefix" {
  description = "Optional Elastic Beanstalk CNAME prefix."
  type        = string
  default     = null
}

variable "application_version_label" {
  description = "Optional Elastic Beanstalk application version label to deploy."
  type        = string
  default     = null
}

variable "app_domain" {
  description = "Optional public app domain, for example app.example.com."
  type        = string
  default     = null
}

variable "api_domain" {
  description = "Optional API custom domain, for example api.example.com."
  type        = string
  default     = null
}

variable "route53_zone_name" {
  description = "Optional public Route53 hosted zone name to create, for example example.com or app.example.com. Delegate it from the registrar or parent hosted zone."
  type        = string
  default     = null
}

variable "route53_zone_force_destroy" {
  description = "Allow Terraform to destroy all records in the created Route53 hosted zone. Keep false unless intentionally cleaning up an environment."
  type        = bool
  default     = false
}

variable "acm_certificate_arn" {
  description = "Optional existing ACM certificate ARN for API Gateway custom domain and, when beanstalk_ssl_certificate_arn is unset, the Beanstalk ALB HTTPS listener."
  type        = string
  default     = null
}

variable "beanstalk_ssl_certificate_arn" {
  description = "Optional ACM certificate ARN for the Beanstalk ALB HTTPS listener. Defaults to acm_certificate_arn when unset, so an existing environment can keep a different cert than API Gateway."
  type        = string
  default     = null
}

variable "beanstalk_log_retention_in_days" {
  description = "CloudWatch log retention in days for Elastic Beanstalk instance logs and the log of the Transfer account function."
  type        = number
  default     = 7
}

variable "beanstalk_managed_security_group" {
  description = "Whether to set aws:elbv2:loadbalancer/ManagedSecurityGroup to the ALB security group. Disable when adopting an environment that never had this option."
  type        = bool
  default     = true
}

variable "beanstalk_assign_security_groups" {
  description = "Whether to set instance and ALB SecurityGroups on the Beanstalk environment. Disable when adopting an environment whose DescribeConfigurationSettings returns those options empty; the groups stay attached outside this setting."
  type        = bool
  default     = true
}

variable "beanstalk_instance_subnet_indexes" {
  description = "Optional permutation of private subnet indexes for aws:ec2:vpc/Subnets. Null sorts subnet IDs, which matches how the AWS provider refreshes this option."
  type        = list(number)
  default     = null
}

variable "beanstalk_elb_subnet_indexes" {
  description = "Optional permutation of public subnet indexes for aws:ec2:vpc/ELBSubnets. Null sorts subnet IDs, which matches how the AWS provider refreshes this option."
  type        = list(number)
  default     = null
}

variable "use_generated_app_environment" {
  description = "When true, push local.app_environment to Beanstalk. When false, push only extra_app_environment, for adopting an existing environment without adding generated variables."
  type        = bool
  default     = true
}

variable "create_acm_certificate" {
  description = "Create and DNS-validate an ACM certificate for app_domain and api_domain. Enable only after the Route53 zone is delegated and publicly resolvable."
  type        = bool
  default     = false
}

variable "cognito_callback_urls" {
  description = "OAuth callback URLs for the Cognito app client."
  type        = list(string)
  default     = []
}

variable "cognito_logout_urls" {
  description = "OAuth logout URLs for the Cognito app client."
  type        = list(string)
  default     = []
}

variable "cognito_domain_prefix" {
  description = "Optional Cognito hosted UI domain prefix."
  type        = string
  default     = null
}

variable "cognito_domain_name_override" {
  description = "Override for Cognito user pool domain name."
  type        = string
  default     = null
}

variable "cognito_mfa_configuration" {
  description = "Cognito MFA configuration (OFF, ON, OPTIONAL)."
  type        = string
  default     = "OFF"
}

variable "cognito_user_pool_name" {
  description = "Override for Cognito user pool name."
  type        = string
  default     = null
}

variable "cognito_user_pool_client_name" {
  description = "Override for Cognito user pool client name."
  type        = string
  default     = null
}

variable "api_gateway_api_key_required" {
  description = "Whether API Gateway requires API key."
  type        = bool
  default     = false
}

variable "api_gateway_api_key_id" {
  description = "Optional existing API Gateway API key ID. Terraform reads the key value from AWS and sets AWS_API_GATEWAY_KEY on Beanstalk, so the secret does not live in Terraform files."
  type        = string
  default     = null
}

variable "api_gateway_catalog_id_header" {
  description = "Static API_GATEWAY_ID header value forwarded by the catalog proxy integration. Null omits the header."
  type        = string
  default     = null
}

variable "api_gateway_rest_api_name" {
  description = "Override for API Gateway REST API name."
  type        = string
  default     = null
}

variable "security_group_name_alb" {
  description = "Override for ALB security group name."
  type        = string
  default     = null
}

variable "security_group_name_app" {
  description = "Override for app security group name."
  type        = string
  default     = null
}

variable "security_group_name_valkey" {
  description = "Override for Valkey security group name."
  type        = string
  default     = null
}

variable "public_subnet_cidrs" {
  description = "Override list of CIDR blocks for public subnets."
  type        = list(string)
  default     = null
}

variable "cognito_ses_source_arn" {
  description = "Optional SES identity ARN used by Cognito to send emails (DEVELOPER sending account). Null keeps the COGNITO_DEFAULT sender (~50 emails/day)."
  type        = string
  default     = null
}

variable "cognito_from_email_address" {
  description = "FROM address for Cognito emails. Only used when cognito_ses_source_arn is set."
  type        = string
  default     = null
}

variable "cognito_invite_email_subject" {
  description = "Subject of the Cognito invitation email sent on AdminCreateUser. Set to null to fall back to the AWS default (English) template."
  type        = string
  default     = "CommerceLink — Twoje konto zostało utworzone"
}

variable "cognito_invite_email_message" {
  description = "Body of the Cognito invitation email (HTML). Must contain the {username} and {####} placeholders. Only used when cognito_invite_email_subject is set."
  type        = string
  default     = <<-EOT
    <p>Witaj!</p>
    <p>Twoje konto w platformie <b>CommerceLink</b> jest gotowe.</p>
    <p>Login: <b>{username}</b><br>
    Hasło tymczasowe: <b>{####}</b></p>
    <p>Przy pierwszym logowaniu poprosimy Cię o ustawienie własnego hasła.</p>
    <p>Do zobaczenia,<br>
    Zespół CommerceLink</p>
  EOT
}

variable "cognito_invite_sms_message" {
  description = "SMS variant of the Cognito invitation message. Required by the API whenever the invite template is set; must contain {username} and {####} and fit in 140 characters."
  type        = string
  default     = "Twoj login: {username}, haslo tymczasowe: {####}"
}

variable "extra_spring_profiles" {
  description = "Additional Spring profiles appended to SPRING_PROFILES_ACTIVE after \"prod\" (e.g. [\"demo\"] enables self-service demo registration)."
  type        = list(string)
  default     = []
}

variable "cognito_resource_server_identifier" {
  description = "Optional Cognito resource server identifier for CommerceLink custom scopes."
  type        = string
  default     = null
}

variable "cognito_allowed_oauth_scopes" {
  description = "OAuth scopes for the Cognito app client."
  type        = list(string)
  default     = ["aws.cognito.signin.user.admin", "email", "openid", "profile", "commercelink-storeId/custom:storeId"]
}

variable "captcha_site_key" {
  description = "Cloudflare Turnstile site key used on the registration form. Null disables the captcha."
  type        = string
  default     = null
}

variable "captcha_secret_key" {
  description = "Cloudflare Turnstile secret key used to verify registration submissions server side. Null disables the captcha."
  type        = string
  default     = null
  sensitive   = true
}

variable "gtm_container_id" {
  description = "Google Tag Manager container id (e.g. \"GTM-XXXXXXX\") loaded on every application page; behaviour analytics such as Microsoft Clarity are configured inside the container. Null renders no GTM snippet."
  type        = string
  default     = null

  validation {
    condition     = var.gtm_container_id == null || can(regex("^GTM-[A-Z0-9]+$", var.gtm_container_id))
    error_message = "gtm_container_id must look like GTM-XXXXXXX."
  }
}

variable "terms_url" {
  description = "Public URL of the terms and conditions linked from the registration form. Null hides the link."
  type        = string
  default     = null
}

variable "enable_api_gateway" {
  description = "Whether to create API Gateway REST API resources."
  type        = bool
  default     = true
}

variable "api_stage_name" {
  description = "API Gateway stage name."
  type        = string
  default     = "Prod"
}

variable "ses_domain_identity" {
  description = "Optional SES domain identity to create."
  type        = string
  default     = null
}

variable "ses_email_identities" {
  description = "Optional SES email identities to create."
  type        = set(string)
  default     = []
}

variable "secret_name_prefixes" {
  description = "Secrets Manager name prefixes the application can read and manage."
  type        = list(string)
  default     = ["commerce-link/"]
}

variable "parameter_name_prefixes" {
  description = "SSM Parameter Store path prefixes the application can read and manage."
  type        = list(string)
  default     = ["/commerce-link/"]
}

variable "valkey_engine_version" {
  description = "ElastiCache Valkey engine version."
  type        = string
  default     = "9.0"
}

variable "valkey_parameter_group_family" {
  description = "ElastiCache parameter group family for Valkey."
  type        = string
  default     = "valkey9"
}

variable "valkey_node_type" {
  description = "ElastiCache Valkey node type."
  type        = string
  default     = "cache.t4g.micro"
}

variable "valkey_node_count" {
  description = "Number of Valkey cache nodes. Use 1 for the simplest single-node deployment."
  type        = number
  default     = 1

  validation {
    condition     = var.valkey_node_count >= 1
    error_message = "valkey_node_count must be at least 1."
  }
}

variable "valkey_port" {
  description = "ElastiCache Valkey port."
  type        = number
  default     = 6379
}

variable "valkey_parameter_overrides" {
  description = "Custom Valkey parameter group values."
  type        = map(string)
  default     = {}
}

variable "valkey_endpoint_parameter_name" {
  description = "SSM Parameter Store name where Terraform writes the Valkey primary endpoint."
  type        = string
  default     = "/commercelink/redis/connection"
}

variable "valkey_endpoint_parameter_type" {
  description = "SSM parameter type for the Valkey endpoint."
  type        = string
  default     = "SecureString"

  validation {
    condition     = contains(["String", "SecureString"], var.valkey_endpoint_parameter_type)
    error_message = "valkey_endpoint_parameter_type must be String or SecureString."
  }
}

variable "valkey_auth_secret_name" {
  description = "Secrets Manager secret name for the Valkey AUTH token."
  type        = string
  default     = "commercelink/redis/auth-token"
}

variable "valkey_auth_token_length" {
  description = "Generated Valkey AUTH token length. ElastiCache requires 16 to 128 printable characters."
  type        = number
  default     = 32

  validation {
    condition     = var.valkey_auth_token_length >= 16 && var.valkey_auth_token_length <= 128
    error_message = "valkey_auth_token_length must be between 16 and 128."
  }
}

variable "force_destroy_buckets" {
  description = "Allow Terraform to destroy non-empty S3 buckets. Keep false for production."
  type        = bool
  default     = false
}

variable "scheduler_schedules" {
  description = "EventBridge Scheduler definitions targeting app SQS queues."
  type = map(object({
    queue_name                            = string
    schedule_expression                   = string
    timezone                              = optional(string, "Poland")
    input                                 = optional(string)
    enabled                               = optional(bool, true)
    time_window_mode                      = optional(string, "OFF")
    time_window_maximum_window_in_minutes = optional(number, null)
    description                           = optional(string, null)
  }))
  default = {}
}

variable "extra_app_environment" {
  description = "Additional Elastic Beanstalk application environment variables."
  type        = map(string)
  default     = {}
}
variable "beanstalk_app_name" {
  description = "Elastic Beanstalk application name override."
  type        = string
  default     = null
}

variable "beanstalk_environment_name" {
  description = "Elastic Beanstalk environment name override."
  type        = string
  default     = null
}

variable "elasticache_replication_group_id" {
  description = "ElastiCache replication group ID override."
  type        = string
  default     = null
}

variable "elasticache_subnet_group_name" {
  description = "ElastiCache subnet group name override."
  type        = string
  default     = null
}

variable "elasticache_parameter_group_name" {
  description = "ElastiCache parameter group name override."
  type        = string
  default     = null
}

variable "s3_bucket_name_overrides" {
  description = "S3 bucket name overrides map."
  type        = map(string)
  default     = {}
}

variable "sqs_dlq_name_overrides" {
  description = "SQS DLQ name overrides map."
  type        = map(string)
  default     = {}
}

variable "scheduler_schedule_name_overrides" {
  description = "Scheduler schedule name overrides map."
  type        = map(string)
  default     = {}
}

variable "app_iam_role_name" {
  description = "IAM role name override."
  type        = string
  default     = null
}

variable "app_dynamodb_policy_name" {
  description = "IAM policy name for DynamoDB access override."
  type        = string
  default     = null
}

variable "scheduler_role_name" {
  description = "Scheduler IAM role name override."
  type        = string
  default     = null
}

variable "scheduler_policy_name" {
  description = "Scheduler IAM policy name override."
  type        = string
  default     = null
}

variable "beanstalk_service_role_name" {
  description = "Elastic Beanstalk service role name override."
  type        = string
  default     = null
}

variable "beanstalk_service_role_path" {
  description = "Elastic Beanstalk service role path override."
  type        = string
  default     = null
}

variable "schedule_group_name" {
  description = "EventBridge Scheduler group name override."
  type        = string
  default     = null
}

variable "enabled_api_gateway_deployment" {
  description = "Whether to enable API Gateway deployment."
  type        = bool
  default     = true
}

variable "api_gateway_deployment_id" {
  description = "API Gateway deployment ID."
  type        = string
  default     = null
}

variable "alerts_enabled" {
  description = "Create CloudWatch alarms for SQS backlog, SQS DLQs and Beanstalk environment health, published to an SNS topic."
  type        = bool
  default     = false
}

variable "alerts_slack_team_id" {
  description = "Slack workspace (team) ID authorized in AWS Chatbot. The Slack channel configuration is created only when this and alerts_slack_channel_id are set."
  type        = string
  default     = null
}

variable "alerts_slack_channel_id" {
  description = "Slack channel ID receiving alert notifications through AWS Chatbot."
  type        = string
  default     = null
}

variable "alerts_chatbot_region" {
  description = "Region used to manage the AWS Chatbot Slack channel configuration. Chatbot has no API endpoint in eu-central-1."
  type        = string
  default     = "eu-west-1"
}

variable "alerts_sqs_backlog_threshold" {
  description = "Visible message count above which an app SQS queue alarms after 5 minutes."
  type        = number
  default     = 10
}

variable "cognito_generate_secret" {
  description = "Whether to generate Cognito app client secret."
  type        = bool
  default     = true
}

variable "transfer" {
  description = "CommerceLink Transfer: its own Beanstalk application and environment on its own domain, signing in through the app's Cognito user pool. null leaves it out. environment holds the environment variables of the Transfer environment."
  type = object({
    domain                     = string
    beanstalk_app_name         = string
    beanstalk_environment_name = string
    instance_type              = string
    min_size                   = number
    max_size                   = number
    environment                = map(string)
  })
  default = null

  validation {
    condition     = var.transfer == null ? true : length(setintersection(keys(var.transfer.environment), ["COGNITO_CLIENT_ID", "REGISTER_ACCOUNT_FUNCTION"])) == 0
    error_message = "transfer.environment must not set COGNITO_CLIENT_ID or REGISTER_ACCOUNT_FUNCTION: the module sets them to the transfer Cognito client and the account function it creates."
  }

  validation {
    condition     = var.transfer == null ? true : length(setintersection(keys(var.transfer.environment), ["PIM_API_KEY", "PIM_TRANSFER_API_KEY", "TRANSFER_CAPTCHA_SECRET_KEY"])) == 0
    error_message = "transfer.environment must not set PIM_API_KEY, PIM_TRANSFER_API_KEY or TRANSFER_CAPTCHA_SECRET_KEY: the environment reads them from the transfer-pim-* and transfer-captcha-secret-key secrets."
  }
}
