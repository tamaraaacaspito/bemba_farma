# ─────────────────────────────────────────────────────────────────────────────
# iac/database.tf  —  BembaFarma V3
# PostgreSQL Multi-AZ + RDS Proxy (IAM auth) + ElastiCache Redis Multi-AZ
# DynamoDB para idempotencia L20 + Secrets Manager para credenciales
# ─────────────────────────────────────────────────────────────────────────────

# ─── SECRETS MANAGER ─────────────────────────────────────────────────────────
# Secreto SQL para el motor PostgreSQL (Proxy lo usa para autenticar)

resource "aws_secretsmanager_secret" "db_master" {
  name                    = "${local.name}/rds/master"
  description             = "Credenciales maestras RDS PostgreSQL — solo usadas por RDS Proxy"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 7

  tags = { Name = "${local.name}-secret-db-master" }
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
  name                    = "${local.name}/nubefact/api"
  description             = "Token API Nubefact para emision CPE/GRE"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 7
  tags                    = { Name = "${local.name}-secret-nubefact" }
}

resource "aws_secretsmanager_secret_version" "nubefact" {
  secret_id     = aws_secretsmanager_secret.nubefact.id
  secret_string = jsonencode({ token = "PLACEHOLDER_REEMPLAZAR" })
}

# Secreto para pasarela de pagos (L09)
resource "aws_secretsmanager_secret" "payment_gateway" {
  name                    = "${local.name}/payment/gateway"
  description             = "Credenciales pasarela de pagos tokenizada"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 7
  tags                    = { Name = "${local.name}-secret-payment" }
}

resource "aws_secretsmanager_secret_version" "payment_gateway" {
  secret_id     = aws_secretsmanager_secret.payment_gateway.id
  secret_string = jsonencode({ api_key = "PLACEHOLDER_REEMPLAZAR", secret = "PLACEHOLDER_REEMPLAZAR" })
}

# Secreto firma webhook pagos (L10 — validación replay)
resource "aws_secretsmanager_secret" "webhook_signing" {
  name                    = "${local.name}/payment/webhook-signing"
  description             = "Clave de firma para verificar webhooks de la pasarela"
  kms_key_id              = aws_kms_key.main.arn
  recovery_window_in_days = 7
  tags                    = { Name = "${local.name}-secret-webhook" }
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

resource "aws_db_instance" "main" {
  identifier = "${local.name}-postgres"

  engine         = "postgres"
  engine_version = "16"
  instance_class = var.db_instance_class

  db_name  = var.db_name
  username = var.db_username
  password = var.db_password

  # Alta disponibilidad Multi-AZ
  multi_az = true

  # Almacenamiento
  allocated_storage     = 20
  max_allocated_storage = 100
  storage_type          = "gp3"
  storage_encrypted     = true          # Checkov CKV_AWS_17
  kms_key_id            = aws_kms_key.main.arn

  # Red
  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false        # Checkov CKV_AWS_17

  # Backups
  backup_retention_period = 30          # PITR 30 días (D11)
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
  auto_minor_version_upgrade = true     # Checkov CKV_AWS_226

  # Performance Insights
  performance_insights_enabled          = true  # Checkov CKV_AWS_354
  performance_insights_kms_key_id       = aws_kms_key.main.arn
  performance_insights_retention_period = 7

  # Enhanced Monitoring
  monitoring_interval = 60             # Checkov CKV_AWS_118
  monitoring_role_arn = aws_iam_role.rds_monitoring.arn

  tags = { Name = "${local.name}-postgres" }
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
    resources = [aws_secretsmanager_secret.db_master.arn]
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
  require_tls            = true          # Checkov CKV_AWS_339
  role_arn               = aws_iam_role.rds_proxy.arn
  vpc_security_group_ids = [aws_security_group.rds_proxy.id]
  vpc_subnet_ids         = [aws_subnet.data_a.id, aws_subnet.data_b.id]

  auth {
    auth_scheme               = "SECRETS"
    description               = "Credenciales maestras para Proxy→Engine"
    iam_auth                  = "REQUIRED"   # IAM auth obligatorio (D02)
    secret_arn                = aws_secretsmanager_secret.db_master.arn
  }

  tags = { Name = "${local.name}-rds-proxy" }

  depends_on = [aws_secretsmanager_secret_version.db_master]
}

resource "aws_db_proxy_default_target_group" "main" {
  db_proxy_name = aws_db_proxy.main.name

  connection_pool_config {
    connection_borrow_timeout    = 120
    max_connections_percent      = 100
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

  node_type            = var.redis_node_type
  num_cache_clusters   = 2              # Primario + réplica (Multi-AZ)
  automatic_failover_enabled = true     # Checkov CKV_AWS_29 (ElastiCache)
  multi_az_enabled     = true

  # TLS en tránsito y en reposo
  at_rest_encryption_enabled  = true    # Checkov CKV_AWS_29
  transit_encryption_enabled  = true    # Checkov CKV_AWS_28
  transit_encryption_mode     = "required"
  kms_key_id                  = aws_kms_key.main.arn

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

  tags = { Name = "${local.name}-redis" }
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
    enabled = true                       # Checkov CKV_AWS_29
  }

  server_side_encryption {
    enabled     = true                   # Checkov CKV_AWS_28
    kms_key_arn = aws_kms_key.main.arn   # Checkov CKV_AWS_119
  }

  tags = { Name = "${local.name}-dynamodb-l20-idempotencia" }
}
