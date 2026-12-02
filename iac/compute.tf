# ─────────────────────────────────────────────────────────────────────────────
# iac/compute.tf  —  BembaFarma V3
# 22 funciones Lambda (L01–L22) · Code Signing · Roles IAM por capacidad
# Event Source Mapping SQS · EventBridge Scheduler (L18, L21, L22)
# ─────────────────────────────────────────────────────────────────────────────

# ─── CÓDIGO PLACEHOLDER ───────────────────────────────────────────────────────

data "archive_file" "lambda" {
  type        = "zip"
  source_file = "${path.module}/index.py"
  output_path = "${path.module}/lambda.zip"
}

# ─── CODE SIGNING ─────────────────────────────────────────────────────────────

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

# ─── TRUST POLICY COMPARTIDA PARA LAMBDAS ─────────────────────────────────────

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

# ─── HELPER: LOG GROUP POR FUNCIÓN ────────────────────────────────────────────
# Definidos individualmente para aplicar KMS y retención (CKV_AWS_158)

locals {
  lambda_names = [
    "consultar-catalogo",        # L01
    "consultar-ficha-tecnica",   # L02
    "consultar-carrito",         # L03
    "agregar-item-carrito",      # L04
    "eliminar-item-carrito",     # L05
    "reservar-stock",            # L06
    "crear-pedido",              # L07
    "crear-cotizacion",          # L08
    "iniciar-pago",              # L09
    "procesar-pago",             # L10
    "registrar-venta-pos",       # L11
    "consultar-kardex",          # L12
    "crear-orden-compra",        # L13
    "registrar-recepcion",       # L14
    "consultar-seguimiento",     # L15
    "generar-guia-remision",     # L16
    "consultar-reportes",        # L17
    "generar-reporte-periodico", # L18
    "generar-comprobante",       # L19
    "enviar-notificacion",       # L20
    "liberar-reservas",          # L21
    "publicar-outbox"            # L22
  ]
}

# ─── ROLES IAM POR CAPACIDAD ──────────────────────────────────────────────────
# Agrupados según matriz D05/D06 de la V3

# Rol base: VPC + logs (Lambdas dentro de VPC)
resource "aws_iam_role" "lambda_vpc" {
  name               = "${local.name}-lambda-vpc-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "lambda_vpc_basic" {
  role       = aws_iam_role.lambda_vpc.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "lambda_vpc_vpc" {
  role       = aws_iam_role.lambda_vpc.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_iam_role_policy_attachment" "lambda_vpc_xray" {
  role       = aws_iam_role.lambda_vpc.name
  policy_arn = "arn:aws:iam::aws:policy/AWSXRayDaemonWriteAccess"
}

# Rol para L20 (fuera de VPC — DynamoDB, SES, SNS)
resource "aws_iam_role" "lambda_l20" {
  name               = "${local.name}-lambda-l20-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "lambda_l20_basic" {
  role       = aws_iam_role.lambda_l20.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "lambda_l20_xray" {
  role       = aws_iam_role.lambda_l20.name
  policy_arn = "arn:aws:iam::aws:policy/AWSXRayDaemonWriteAccess"
}

data "aws_iam_policy_document" "lambda_l20_policy" {
  # Consumir q-notificaciones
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

  # Enviar mensajes fallidos a DLQ
  statement {
    sid       = "SendToDLQ"
    effect    = "Allow"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.notificaciones_dlq.arn]
  }

  # DynamoDB idempotencia (lease/estado)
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

  # SES para correo transaccional
  statement {
    sid     = "SESSendEmail"
    effect  = "Allow"
    actions = ["ses:SendEmail", "ses:SendRawEmail"]
    resources = ["arn:aws:ses:${var.aws_region}:${local.account_id}:identity/*"]
  }

  # SNS solo para alertas ops / SMS según canal
  statement {
    sid     = "SNSPublishAlerts"
    effect  = "Allow"
    actions = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
  }

  # KMS
  statement {
    sid     = "KMSDecrypt"
    effect  = "Allow"
    actions = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }
}

resource "aws_iam_role_policy" "lambda_l20" {
  name   = "${local.name}-lambda-l20-policy"
  role   = aws_iam_role.lambda_l20.id
  policy = data.aws_iam_policy_document.lambda_l20_policy.json
}

# Rol para L22 (Outbox — SQL + SendMessage 2 colas)
resource "aws_iam_role" "lambda_l22" {
  name               = "${local.name}-lambda-l22-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy_attachment" "lambda_l22_basic" {
  role       = aws_iam_role.lambda_l22.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "lambda_l22_vpc" {
  role       = aws_iam_role.lambda_l22.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_iam_role_policy_attachment" "lambda_l22_xray" {
  role       = aws_iam_role.lambda_l22.name
  policy_arn = "arn:aws:iam::aws:policy/AWSXRayDaemonWriteAccess"
}

data "aws_iam_policy_document" "lambda_l22_policy" {
  statement {
    sid    = "SendMessageToQueues"
    effect = "Allow"
    actions = ["sqs:SendMessage"]
    resources = [
      aws_sqs_queue.comprobantes.arn,
      aws_sqs_queue.notificaciones.arn,
      aws_sqs_queue.notificaciones_dlq.arn
    ]
  }

  statement {
    sid     = "RDSConnect"
    effect  = "Allow"
    actions = ["rds-db:connect"]
    resources = ["arn:aws:rds-db:${var.aws_region}:${local.account_id}:dbuser:${aws_db_proxy.main.id}/bemba_outbox"]
  }

  statement {
    sid     = "KMSDecrypt"
    effect  = "Allow"
    actions = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }
}

resource "aws_iam_role_policy" "lambda_l22" {
  name   = "${local.name}-lambda-l22-policy"
  role   = aws_iam_role.lambda_l22.id
  policy = data.aws_iam_policy_document.lambda_l22_policy.json
}

# Política común para las Lambdas de negocio con VPC + RDS + KMS
data "aws_iam_policy_document" "lambda_vpc_common_policy" {
  statement {
    sid     = "RDSConnect"
    effect  = "Allow"
    actions = ["rds-db:connect"]
    resources = ["arn:aws:rds-db:${var.aws_region}:${local.account_id}:dbuser:${aws_db_proxy.main.id}/*"]
  }

  statement {
    sid     = "KMSDecrypt"
    effect  = "Allow"
    actions = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }

  statement {
    sid    = "SecretsRead"
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret"
    ]
    resources = [
      aws_secretsmanager_secret.nubefact.arn,
      aws_secretsmanager_secret.payment_gateway.arn,
      aws_secretsmanager_secret.webhook_signing.arn
    ]
  }

  # Consumir q-comprobantes (L19) y enviar a DLQs
  statement {
    sid    = "SQSComprobantesAndDLQs"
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
    sid     = "SendToDLQs"
    effect  = "Allow"
    actions = ["sqs:SendMessage"]
    resources = [
      aws_sqs_queue.notificaciones_dlq.arn,
      aws_sqs_queue.comprobantes_dlq.arn
    ]
  }
}

resource "aws_iam_role_policy" "lambda_vpc_common" {
  name   = "${local.name}-lambda-vpc-common-policy"
  role   = aws_iam_role.lambda_vpc.id
  policy = data.aws_iam_policy_document.lambda_vpc_common_policy.json
}

# Política S3 para Lambdas que leen/escriben documentos
data "aws_iam_policy_document" "lambda_docs_policy" {
  statement {
    sid    = "S3DocsReadWrite"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject"
    ]
    resources = [
      "${aws_s3_bucket.docs.arn}/fichas/*",
      "${aws_s3_bucket.docs.arn}/cotizaciones/*",
      "${aws_s3_bucket.docs.arn}/guias/*",
      "${aws_s3_bucket.docs.arn}/reportes/*",
      "${aws_s3_bucket.docs.arn}/comprobantes/*"
    ]
  }
}

resource "aws_iam_role_policy" "lambda_docs" {
  name   = "${local.name}-lambda-docs-policy"
  role   = aws_iam_role.lambda_vpc.id
  policy = data.aws_iam_policy_document.lambda_docs_policy.json
}

# ─── LOG GROUPS POR FUNCIÓN ───────────────────────────────────────────────────

resource "aws_cloudwatch_log_group" "lambda_l01" {
  name              = "/aws/lambda/${local.name}-consultar-catalogo"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l02" {
  name              = "/aws/lambda/${local.name}-consultar-ficha-tecnica"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l03" {
  name              = "/aws/lambda/${local.name}-consultar-carrito"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l04" {
  name              = "/aws/lambda/${local.name}-agregar-item-carrito"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l05" {
  name              = "/aws/lambda/${local.name}-eliminar-item-carrito"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l06" {
  name              = "/aws/lambda/${local.name}-reservar-stock"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l07" {
  name              = "/aws/lambda/${local.name}-crear-pedido"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l08" {
  name              = "/aws/lambda/${local.name}-crear-cotizacion"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l09" {
  name              = "/aws/lambda/${local.name}-iniciar-pago"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l10" {
  name              = "/aws/lambda/${local.name}-procesar-pago"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l11" {
  name              = "/aws/lambda/${local.name}-registrar-venta-pos"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l12" {
  name              = "/aws/lambda/${local.name}-consultar-kardex"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l13" {
  name              = "/aws/lambda/${local.name}-crear-orden-compra"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l14" {
  name              = "/aws/lambda/${local.name}-registrar-recepcion"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l15" {
  name              = "/aws/lambda/${local.name}-consultar-seguimiento"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l16" {
  name              = "/aws/lambda/${local.name}-generar-guia-remision"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l17" {
  name              = "/aws/lambda/${local.name}-consultar-reportes"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l18" {
  name              = "/aws/lambda/${local.name}-generar-reporte-periodico"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l19" {
  name              = "/aws/lambda/${local.name}-generar-comprobante"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l20" {
  name              = "/aws/lambda/${local.name}-enviar-notificacion"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l21" {
  name              = "/aws/lambda/${local.name}-liberar-reservas"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

resource "aws_cloudwatch_log_group" "lambda_l22" {
  name              = "/aws/lambda/${local.name}-publicar-outbox"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

# ─── CONFIGURACIÓN VPC COMÚN PARA LAMBDAS DENTRO DE VPC ──────────────────────

locals {
  lambda_vpc_config = {
    subnet_ids = [
      aws_subnet.private_a.id,
      aws_subnet.private_b.id
    ]
    security_group_ids = [
      aws_security_group.lambda_db.id,
      aws_security_group.lambda_cache.id,
      aws_security_group.lambda_endpoints.id,
      aws_security_group.lambda_s3.id
    ]
  }

  lambda_egress_sg_ids = [
    aws_security_group.lambda_db.id,
    aws_security_group.lambda_endpoints.id,
    aws_security_group.lambda_s3.id,
    aws_security_group.lambda_egress.id
  ]
}

# ─── L01: bemba-consultar-catalogo ────────────────────────────────────────────

resource "aws_lambda_function" "l01" {
  function_name                  = "${local.name}-consultar-catalogo"
  role                           = aws_iam_role.lambda_vpc.arn
  handler                        = "index.handler"
  runtime                        = "python3.12"
  filename                       = data.archive_file.lambda.output_path
  source_code_hash               = data.archive_file.lambda.output_base64sha256
  timeout                        = 30
  memory_size                    = 256
  code_signing_config_arn        = aws_lambda_code_signing_config.main.arn  # CKV_AWS_272

  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_vpc_config.security_group_ids
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.notificaciones_dlq.arn
  }

  tracing_config {
    mode = "Active"
  }

  kms_key_arn = aws_kms_key.main.arn

  environment {
    variables = {
      ENVIRONMENT      = var.environment
      DB_PROXY_HOST    = aws_db_proxy.main.endpoint
      REDIS_HOST       = aws_elasticache_replication_group.main.primary_endpoint_address
      FUNCTION_NAME    = "L01"
    }
  }

  reserved_concurrent_executions = var.lambda_reserved_concurrency

  tags = { Name = "${local.name}-l01" }
  depends_on = [aws_cloudwatch_log_group.lambda_l01]
}

# ─── L02: bemba-consultar-ficha-tecnica ───────────────────────────────────────

resource "aws_lambda_function" "l02" {
  function_name                  = "${local.name}-consultar-ficha-tecnica"
  role                           = aws_iam_role.lambda_vpc.arn
  handler                        = "index.handler"
  runtime                        = "python3.12"
  filename                       = data.archive_file.lambda.output_path
  source_code_hash               = data.archive_file.lambda.output_base64sha256
  timeout                        = 15
  memory_size                    = 128
  code_signing_config_arn        = aws_lambda_code_signing_config.main.arn

  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = [aws_security_group.lambda_s3.id]
  }

  dead_letter_config {
    target_arn = aws_sqs_queue.notificaciones_dlq.arn
  }

  tracing_config {
    mode = "Active"
  }

  kms_key_arn = aws_kms_key.main.arn

  environment {
    variables = {
      ENVIRONMENT = var.environment
      DOCS_BUCKET = aws_s3_bucket.docs.bucket
      FUNCTION_NAME = "L02"
    }
  }

  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags                           = { Name = "${local.name}-l02" }
  depends_on                     = [aws_cloudwatch_log_group.lambda_l02]
}

# ─── L03–L06: carrito y reservas ──────────────────────────────────────────────

resource "aws_lambda_function" "l03" {
  function_name           = "${local.name}-consultar-carrito"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 15
  memory_size             = 128
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_vpc_config.security_group_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, REDIS_HOST = aws_elasticache_replication_group.main.primary_endpoint_address, FUNCTION_NAME = "L03" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l03" }
  depends_on = [aws_cloudwatch_log_group.lambda_l03]
}

resource "aws_lambda_function" "l04" {
  function_name           = "${local.name}-agregar-item-carrito"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 15
  memory_size             = 128
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_vpc_config.security_group_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, REDIS_HOST = aws_elasticache_replication_group.main.primary_endpoint_address, FUNCTION_NAME = "L04" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l04" }
  depends_on = [aws_cloudwatch_log_group.lambda_l04]
}

resource "aws_lambda_function" "l05" {
  function_name           = "${local.name}-eliminar-item-carrito"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 15
  memory_size             = 128
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_vpc_config.security_group_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, REDIS_HOST = aws_elasticache_replication_group.main.primary_endpoint_address, FUNCTION_NAME = "L05" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l05" }
  depends_on = [aws_cloudwatch_log_group.lambda_l05]
}

resource "aws_lambda_function" "l06" {
  function_name           = "${local.name}-reservar-stock"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 29
  memory_size             = 256
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_vpc_config.security_group_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, REDIS_HOST = aws_elasticache_replication_group.main.primary_endpoint_address, FUNCTION_NAME = "L06" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l06" }
  depends_on = [aws_cloudwatch_log_group.lambda_l06]
}

# ─── L07–L10: pedidos y pagos ─────────────────────────────────────────────────

resource "aws_lambda_function" "l07" {
  function_name           = "${local.name}-crear-pedido"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 29
  memory_size             = 256
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_vpc_config.security_group_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, FUNCTION_NAME = "L07" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l07" }
  depends_on = [aws_cloudwatch_log_group.lambda_l07]
}

resource "aws_lambda_function" "l08" {
  function_name           = "${local.name}-crear-cotizacion"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 29
  memory_size             = 256
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_vpc_config.security_group_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, DOCS_BUCKET = aws_s3_bucket.docs.bucket, FUNCTION_NAME = "L08" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l08" }
  depends_on = [aws_cloudwatch_log_group.lambda_l08]
}

resource "aws_lambda_function" "l09" {
  function_name           = "${local.name}-iniciar-pago"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 29
  memory_size             = 256
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_egress_sg_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, PAYMENT_SECRET_ARN = aws_secretsmanager_secret.payment_gateway.arn, FUNCTION_NAME = "L09" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l09" }
  depends_on = [aws_cloudwatch_log_group.lambda_l09]
}

resource "aws_lambda_function" "l10" {
  function_name           = "${local.name}-procesar-pago"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 29
  memory_size             = 256
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_vpc_config.security_group_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, WEBHOOK_SECRET_ARN = aws_secretsmanager_secret.webhook_signing.arn, FUNCTION_NAME = "L10" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l10" }
  depends_on = [aws_cloudwatch_log_group.lambda_l10]
}

# ─── L11–L17: gestión interna ─────────────────────────────────────────────────

resource "aws_lambda_function" "l11" {
  function_name           = "${local.name}-registrar-venta-pos"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 29
  memory_size             = 256
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_vpc_config.security_group_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, REDIS_HOST = aws_elasticache_replication_group.main.primary_endpoint_address, FUNCTION_NAME = "L11" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l11" }
  depends_on = [aws_cloudwatch_log_group.lambda_l11]
}

resource "aws_lambda_function" "l12" {
  function_name           = "${local.name}-consultar-kardex"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 15
  memory_size             = 128
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = [aws_security_group.lambda_db.id]
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, FUNCTION_NAME = "L12" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l12" }
  depends_on = [aws_cloudwatch_log_group.lambda_l12]
}

resource "aws_lambda_function" "l13" {
  function_name           = "${local.name}-crear-orden-compra"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 29
  memory_size             = 128
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = [aws_security_group.lambda_db.id]
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, FUNCTION_NAME = "L13" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l13" }
  depends_on = [aws_cloudwatch_log_group.lambda_l13]
}

resource "aws_lambda_function" "l14" {
  function_name           = "${local.name}-registrar-recepcion"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 29
  memory_size             = 256
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_vpc_config.security_group_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, REDIS_HOST = aws_elasticache_replication_group.main.primary_endpoint_address, FUNCTION_NAME = "L14" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l14" }
  depends_on = [aws_cloudwatch_log_group.lambda_l14]
}

resource "aws_lambda_function" "l15" {
  function_name           = "${local.name}-consultar-seguimiento"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 15
  memory_size             = 128
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = [aws_security_group.lambda_db.id]
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, FUNCTION_NAME = "L15" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l15" }
  depends_on = [aws_cloudwatch_log_group.lambda_l15]
}

resource "aws_lambda_function" "l16" {
  function_name           = "${local.name}-generar-guia-remision"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 60
  memory_size             = 256
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_egress_sg_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, DOCS_BUCKET = aws_s3_bucket.docs.bucket, NUBEFACT_SECRET_ARN = aws_secretsmanager_secret.nubefact.arn, FUNCTION_NAME = "L16" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l16" }
  depends_on = [aws_cloudwatch_log_group.lambda_l16]
}

resource "aws_lambda_function" "l17" {
  function_name           = "${local.name}-consultar-reportes"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 15
  memory_size             = 128
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = [aws_security_group.lambda_db.id, aws_security_group.lambda_s3.id]
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, DOCS_BUCKET = aws_s3_bucket.docs.bucket, FUNCTION_NAME = "L17" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l17" }
  depends_on = [aws_cloudwatch_log_group.lambda_l17]
}

# ─── L18: generar-reporte-periodico (Scheduler, no URL pública) ───────────────

resource "aws_lambda_function" "l18" {
  function_name           = "${local.name}-generar-reporte-periodico"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 300
  memory_size             = 512
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = [aws_security_group.lambda_db.id, aws_security_group.lambda_s3.id]
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, DOCS_BUCKET = aws_s3_bucket.docs.bucket, FUNCTION_NAME = "L18" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l18" }
  depends_on = [aws_cloudwatch_log_group.lambda_l18]
}

# ─── L19: generar-comprobante (SQS q-comprobantes, Nubefact) ──────────────────

resource "aws_lambda_function" "l19" {
  function_name           = "${local.name}-generar-comprobante"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 60
  memory_size             = 256
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_egress_sg_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.comprobantes_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, DOCS_BUCKET = aws_s3_bucket.docs.bucket, NUBEFACT_SECRET_ARN = aws_secretsmanager_secret.nubefact.arn, FUNCTION_NAME = "L19" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l19" }
  depends_on = [aws_cloudwatch_log_group.lambda_l19]
}

# Event Source Mapping L19 ← q-comprobantes (batch=1)
resource "aws_lambda_event_source_mapping" "l19_comprobantes" {
  event_source_arn        = aws_sqs_queue.comprobantes.arn
  function_name           = aws_lambda_function.l19.arn
  batch_size              = 1    # Fiscalidad única por operación (D13)
  enabled                 = true
  function_response_types = ["ReportBatchItemFailures"]
}

# ─── L20: enviar-notificacion (fuera de VPC, DynamoDB + SES + SNS) ────────────

resource "aws_lambda_function" "l20" {
  function_name           = "${local.name}-enviar-notificacion"
  role                    = aws_iam_role.lambda_l20.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 55
  memory_size             = 256
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn

  # SIN vpc_config — L20 está fuera de VPC (D04)

  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment {
    variables = {
      ENVIRONMENT           = var.environment
      DYNAMODB_TABLE        = aws_dynamodb_table.l20_idempotencia.name
      SNS_ALERTS_TOPIC_ARN  = aws_sns_topic.alerts.arn
      FUNCTION_NAME         = "L20"
    }
  }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l20" }
  depends_on = [aws_cloudwatch_log_group.lambda_l20]
}

# Event Source Mapping L20 ← q-notificaciones (batch=10, ventana=5s)
resource "aws_lambda_event_source_mapping" "l20_notificaciones" {
  event_source_arn                   = aws_sqs_queue.notificaciones.arn
  function_name                      = aws_lambda_function.l20.arn
  batch_size                         = 10
  maximum_batching_window_in_seconds = 5
  enabled                            = true
  function_response_types            = ["ReportBatchItemFailures"]
}

# ─── L21: liberar-reservas (Scheduler rate 1 min) ────────────────────────────

resource "aws_lambda_function" "l21" {
  function_name           = "${local.name}-liberar-reservas"
  role                    = aws_iam_role.lambda_vpc.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 55
  memory_size             = 256
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = local.lambda_vpc_config.security_group_ids
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment { variables = { ENVIRONMENT = var.environment, DB_PROXY_HOST = aws_db_proxy.main.endpoint, REDIS_HOST = aws_elasticache_replication_group.main.primary_endpoint_address, FUNCTION_NAME = "L21" } }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l21" }
  depends_on = [aws_cloudwatch_log_group.lambda_l21]
}

# ─── L22: publicar-outbox (Scheduler rate 1 min) ─────────────────────────────

resource "aws_lambda_function" "l22" {
  function_name           = "${local.name}-publicar-outbox"
  role                    = aws_iam_role.lambda_l22.arn
  handler                 = "index.handler"
  runtime                 = "python3.12"
  filename                = data.archive_file.lambda.output_path
  source_code_hash        = data.archive_file.lambda.output_base64sha256
  timeout                 = 55
  memory_size             = 256
  code_signing_config_arn = aws_lambda_code_signing_config.main.arn
  vpc_config {
    subnet_ids         = local.lambda_vpc_config.subnet_ids
    security_group_ids = [aws_security_group.lambda_db.id, aws_security_group.lambda_endpoints.id]
  }
  dead_letter_config { target_arn = aws_sqs_queue.notificaciones_dlq.arn }
  tracing_config { mode = "Active" }
  kms_key_arn = aws_kms_key.main.arn
  environment {
    variables = {
      ENVIRONMENT              = var.environment
      DB_PROXY_HOST            = aws_db_proxy.main.endpoint
      SQS_COMPROBANTES_URL     = aws_sqs_queue.comprobantes.url
      SQS_NOTIFICACIONES_URL   = aws_sqs_queue.notificaciones.url
      FUNCTION_NAME            = "L22"
    }
  }
  reserved_concurrent_executions = var.lambda_reserved_concurrency
  tags       = { Name = "${local.name}-l22" }
  depends_on = [aws_cloudwatch_log_group.lambda_l22]
}

# ─── EVENTBRIDGE SCHEDULER ───────────────────────────────────────────────────

resource "aws_scheduler_schedule_group" "main" {
  name = "${local.name}-schedules"
  tags = { Name = "${local.name}-schedules" }
}

# Rol para Scheduler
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
    sid    = "InvokeLambdas"
    effect = "Allow"
    actions = ["lambda:InvokeFunction"]
    resources = [
      aws_lambda_function.l18.arn,
      aws_lambda_function.l21.arn,
      aws_lambda_function.l22.arn
    ]
  }

  statement {
    sid       = "SendToDLQ"
    effect    = "Allow"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.notificaciones_dlq.arn]
  }
}

resource "aws_iam_role_policy" "scheduler" {
  name   = "${local.name}-scheduler-policy"
  role   = aws_iam_role.scheduler.id
  policy = data.aws_iam_policy_document.scheduler_policy.json
}

# Schedule L18 — reporte diario 02:00 America/Lima
resource "aws_scheduler_schedule" "l18_reporte" {
  name       = "${local.name}-reporte-periodico"
  group_name = aws_scheduler_schedule_group.main.name

  flexible_time_window { mode = "OFF" }

  schedule_expression          = "cron(0 2 * * ? *)"
  schedule_expression_timezone = "America/Lima"

  target {
    arn      = aws_lambda_function.l18.arn
    role_arn = aws_iam_role.scheduler.arn

    retry_policy {
      maximum_retry_attempts       = 3
      maximum_event_age_in_seconds = 3600
    }

    dead_letter_config {
      arn = aws_sqs_queue.notificaciones_dlq.arn
    }
  }
}

# Schedule L21 — liberar reservas cada minuto
resource "aws_scheduler_schedule" "l21_reservas" {
  name       = "${local.name}-liberar-reservas"
  group_name = aws_scheduler_schedule_group.main.name

  flexible_time_window { mode = "OFF" }

  schedule_expression = "rate(1 minute)"

  target {
    arn      = aws_lambda_function.l21.arn
    role_arn = aws_iam_role.scheduler.arn

    retry_policy {
      maximum_retry_attempts       = 0
      maximum_event_age_in_seconds = 60
    }

    dead_letter_config {
      arn = aws_sqs_queue.notificaciones_dlq.arn
    }
  }
}

# Schedule L22 — publicar Outbox cada minuto
resource "aws_scheduler_schedule" "l22_outbox" {
  name       = "${local.name}-publicar-outbox"
  group_name = aws_scheduler_schedule_group.main.name

  flexible_time_window { mode = "OFF" }

  schedule_expression = "rate(1 minute)"

  target {
    arn      = aws_lambda_function.l22.arn
    role_arn = aws_iam_role.scheduler.arn

    retry_policy {
      maximum_retry_attempts       = 2
      maximum_event_age_in_seconds = 120
    }

    dead_letter_config {
      arn = aws_sqs_queue.notificaciones_dlq.arn
    }
  }
}
