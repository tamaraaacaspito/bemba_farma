# ─────────────────────────────────────────────────────────────────────────────
# iac/database.tf  —  BembaFarma V3
# PostgreSQL Multi-AZ + RDS Proxy (IAM auth) + ElastiCache Redis Multi-AZ
# DynamoDB para idempotencia L20 + Secrets Manager para credenciales
# ─────────────────────────────────────────────────────────────────────────────

# ─── SECRETS MANAGER ─────────────────────────────────────────────────────────
# Secreto SQL para el motor PostgreSQL (Proxy lo usa para autenticar)

resource "aws_secretsmanager_secret" "db_master" {
  #checkov:skip=CKV2_AWS_57:Secreto maestro reservado a administracion y migraciones; APP-01 y Lambdas usan IAM con secretos por usuario
  name                    = "${local.name}/rds/master"
  description             = "Credenciales maestras RDS PostgreSQL para administracion y migraciones"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 7

  tags = { Name = "${local.name}-secret-db-master" }

  dynamic "replica" {
    for_each = var.enable_dr_replicas ? [1] : []
    content {
      region     = "us-west-2"
      kms_key_id = aws_kms_key.dr[0].arn
    }
  }
}

locals {
  db_proxy_users = toset([local.app_db_user, local.db_user_pagos, local.db_user_fiscal, local.db_user_jobs])
}

resource "aws_secretsmanager_secret" "db_users" {
  #checkov:skip=CKV2_AWS_57:La contrasena la consume solo RDS Proxy; los clientes se autentican con IAM
  for_each                = local.db_proxy_users
  name                    = "${local.name}/rds/users/${each.key}"
  description             = "Credencial de ${each.key} para RDS Proxy"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 7

  tags = { Name = "${local.name}-secret-db-${each.key}" }

  dynamic "replica" {
    for_each = var.enable_dr_replicas ? [1] : []
    content {
      region     = "us-west-2"
      kms_key_id = aws_kms_key.dr[0].arn
    }
  }
}

data "aws_secretsmanager_random_password" "db_users" {
  for_each            = local.db_proxy_users
  password_length     = 32
  exclude_punctuation = true
}

# La migracion SQL crea cada usuario con la contrasena de su secreto.
resource "aws_secretsmanager_secret_version" "db_users" {
  for_each  = local.db_proxy_users
  secret_id = aws_secretsmanager_secret.db_users[each.key].id
  secret_string = jsonencode({
    username = each.key
    password = data.aws_secretsmanager_random_password.db_users[each.key].random_password
  })

  lifecycle {
    ignore_changes = [secret_string]
  }
}

resource "aws_secretsmanager_secret_version" "db_master" {
  secret_id = aws_secretsmanager_secret.db_master.id
  secret_string = jsonencode({
    username = var.db_username
    password = var.db_password
    engine   = "postgres"
    host     = aws_db_instance.main.address
    port     = 5432
    dbname   = var.db_name
  })

  # Esperar a que RDS exista para poder referenciar la dirección
  depends_on = [aws_db_instance.main]
}

# Secreto para Nubefact (L16, L19 — acceso vía VPC Endpoint + NAT)
resource "aws_secretsmanager_secret" "nubefact" {
  #checkov:skip=CKV2_AWS_57:Credencial emitida externamente por Nubefact sin rotacion automatica Lambda
  name                    = "${local.name}/nubefact/api"
  description             = "Token API Nubefact para emision CPE/GRE"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 7
  tags                    = { Name = "${local.name}-secret-nubefact" }

  dynamic "replica" {
    for_each = var.enable_dr_replicas ? [1] : []
    content {
      region     = "us-west-2"
      kms_key_id = aws_kms_key.dr[0].arn
    }
  }
}

resource "aws_secretsmanager_secret_version" "nubefact" {
  secret_id     = aws_secretsmanager_secret.nubefact.id
  secret_string = jsonencode({ token = "PLACEHOLDER_REEMPLAZAR" })
}

# Secreto para pasarela de pagos (L09)
resource "aws_secretsmanager_secret" "payment_gateway" {
  #checkov:skip=CKV2_AWS_57:Credencial emitida externamente por pasarela de pagos sin rotacion automatica Lambda
  name                    = "${local.name}/payment/gateway"
  description             = "Credenciales pasarela de pagos tokenizada"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 7
  tags                    = { Name = "${local.name}-secret-payment" }

  dynamic "replica" {
    for_each = var.enable_dr_replicas ? [1] : []
    content {
      region     = "us-west-2"
      kms_key_id = aws_kms_key.dr[0].arn
    }
  }
}

resource "aws_secretsmanager_secret_version" "payment_gateway" {
  secret_id     = aws_secretsmanager_secret.payment_gateway.id
  secret_string = jsonencode({ api_key = "PLACEHOLDER_REEMPLAZAR", secret = "PLACEHOLDER_REEMPLAZAR" })
}

# Secreto firma webhook pagos (L10 — validación replay)
resource "aws_secretsmanager_secret" "webhook_signing" {
  #checkov:skip=CKV2_AWS_57:Secreto de firma de webhook emitido externamente por pasarela sin rotacion automatica Lambda
  name                    = "${local.name}/payment/webhook-signing"
  description             = "Clave de firma para verificar webhooks de la pasarela"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 7
  tags                    = { Name = "${local.name}-secret-webhook" }

  dynamic "replica" {
    for_each = var.enable_dr_replicas ? [1] : []
    content {
      region     = "us-west-2"
      kms_key_id = aws_kms_key.dr[0].arn
    }
  }
}

resource "aws_secretsmanager_secret_version" "webhook_signing" {
  secret_id     = aws_secretsmanager_secret.webhook_signing.id
  secret_string = jsonencode({ signing_secret = "PLACEHOLDER_REEMPLAZAR" })
}

# ─── RDS POSTGRESQL MULTI-AZ ─────────────────────────────────────────────────

resource "aws_db_subnet_group" "main" {
  name        = "${local.name}-db-subnet-group"
  description = "Subredes de datos para PostgreSQL RDS"
  subnet_ids  = [aws_subnet.data_a.id, aws_subnet.data_b.id]

  tags = { Name = "${local.name}-db-subnet-group" }
}

resource "aws_db_parameter_group" "main" {
  name        = "${local.name}-postgres16-params"
  family      = "postgres16"
  description = "Parametros PostgreSQL 16 con auditoria de consultas (CKV2_AWS_30) y TLS obligatorio (CKV2_AWS_69)"

  parameter {
    name  = "log_statement"
    value = "ddl"
  }

  parameter {
    name  = "log_min_duration_statement"
    value = "1000"
  }

  parameter {
    name  = "rds.force_ssl"
    value = "1"
  }

  parameter {
    name         = "max_connections"
    value        = "400"
    apply_method = "pending-reboot"
  }

  tags = { Name = "${local.name}-postgres16-params" }
}

resource "aws_db_instance" "main" {
  identifier = "${local.name}-postgres"

  engine         = "postgres"
  engine_version = "16"
  instance_class = var.db_instance_class

  db_name                             = var.db_name
  username                            = var.db_username
  password                            = var.db_password
  iam_database_authentication_enabled = true # Checkov CKV_AWS_161
  parameter_group_name                = aws_db_parameter_group.main.name

  # Alta disponibilidad Multi-AZ
  multi_az = true

  # Almacenamiento
  allocated_storage     = 20
  max_allocated_storage = 100
  storage_type          = "gp3"
  storage_encrypted     = true # Checkov CKV_AWS_17
  kms_key_id            = aws_kms_key.main.arn

  # Red
  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false # Checkov CKV_AWS_17

  # Backups
  backup_retention_period = 30 # PITR 30 días (D11)
  backup_window           = "08:00-09:00"
  maintenance_window      = "sun:04:00-sun:05:00"
  copy_tags_to_snapshot   = true

  # Protecciones
  deletion_protection       = var.enable_deletion_protection # Checkov CKV_AWS_293
  skip_final_snapshot       = !var.enable_deletion_protection
  final_snapshot_identifier = "${local.name}-postgres-final-snapshot"
  delete_automated_backups  = !var.enable_deletion_protection

  # Logs a CloudWatch
  enabled_cloudwatch_logs_exports = ["postgresql", "upgrade"] # Checkov CKV_AWS_129

  # Actualizaciones automáticas de versiones menores
  auto_minor_version_upgrade = true # Checkov CKV_AWS_226

  # Performance Insights
  performance_insights_enabled          = true # Checkov CKV_AWS_354
  performance_insights_kms_key_id       = aws_kms_key.main.arn
  performance_insights_retention_period = 7

  # Enhanced Monitoring
  monitoring_interval = 60 # Checkov CKV_AWS_118
  monitoring_role_arn = aws_iam_role.rds_monitoring.arn

  tags = { Name = "${local.name}-postgres" }
}

# ─── DR us-west-2 (solo con var.enable_dr_replicas = true) ───────────────────
# Llave KMS de la región DR (réplica RDS, copia S3 y alertas SNS).

data "aws_iam_policy_document" "dr_kms" {
  #checkov:skip=CKV_AWS_109:KMS key policy requiere administracion de root y resource "*" por diseno de AWS KMS
  #checkov:skip=CKV_AWS_111:KMS key policy requiere resource "*" para referirse a la propia llave KMS
  #checkov:skip=CKV_AWS_356:AWS KMS key policy exige "*" en Resource (aplica unicamente a esta llave)
  statement {
    sid       = "AccountAdministration"
    effect    = "Allow"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
  }

  statement {
    sid       = "CloudWatchAlarmsToSns"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
  }

  statement {
    sid    = "AllowCloudWatchLogsDR"
    effect = "Allow"
    actions = [
      "kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*",
      "kms:GenerateDataKey*", "kms:Describe*"
    ]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["logs.us-west-2.amazonaws.com"]
    }
    condition {
      test     = "ArnLike"
      variable = "kms:EncryptionContext:aws:logs:arn"
      values   = ["arn:aws:logs:us-west-2:${local.account_id}:*"]
    }
  }

  statement {
    sid    = "AllowS3LoggingDR"
    effect = "Allow"
    actions = [
      "kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*",
      "kms:GenerateDataKey*", "kms:DescribeKey"
    ]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["logging.s3.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_kms_key" "dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  description             = "${local.name} DR us-west-2"
  deletion_window_in_days = 7
  enable_key_rotation     = true
  policy                  = data.aws_iam_policy_document.dr_kms.json
  tags                    = { Name = "${local.name}-kms-dr" }
}

# Red privada mínima para la réplica (sin Internet ni reglas de entrada).
resource "aws_vpc" "dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  cidr_block           = "10.30.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-vpc-dr" }
}

resource "aws_cloudwatch_log_group" "vpc_flow_logs_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  name              = "/aws/vpc/flow-logs/${local.name}-dr"
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.dr[0].arn
  tags              = { Name = "${local.name}-vpc-flow-logs-dr" }
}

data "aws_iam_policy_document" "flow_logs_dr_policy" {
  count = var.enable_dr_replicas ? 1 : 0

  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogGroups",
      "logs:DescribeLogStreams"
    ]
    resources = ["${aws_cloudwatch_log_group.vpc_flow_logs_dr[0].arn}:*"]
  }
}

resource "aws_iam_role_policy" "flow_logs_dr" {
  count  = var.enable_dr_replicas ? 1 : 0
  name   = "${local.name}-flow-logs-dr-policy"
  role   = aws_iam_role.flow_logs.id
  policy = data.aws_iam_policy_document.flow_logs_dr_policy[0].json
}

resource "aws_flow_log" "dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  vpc_id               = aws_vpc.dr[0].id
  traffic_type         = "ALL"
  log_destination_type = "cloud-watch-logs"
  log_destination      = aws_cloudwatch_log_group.vpc_flow_logs_dr[0].arn
  iam_role_arn         = aws_iam_role.flow_logs.arn
  depends_on           = [aws_iam_role_policy.flow_logs_dr]
  tags                 = { Name = "${local.name}-vpc-flow-log-dr" }
}

resource "aws_default_security_group" "dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  vpc_id = aws_vpc.dr[0].id
  tags   = { Name = "${local.name}-sg-default-dr" }
}

resource "aws_subnet" "dr_data" {
  count    = var.enable_dr_replicas ? 2 : 0
  provider = aws.dr

  vpc_id            = aws_vpc.dr[0].id
  cidr_block        = cidrsubnet(aws_vpc.dr[0].cidr_block, 8, count.index)
  availability_zone = ["us-west-2a", "us-west-2b"][count.index]
  tags              = { Name = "${local.name}-data-dr-${count.index + 1}" }
}

resource "aws_db_subnet_group" "dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  name        = "${local.name}-db-subnet-group-dr"
  description = "Subredes de la replica PostgreSQL en us-west-2"
  subnet_ids  = aws_subnet.dr_data[*].id
}

resource "aws_security_group" "rds_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  name        = "${local.name}-rds-dr-sg"
  description = "Replica PostgreSQL DR sin reglas de entrada"
  vpc_id      = aws_vpc.dr[0].id
  tags        = { Name = "${local.name}-rds-dr-sg" }
}

resource "aws_db_instance" "dr_replica" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  identifier          = "${local.name}-postgres-dr"
  replicate_source_db = aws_db_instance.main.arn
  instance_class      = var.db_instance_class

  storage_encrypted = true
  kms_key_id        = aws_kms_key.dr[0].arn

  db_subnet_group_name   = aws_db_subnet_group.dr[0].name
  vpc_security_group_ids = [aws_security_group.rds_dr[0].id]
  publicly_accessible    = false

  auto_minor_version_upgrade = true
  copy_tags_to_snapshot      = true
  deletion_protection        = var.enable_deletion_protection
  skip_final_snapshot        = true

  tags = { Name = "${local.name}-postgres-dr" }
}

# CloudWatch Log Group para logs de PostgreSQL
resource "aws_cloudwatch_log_group" "rds_postgresql" {
  name              = "/aws/rds/instance/${local.name}-postgres/postgresql"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
  tags              = { Name = "${local.name}-rds-logs" }
}

# Rol IAM para Enhanced Monitoring de RDS
data "aws_iam_policy_document" "rds_monitoring_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["monitoring.rds.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "rds_monitoring" {
  name               = "${local.name}-rds-monitoring-role"
  assume_role_policy = data.aws_iam_policy_document.rds_monitoring_assume.json
}

resource "aws_iam_role_policy_attachment" "rds_monitoring" {
  role       = aws_iam_role.rds_monitoring.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

# ─── RDS PROXY ───────────────────────────────────────────────────────────────
# IAM auth client→Proxy; secreto SQL Proxy→Engine (D02)

data "aws_iam_policy_document" "rds_proxy_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["rds.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "rds_proxy" {
  name               = "${local.name}-rds-proxy-role"
  assume_role_policy = data.aws_iam_policy_document.rds_proxy_assume.json
}

data "aws_iam_policy_document" "rds_proxy_policy" {
  statement {
    sid    = "GetSecretValue"
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret"
    ]
    resources = concat(
      [aws_secretsmanager_secret.db_master.arn],
      [for secret in aws_secretsmanager_secret.db_users : secret.arn]
    )
  }

  statement {
    sid    = "DecryptSecret"
    effect = "Allow"
    actions = [
      "kms:Decrypt",
      "kms:DescribeKey"
    ]
    resources = [aws_kms_key.main.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${var.aws_region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "rds_proxy" {
  name   = "${local.name}-rds-proxy-policy"
  role   = aws_iam_role.rds_proxy.id
  policy = data.aws_iam_policy_document.rds_proxy_policy.json
}

resource "aws_db_proxy" "main" {
  name                   = "${local.name}-rds-proxy"
  debug_logging          = false
  engine_family          = "POSTGRESQL"
  idle_client_timeout    = 1800
  require_tls            = true # Checkov CKV_AWS_339
  role_arn               = aws_iam_role.rds_proxy.arn
  vpc_security_group_ids = [aws_security_group.rds_proxy.id]
  vpc_subnet_ids         = [aws_subnet.private_a.id, aws_subnet.private_b.id]

  auth {
    auth_scheme = "SECRETS"
    description = "Credenciales maestras para administracion"
    iam_auth    = "REQUIRED" # IAM auth obligatorio (D02)
    secret_arn  = aws_secretsmanager_secret.db_master.arn
  }

  dynamic "auth" {
    for_each = aws_secretsmanager_secret.db_users
    content {
      auth_scheme = "SECRETS"
      description = "Usuario ${auth.key}"
      iam_auth    = "REQUIRED"
      secret_arn  = auth.value.arn
    }
  }

  tags = { Name = "${local.name}-rds-proxy" }

  depends_on = [aws_secretsmanager_secret_version.db_master, aws_secretsmanager_secret_version.db_users]
}

resource "aws_db_proxy_default_target_group" "main" {
  db_proxy_name = aws_db_proxy.main.name

  connection_pool_config {
    connection_borrow_timeout    = 120
    max_connections_percent      = 70
    max_idle_connections_percent = 50
  }
}

resource "aws_db_proxy_target" "main" {
  db_instance_identifier = aws_db_instance.main.identifier
  db_proxy_name          = aws_db_proxy.main.name
  target_group_name      = aws_db_proxy_default_target_group.main.name
}

# ─── ELASTICACHE REDIS (Multi-AZ, TLS, Auth) ─────────────────────────────────

resource "aws_elasticache_subnet_group" "main" {
  name        = "${local.name}-redis-subnet-group"
  description = "Subredes de datos para ElastiCache Redis"
  subnet_ids  = [aws_subnet.data_a.id, aws_subnet.data_b.id]

  tags = { Name = "${local.name}-redis-subnet-group" }
}

resource "aws_elasticache_replication_group" "main" {
  replication_group_id = "${local.name}-redis"
  description          = "BembaFarma Redis — caché de catálogo, carrito, reservas y stock"

  node_type                  = var.redis_node_type
  num_cache_clusters         = 2    # Primario + réplica (Multi-AZ)
  automatic_failover_enabled = true # Checkov CKV_AWS_29 (ElastiCache)
  multi_az_enabled           = true

  # TLS en tránsito y en reposo
  at_rest_encryption_enabled = true # Checkov CKV_AWS_29
  transit_encryption_enabled = true # Checkov CKV_AWS_28
  transit_encryption_mode    = "required"
  kms_key_id                 = aws_kms_key.main.arn

  # Red
  subnet_group_name  = aws_elasticache_subnet_group.main.name
  security_group_ids = [aws_security_group.redis.id]

  # Versión y parche
  engine_version       = "7.1"
  parameter_group_name = "default.redis7"
  port                 = 6379

  # Backups
  snapshot_retention_limit = 7
  snapshot_window          = "06:00-07:00"
  maintenance_window       = "sun:03:00-sun:04:00"

  # Logs
  log_delivery_configuration {
    destination      = aws_cloudwatch_log_group.redis_slow.name
    destination_type = "cloudwatch-logs"
    log_format       = "json"
    log_type         = "slow-log"
  }

  apply_immediately = false

  # RBAC
  user_group_ids = [aws_elasticache_user_group.main.user_group_id]

  tags = { Name = "${local.name}-redis" }
}

# ─── REDIS RBAC (autenticación IAM, sin contraseñas) ─────────────────────────
# El grupo exige un usuario "default"; queda deshabilitado.

resource "aws_elasticache_user" "default" {
  user_id       = "${local.name}-redis-default"
  user_name     = "default"
  engine        = "redis"
  access_string = "off -@all"

  authentication_mode {
    type = "no-password-required"
  }
}

# Con autenticación IAM el user_id y el user_name deben ser iguales.
resource "aws_elasticache_user" "app" {
  user_id       = "${local.name}-app01"
  user_name     = "${local.name}-app01"
  engine        = "redis"
  access_string = "on ~* +@all -@dangerous +info"

  authentication_mode {
    type = "iam"
  }
}

# L01, L05 y L07 solo invalidan claves.
resource "aws_elasticache_user" "lambda" {
  user_id       = "${local.name}-lambda-cache"
  user_name     = "${local.name}-lambda-cache"
  engine        = "redis"
  access_string = "on ~* -@all +@connection +del +unlink"

  authentication_mode {
    type = "iam"
  }
}

resource "aws_elasticache_user_group" "main" {
  engine        = "redis"
  user_group_id = "${local.name}-redis-users"
  user_ids = [
    aws_elasticache_user.default.user_id,
    aws_elasticache_user.app.user_id,
    aws_elasticache_user.lambda.user_id,
  ]
}

data "aws_iam_policy_document" "redis_connect_app" {
  statement {
    sid     = "RedisIamConnect"
    effect  = "Allow"
    actions = ["elasticache:Connect"]
    resources = [
      aws_elasticache_replication_group.main.arn,
      aws_elasticache_user.app.arn,
    ]
  }
}

resource "aws_iam_role_policy" "redis_connect_app" {
  name   = "${local.name}-redis-connect"
  role   = aws_iam_role.app_01_task.id
  policy = data.aws_iam_policy_document.redis_connect_app.json
}

data "aws_iam_policy_document" "redis_connect_lambda" {
  statement {
    sid     = "RedisIamConnect"
    effect  = "Allow"
    actions = ["elasticache:Connect"]
    resources = [
      aws_elasticache_replication_group.main.arn,
      aws_elasticache_user.lambda.arn,
    ]
  }
}

resource "aws_iam_role_policy" "redis_connect_lambda" {
  for_each = toset(["pagos", "l05", "l07"])

  name   = "${local.name}-redis-connect"
  role   = aws_iam_role.lambda[each.key].id
  policy = data.aws_iam_policy_document.redis_connect_lambda.json
}

resource "aws_cloudwatch_log_group" "redis_slow" {
  name              = "/aws/elasticache/${local.name}/slow-log"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
  tags              = { Name = "${local.name}-redis-slow-log" }
}

# ─── DYNAMODB — Idempotencia L20 (fuera de VPC) ──────────────────────────────
# Tabla exclusiva para bemba-enviar-notificacion (L20)
# Clave: event_id (PK) + canal+destinatario (SK) — lease/estado/TTL

resource "aws_dynamodb_table" "l20_idempotencia" {
  name         = "${local.name}-notificacion-idempotencia"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "event_id"
  range_key    = "canal_destinatario"

  deletion_protection_enabled = var.enable_deletion_protection # Checkov CKV_AWS_264

  attribute {
    name = "event_id"
    type = "S"
  }

  attribute {
    name = "canal_destinatario"
    type = "S"
  }

  # TTL para limpiar registros expirados (no libera stock — solo lease/estado)
  ttl {
    attribute_name = "ttl"
    enabled        = true
  }

  point_in_time_recovery {
    enabled = true # Checkov CKV_AWS_29
  }

  server_side_encryption {
    enabled     = true                 # Checkov CKV_AWS_28
    kms_key_arn = aws_kms_key.main.arn # Checkov CKV_AWS_119
  }

  tags = { Name = "${local.name}-dynamodb-l20-idempotencia" }
}
