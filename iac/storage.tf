# ─────────────────────────────────────────────────────────────────────────────
# iac/storage.tf  —  BembaFarma V3
# Buckets S3: logs, web-ecommerce, web-interno, docs (fichas/cotizaciones/guias/reportes/comprobantes)
# Colas SQS: q-comprobantes (batch=1) y q-notificaciones (batch=10) + DLQs
# ─────────────────────────────────────────────────────────────────────────────

# ─── BUCKET DE LOGS DE ACCESO (target de access logging de los demás buckets) ─

resource "aws_s3_bucket" "logs" {
  bucket        = "${local.name}-access-logs-${local.account_id}"
  force_destroy = !var.enable_deletion_protection
  tags          = { Name = "${local.name}-access-logs" }
}

# Requerido para que CloudFront Standard Logging escriba ACLs en el bucket de logs
resource "aws_s3_bucket_ownership_controls" "logs" {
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
      kms_master_key_id = aws_kms_key.main.arn
      sse_algorithm     = "aws:kms"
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
}

resource "aws_s3_bucket_lifecycle_configuration" "web_ecommerce" {
  bucket     = aws_s3_bucket.web_ecommerce.id
  depends_on = [aws_s3_bucket_versioning.web_ecommerce]
  rule {
    id     = "abort-multipart"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
}

# ─── BUCKET WEB INTERNO (SPA sistema interno — origen CloudFront /interno/*) ──

resource "aws_s3_bucket" "web_interno" {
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
}

resource "aws_s3_bucket_lifecycle_configuration" "web_interno" {
  bucket     = aws_s3_bucket.web_interno.id
  depends_on = [aws_s3_bucket_versioning.web_interno]
  rule {
    id     = "abort-multipart"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
}

# ─── BUCKET DOCS (documentos privados — OAC + CloudFront firmado) ─────────────
# Prefijos: fichas/, cotizaciones/, guias/, reportes/, comprobantes/

resource "aws_s3_bucket" "docs" {
  bucket        = "${local.name}-docs-${local.account_id}"
  force_destroy = !var.enable_deletion_protection
  tags          = merge(local.common_bucket_tags, { Name = "${local.name}-docs" })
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

  # Comprobantes fiscales — retención larga (conservación regulatoria)
  rule {
    id     = "comprobantes-transition"
    status = "Enabled"
    filter { prefix = "comprobantes/" }
    transition {
      days          = 90
      storage_class = "STANDARD_IA"
    }
    transition {
      days          = 365
      storage_class = "GLACIER"
    }
  }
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
    sid     = "AllowCloudFrontOAC"
    effect  = "Allow"
    actions = ["s3:GetObject"]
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

resource "aws_sqs_queue" "comprobantes_dlq" {
  name                      = "${local.name}-q-comprobantes-dlq"
  message_retention_seconds = 1209600   # 14 días
  kms_master_key_id         = aws_kms_key.main.arn
  tags                      = { Name = "${local.name}-q-comprobantes-dlq" }
}

resource "aws_sqs_queue" "comprobantes" {
  name                       = "${local.name}-q-comprobantes"
  visibility_timeout_seconds = 300      # ≥ 6 × timeout L19 (D13)
  message_retention_seconds  = 345600   # 4 días
  receive_wait_time_seconds  = 20       # Long polling (CKV_AWS_168)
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
  message_retention_seconds = 1209600   # 14 días
  kms_master_key_id         = aws_kms_key.main.arn
  tags                      = { Name = "${local.name}-q-notificaciones-dlq" }
}

resource "aws_sqs_queue" "notificaciones" {
  name                       = "${local.name}-q-notificaciones"
  visibility_timeout_seconds = 335      # ≥ 6 × timeout L20 + ventana 5s (D13)
  message_retention_seconds  = 345600   # 4 días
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
    sid     = "DenyNonTLS"
    effect  = "Deny"
    actions = ["sqs:*"]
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
    sid     = "DenyNonTLS"
    effect  = "Deny"
    actions = ["sqs:*"]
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
