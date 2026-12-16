locals {
  name_prefix = "${var.project_name}-${var.environment}"
  az_names    = slice(data.aws_availability_zones.available.names, 0, var.az_count)
  route53_zone_id = (
    try(aws_route53_zone.this[0].zone_id, null)
  )
  acm_domain_names = toset(compact([
    var.app_domain,
    var.api_domain,
  ]))
  acm_certificate_arn = (
    var.acm_certificate_arn != null
    ? var.acm_certificate_arn
    : try(aws_acm_certificate_validation.this[0].certificate_arn, null)
  )
  beanstalk_ssl_certificate_arn = (
    var.beanstalk_ssl_certificate_arn != null
    ? var.beanstalk_ssl_certificate_arn
    : local.acm_certificate_arn
  )
  beanstalk_instance_subnets = join(",", (
    var.beanstalk_instance_subnet_indexes != null
    ? [for i in var.beanstalk_instance_subnet_indexes : aws_subnet.private[i].id]
    : sort(aws_subnet.private[*].id)
  ))
  beanstalk_elb_subnets = join(",", (
    var.beanstalk_elb_subnet_indexes != null
    ? [for i in var.beanstalk_elb_subnet_indexes : aws_subnet.public[i].id]
    : sort(aws_subnet.public[*].id)
  ))
  beanstalk_app_environment = merge(
    var.use_generated_app_environment ? local.app_environment : var.extra_app_environment,
    var.api_gateway_api_key_id == null ? {} : {
      AWS_API_GATEWAY_KEY = data.aws_api_gateway_api_key.app[0].value
    }
  )

  tags = merge(
    {
      Project     = var.project_name
      Environment = var.environment
      ManagedBy   = "terraform"
    },
    var.tags
  )

  app_buckets = toset([
    "feeds",
    "pricelists",
    "stores",
    "datalake",
  ])

  app_environment = merge(
    {
      SERVER_PORT                     = "5000"
      SERVER_FORWARD_HEADERS_STRATEGY = "native"
      SPRING_PROFILES_ACTIVE          = join(",", concat(["prod"], var.extra_spring_profiles))
      APPLICATION_ENV                 = "prod"
      AMAZON_AWS_REGION               = var.aws_region
      SQS_PRICELIST_QUEUE_ARN         = aws_sqs_queue.app["catalog-pricelist-queue"].arn
      EVENTBRIDGE_SCHEDULER_ROLE_ARN  = aws_iam_role.scheduler.arn
      VALKEY_ENDPOINT_PARAMETER_NAME  = aws_ssm_parameter.valkey_endpoint.name
      VALKEY_AUTH_SECRET_NAME         = aws_secretsmanager_secret.valkey_auth_token.name
      SQS_FEED_IMPORT_QUEUE_ARN       = aws_sqs_queue.app["supplier-feed-import-queue"].arn
      SQS_ORDERS_IMPORT_QUEUE_ARN     = aws_sqs_queue.app["marketplace-orders-import-queue"].arn
      SQS_RETURNS_IMPORT_QUEUE_ARN    = aws_sqs_queue.app["marketplace-returns-import-queue"].arn
    },
    var.app_domain == null ? {} : {
      APP_DOMAIN = "https://${var.app_domain}"
    },
    var.api_domain == null ? {} : {
      API_DOMAIN = "https://${var.api_domain}"
    },
    {
      S3_BUCKET_FEEDS                                                  = aws_s3_bucket.app["feeds"].bucket
      S3_BUCKET_PRICELISTS                                             = aws_s3_bucket.app["pricelists"].bucket
      S3_BUCKET_STORES                                                 = aws_s3_bucket.app["stores"].bucket
      S3_BUCKET_DATALAKE                                               = aws_s3_bucket.app["datalake"].bucket
      SPRING_SECURITY_OAUTH2_CLIENT_REGISTRATION_COGNITO_CLIENT_ID     = aws_cognito_user_pool_client.app.id
      SPRING_SECURITY_OAUTH2_CLIENT_REGISTRATION_COGNITO_CLIENT_SECRET = aws_cognito_user_pool_client.app.client_secret
      SPRING_SECURITY_OAUTH2_CLIENT_PROVIDER_COGNITO_ISSUER_URI        = "https://cognito-idp.${var.aws_region}.amazonaws.com/${aws_cognito_user_pool.app.id}"
      COGNITO_USER_POOL_ID                                             = aws_cognito_user_pool.app.id
    },
    var.cognito_domain_prefix == null ? {} : {
      COGNITO_DOMAIN = "https://${var.cognito_domain_prefix}.auth.${var.aws_region}.amazoncognito.com"
    },
    length(var.cognito_callback_urls) == 0 ? {} : {
      SPRING_SECURITY_OAUTH2_CLIENT_REGISTRATION_COGNITO_REDIRECT_URI = var.cognito_callback_urls[0]
    },
    length(var.cognito_logout_urls) == 0 ? {} : {
      COGNITO_LOGOUT_REDIRECT_URI = var.cognito_logout_urls[0]
    },
    var.app_domain == null ? {} : {
      APP_CORS = "https://${var.app_domain}"
    },
    var.captcha_site_key == null ? {} : {
      APP_REGISTRATION_CAPTCHA_SITE_KEY = var.captcha_site_key
    },
    var.captcha_secret_key == null ? {} : {
      APP_REGISTRATION_CAPTCHA_SECRET_KEY = var.captcha_secret_key
    },
    var.gtm_container_id == null ? {} : {
      APP_GTM_CONTAINER_ID = var.gtm_container_id
    },
    var.terms_url == null ? {} : {
      APP_TERMS_URL = var.terms_url
    },
    var.extra_app_environment
  )

  sqs_queues = {
    "basket-cleanup-queue" = {
      visibility_timeout_seconds = 30
      message_retention_seconds  = 86400
    }
    "catalog-pricelist-queue" = {
      visibility_timeout_seconds     = 300
      message_retention_seconds      = 3600
      dlq_visibility_timeout_seconds = 300
    }
    # Hourly trigger for the expired demo store cleanup. A trigger nobody consumed within the hour is superseded
    # by the next one, so it expires instead of queueing up while no demo-mode instance is running.
    "demo-store-cleanup-queue" = {
      visibility_timeout_seconds    = 900
      message_retention_seconds     = 3600
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 1
      dlq_max_message_size          = 1048576
    }
    "marketplace-offer-export-queue" = {
      visibility_timeout_seconds     = 300
      message_retention_seconds      = 7200
      dlq_visibility_timeout_seconds = 300
      delay_seconds                  = 60
    }
    # Nightly trigger of the offer matching sweep: orders matching for every marketplace connection with daily matching
    # switched on. Never retried; a trigger older than an hour is dropped and the next evening's does the same work.
    "marketplace-offer-match-sweep-queue" = {
      visibility_timeout_seconds    = 300
      message_retention_seconds     = 3600
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 1
      dlq_max_message_size          = 1048576
    }
    "marketplace-order-lifecycle-queue" = {
      visibility_timeout_seconds     = 120
      message_retention_seconds      = 259200
      dlq_name                       = "marketplace-order-lifecycle-dlq"
      dlq_message_retention_seconds  = 604800
      max_receive_count              = 3
      dlq_visibility_timeout_seconds = 60
      delay_seconds                  = 5
      dlq_max_message_size           = 1048576
    }
    "marketplace-orders-import-queue" = {
      visibility_timeout_seconds    = 300
      message_retention_seconds     = 3600
      dlq_max_message_size          = 1048576
      dlq_message_retention_seconds = 345600
      max_receive_count             = 1
    }
    "marketplace-returns-import-queue" = {
      visibility_timeout_seconds    = 300
      message_retention_seconds     = 3600
      dlq_max_message_size          = 1048576
      dlq_message_retention_seconds = 345600
      max_receive_count             = 1
    }
    "marketplace-return-lifecycle-queue" = {
      visibility_timeout_seconds     = 300
      message_retention_seconds      = 345600
      dlq_name                       = "marketplace-return-lifecycle-dlq"
      dlq_message_retention_seconds  = 604800
      max_receive_count              = 3
      dlq_max_message_size           = 1048576
      dlq_visibility_timeout_seconds = 60
    }
    "marketplace-offer-match-queue" = {
      visibility_timeout_seconds = 900
      message_retention_seconds  = 345600
      max_receive_count          = 3
    }
    "order-fulfilment-queue.fifo" = {
      fifo_queue                 = true
      visibility_timeout_seconds = 30
      message_retention_seconds  = 345600
    }
    "order-supplier-allocation-queue.fifo" = {
      fifo_queue                    = true
      visibility_timeout_seconds    = 120
      message_retention_seconds     = 345600
      dlq_name                      = "order-supplier-allocation-dlq.fifo"
      max_receive_count             = 1
      dlq_max_message_size          = 1048576
      dlq_message_retention_seconds = 1209600
    }
    "order-goods-out-queue.fifo" = {
      fifo_queue                    = true
      visibility_timeout_seconds    = 30
      message_retention_seconds     = 345600
      dlq_name                      = "order-goods-out-dlq.fifo"
      max_receive_count             = 1
      dlq_max_message_size          = 1048576
      dlq_message_retention_seconds = 345600
      delay_seconds                 = 1
    }
    "order-invoicing-queue.fifo" = {
      fifo_queue                      = true
      visibility_timeout_seconds      = 30
      message_retention_seconds       = 28800
      dlq_name                        = "order-invoicing-dlq.fifo"
      dlq_message_retention_seconds   = 604800
      max_receive_count               = 1
      content_based_deduplication     = false
      dlq_content_based_deduplication = true
      dlq_max_message_size            = 1048576
    }
    "order-receipt-queue.fifo" = {
      fifo_queue                    = true
      content_based_deduplication   = false
      visibility_timeout_seconds    = 600
      message_retention_seconds     = 345600
      dlq_name                      = "order-receipt-dlq.fifo"
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 3
    }
    "receipt-sweep-queue" = {
      visibility_timeout_seconds    = 120
      message_retention_seconds     = 3600
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 1
    }
    "report-generation-queue.fifo" = {
      fifo_queue                    = true
      content_based_deduplication   = false
      visibility_timeout_seconds    = 900
      message_retention_seconds     = 86400
      dlq_name                      = "report-generation-dlq.fifo"
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 3
    }
    "order-lifecycle-queue" = {
      visibility_timeout_seconds = 30
      message_retention_seconds  = 345600
    }
    "order-notifications-queue" = {
      visibility_timeout_seconds = 30
      message_retention_seconds  = 345600
      message_retention_seconds  = 86400
    }
    "product-cleanup-queue" = {
      visibility_timeout_seconds     = 120
      message_retention_seconds      = 43200
      dlq_visibility_timeout_seconds = 120
    }
    "product-pim-request-queue" = {
      visibility_timeout_seconds = 300
      message_retention_seconds  = 345600
      message_retention_seconds  = 2700
    }
    "rma-lifecycle-queue" = {
      visibility_timeout_seconds = 30
      message_retention_seconds  = 345600
    }
    "supplier-daily-price-snapshot-queue" = {
      visibility_timeout_seconds     = 300
      message_retention_seconds      = 43200
      dlq_visibility_timeout_seconds = 300
    }
    "supplier-dropship-tracking-sweep-queue" = {
      visibility_timeout_seconds    = 300
      message_retention_seconds     = 345600
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 1
      dlq_max_message_size          = 1048576
    }
    "supplier-feed-import-queue" = {
      message_retention_seconds      = 43200
      dlq_message_retention_seconds  = 604800
      max_receive_count              = 3
      visibility_timeout_seconds     = 30
      dlq_max_message_size           = 1048576
      dlq_visibility_timeout_seconds = 1800
    }
    "supplier-order-refresh-queue" = {
      visibility_timeout_seconds    = 900
      message_retention_seconds     = 345600
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 6
      dlq_max_message_size          = 1048576
    }
    "supplier-order-tracking-queue" = {
      visibility_timeout_seconds    = 120
      message_retention_seconds     = 345600
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 3
      dlq_max_message_size          = 1048576
    }
    "shipment-tracking-queue" = {
      visibility_timeout_seconds    = 120
      message_retention_seconds     = 345600
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 5
      dlq_max_message_size          = 1048576
    }
    "shipment-cancellation-queue" = {
      visibility_timeout_seconds    = 60
      message_retention_seconds     = 86400
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 3
      dlq_max_message_size          = 1048576
    }
    "shipment-creation-queue" = {
      visibility_timeout_seconds    = 60
      message_retention_seconds     = 86400
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 3
      dlq_max_message_size          = 1048576
    }
    "shipment-pickup-queue" = {
      visibility_timeout_seconds    = 60
      message_retention_seconds     = 86400
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 3
      dlq_max_message_size          = 1048576
    }
    # Hourly trigger of the shipment tracking sweep for shipping integrations without webhooks (Wysyłam z Allegro).
    # Never retried: the next trigger comes within the hour.
    "shipment-tracking-sweep-queue" = {
      visibility_timeout_seconds    = 300
      message_retention_seconds     = 86400
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 1
      dlq_max_message_size          = 1048576
    }
    # One message per parcel to poll; the app swallows integration errors, so redeliveries are rare.
    "shipment-tracking-poll-queue" = {
      visibility_timeout_seconds    = 60
      message_retention_seconds     = 86400
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 3
      dlq_max_message_size          = 1048576
    }
    # A rebuild request for a store's inventory snapshot, sent by the feed import. The feeds of one store are imported
    # close to each other, so every request waits 60 seconds and those of the same store end in one rebuild; the
    # rebuild of a large store takes longer than the default 30 seconds. Must exist before the app version that
    # listens on it starts.
    "store-inventory-refresh-queue" = {
      visibility_timeout_seconds = 120
      message_retention_seconds  = 86400
      max_receive_count          = 3
      delay_seconds              = 60
    }
    # Hourly trigger for the store lifecycle sweep (deactivating ended trials, telling their owners, deleting them
    # after the retention period). A trigger older than one interval is dropped; the next one does the same work.
    "store-lifecycle-sweep-queue" = {
      visibility_timeout_seconds    = 900
      message_retention_seconds     = 3600
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 1
      dlq_max_message_size          = 1048576
    }
    "supplier-purchase-queue.fifo" = {
      fifo_queue                    = true
      visibility_timeout_seconds    = 120
      message_retention_seconds     = 345600
      dlq_name                      = "supplier-purchase-dlq.fifo"
      dlq_message_retention_seconds = 604800
      max_receive_count             = 1
      dlq_max_message_size          = 1048576
    }
    "supplier-purchase-completion-queue" = {
      visibility_timeout_seconds    = 60
      message_retention_seconds     = 86400
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 12 # 10 attempts handled by the app + margin for crashes
      dlq_max_message_size          = 1048576
    }
    "supplier-rolling-price-aggregate-queue" = {
      visibility_timeout_seconds     = 300
      message_retention_seconds      = 43200
      dlq_visibility_timeout_seconds = 300
    }
    "supplier-taxonomy-queue" = {
      visibility_timeout_seconds     = 300
      message_retention_seconds      = 43200
      dlq_visibility_timeout_seconds = 300
    }
    # Five-minute trigger for the category match sweep. Each sweep advances the bucket, so triggers kept while
    # the app was down would replay as a burst of PIM submissions on startup; they expire after one interval.
    "taxonomy-category-match-sweep-queue" = {
      visibility_timeout_seconds    = 300
      message_retention_seconds     = 300
      dlq_message_retention_seconds = 1209600
      max_receive_count             = 1
      dlq_max_message_size          = 1048576
    }
  }
}
