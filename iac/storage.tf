# ─────────────────────────────────────────────────────────────────────────────
# iac/storage.tf  —  BembaFarma V3
# Buckets S3: logs, web-ecommerce, web-interno, docs (fichas/cotizaciones/guias/reportes/comprobantes)
# Colas SQS: q-comprobantes (batch=1) y q-notificaciones (batch=10) + DLQs
# ─────────────────────────────────────────────────────────────────────────────

# ─── BUCKET DE LOGS DE ACCESO (target de access logging de los demás buckets) ─

resource "aws_s3_bucket" "logs" {
  #checkov:skip=CKV_AWS_145:S3 y CloudFront solo entregan access logs a buckets con SSE-S3 (AES256)
  #checkov:skip=CKV2_AWS_62:Bucket de logs sin notificaciones S3; auditoria centralizada en CloudWatch/CloudTrail
  #checkov:skip=CKV_AWS_144:CRR selectivo en V6 aplica a docs y tfstate, no a buckets de logs
  bucket        = "${local.name}-access-logs-${local.account_id}"
  force_destroy = !var.enable_deletion_protection
  tags          = { Name = "${local.name}-access-logs" }
}

# Requerido para que CloudFront Standard Logging escriba ACLs en el bucket de logs
resource "aws_s3_bucket_ownership_controls" "logs" {
  #checkov:skip=CKV2_AWS_65:CloudFront Standard Logging exige BucketOwnerPreferred (ACLs habilitadas) para escribir logs
  bucket = aws_s3_bucket.logs.id
  rule {
    object_ownership = "BucketOwnerPreferred"
  }
}

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket                  = aws_s3_bucket.logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_versioning" "logs" {
  bucket = aws_s3_bucket.logs.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  bucket     = aws_s3_bucket.logs.id
  depends_on = [aws_s3_bucket_versioning.logs]

  rule {
    id     = "expire-logs"
    status = "Enabled"
    filter {}
    expiration { days = 365 }
    noncurrent_version_expiration { noncurrent_days = 30 }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
}

# ─── BUCKET DEDICADO DE ACCESS LOGS DEL ALB INTERNO (CKV_AWS_91) ─────────────
# AWS Application Load Balancer solo soporta SSE-S3 (AES256) para access logs;
# SSE-KMS no esta soportado por ELB, por eso se separa de aws_s3_bucket.logs.

data "aws_elb_service_account" "main" {}

resource "aws_s3_bucket" "alb_logs" {
  #checkov:skip=CKV_AWS_145:AWS ALB access logs solo soportan SSE-S3 (AES256); SSE-KMS no esta soportado por ELB
  #checkov:skip=CKV2_AWS_62:Bucket de access logs del ALB sin event notifications por diseno
  #checkov:skip=CKV_AWS_144:CRR selectivo en V6 aplica a docs y tfstate, no a buckets de logs
  bucket        = "${local.name}-alb-access-logs-${local.account_id}"
  force_destroy = !var.enable_deletion_protection
  tags          = { Name = "${local.name}-alb-access-logs" }
}

resource "aws_s3_bucket_ownership_controls" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "alb_logs" {
  bucket                  = aws_s3_bucket.alb_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_versioning" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_logging" "alb_logs" {
  bucket        = aws_s3_bucket.alb_logs.id
  target_bucket = aws_s3_bucket.logs.id
  target_prefix = "alb-logs-access/"
  depends_on    = [aws_s3_bucket_policy.logs_cloudtrail]
}

resource "aws_s3_bucket_lifecycle_configuration" "alb_logs" {
  bucket     = aws_s3_bucket.alb_logs.id
  depends_on = [aws_s3_bucket_versioning.alb_logs]

  rule {
    id     = "expire-alb-access-logs"
    status = "Enabled"
    filter {}
    expiration { days = var.log_retention_days }
    noncurrent_version_expiration { noncurrent_days = 30 }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
}

data "aws_iam_policy_document" "alb_logs_policy" {
  statement {
    sid       = "DenyNonTLS"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.alb_logs.arn, "${aws_s3_bucket.alb_logs.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }

  statement {
    sid       = "AllowALBAccessLogsDelivery"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.alb_logs.arn}/alb-int/AWSLogs/${local.account_id}/*"]
    principals {
      type        = "AWS"
      identifiers = [data.aws_elb_service_account.main.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id
  policy = data.aws_iam_policy_document.alb_logs_policy.json
}

# ─── HELPER LOCAL: política de bucket con logging → logs bucket ───────────────
# Reutilizado por los 3 buckets principales

locals {
  common_bucket_tags = {
    Project     = local.name
    Environment = var.environment
  }
}

# ─── BUCKET WEB E-COMMERCE (SPA B2C/B2B — origen CloudFront) ─────────────────

resource "aws_s3_bucket" "web_ecommerce" {
  #checkov:skip=CKV2_AWS_62:Bucket SPA estatico sin event notifications por diseno
  #checkov:skip=CKV_AWS_144:SPAs reconstruibles via CI/CD; CRR selectivo solo para docs y tfstate
  bucket        = "${local.name}-web-ecommerce-${local.account_id}"
  force_destroy = !var.enable_deletion_protection
  tags          = merge(local.common_bucket_tags, { Name = "${local.name}-web-ecommerce" })
}

resource "aws_s3_bucket_public_access_block" "web_ecommerce" {
  bucket                  = aws_s3_bucket.web_ecommerce.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "web_ecommerce" {
  bucket = aws_s3_bucket.web_ecommerce.id
  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.main.arn
      sse_algorithm     = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_versioning" "web_ecommerce" {
  bucket = aws_s3_bucket.web_ecommerce.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_logging" "web_ecommerce" {
  bucket        = aws_s3_bucket.web_ecommerce.id
  target_bucket = aws_s3_bucket.logs.id
  target_prefix = "web-ecommerce/"
  depends_on    = [aws_s3_bucket_policy.logs_cloudtrail]
}

resource "aws_s3_bucket_lifecycle_configuration" "web_ecommerce" {
  bucket     = aws_s3_bucket.web_ecommerce.id
  depends_on = [aws_s3_bucket_versioning.web_ecommerce]
  rule {
    id     = "abort-multipart"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
    noncurrent_version_expiration { noncurrent_days = 30 }
  }
}

# ─── BUCKET WEB INTERNO (SPA sistema interno — origen CloudFront /interno/*) ──

resource "aws_s3_bucket" "web_interno" {
  #checkov:skip=CKV2_AWS_62:Bucket SPA interno estatico sin event notifications por diseno
  #checkov:skip=CKV_AWS_144:SPAs reconstruibles via CI/CD; CRR selectivo solo para docs y tfstate
  bucket        = "${local.name}-web-interno-${local.account_id}"
  force_destroy = !var.enable_deletion_protection
  tags          = merge(local.common_bucket_tags, { Name = "${local.name}-web-interno" })
}

resource "aws_s3_bucket_public_access_block" "web_interno" {
  bucket                  = aws_s3_bucket.web_interno.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "web_interno" {
  bucket = aws_s3_bucket.web_interno.id
  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.main.arn
      sse_algorithm     = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_versioning" "web_interno" {
  bucket = aws_s3_bucket.web_interno.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_logging" "web_interno" {
  bucket        = aws_s3_bucket.web_interno.id
  target_bucket = aws_s3_bucket.logs.id
  target_prefix = "web-interno/"
  depends_on    = [aws_s3_bucket_policy.logs_cloudtrail]
}

resource "aws_s3_bucket_lifecycle_configuration" "web_interno" {
  bucket     = aws_s3_bucket.web_interno.id
  depends_on = [aws_s3_bucket_versioning.web_interno]
  rule {
    id     = "abort-multipart"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
    noncurrent_version_expiration { noncurrent_days = 30 }
  }
}

# ─── BUCKET DOCS (documentos privados — OAC + CloudFront firmado) ─────────────
# Prefijos: fichas/, cotizaciones/, guias/, reportes/, comprobantes/

resource "aws_s3_bucket" "docs" {
  #checkov:skip=CKV2_AWS_62:El flujo asincrono de V6 usa Outbox -> SQS, no notificaciones S3
  bucket        = "${local.name}-docs-${local.account_id}"
  force_destroy = !var.enable_deletion_protection
  tags          = merge(local.common_bucket_tags, { Name = "${local.name}-docs" })

  # Habilita Legal Hold. Sin retención por defecto. Cambiar el valor en un
  # bucket ya creado lo reemplaza: decidirlo antes del primer despliegue.
  object_lock_enabled = var.enable_object_lock
}

resource "aws_s3_bucket_public_access_block" "docs" {
  bucket                  = aws_s3_bucket.docs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "docs" {
  bucket = aws_s3_bucket.docs.id
  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.main.arn
      sse_algorithm     = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_versioning" "docs" {
  bucket = aws_s3_bucket.docs.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_logging" "docs" {
  bucket        = aws_s3_bucket.docs.id
  target_bucket = aws_s3_bucket.logs.id
  target_prefix = "docs/"
  depends_on    = [aws_s3_bucket_policy.logs_cloudtrail]
}

locals {
  docs_glacier_ir_prefixes = ["comprobantes/", "guias/", "evidencias/", "cotizaciones/", "reportes/"]

  # Días de retención. comprobantes/, guias/ y evidencias/ no tienen borrado
  # automático (plazo legal, prescripción tributaria y reclamos abiertos).
  docs_retention_days = {
    "reportes/"     = 365
    "cotizaciones/" = 730
  }

  # Al año pasan a Deep Archive. Las versiones reemplazadas o borradas se
  # eliminan a los 30 días (Ley 29733).
  docs_deep_archive_prefixes = ["evidencias/"]
}

resource "aws_s3_bucket_lifecycle_configuration" "docs" {
  bucket     = aws_s3_bucket.docs.id
  depends_on = [aws_s3_bucket_versioning.docs]

  rule {
    id     = "abort-multipart"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }

  # Descarga inmediata: a los 30 días pasan a Glacier Instant Retrieval solo los
  # objetos mayores a 128 KB (AWS factura ese mínimo por objeto).
  dynamic "rule" {
    for_each = toset(local.docs_glacier_ir_prefixes)
    content {
      id     = "${trimsuffix(rule.value, "/")}-glacier-ir"
      status = "Enabled"
      filter {
        and {
          prefix                   = rule.value
          object_size_greater_than = 131072
        }
      }
      transition {
        days          = 30
        storage_class = "GLACIER_IR"
      }
    }
  }

  # Regla aparte y sin filtro de tamaño para que también expiren los pequeños.
  dynamic "rule" {
    for_each = local.docs_retention_days
    content {
      id     = "${trimsuffix(rule.key, "/")}-retencion"
      status = "Enabled"
      filter {
        prefix = rule.key
      }
      expiration {
        days = rule.value
      }
      noncurrent_version_expiration {
        noncurrent_days = 30
      }
    }
  }

  dynamic "rule" {
    for_each = toset(local.docs_deep_archive_prefixes)
    content {
      id     = "${trimsuffix(rule.value, "/")}-deep-archive"
      status = "Enabled"
      filter {
        and {
          prefix                   = rule.value
          object_size_greater_than = 131072
        }
      }
      transition {
        days          = 365
        storage_class = "DEEP_ARCHIVE"
      }
    }
  }

  dynamic "rule" {
    for_each = toset(local.docs_deep_archive_prefixes)
    content {
      id     = "${trimsuffix(rule.value, "/")}-versiones"
      status = "Enabled"
      filter {
        prefix = rule.value
      }
      noncurrent_version_expiration {
        noncurrent_days = 30
      }
    }
  }

  # Fichas técnicas: la vigente se queda en Standard; las versiones retiradas
  # pasan a Glacier Instant Retrieval al año.
  rule {
    id     = "fichas-versiones-retiradas"
    status = "Enabled"
    filter {
      and {
        prefix                   = "fichas/"
        object_size_greater_than = 131072
      }
    }
    noncurrent_version_transition {
      noncurrent_days = 365
      storage_class   = "GLACIER_IR"
    }
  }
}

# ─── COPIA DE DOCUMENTOS A us-west-2 (S3 CRR selectivo) ──────────────────────
# Solo con var.enable_dr_replicas = true. reportes/ no se replica (regenerable).

locals {
  docs_replicated_prefixes = ["comprobantes/", "guias/", "evidencias/"]
}

resource "aws_s3_bucket" "logs_dr" {
  #checkov:skip=CKV_AWS_145:S3 y CloudFront solo entregan access logs a buckets con SSE-S3 (AES256)
  #checkov:skip=CKV2_AWS_62:Bucket de logs de acceso DR sin event notifications por diseno
  #checkov:skip=CKV_AWS_144:Bucket de logs DR no requiere replicacion de retorno
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  bucket        = "${local.name}-access-logs-dr-${local.account_id}"
  force_destroy = !var.enable_deletion_protection
  tags          = merge(local.common_bucket_tags, { Name = "${local.name}-access-logs-dr" })
}

resource "aws_s3_bucket_ownership_controls" "logs_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  bucket = aws_s3_bucket.logs_dr[0].id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "logs_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  bucket                  = aws_s3_bucket.logs_dr[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "logs_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  bucket = aws_s3_bucket.logs_dr[0].id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_versioning" "logs_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  bucket = aws_s3_bucket.logs_dr[0].id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "logs_dr" {
  count      = var.enable_dr_replicas ? 1 : 0
  provider   = aws.dr
  bucket     = aws_s3_bucket.logs_dr[0].id
  depends_on = [aws_s3_bucket_versioning.logs_dr]

  rule {
    id     = "expire-logs-dr"
    status = "Enabled"
    filter {}
    expiration { days = 365 }
    noncurrent_version_expiration { noncurrent_days = 30 }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
}

data "aws_iam_policy_document" "logs_dr_policy" {
  count = var.enable_dr_replicas ? 1 : 0

  statement {
    sid       = "DenyNonTLS"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.logs_dr[0].arn, "${aws_s3_bucket.logs_dr[0].arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }

  statement {
    sid       = "AllowS3ServerAccessLogsDR"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.logs_dr[0].arn}/docs-dr/*"]
    principals {
      type        = "Service"
      identifiers = ["logging.s3.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = [aws_s3_bucket.docs_dr[0].arn]
    }
  }
}

resource "aws_s3_bucket_policy" "logs_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr
  bucket   = aws_s3_bucket.logs_dr[0].id
  policy   = data.aws_iam_policy_document.logs_dr_policy[0].json
}

resource "aws_s3_bucket" "docs_dr" {
  #checkov:skip=CKV2_AWS_62:Bucket replica DR sin event notifications por diseno
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  bucket              = "${local.name}-docs-dr-${local.account_id}"
  force_destroy       = !var.enable_deletion_protection
  object_lock_enabled = var.enable_object_lock
  tags                = merge(local.common_bucket_tags, { Name = "${local.name}-docs-dr" })
}

resource "aws_s3_bucket_logging" "docs_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  bucket        = aws_s3_bucket.docs_dr[0].id
  target_bucket = aws_s3_bucket.logs_dr[0].id
  target_prefix = "docs-dr/"
  depends_on    = [aws_s3_bucket_policy.logs_dr]
}

resource "aws_s3_bucket_public_access_block" "docs_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  bucket                  = aws_s3_bucket.docs_dr[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "docs_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  bucket = aws_s3_bucket.docs_dr[0].id
  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.dr[0].arn
      sse_algorithm     = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_versioning" "docs_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  bucket = aws_s3_bucket.docs_dr[0].id
  versioning_configuration {
    status = "Enabled"
  }
}

# Cada región aplica su propio ciclo de vida.
resource "aws_s3_bucket_lifecycle_configuration" "docs_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  bucket     = aws_s3_bucket.docs_dr[0].id
  depends_on = [aws_s3_bucket_versioning.docs_dr]

  rule {
    id     = "abort-multipart"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }

  dynamic "rule" {
    for_each = toset(local.docs_replicated_prefixes)
    content {
      id     = "${trimsuffix(rule.value, "/")}-glacier-ir"
      status = "Enabled"
      filter {
        and {
          prefix                   = rule.value
          object_size_greater_than = 131072
        }
      }
      transition {
        days          = 30
        storage_class = "GLACIER_IR"
      }
    }
  }

  dynamic "rule" {
    for_each = toset(local.docs_deep_archive_prefixes)
    content {
      id     = "${trimsuffix(rule.value, "/")}-deep-archive"
      status = "Enabled"
      filter {
        and {
          prefix                   = rule.value
          object_size_greater_than = 131072
        }
      }
      transition {
        days          = 365
        storage_class = "DEEP_ARCHIVE"
      }
    }
  }

  dynamic "rule" {
    for_each = toset(local.docs_deep_archive_prefixes)
    content {
      id     = "${trimsuffix(rule.value, "/")}-versiones"
      status = "Enabled"
      filter {
        prefix = rule.value
      }
      noncurrent_version_expiration {
        noncurrent_days = 30
      }
    }
  }
}

data "aws_iam_policy_document" "docs_dr_bucket" {
  count = var.enable_dr_replicas ? 1 : 0

  statement {
    sid     = "DenyNonTLS"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.docs_dr[0].arn,
      "${aws_s3_bucket.docs_dr[0].arn}/*"
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "docs_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  bucket = aws_s3_bucket.docs_dr[0].id
  policy = data.aws_iam_policy_document.docs_dr_bucket[0].json
}

data "aws_iam_policy_document" "s3_replication_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["s3.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "s3_replication" {
  count = var.enable_dr_replicas ? 1 : 0

  name               = "${local.name}-s3-replication"
  assume_role_policy = data.aws_iam_policy_document.s3_replication_assume.json
}

data "aws_iam_policy_document" "s3_replication" {
  count = var.enable_dr_replicas ? 1 : 0

  statement {
    sid       = "ReadSourceBucket"
    effect    = "Allow"
    actions   = ["s3:GetReplicationConfiguration", "s3:ListBucket"]
    resources = [aws_s3_bucket.docs.arn]
  }

  statement {
    sid    = "ReadSourceObjects"
    effect = "Allow"
    actions = [
      "s3:GetObjectVersionForReplication",
      "s3:GetObjectVersionAcl",
      "s3:GetObjectVersionTagging",
      "s3:GetObjectRetention",
      "s3:GetObjectLegalHold"
    ]
    resources = [for prefix in local.docs_replicated_prefixes : "${aws_s3_bucket.docs.arn}/${prefix}*"]
  }

  statement {
    sid       = "WriteReplica"
    effect    = "Allow"
    actions   = ["s3:ReplicateObject", "s3:ReplicateDelete", "s3:ReplicateTags"]
    resources = [for prefix in local.docs_replicated_prefixes : "${aws_s3_bucket.docs_dr[0].arn}/${prefix}*"]
  }

  statement {
    sid       = "EncryptReplica"
    effect    = "Allow"
    actions   = ["kms:Encrypt", "kms:GenerateDataKey*"]
    resources = [aws_kms_key.dr[0].arn]
  }
}

resource "aws_iam_role_policy" "s3_replication" {
  count = var.enable_dr_replicas ? 1 : 0

  name   = "${local.name}-s3-replication"
  role   = aws_iam_role.s3_replication[0].id
  policy = data.aws_iam_policy_document.s3_replication[0].json
}

# Decrypt sobre la llave principal se concede por grant, acotado al rol de replicación.
resource "aws_kms_grant" "s3_replication_main_key" {
  count = var.enable_dr_replicas ? 1 : 0

  name              = "${local.name}-s3-replication"
  key_id            = aws_kms_key.main.arn
  grantee_principal = aws_iam_role.s3_replication[0].arn
  operations        = ["Decrypt", "DescribeKey"]
}

resource "aws_s3_bucket_replication_configuration" "docs" {
  count = var.enable_dr_replicas ? 1 : 0

  bucket = aws_s3_bucket.docs.id
  role   = aws_iam_role.s3_replication[0].arn

  dynamic "rule" {
    for_each = { for index, prefix in local.docs_replicated_prefixes : prefix => index }
    content {
      id       = "${trimsuffix(rule.key, "/")}-crr"
      priority = rule.value
      status   = "Enabled"

      filter {
        prefix = rule.key
      }

      delete_marker_replication {
        status = "Disabled"
      }

      source_selection_criteria {
        sse_kms_encrypted_objects {
          status = "Enabled"
        }
      }

      destination {
        bucket = aws_s3_bucket.docs_dr[0].arn

        encryption_configuration {
          replica_kms_key_id = aws_kms_key.dr[0].arn
        }
      }
    }
  }

  depends_on = [
    aws_s3_bucket_versioning.docs,
    aws_s3_bucket_versioning.docs_dr,
    aws_iam_role_policy.s3_replication,
    aws_kms_grant.s3_replication_main_key,
  ]
}

# ─── SES — remitente de correo (solo si se define ses_sender_email) ──────────
# AWS envía un correo de verificación a esa dirección.

variable "ses_sender_email" {
  description = "Direccion remitente a verificar en SES. Vacio = no se crea."
  type        = string
  default     = ""
}

resource "aws_ses_email_identity" "sender" {
  count = var.ses_sender_email != "" ? 1 : 0

  email = var.ses_sender_email
}

resource "aws_ses_email_identity" "sender_dr" {
  count    = var.enable_dr_replicas && var.ses_sender_email != "" ? 1 : 0
  provider = aws.dr

  email = var.ses_sender_email
}

# Política de bucket docs — solo acceso desde OAC de CloudFront y roles Lambda autorizados
resource "aws_s3_bucket_policy" "docs" {
  bucket = aws_s3_bucket.docs.id
  policy = data.aws_iam_policy_document.docs_bucket.json
}

data "aws_iam_policy_document" "docs_bucket" {
  # Solo HTTPS
  statement {
    sid     = "DenyNonTLS"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.docs.arn,
      "${aws_s3_bucket.docs.arn}/*"
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }

  # CloudFront OAC puede leer
  statement {
    sid       = "AllowCloudFrontOAC"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.docs.arn}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.main.arn]
    }
  }
}

# ─── SQS — q-comprobantes (L19, batch=1, fiscalidad única) ───────────────────

# Eventos que Scheduler no pudo entregar a su destino Lambda. No mezclar con
# las DLQ de ejecucion asincrona ni con las colas de procesamiento.
resource "aws_sqs_queue" "scheduler_delivery_dlq" {
  name                      = "${local.name}-scheduler-delivery-dlq"
  message_retention_seconds = 1209600 # 14 dias
  kms_master_key_id         = aws_kms_key.main.arn
  tags                      = { Name = "${local.name}-scheduler-delivery-dlq" }
}

resource "aws_sqs_queue" "lambda_async_failures" {
  name                      = "${local.name}-lambda-async-failures"
  message_retention_seconds = 1209600 # 14 dias
  kms_master_key_id         = aws_kms_key.main.arn
  tags                      = { Name = "${local.name}-lambda-async-failures" }
}

data "aws_iam_policy_document" "sqs_lambda_async_failures_policy" {
  statement {
    sid       = "DenyNonTLS"
    effect    = "Deny"
    actions   = ["sqs:*"]
    resources = [aws_sqs_queue.lambda_async_failures.arn]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_sqs_queue_policy" "lambda_async_failures" {
  queue_url = aws_sqs_queue.lambda_async_failures.id
  policy    = data.aws_iam_policy_document.sqs_lambda_async_failures_policy.json
}

resource "aws_sqs_queue" "comprobantes_dlq" {
  name                      = "${local.name}-q-comprobantes-dlq"
  message_retention_seconds = 1209600 # 14 días
  kms_master_key_id         = aws_kms_key.main.arn
  tags                      = { Name = "${local.name}-q-comprobantes-dlq" }
}

resource "aws_sqs_queue" "comprobantes" {
  name                       = "${local.name}-q-comprobantes"
  visibility_timeout_seconds = 300    # ≥ 6 × timeout L19 (D13)
  message_retention_seconds  = 345600 # 4 días
  receive_wait_time_seconds  = 20     # Long polling (CKV_AWS_168)
  kms_master_key_id          = aws_kms_key.main.arn

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.comprobantes_dlq.arn
    maxReceiveCount     = 5
  })

  tags = { Name = "${local.name}-q-comprobantes" }
}

resource "aws_sqs_queue_redrive_allow_policy" "comprobantes_dlq" {
  queue_url = aws_sqs_queue.comprobantes_dlq.id
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.comprobantes.arn]
  })
}

# ─── SQS — q-notificaciones (L20, batch=10, ventana=5s) ──────────────────────

resource "aws_sqs_queue" "notificaciones_dlq" {
  name                      = "${local.name}-q-notificaciones-dlq"
  message_retention_seconds = 1209600 # 14 días
  kms_master_key_id         = aws_kms_key.main.arn
  tags                      = { Name = "${local.name}-q-notificaciones-dlq" }
}

resource "aws_sqs_queue" "notificaciones" {
  name                       = "${local.name}-q-notificaciones"
  visibility_timeout_seconds = 335    # ≥ 6 × timeout L20 + ventana 5s (D13)
  message_retention_seconds  = 345600 # 4 días
  receive_wait_time_seconds  = 20
  kms_master_key_id          = aws_kms_key.main.arn

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.notificaciones_dlq.arn
    maxReceiveCount     = 5
  })

  tags = { Name = "${local.name}-q-notificaciones" }
}

resource "aws_sqs_queue_redrive_allow_policy" "notificaciones_dlq" {
  queue_url = aws_sqs_queue.notificaciones_dlq.id
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.notificaciones.arn]
  })
}

# Política SQS — solo L22 puede enviar a q-comprobantes y q-notificaciones
data "aws_iam_policy_document" "sqs_comprobantes_policy" {
  statement {
    sid       = "DenyNonTLS"
    effect    = "Deny"
    actions   = ["sqs:*"]
    resources = [aws_sqs_queue.comprobantes.arn]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_sqs_queue_policy" "comprobantes" {
  queue_url = aws_sqs_queue.comprobantes.id
  policy    = data.aws_iam_policy_document.sqs_comprobantes_policy.json
}

data "aws_iam_policy_document" "sqs_notificaciones_policy" {
  statement {
    sid       = "DenyNonTLS"
    effect    = "Deny"
    actions   = ["sqs:*"]
    resources = [aws_sqs_queue.notificaciones.arn]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_sqs_queue_policy" "notificaciones" {
  queue_url = aws_sqs_queue.notificaciones.id
  policy    = data.aws_iam_policy_document.sqs_notificaciones_policy.json
}
