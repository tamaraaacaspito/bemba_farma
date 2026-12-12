# 8 Lambdas especializadas (L01–L08). Las operaciones HTTP de negocio
# (F01–F40) viven en APP-01 (ECS Fargate, ver ecs.tf)
# Roles IAM por funcion; se conservan los nombres historicos de L01-L04.

data "archive_file" "lambda" {
  for_each    = toset(keys(local.lambda_fn))
  type        = "zip"
  source_dir  = "${path.module}/lambdas/${each.key}"
  output_path = "${path.module}/.build/lambdas/${each.key}.zip"
  excludes    = ["__pycache__", "*.pyc"]
}

data "archive_file" "pg8000_layer" {
  type        = "zip"
  source_dir  = "${path.module}/lambdas/layers/pg8000"
  output_path = "${path.module}/.build/layers/pg8000.zip"
  excludes    = ["requirements.txt", "README.md", "**/__pycache__/**", "**/*.pyc"]
}

resource "aws_lambda_layer_version" "pg8000" {
  layer_name               = "${local.name}-pg8000"
  description              = "Driver PostgreSQL Python puro (pg8000) para Lambdas SQL (L01-L03, L05-L08)"
  filename                 = data.archive_file.pg8000_layer.output_path
  source_code_hash         = data.archive_file.pg8000_layer.output_base64sha256
  compatible_runtimes      = ["python3.12"]
  compatible_architectures = ["x86_64", "arm64"]
}

# CODE SIGNING (CKV_AWS_272)

resource "aws_signer_signing_profile" "lambda" {
  platform_id = "AWSLambda-SHA384-ECDSA"
  name_prefix = "${replace(local.name, "-", "_")}_lambda_"

  signature_validity_period {
    value = 135
    type  = "MONTHS"
  }
}

resource "aws_lambda_code_signing_config" "main" {
  description = "Firma de codigo para funciones ${local.name}"

  allowed_publishers {
    signing_profile_version_arns = [aws_signer_signing_profile.lambda.version_arn]
  }

  policies {
    untrusted_artifact_on_deployment = "Warn"
  }
}

# DATOS COMUNES

locals {
  # Nombres de las funciones (también usados por los log groups)
  lambda_fn = {
    l01 = "${local.name}-procesar-webhook-pago"
    l02 = "${local.name}-generar-reportes"
    l03 = "${local.name}-emitir-documento-fiscal"
    l04 = "${local.name}-enviar-notificaciones"
    l05 = "${local.name}-liberar-reservas"
    l06 = "${local.name}-publicar-outbox"
    l07 = "${local.name}-conciliar-pagos"
    l08 = "${local.name}-conciliar-fiscal"
  }

  lambda_subnet_ids = [aws_subnet.private_a.id, aws_subnet.private_b.id]

  # Se comparte con la guarda de visibilidad de Q04.
  l04_batching_window_seconds = 5

  # Security Groups por capacidad (D05)
  sg_pagos = [ # L01, L07: SQL + Redis (invalidar) + endpoints + HTTPS Mercado Pago
    aws_security_group.lambda_db.id,
    aws_security_group.lambda_cache.id,
    aws_security_group.lambda_endpoints.id,
    aws_security_group.lambda_egress.id
  ]
  sg_fiscal = [ # L03, L08: SQL + S3 + endpoints + HTTPS Nubefact
    aws_security_group.lambda_db.id,
    aws_security_group.lambda_s3.id,
    aws_security_group.lambda_endpoints.id,
    aws_security_group.lambda_egress.id
  ]
  sg_reportes = [aws_security_group.lambda_db.id, aws_security_group.lambda_s3.id]        # L02
  sg_reservas = [aws_security_group.lambda_db.id, aws_security_group.lambda_cache.id]     # L05
  sg_outbox   = [aws_security_group.lambda_db.id, aws_security_group.lambda_endpoints.id] # L06

  # ID de recurso del RDS Proxy (prx-xxxx) para rds-db:connect
  db_proxy_resource_id = element(split(":", aws_db_proxy.main.arn), 6)

  # Usuarios de base de datos por rol (autenticación IAM vía RDS Proxy, D02)
  db_user_pagos  = "bemba_pagos"
  db_user_fiscal = "bemba_fiscal"
  db_user_jobs   = "bemba_jobs"

  # Roles IAM: vpc = true añade AWSLambdaVPCAccessExecutionRole
  lambda_roles = {
    pagos          = { vpc = true }
    fiscal         = { vpc = true }
    jobs           = { vpc = true }
    notificaciones = { vpc = false }
    l05            = { vpc = true }
    l06            = { vpc = true }
    l07            = { vpc = true }
    l08            = { vpc = true }
  }
}

# ROLES IAM POR CAPACIDAD

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lambda" {
  for_each           = local.lambda_roles
  name               = "${local.name}-lambda-${each.key}-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "lambda_basic" {
  for_each   = local.lambda_roles
  role       = aws_iam_role.lambda[each.key].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "lambda_vpc" {
  for_each   = { for k, v in local.lambda_roles : k => v if v.vpc }
  role       = aws_iam_role.lambda[each.key].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_iam_role_policy_attachment" "lambda_xray" {
  for_each   = local.lambda_roles
  role       = aws_iam_role.lambda[each.key].name
  policy_arn = "arn:aws:iam::aws:policy/AWSXRayDaemonWriteAccess"
}

# Rol pagos historico: L01 (webhook)
data "aws_iam_policy_document" "lambda_pagos" {
  statement {
    sid       = "RDSConnect"
    effect    = "Allow"
    actions   = ["rds-db:connect"]
    resources = ["arn:aws:rds-db:${var.aws_region}:${local.account_id}:dbuser:${local.db_proxy_resource_id}/${local.db_user_pagos}"]
  }

  statement {
    sid     = "SecretsPagos"
    effect  = "Allow"
    actions = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [
      aws_secretsmanager_secret.payment_gateway.arn,
      aws_secretsmanager_secret.webhook_signing.arn
    ]
  }

  statement {
    sid       = "SendToDLQ"
    effect    = "Allow"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.notificaciones_dlq.arn]
  }

  statement {
    sid       = "KMS"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }
}

resource "aws_iam_role_policy" "lambda_pagos" {
  name   = "${local.name}-lambda-pagos-policy"
  role   = aws_iam_role.lambda["pagos"].id
  policy = data.aws_iam_policy_document.lambda_pagos.json
}

# Rol fiscal historico: L03 (emitir CPE/GRE)
data "aws_iam_policy_document" "lambda_fiscal" {
  statement {
    sid       = "RDSConnect"
    effect    = "Allow"
    actions   = ["rds-db:connect"]
    resources = ["arn:aws:rds-db:${var.aws_region}:${local.account_id}:dbuser:${local.db_proxy_resource_id}/${local.db_user_fiscal}"]
  }

  statement {
    sid       = "SecretNubefact"
    effect    = "Allow"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [aws_secretsmanager_secret.nubefact.arn]
  }

  statement {
    sid     = "S3DocsFiscales"
    effect  = "Allow"
    actions = ["s3:GetObject", "s3:PutObject"]
    resources = [
      "${aws_s3_bucket.docs.arn}/comprobantes/*",
      "${aws_s3_bucket.docs.arn}/guias/*"
    ]
  }

  statement {
    sid    = "ConsumeComprobantes"
    effect = "Allow"
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
      "sqs:ChangeMessageVisibility"
    ]
    resources = [aws_sqs_queue.comprobantes.arn]
  }

  statement {
    sid       = "SendToDLQ"
    effect    = "Allow"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.comprobantes_dlq.arn]
  }

  statement {
    sid       = "KMS"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }
}

resource "aws_iam_role_policy" "lambda_fiscal" {
  name   = "${local.name}-lambda-fiscal-policy"
  role   = aws_iam_role.lambda["fiscal"].id
  policy = data.aws_iam_policy_document.lambda_fiscal.json
}

# Rol jobs historico: L02 (reportes)
data "aws_iam_policy_document" "lambda_jobs" {
  statement {
    sid       = "RDSConnect"
    effect    = "Allow"
    actions   = ["rds-db:connect"]
    resources = ["arn:aws:rds-db:${var.aws_region}:${local.account_id}:dbuser:${local.db_proxy_resource_id}/${local.db_user_jobs}"]
  }

  statement {
    sid       = "S3Reportes"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${aws_s3_bucket.docs.arn}/reportes/*"]
  }

  statement {
    sid       = "SendToDLQ"
    effect    = "Allow"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.lambda_async_failures.arn]
  }

  statement {
    sid       = "KMS"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }
}

resource "aws_iam_role_policy" "lambda_jobs" {
  name   = "${local.name}-lambda-jobs-policy"
  role   = aws_iam_role.lambda["jobs"].id
  policy = data.aws_iam_policy_document.lambda_jobs.json
}

# Rol notificaciones — L04 (fuera de VPC, sin SQL)
data "aws_iam_policy_document" "lambda_notificaciones" {
  statement {
    sid    = "ConsumeNotificaciones"
    effect = "Allow"
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
      "sqs:ChangeMessageVisibility"
    ]
    resources = [aws_sqs_queue.notificaciones.arn]
  }

  statement {
    sid       = "SendToDLQ"
    effect    = "Allow"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.notificaciones_dlq.arn]
  }

  statement {
    sid    = "DynamoDBIdempotencia"
    effect = "Allow"
    actions = [
      "dynamodb:GetItem",
      "dynamodb:PutItem",
      "dynamodb:UpdateItem",
      "dynamodb:DeleteItem"
    ]
    resources = [aws_dynamodb_table.l20_idempotencia.arn]
  }

  statement {
    sid       = "SESSendEmail"
    effect    = "Allow"
    actions   = ["ses:SendEmail", "ses:SendRawEmail"]
    resources = ["arn:aws:ses:${var.aws_region}:${local.account_id}:identity/*"]
  }

  statement {
    sid       = "SNSPublish"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
  }

  statement {
    sid       = "KMS"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }
}

resource "aws_iam_role_policy" "lambda_notificaciones" {
  name   = "${local.name}-lambda-notificaciones-policy"
  role   = aws_iam_role.lambda["notificaciones"].id
  policy = data.aws_iam_policy_document.lambda_notificaciones.json
}

# Roles dedicados para los procesos programados L05-L08. Los usuarios SQL
# se conservan por compatibilidad; sus GRANT se gestionan fuera de Terraform.
data "aws_iam_policy_document" "lambda_l05" {
  statement {
    sid       = "RDSConnect"
    actions   = ["rds-db:connect"]
    resources = ["arn:aws:rds-db:${var.aws_region}:${local.account_id}:dbuser:${local.db_proxy_resource_id}/${local.db_user_jobs}"]
  }
  statement {
    sid       = "SendToDLQ"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.lambda_async_failures.arn]
  }
  statement {
    sid       = "KMS"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }
}

data "aws_iam_policy_document" "lambda_l06" {
  statement {
    sid       = "RDSConnect"
    actions   = ["rds-db:connect"]
    resources = ["arn:aws:rds-db:${var.aws_region}:${local.account_id}:dbuser:${local.db_proxy_resource_id}/${local.db_user_jobs}"]
  }
  # Solo L06 publica eventos de negocio en Q03 y Q04.
  statement {
    sid     = "PublishOutbox"
    actions = ["sqs:SendMessage"]
    resources = [
      aws_sqs_queue.comprobantes.arn,
      aws_sqs_queue.notificaciones.arn
    ]
  }
  statement {
    sid       = "SendToDLQ"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.lambda_async_failures.arn]
  }
  statement {
    sid       = "KMS"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }
}

data "aws_iam_policy_document" "lambda_l07" {
  statement {
    sid       = "RDSConnect"
    actions   = ["rds-db:connect"]
    resources = ["arn:aws:rds-db:${var.aws_region}:${local.account_id}:dbuser:${local.db_proxy_resource_id}/${local.db_user_pagos}"]
  }
  statement {
    sid       = "SecretPagos"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [aws_secretsmanager_secret.payment_gateway.arn]
  }
  statement {
    sid       = "SendToDLQ"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.lambda_async_failures.arn]
  }
  statement {
    sid       = "KMS"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }
}

data "aws_iam_policy_document" "lambda_l08" {
  statement {
    sid       = "RDSConnect"
    actions   = ["rds-db:connect"]
    resources = ["arn:aws:rds-db:${var.aws_region}:${local.account_id}:dbuser:${local.db_proxy_resource_id}/${local.db_user_fiscal}"]
  }
  statement {
    sid       = "SecretNubefact"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [aws_secretsmanager_secret.nubefact.arn]
  }
  statement {
    sid     = "S3DocsFiscales"
    actions = ["s3:GetObject", "s3:PutObject"]
    resources = [
      "${aws_s3_bucket.docs.arn}/comprobantes/*",
      "${aws_s3_bucket.docs.arn}/guias/*"
    ]
  }
  statement {
    sid       = "SendToDLQ"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.lambda_async_failures.arn]
  }
  statement {
    sid       = "KMS"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }
}

resource "aws_iam_role_policy" "lambda_dedicada" {
  for_each = {
    l05 = data.aws_iam_policy_document.lambda_l05.json
    l06 = data.aws_iam_policy_document.lambda_l06.json
    l07 = data.aws_iam_policy_document.lambda_l07.json
    l08 = data.aws_iam_policy_document.lambda_l08.json
  }

  name   = "${local.name}-lambda-${each.key}-policy"
  role   = aws_iam_role.lambda[each.key].id
  policy = each.value
}

# LOG GROUPS (KMS + retención, CKV_AWS_158 / CKV_AWS_338)

resource "aws_cloudwatch_log_group" "lambda" {
  for_each          = local.lambda_fn
  name              = "/aws/lambda/${each.value}"
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.main.arn
}

# L01: procesar-webhook-pago (API POST /webhooks/pagos, sin JWT)

resource "aws_lambda_function" "l01" {
  function_name           = local.lambda_fn.l01
  description             = "Valida firma x-signature, deduplica, consulta order en Mercado Pago y confirma en SQL"
  role                    = aws_iam_role.lambda["pagos"].arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  publish                 = true
  layers                  = [aws_lambda_layer_version.pg8000.arn]
  filename                = data.archive_file.lambda["l01"].output_path
  source_code_hash        = data.archive_file.lambda["l01"].output_base64sha256
  timeout                 = var.lambda_sizing.l01.timeout
  memory_size             = var.lambda_sizing.l01.memory_size
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  kms_key_arn             = aws_kms_key.main.arn

  reserved_concurrent_executions = var.lambda_reserved_concurrency.l01

  vpc_config {
    subnet_ids         = local.lambda_subnet_ids
    security_group_ids = local.sg_pagos
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.notificaciones_dlq.arn
  }

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      ENVIRONMENT        = var.environment
      FUNCTION_NAME      = "L01"
      DB_PROXY_HOST      = aws_db_proxy.main.endpoint
      DB_USER            = local.db_user_pagos
      REDIS_HOST         = aws_elasticache_replication_group.main.primary_endpoint_address
      REDIS_PORT         = "6379"
      REDIS_TLS          = "true"
      REDIS_USER         = aws_elasticache_user.lambda.user_name
      REDIS_IAM_AUTH     = "true"
      REDIS_CACHE_NAME   = aws_elasticache_replication_group.main.replication_group_id
      PAYMENT_SECRET_ARN = aws_secretsmanager_secret.payment_gateway.arn
      WEBHOOK_SECRET_ARN = aws_secretsmanager_secret.webhook_signing.arn
    }
  }

  tags       = { Name = "${local.name}-l01" }
  depends_on = [aws_cloudwatch_log_group.lambda]
}

# L02: generar-reportes (T02 · 02:00 America/Lima)

resource "aws_lambda_function" "l02" {
  function_name           = local.lambda_fn.l02
  description             = "Genera reportes del periodo desde SQL y los guarda en S3 docs/reportes/"
  role                    = aws_iam_role.lambda["jobs"].arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  publish                 = true
  layers                  = [aws_lambda_layer_version.pg8000.arn]
  filename                = data.archive_file.lambda["l02"].output_path
  source_code_hash        = data.archive_file.lambda["l02"].output_base64sha256
  timeout                 = var.lambda_sizing.l02.timeout
  memory_size             = var.lambda_sizing.l02.memory_size
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  kms_key_arn             = aws_kms_key.main.arn

  reserved_concurrent_executions = var.lambda_reserved_concurrency.l02

  vpc_config {
    subnet_ids         = local.lambda_subnet_ids
    security_group_ids = local.sg_reportes
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.lambda_async_failures.arn
  }

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      ENVIRONMENT   = var.environment
      FUNCTION_NAME = "L02"
      DB_PROXY_HOST = aws_db_proxy.main.endpoint
      DB_USER       = local.db_user_jobs
      DOCS_BUCKET   = aws_s3_bucket.docs.bucket
    }
  }

  tags       = { Name = "${local.name}-l02" }
  depends_on = [aws_cloudwatch_log_group.lambda]
}

# L03: emitir-documento-fiscal (SQS q-comprobantes, Nubefact)

resource "aws_lambda_function" "l03" {
  function_name    = local.lambda_fn.l03
  description      = "Emite CPE/GRE en Nubefact con unicidad SQL; guarda PDF/XML/CDR en S3"
  role             = aws_iam_role.lambda["fiscal"].arn
  handler          = "index.handler"
  runtime          = "python3.12"
  publish          = true
  layers           = [aws_lambda_layer_version.pg8000.arn]
  filename         = data.archive_file.lambda["l03"].output_path
  source_code_hash = data.archive_file.lambda["l03"].output_base64sha256
  # visibility de q-comprobantes (300 s) >= 6 x timeout
  timeout                 = var.lambda_sizing.l03.timeout
  memory_size             = var.lambda_sizing.l03.memory_size
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  kms_key_arn             = aws_kms_key.main.arn

  reserved_concurrent_executions = var.lambda_reserved_concurrency.l03

  vpc_config {
    subnet_ids         = local.lambda_subnet_ids
    security_group_ids = local.sg_fiscal
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.comprobantes_dlq.arn
  }

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      ENVIRONMENT         = var.environment
      FUNCTION_NAME       = "L03"
      DB_PROXY_HOST       = aws_db_proxy.main.endpoint
      DB_USER             = local.db_user_fiscal
      DOCS_BUCKET         = aws_s3_bucket.docs.bucket
      NUBEFACT_SECRET_ARN = aws_secretsmanager_secret.nubefact.arn
    }
  }

  tags       = { Name = "${local.name}-l03" }
  depends_on = [aws_cloudwatch_log_group.lambda]
}

locals {
  lambda_functions = {
    l01 = aws_lambda_function.l01
    l02 = aws_lambda_function.l02
    l03 = aws_lambda_function.l03
    l04 = aws_lambda_function.l04
    l05 = aws_lambda_function.l05
    l06 = aws_lambda_function.l06
    l07 = aws_lambda_function.l07
    l08 = aws_lambda_function.l08
  }
}

resource "aws_lambda_alias" "live" {
  for_each         = local.lambda_functions
  name             = "live"
  function_name    = each.value.function_name
  function_version = each.value.version
}

resource "aws_lambda_event_source_mapping" "l03_comprobantes" {
  event_source_arn        = aws_sqs_queue.comprobantes.arn
  function_name           = aws_lambda_alias.live["l03"].arn
  batch_size              = 1 # un documento fiscal por invocación (D13)
  enabled                 = true
  function_response_types = ["ReportBatchItemFailures"]

  lifecycle {
    precondition {
      condition     = aws_sqs_queue.comprobantes.visibility_timeout_seconds >= 6 * var.lambda_sizing.l03.timeout
      error_message = "La visibilidad de Q03 debe ser al menos seis veces el timeout de L03."
    }
  }
}

# L04: enviar-notificaciones (SQS q-notificaciones, FUERA de VPC)

resource "aws_lambda_function" "l04" {
  function_name    = local.lambda_fn.l04
  description      = "Envia correo/SMS con idempotencia en DynamoDB (evento + canal + destinatario)"
  role             = aws_iam_role.lambda["notificaciones"].arn
  handler          = "index.handler"
  runtime          = "python3.12"
  publish          = true
  filename         = data.archive_file.lambda["l04"].output_path
  source_code_hash = data.archive_file.lambda["l04"].output_base64sha256
  # visibility de q-notificaciones (335 s) >= 6 x 55 + 5 s de ventana
  timeout                 = var.lambda_sizing.l04.timeout
  memory_size             = var.lambda_sizing.l04.memory_size
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  kms_key_arn             = aws_kms_key.main.arn

  reserved_concurrent_executions = var.lambda_reserved_concurrency.l04

  # Sin vpc_config: no necesita SQL ni Redis (D04)
  #checkov:skip=CKV_AWS_117:L04 fuera de VPC por diseno; solo usa SQS, DynamoDB, SES y SNS

  dead_letter_config {
    target_arn = aws_sqs_queue.notificaciones_dlq.arn
  }

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      ENVIRONMENT          = var.environment
      FUNCTION_NAME        = "L04"
      DYNAMODB_TABLE       = aws_dynamodb_table.l20_idempotencia.name
      SES_SENDER_EMAIL     = var.ses_sender_email
      SNS_ALERTS_TOPIC_ARN = aws_sns_topic.alerts.arn
    }
  }

  tags       = { Name = "${local.name}-l04" }
  depends_on = [aws_cloudwatch_log_group.lambda]
}

resource "aws_lambda_event_source_mapping" "l04_notificaciones" {
  event_source_arn                   = aws_sqs_queue.notificaciones.arn
  function_name                      = aws_lambda_alias.live["l04"].arn
  batch_size                         = 10
  maximum_batching_window_in_seconds = local.l04_batching_window_seconds
  enabled                            = true
  function_response_types            = ["ReportBatchItemFailures"]

  lifecycle {
    precondition {
      condition     = aws_sqs_queue.notificaciones.visibility_timeout_seconds >= 6 * var.lambda_sizing.l04.timeout + local.l04_batching_window_seconds
      error_message = "La visibilidad de Q04 debe cubrir seis veces el timeout de L04 mas la ventana de lote."
    }
  }
}

# L05: liberar-reservas (T05 - rate 1 min)

resource "aws_lambda_function" "l05" {
  function_name           = local.lambda_fn.l05
  description             = "Expira reservas vencidas de forma atomica en SQL e invalida Redis"
  role                    = aws_iam_role.lambda["l05"].arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  publish                 = true
  layers                  = [aws_lambda_layer_version.pg8000.arn]
  filename                = data.archive_file.lambda["l05"].output_path
  source_code_hash        = data.archive_file.lambda["l05"].output_base64sha256
  timeout                 = var.lambda_sizing.l05.timeout
  memory_size             = var.lambda_sizing.l05.memory_size
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  kms_key_arn             = aws_kms_key.main.arn

  reserved_concurrent_executions = var.lambda_reserved_concurrency.l05

  vpc_config {
    subnet_ids         = local.lambda_subnet_ids
    security_group_ids = local.sg_reservas
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.lambda_async_failures.arn
  }

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      ENVIRONMENT      = var.environment
      FUNCTION_NAME    = "L05"
      DB_PROXY_HOST    = aws_db_proxy.main.endpoint
      DB_USER          = local.db_user_jobs
      REDIS_HOST       = aws_elasticache_replication_group.main.primary_endpoint_address
      REDIS_PORT       = "6379"
      REDIS_TLS        = "true"
      REDIS_USER       = aws_elasticache_user.lambda.user_name
      REDIS_IAM_AUTH   = "true"
      REDIS_CACHE_NAME = aws_elasticache_replication_group.main.replication_group_id
    }
  }

  tags       = { Name = "${local.name}-l05" }
  depends_on = [aws_cloudwatch_log_group.lambda]
}

# L06: publicar-outbox (T06 - rate 1 min, único publicador)

resource "aws_lambda_function" "l06" {
  function_name           = local.lambda_fn.l06
  description             = "Reclama eventos Outbox (claim/lease) y publica en q-comprobantes / q-notificaciones"
  role                    = aws_iam_role.lambda["l06"].arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  publish                 = true
  layers                  = [aws_lambda_layer_version.pg8000.arn]
  filename                = data.archive_file.lambda["l06"].output_path
  source_code_hash        = data.archive_file.lambda["l06"].output_base64sha256
  timeout                 = var.lambda_sizing.l06.timeout
  memory_size             = var.lambda_sizing.l06.memory_size
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  kms_key_arn             = aws_kms_key.main.arn

  reserved_concurrent_executions = var.lambda_reserved_concurrency.l06

  vpc_config {
    subnet_ids         = local.lambda_subnet_ids
    security_group_ids = local.sg_outbox
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.lambda_async_failures.arn
  }

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      ENVIRONMENT            = var.environment
      FUNCTION_NAME          = "L06"
      DB_PROXY_HOST          = aws_db_proxy.main.endpoint
      DB_USER                = local.db_user_jobs
      SQS_COMPROBANTES_URL   = aws_sqs_queue.comprobantes.url
      SQS_NOTIFICACIONES_URL = aws_sqs_queue.notificaciones.url
      OUTBOX_BATCH_SIZE      = "10"
    }
  }

  tags       = { Name = "${local.name}-l06" }
  depends_on = [aws_cloudwatch_log_group.lambda]
}

# L07: conciliar-pagos (T07 - rate 1 min, compensaciones/refunds)

resource "aws_lambda_function" "l07" {
  function_name           = local.lambda_fn.l07
  description             = "Concilia pagos pendientes/inciertos y ejecuta reembolsos autorizados en Mercado Pago"
  role                    = aws_iam_role.lambda["l07"].arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  publish                 = true
  layers                  = [aws_lambda_layer_version.pg8000.arn]
  filename                = data.archive_file.lambda["l07"].output_path
  source_code_hash        = data.archive_file.lambda["l07"].output_base64sha256
  timeout                 = var.lambda_sizing.l07.timeout
  memory_size             = var.lambda_sizing.l07.memory_size
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  kms_key_arn             = aws_kms_key.main.arn

  reserved_concurrent_executions = var.lambda_reserved_concurrency.l07

  vpc_config {
    subnet_ids         = local.lambda_subnet_ids
    security_group_ids = local.sg_pagos
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.lambda_async_failures.arn
  }

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      ENVIRONMENT        = var.environment
      FUNCTION_NAME      = "L07"
      DB_PROXY_HOST      = aws_db_proxy.main.endpoint
      DB_USER            = local.db_user_pagos
      REDIS_HOST         = aws_elasticache_replication_group.main.primary_endpoint_address
      REDIS_PORT         = "6379"
      REDIS_TLS          = "true"
      REDIS_USER         = aws_elasticache_user.lambda.user_name
      REDIS_IAM_AUTH     = "true"
      REDIS_CACHE_NAME   = aws_elasticache_replication_group.main.replication_group_id
      PAYMENT_SECRET_ARN = aws_secretsmanager_secret.payment_gateway.arn
    }
  }

  tags       = { Name = "${local.name}-l07" }
  depends_on = [aws_cloudwatch_log_group.lambda]
}

# L08: conciliar-fiscal (T08 · rate 5 min)

resource "aws_lambda_function" "l08" {
  function_name           = local.lambda_fn.l08
  description             = "Consulta en Nubefact CPE/GRE inciertos y recupera documentos faltantes sin reemitir"
  role                    = aws_iam_role.lambda["l08"].arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  publish                 = true
  layers                  = [aws_lambda_layer_version.pg8000.arn]
  filename                = data.archive_file.lambda["l08"].output_path
  source_code_hash        = data.archive_file.lambda["l08"].output_base64sha256
  timeout                 = var.lambda_sizing.l08.timeout
  memory_size             = var.lambda_sizing.l08.memory_size
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  kms_key_arn             = aws_kms_key.main.arn

  reserved_concurrent_executions = var.lambda_reserved_concurrency.l08

  vpc_config {
    subnet_ids         = local.lambda_subnet_ids
    security_group_ids = local.sg_fiscal
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.lambda_async_failures.arn
  }

  tracing_config {
    mode = "Active"
  }

  environment {
    variables = {
      ENVIRONMENT         = var.environment
      FUNCTION_NAME       = "L08"
      DB_PROXY_HOST       = aws_db_proxy.main.endpoint
      DB_USER             = local.db_user_fiscal
      DOCS_BUCKET         = aws_s3_bucket.docs.bucket
      NUBEFACT_SECRET_ARN = aws_secretsmanager_secret.nubefact.arn
    }
  }

  tags       = { Name = "${local.name}-l08" }
  depends_on = [aws_cloudwatch_log_group.lambda]
}

# EVENTBRIDGE SCHEDULER (T02, T05, T06, T07, T08)

locals {
  schedules = {
    t02 = {
      name       = "generar-reportes"
      expression = "cron(0 2 * * ? *)"
      timezone   = "America/Lima"
      target     = aws_lambda_alias.live["l02"].arn
      retries    = 3
      max_age    = 3600
    }
    t05 = {
      name       = "liberar-reservas"
      expression = "rate(1 minute)"
      timezone   = "UTC"
      target     = aws_lambda_alias.live["l05"].arn
      retries    = 0
      max_age    = 60
    }
    t06 = {
      name       = "publicar-outbox"
      expression = "rate(1 minute)"
      timezone   = "UTC"
      target     = aws_lambda_alias.live["l06"].arn
      retries    = 2
      max_age    = 120
    }
    t07 = {
      name       = "conciliar-pagos"
      expression = "rate(1 minute)"
      timezone   = "UTC"
      target     = aws_lambda_alias.live["l07"].arn
      retries    = 0
      max_age    = 60
    }
    t08 = {
      name       = "conciliar-fiscal"
      expression = "rate(5 minutes)"
      timezone   = "UTC"
      target     = aws_lambda_alias.live["l08"].arn
      retries    = 1
      max_age    = 300
    }
  }
}

resource "aws_scheduler_schedule_group" "main" {
  name = "${local.name}-schedules"
  tags = { Name = "${local.name}-schedules" }
}

data "aws_iam_policy_document" "scheduler_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "scheduler" {
  name               = "${local.name}-scheduler-role"
  assume_role_policy = data.aws_iam_policy_document.scheduler_assume.json
}

data "aws_iam_policy_document" "scheduler_policy" {
  statement {
    sid       = "InvokeScheduledLambdas"
    effect    = "Allow"
    actions   = ["lambda:InvokeFunction"]
    resources = [for s in local.schedules : s.target]
  }

  # DLQ de entrega del Scheduler (distinta del fallo de ejecución)
  statement {
    sid       = "SendToDLQ"
    effect    = "Allow"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.scheduler_delivery_dlq.arn]
  }

  statement {
    sid       = "EncryptSchedulerDeliveryDLQ"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }
}

resource "aws_iam_role_policy" "scheduler" {
  name   = "${local.name}-scheduler-policy"
  role   = aws_iam_role.scheduler.id
  policy = data.aws_iam_policy_document.scheduler_policy.json
}

resource "aws_scheduler_schedule" "this" {
  for_each    = local.schedules
  name        = "${local.name}-${each.key}-${each.value.name}"
  group_name  = aws_scheduler_schedule_group.main.name
  kms_key_arn = aws_kms_key.main.arn

  flexible_time_window {
    mode = "OFF"
  }

  schedule_expression          = each.value.expression
  schedule_expression_timezone = each.value.timezone

  target {
    arn      = each.value.target
    role_arn = aws_iam_role.scheduler.arn

    retry_policy {
      maximum_retry_attempts       = each.value.retries
      maximum_event_age_in_seconds = each.value.max_age
    }

    dead_letter_config {
      arn = aws_sqs_queue.scheduler_delivery_dlq.arn
    }
  }
}
