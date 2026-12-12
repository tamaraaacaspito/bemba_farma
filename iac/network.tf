# ─────────────────────────────────────────────────────────────────────────────
# iac/network.tf  —  BembaFarma V3
# VPC, 3 capas de subredes (pública / cómputo / datos), NAT por AZ,
# Flow Logs, Security Groups por capacidad, VPC Endpoints (S3, SQS, Secrets)
# ─────────────────────────────────────────────────────────────────────────────

# ─── VPC ─────────────────────────────────────────────────────────────────────

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${local.name}-vpc" }
}

# Default SG sin reglas (Checkov CKV2_AWS_12)
resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-default-sg-restricted" }
}

# ─── FLOW LOGS ───────────────────────────────────────────────────────────────

resource "aws_cloudwatch_log_group" "flow_logs" {
  name              = "/aws/vpc-flow-logs/${local.name}"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
  tags              = { Name = "${local.name}-flow-logs" }
}

data "aws_iam_policy_document" "flow_logs_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "flow_logs" {
  name               = "${local.name}-flow-logs-role"
  assume_role_policy = data.aws_iam_policy_document.flow_logs_assume.json
}

data "aws_iam_policy_document" "flow_logs_policy" {
  statement {
    sid    = "WriteFlowLogs"
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogGroups",
      "logs:DescribeLogStreams"
    ]
    resources = ["${aws_cloudwatch_log_group.flow_logs.arn}:*"]
  }
}

resource "aws_iam_role_policy" "flow_logs" {
  name   = "${local.name}-flow-logs-policy"
  role   = aws_iam_role.flow_logs.id
  policy = data.aws_iam_policy_document.flow_logs_policy.json
}

# VPC Flow Log — tráfico ALL (Checkov CKV2_AWS_11)
resource "aws_flow_log" "main" {
  iam_role_arn    = aws_iam_role.flow_logs.arn
  log_destination = aws_cloudwatch_log_group.flow_logs.arn
  traffic_type    = "ALL"
  vpc_id          = aws_vpc.main.id
  tags            = { Name = "${local.name}-flow-log" }
}

# ─── INTERNET GATEWAY ────────────────────────────────────────────────────────

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-igw" }
}

# ─── SUBREDES PÚBLICAS (AZ A y B) — NAT Gateway ──────────────────────────────

resource "aws_subnet" "public_a" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnet_cidrs[0]
  availability_zone       = local.az_a
  map_public_ip_on_launch = false # Checkov CKV_AWS_130
  tags                    = { Name = "${local.name}-public-a" }
}

resource "aws_subnet" "public_b" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnet_cidrs[1]
  availability_zone       = local.az_b
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name}-public-b" }
}

# EIPs para NAT por AZ
resource "aws_eip" "nat_a" {
  domain = "vpc"
  tags   = { Name = "${local.name}-eip-nat-a" }
}

resource "aws_eip" "nat_b" {
  domain = "vpc"
  tags   = { Name = "${local.name}-eip-nat-b" }
}

# NAT Gateway por AZ (alta disponibilidad; L09, L16, L19 necesitan egreso HTTPS)
resource "aws_nat_gateway" "a" {
  allocation_id = aws_eip.nat_a.id
  subnet_id     = aws_subnet.public_a.id
  tags          = { Name = "${local.name}-nat-a" }
  depends_on    = [aws_internet_gateway.main]
}

resource "aws_nat_gateway" "b" {
  allocation_id = aws_eip.nat_b.id
  subnet_id     = aws_subnet.public_b.id
  tags          = { Name = "${local.name}-nat-b" }
  depends_on    = [aws_internet_gateway.main]
}

# ─── SUBREDES PRIVADAS DE CÓMPUTO (Lambdas, RDS Proxy) ───────────────────────

resource "aws_subnet" "private_a" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = var.private_subnet_cidrs[0]
  availability_zone = local.az_a
  tags              = { Name = "${local.name}-private-compute-a" }
}

resource "aws_subnet" "private_b" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = var.private_subnet_cidrs[1]
  availability_zone = local.az_b
  tags              = { Name = "${local.name}-private-compute-b" }
}

# ─── SUBREDES PRIVADAS DE DATOS (RDS, Redis) — SIN ruta pública/NAT ──────────

resource "aws_subnet" "data_a" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = var.data_subnet_cidrs[0]
  availability_zone = local.az_a
  tags              = { Name = "${local.name}-private-data-a" }
}

resource "aws_subnet" "data_b" {
  vpc_id            = aws_vpc.main.id
  cidr_block        = var.data_subnet_cidrs[1]
  availability_zone = local.az_b
  tags              = { Name = "${local.name}-private-data-b" }
}

# ─── TABLAS DE RUTAS ─────────────────────────────────────────────────────────

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
  tags = { Name = "${local.name}-rt-public" }
}

resource "aws_route_table_association" "public_a" {
  subnet_id      = aws_subnet.public_a.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "public_b" {
  subnet_id      = aws_subnet.public_b.id
  route_table_id = aws_route_table.public.id
}

# Tabla privada AZ A → NAT A (Lambdas con egreso)
resource "aws_route_table" "private_a" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.a.id
  }
  tags = { Name = "${local.name}-rt-private-a" }
}

resource "aws_route_table_association" "private_a" {
  subnet_id      = aws_subnet.private_a.id
  route_table_id = aws_route_table.private_a.id
}

# Tabla privada AZ B → NAT B
resource "aws_route_table" "private_b" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.b.id
  }
  tags = { Name = "${local.name}-rt-private-b" }
}

resource "aws_route_table_association" "private_b" {
  subnet_id      = aws_subnet.private_b.id
  route_table_id = aws_route_table.private_b.id
}

# Tabla de datos — sin ruta por defecto (aislada)
resource "aws_route_table" "data" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.name}-rt-data" }
}

resource "aws_route_table_association" "data_a" {
  subnet_id      = aws_subnet.data_a.id
  route_table_id = aws_route_table.data.id
}

resource "aws_route_table_association" "data_b" {
  subnet_id      = aws_subnet.data_b.id
  route_table_id = aws_route_table.data.id
}

# ─── PREFIX LIST S3 ──────────────────────────────────────────────────────────

data "aws_ec2_managed_prefix_list" "s3" {
  name = "com.amazonaws.${var.aws_region}.s3"
}

# ─── SECURITY GROUPS ─────────────────────────────────────────────────────────
# Separados por capacidad (D05). Sin egreso abierto por defecto.

# sg-lambda-db: Lambdas que conectan a RDS Proxy (5432)
resource "aws_security_group" "lambda_db" {
  name        = "${local.name}-sg-lambda-db"
  description = "Lambdas con acceso a RDS Proxy"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-lambda-db" }
}

# sg-lambda-cache: Lambdas que conectan a Redis (6379)
resource "aws_security_group" "lambda_cache" {
  name        = "${local.name}-sg-lambda-cache"
  description = "Lambdas con acceso a ElastiCache Redis"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-lambda-cache" }
}

# sg-lambda-endpoints: Lambdas que usan VPC Interface Endpoints
resource "aws_security_group" "lambda_endpoints" {
  name        = "${local.name}-sg-lambda-endpoints"
  description = "Lambdas con acceso a VPC Interface Endpoints (SQS, Secrets)"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-lambda-endpoints" }
}

# sg-lambda-s3: Lambdas con egreso hacia S3 Gateway Endpoint
resource "aws_security_group" "lambda_s3" {
  name        = "${local.name}-sg-lambda-s3"
  description = "Lambdas con acceso a S3 via Gateway Endpoint"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-lambda-s3" }
}

# sg-lambda-egress: Lambdas con egreso HTTPS externo via NAT (L09, L16, L19)
resource "aws_security_group" "lambda_egress" {
  name        = "${local.name}-sg-lambda-egress"
  description = "Lambdas con egreso HTTPS externo (Nubefact, pasarela)"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-lambda-egress" }
}

# sg-rds-proxy: RDS Proxy
resource "aws_security_group" "rds_proxy" {
  #checkov:skip=CKV2_AWS_5:Falso positivo Checkov; el Security Group esta adjunto a aws_db_proxy.main en database.tf
  name        = "${local.name}-sg-rds-proxy"
  description = "RDS Proxy - acepta 5432 desde Lambdas"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-rds-proxy" }
}

# sg-rds: PostgreSQL Engine
resource "aws_security_group" "rds" {
  name        = "${local.name}-sg-rds"
  description = "PostgreSQL - acepta 5432 solo desde RDS Proxy"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-rds" }
}

# sg-redis: ElastiCache Redis
resource "aws_security_group" "redis" {
  name        = "${local.name}-sg-redis"
  description = "Redis - acepta 6379 desde Lambdas cache"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-redis" }
}

# sg-vpce: VPC Interface Endpoints (SQS, Secrets Manager)
resource "aws_security_group" "vpce" {
  name        = "${local.name}-sg-vpce"
  description = "VPC Interface Endpoints - acepta 443 desde Lambdas"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-vpce" }
}

# ─── REGLAS DE SECURITY GROUP ────────────────────────────────────────────────

# Lambda-db → RDS Proxy 5432
resource "aws_security_group_rule" "lambda_db_to_proxy" {
  type                     = "egress"
  security_group_id        = aws_security_group.lambda_db.id
  description              = "Egreso TLS 5432 hacia RDS Proxy"
  from_port                = 5432
  to_port                  = 5432
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.rds_proxy.id
}

# RDS Proxy ingress desde lambda-db
resource "aws_security_group_rule" "proxy_ingress_lambda" {
  type                     = "ingress"
  security_group_id        = aws_security_group.rds_proxy.id
  description              = "Entrada TLS 5432 desde Lambdas"
  from_port                = 5432
  to_port                  = 5432
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.lambda_db.id
}

# RDS Proxy → RDS Engine 5432
resource "aws_security_group_rule" "proxy_to_rds" {
  type                     = "egress"
  security_group_id        = aws_security_group.rds_proxy.id
  description              = "Egreso TLS 5432 hacia PostgreSQL Engine"
  from_port                = 5432
  to_port                  = 5432
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.rds.id
}

# RDS ingress desde proxy
resource "aws_security_group_rule" "rds_ingress_proxy" {
  type                     = "ingress"
  security_group_id        = aws_security_group.rds.id
  description              = "Entrada TLS 5432 solo desde RDS Proxy"
  from_port                = 5432
  to_port                  = 5432
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.rds_proxy.id
}

# Lambda-cache → Redis 6379
resource "aws_security_group_rule" "lambda_cache_to_redis" {
  type                     = "egress"
  security_group_id        = aws_security_group.lambda_cache.id
  description              = "Egreso TLS 6379 hacia Redis"
  from_port                = 6379
  to_port                  = 6379
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.redis.id
}

# Redis ingress desde lambda-cache
resource "aws_security_group_rule" "redis_ingress_lambda" {
  type                     = "ingress"
  security_group_id        = aws_security_group.redis.id
  description              = "Entrada TLS 6379 desde Lambdas cache"
  from_port                = 6379
  to_port                  = 6379
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.lambda_cache.id
}

# Lambda-endpoints → VPC Endpoints 443
resource "aws_security_group_rule" "lambda_ep_to_vpce" {
  type                     = "egress"
  security_group_id        = aws_security_group.lambda_endpoints.id
  description              = "Egreso HTTPS 443 hacia Interface Endpoints"
  from_port                = 443
  to_port                  = 443
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.vpce.id
}

# VPCE ingress desde lambda-endpoints
resource "aws_security_group_rule" "vpce_ingress_lambda" {
  type                     = "ingress"
  security_group_id        = aws_security_group.vpce.id
  description              = "Entrada HTTPS 443 desde Lambdas"
  from_port                = 443
  to_port                  = 443
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.lambda_endpoints.id
}

# Lambda-s3 → S3 Gateway Endpoint (prefix list)
resource "aws_security_group_rule" "lambda_s3_egress" {
  type              = "egress"
  security_group_id = aws_security_group.lambda_s3.id
  description       = "Egreso HTTPS 443 hacia S3 Gateway Endpoint"
  from_port         = 443
  to_port           = 443
  protocol          = "tcp"
  prefix_list_ids   = [data.aws_ec2_managed_prefix_list.s3.id]
}

# Lambda-egress → Internet via NAT (Nubefact, pasarela de pagos)
resource "aws_security_group_rule" "lambda_egress_https" {
  type              = "egress"
  security_group_id = aws_security_group.lambda_egress.id
  description       = "Egreso HTTPS externo via NAT (Nubefact/pasarela)"
  from_port         = 443
  to_port           = 443
  protocol          = "tcp"
  cidr_blocks       = ["0.0.0.0/0"]
}

# Security groups para VPC Link, ALB interno y APP-01 (PR 1)

resource "aws_security_group" "vpc_link" {
  name        = "${local.name}-sg-vpc-link"
  description = "VPC Link hacia el ALB interno"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-vpc-link" }
}

resource "aws_security_group" "alb" {
  name        = "${local.name}-sg-alb"
  description = "ALB interno para APP-01"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-alb" }
}

resource "aws_security_group" "ecs" {
  name        = "${local.name}-sg-ecs"
  description = "Tareas ECS APP-01"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-sg-ecs" }
}

resource "aws_security_group_rule" "vpc_link_to_alb" {
  type                     = "egress"
  security_group_id        = aws_security_group.vpc_link.id
  description              = "Salida HTTP privada al ALB"
  from_port                = 80
  to_port                  = 80
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.alb.id
}

resource "aws_security_group_rule" "vpc_link_ingress_from_vpc" {
  type              = "ingress"
  security_group_id = aws_security_group.vpc_link.id
  description       = "Entrada HTTP desde ENIs del VPC Link"
  from_port         = 80
  to_port           = 80
  protocol          = "tcp"
  cidr_blocks       = [var.vpc_cidr]
}

resource "aws_security_group_rule" "alb_ingress_vpc_link" {
  type                     = "ingress"
  security_group_id        = aws_security_group.alb.id
  description              = "Entrada HTTP desde VPC Link"
  from_port                = 80
  to_port                  = 80
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.vpc_link.id
}

resource "aws_security_group_rule" "alb_to_ecs" {
  type                     = "egress"
  security_group_id        = aws_security_group.alb.id
  description              = "Salida hacia APP-01"
  from_port                = 8080
  to_port                  = 8080
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.ecs.id
}

resource "aws_security_group_rule" "ecs_ingress_alb" {
  type                     = "ingress"
  security_group_id        = aws_security_group.ecs.id
  description              = "Entrada solo desde ALB"
  from_port                = 8080
  to_port                  = 8080
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.alb.id
}

resource "aws_security_group_rule" "ecs_to_proxy" {
  type                     = "egress"
  security_group_id        = aws_security_group.ecs.id
  description              = "Salida hacia RDS Proxy"
  from_port                = 5432
  to_port                  = 5432
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.rds_proxy.id
}

resource "aws_security_group_rule" "proxy_ingress_ecs" {
  type                     = "ingress"
  security_group_id        = aws_security_group.rds_proxy.id
  description              = "Entrada desde APP-01"
  from_port                = 5432
  to_port                  = 5432
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.ecs.id
}

resource "aws_security_group_rule" "ecs_to_redis" {
  type                     = "egress"
  security_group_id        = aws_security_group.ecs.id
  description              = "Salida hacia Redis"
  from_port                = 6379
  to_port                  = 6379
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.redis.id
}

resource "aws_security_group_rule" "redis_ingress_ecs" {
  type                     = "ingress"
  security_group_id        = aws_security_group.redis.id
  description              = "Entrada desde APP-01"
  from_port                = 6379
  to_port                  = 6379
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.ecs.id
}

# APP-01 hacia los endpoints de interfaz mediante sus IP privadas.
resource "aws_security_group_rule" "ecs_to_vpce" {
  type                     = "egress"
  security_group_id        = aws_security_group.ecs.id
  description              = "Salida HTTPS hacia endpoints privados"
  from_port                = 443
  to_port                  = 443
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.vpce.id
}

resource "aws_security_group_rule" "vpce_ingress_ecs" {
  type                     = "ingress"
  security_group_id        = aws_security_group.vpce.id
  description              = "Entrada HTTPS desde APP-01"
  from_port                = 443
  to_port                  = 443
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.ecs.id
}

# Las rutas privadas dirigen S3 al Gateway Endpoint y el trafico externo al NAT
# de su AZ. Los endpoints de interfaz resuelven a IP privadas dentro de la VPC.
resource "aws_security_group_rule" "ecs_egress_https" {
  type              = "egress"
  security_group_id = aws_security_group.ecs.id
  description       = "Salida HTTPS externa via NAT"
  from_port         = 443
  to_port           = 443
  protocol          = "tcp"
  cidr_blocks       = ["0.0.0.0/0"]
}

# ─── VPC ENDPOINTS ───────────────────────────────────────────────────────────

# S3 Gateway Endpoint — tablas de rutas cómputo y datos
resource "aws_vpc_endpoint" "s3" {
  policy            = data.aws_iam_policy_document.vpce_s3.json
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids = [
    aws_route_table.private_a.id,
    aws_route_table.private_b.id,
    aws_route_table.data.id
  ]
  tags = { Name = "${local.name}-vpce-s3" }
}

# SQS Interface Endpoint (Checkov CKV2_AWS_5)
resource "aws_vpc_endpoint" "sqs" {
  policy              = data.aws_iam_policy_document.vpce_sqs.json
  vpc_id              = aws_vpc.main.id
  service_name        = "com.amazonaws.${var.aws_region}.sqs"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = [aws_subnet.private_a.id, aws_subnet.private_b.id]
  security_group_ids  = [aws_security_group.vpce.id]
  tags                = { Name = "${local.name}-vpce-sqs" }
}

# Secrets Manager Interface Endpoint (L09, L16, L19 acceden a secretos)
resource "aws_vpc_endpoint" "secretsmanager" {
  policy              = data.aws_iam_policy_document.vpce_secretsmanager.json
  vpc_id              = aws_vpc.main.id
  service_name        = "com.amazonaws.${var.aws_region}.secretsmanager"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = [aws_subnet.private_a.id, aws_subnet.private_b.id]
  security_group_ids  = [aws_security_group.vpce.id]
  tags                = { Name = "${local.name}-vpce-secretsmanager" }
}

data "aws_iam_policy_document" "vpce_s3" {
  statement {
    sid    = "AppDocuments"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:AbortMultipartUpload",
      "s3:GetObjectLegalHold",
      "s3:PutObjectLegalHold"
    ]
    resources = [
      "${aws_s3_bucket.docs.arn}/comprobantes/*",
      "${aws_s3_bucket.docs.arn}/guias/*",
      "${aws_s3_bucket.docs.arn}/reportes/*",
      "${aws_s3_bucket.docs.arn}/fichas/*",
      "${aws_s3_bucket.docs.arn}/cotizaciones/*",
      "${aws_s3_bucket.docs.arn}/docs/clientes/*",
      "${aws_s3_bucket.docs.arn}/docs/gestion/*",
      "${aws_s3_bucket.docs.arn}/evidencias/*"
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalAccount"
      values   = [local.account_id]
    }
  }

  statement {
    sid       = "AppDocumentsList"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.docs.arn]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalAccount"
      values   = [local.account_id]
    }
  }

  # ECR usa URL S3 prefirmadas para descargar capas del repositorio regional.
  statement {
    sid       = "EcrImageLayers"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::prod-${var.aws_region}-starport-layer-bucket/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
  }
}

data "aws_iam_policy_document" "vpce_sqs" {
  statement {
    sid     = "PublishQueues"
    effect  = "Allow"
    actions = ["sqs:SendMessage"]
    resources = [
      aws_sqs_queue.comprobantes.arn,
      aws_sqs_queue.notificaciones.arn,
      aws_sqs_queue.comprobantes_dlq.arn,
      aws_sqs_queue.notificaciones_dlq.arn
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalAccount"
      values   = [local.account_id]
    }
  }

  statement {
    sid    = "ConsumeQueues"
    effect = "Allow"
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
      "sqs:ChangeMessageVisibility"
    ]
    resources = [
      aws_sqs_queue.comprobantes.arn,
      aws_sqs_queue.notificaciones.arn
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalAccount"
      values   = [local.account_id]
    }
  }
}

data "aws_iam_policy_document" "vpce_secretsmanager" {
  statement {
    sid     = "AppSecrets"
    effect  = "Allow"
    actions = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [
      aws_secretsmanager_secret.nubefact.arn,
      aws_secretsmanager_secret.payment_gateway.arn,
      aws_secretsmanager_secret.webhook_signing.arn,
      # Convenio para la futura clave privada de firma CloudFront de APP-01.
      "arn:aws:secretsmanager:${var.aws_region}:${local.account_id}:secret:${local.name}/cloudfront/signing-*"
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalAccount"
      values   = [local.account_id]
    }
  }
}
