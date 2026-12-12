# ─────────────────────────────────────────────────────────────────────────────
# iac/bootstrap/main.tf — Backend de estado de Terraform (S3 + KMS + CRR DR)
#
# Stack independiente de iac/: aprovisiona el almacenamiento del estado remoto
# de Terraform (versionado, cifrado con KMS CMK, bloqueo nativo via lockfile S3
# y replicacion cross-region condicional hacia us-west-2 para produccion).
# ─────────────────────────────────────────────────────────────────────────────

data "aws_caller_identity" "current" {}

locals {
  account_id        = data.aws_caller_identity.current.account_id
  name              = "${var.prefix}-${var.environment}"
  state_bucket_name = var.state_bucket_name != "" ? var.state_bucket_name : "${local.name}-tfstate-${local.account_id}"
  logs_bucket_name  = "${local.state_bucket_name}-logs"
  dr_bucket_name    = "${local.state_bucket_name}-dr"
  dr_logs_name      = "${local.state_bucket_name}-dr-logs"
}

# ─── CLAVE KMS PRIMARIA DEL ESTADO ───────────────────────────────────────────

data "aws_iam_policy_document" "tfstate_kms" {
  #checkov:skip=CKV_AWS_109:KMS key policy requiere administracion de root y resource "*" por diseno de AWS KMS
  #checkov:skip=CKV_AWS_111:KMS key policy requiere resource "*" para referirse a la propia llave KMS
  #checkov:skip=CKV_AWS_356:AWS KMS key policy exige "*" en Resource (aplica unicamente a esta llave)
  statement {
    sid       = "AllowAccountRootAdministration"
    effect    = "Allow"
    actions   = ["kms:*"]
    resources = ["*"]

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
  }

  statement {
    sid    = "AllowS3LoggingServiceUse"
    effect = "Allow"
    actions = [
      "kms:Encrypt",
      "kms:Decrypt",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:DescribeKey",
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

  dynamic "statement" {
    for_each = length(var.allowed_principal_arns) > 0 ? [1] : []
    content {
      sid    = "AllowAuthorizedStatePrincipals"
      effect = "Allow"
      actions = [
        "kms:Encrypt",
        "kms:Decrypt",
        "kms:ReEncrypt*",
        "kms:GenerateDataKey*",
        "kms:DescribeKey",
      ]
      resources = ["*"]

      principals {
        type        = "AWS"
        identifiers = var.allowed_principal_arns
      }
    }
  }
}

resource "aws_kms_key" "tfstate" {
  description             = "BembaFarma ${var.environment} - Clave KMS para estado remoto de Terraform"
  deletion_window_in_days = 30
  enable_key_rotation     = true
  policy                  = data.aws_iam_policy_document.tfstate_kms.json

  tags = {
    Name = "${local.name}-tfstate-kms"
  }
}

resource "aws_kms_alias" "tfstate" {
  name          = "alias/${local.name}-tfstate"
  target_key_id = aws_kms_key.tfstate.key_id
}

# ─── BUCKET DE LOGS DE ACCESO AL ESTADO (REGION PRIMARIA) ────────────────────

resource "aws_s3_bucket" "tfstate_logs" {
  #checkov:skip=CKV_AWS_145:S3 y CloudFront solo entregan access logs a buckets con SSE-S3 (AES256)
  #checkov:skip=CKV2_AWS_62:Bucket de logs de estado Terraform sin event notifications por diseno
  #checkov:skip=CKV_AWS_144:Logs de acceso del bucket de estado no requieren CRR
  bucket        = local.logs_bucket_name
  force_destroy = !var.enable_deletion_protection

  tags = {
    Name = "${local.name}-tfstate-logs"
  }
}

resource "aws_s3_bucket_ownership_controls" "tfstate_logs" {
  bucket = aws_s3_bucket.tfstate_logs.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate_logs" {
  bucket                  = aws_s3_bucket.tfstate_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "tfstate_logs" {
  bucket = aws_s3_bucket.tfstate_logs.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate_logs" {
  bucket = aws_s3_bucket.tfstate_logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "tfstate_logs" {
  bucket     = aws_s3_bucket.tfstate_logs.id
  depends_on = [aws_s3_bucket_versioning.tfstate_logs]

  rule {
    id     = "expire-tfstate-access-logs"
    status = "Enabled"
    filter {}

    expiration {
      days = 365
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "tfstate_logs_policy" {
  statement {
    sid       = "DenyNonTLS"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.tfstate_logs.arn, "${aws_s3_bucket.tfstate_logs.arn}/*"]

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
    sid       = "AllowS3ServerAccessLogs"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.tfstate_logs.arn}/tfstate/*"]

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
      values   = [aws_s3_bucket.tfstate.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "tfstate_logs" {
  bucket = aws_s3_bucket.tfstate_logs.id
  policy = data.aws_iam_policy_document.tfstate_logs_policy.json
}

# ─── BUCKET PRIMARIO DEL ESTADO REMOTO DE TERRAFORM ──────────────────────────
# Bloqueo nativo de S3 (use_lockfile = true en backend.hcl; requiere Terraform >= 1.10)

resource "aws_s3_bucket" "tfstate" {
  #checkov:skip=CKV2_AWS_62:Bucket de estado remoto Terraform sin event notifications por diseno
  bucket        = local.state_bucket_name
  force_destroy = !var.enable_deletion_protection

  tags = {
    Name = "${local.name}-tfstate"
  }
}

resource "aws_s3_bucket_ownership_controls" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket                  = aws_s3_bucket.tfstate.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    bucket_key_enabled = true

    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.tfstate.arn
      sse_algorithm     = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_logging" "tfstate" {
  bucket        = aws_s3_bucket.tfstate.id
  target_bucket = aws_s3_bucket.tfstate_logs.id
  target_prefix = "tfstate/"
}

resource "aws_s3_bucket_lifecycle_configuration" "tfstate" {
  bucket     = aws_s3_bucket.tfstate.id
  depends_on = [aws_s3_bucket_versioning.tfstate]

  rule {
    id     = "retain-state-versions"
    status = "Enabled"
    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "tfstate_policy" {
  statement {
    sid       = "DenyNonTLS"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.tfstate.arn, "${aws_s3_bucket.tfstate.arn}/*"]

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
    sid       = "DenyIncorrectEncryptionHeader"
    effect    = "Deny"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.tfstate.arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "StringNotEquals"
      variable = "s3:x-amz-server-side-encryption"
      values   = ["aws:kms"]
    }
  }

  dynamic "statement" {
    for_each = length(var.allowed_principal_arns) > 0 ? [1] : []
    content {
      sid       = "DenyUnauthorizedStatePrincipals"
      effect    = "Deny"
      actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:ListBucket"]
      resources = [aws_s3_bucket.tfstate.arn, "${aws_s3_bucket.tfstate.arn}/*"]

      principals {
        type        = "*"
        identifiers = ["*"]
      }

      condition {
        test     = "ArnNotEquals"
        variable = "aws:PrincipalArn"
        values = compact(concat(
          ["arn:aws:iam::${local.account_id}:root"],
          var.allowed_principal_arns,
          var.enable_state_replication ? [aws_iam_role.tfstate_replication[0].arn] : []
        ))
      }
    }
  }
}

resource "aws_s3_bucket_policy" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  policy = data.aws_iam_policy_document.tfstate_policy.json
}

# ─── REPLICACION DR DEL ESTADO EN REGION SECUNDARIA (SOLO PRODUCCION) ────────

data "aws_iam_policy_document" "tfstate_kms_dr" {
  #checkov:skip=CKV_AWS_109:KMS key policy DR requiere administracion de root y resource "*" por diseno de AWS KMS
  #checkov:skip=CKV_AWS_111:KMS key policy DR requiere resource "*" para referirse a la propia llave KMS
  #checkov:skip=CKV_AWS_356:AWS KMS key policy DR exige "*" en Resource (aplica unicamente a esta llave)
  count = var.enable_state_replication ? 1 : 0

  statement {
    sid       = "AllowAccountRootAdministration"
    effect    = "Allow"
    actions   = ["kms:*"]
    resources = ["*"]

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
  }

  statement {
    sid    = "AllowS3LoggingServiceUseDR"
    effect = "Allow"
    actions = [
      "kms:Encrypt",
      "kms:Decrypt",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:DescribeKey",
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

  dynamic "statement" {
    for_each = length(var.allowed_principal_arns) > 0 ? [1] : []
    content {
      sid    = "AllowAuthorizedStatePrincipalsDR"
      effect = "Allow"
      actions = [
        "kms:Encrypt",
        "kms:Decrypt",
        "kms:ReEncrypt*",
        "kms:GenerateDataKey*",
        "kms:DescribeKey",
      ]
      resources = ["*"]

      principals {
        type        = "AWS"
        identifiers = var.allowed_principal_arns
      }
    }
  }
}

resource "aws_kms_key" "tfstate_dr" {
  count                   = var.enable_state_replication ? 1 : 0
  provider                = aws.dr
  description             = "BembaFarma ${var.environment} - Clave KMS DR para replica del estado Terraform"
  deletion_window_in_days = 30
  enable_key_rotation     = true
  policy                  = data.aws_iam_policy_document.tfstate_kms_dr[0].json

  tags = {
    Name = "${local.name}-tfstate-kms-dr"
  }
}

resource "aws_kms_alias" "tfstate_dr" {
  count         = var.enable_state_replication ? 1 : 0
  provider      = aws.dr
  name          = "alias/${local.name}-tfstate-dr"
  target_key_id = aws_kms_key.tfstate_dr[0].key_id
}

resource "aws_s3_bucket" "tfstate_dr_logs" {
  #checkov:skip=CKV_AWS_145:S3 y CloudFront solo entregan access logs a buckets con SSE-S3 (AES256)
  #checkov:skip=CKV2_AWS_62:Bucket de logs DR del estado Terraform sin event notifications por diseno
  #checkov:skip=CKV_AWS_144:Bucket de logs DR no requiere replicacion de retorno
  count         = var.enable_state_replication ? 1 : 0
  provider      = aws.dr
  bucket        = local.dr_logs_name
  force_destroy = !var.enable_deletion_protection

  tags = {
    Name = "${local.name}-tfstate-dr-logs"
  }
}

resource "aws_s3_bucket_ownership_controls" "tfstate_dr_logs" {
  count    = var.enable_state_replication ? 1 : 0
  provider = aws.dr
  bucket   = aws_s3_bucket.tfstate_dr_logs[0].id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate_dr_logs" {
  count                   = var.enable_state_replication ? 1 : 0
  provider                = aws.dr
  bucket                  = aws_s3_bucket.tfstate_dr_logs[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "tfstate_dr_logs" {
  count    = var.enable_state_replication ? 1 : 0
  provider = aws.dr
  bucket   = aws_s3_bucket.tfstate_dr_logs[0].id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate_dr_logs" {
  count    = var.enable_state_replication ? 1 : 0
  provider = aws.dr
  bucket   = aws_s3_bucket.tfstate_dr_logs[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "tfstate_dr_logs" {
  count      = var.enable_state_replication ? 1 : 0
  provider   = aws.dr
  bucket     = aws_s3_bucket.tfstate_dr_logs[0].id
  depends_on = [aws_s3_bucket_versioning.tfstate_dr_logs]

  rule {
    id     = "expire-tfstate-dr-access-logs"
    status = "Enabled"
    filter {}

    expiration {
      days = 365
    }

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "tfstate_dr_logs_policy" {
  count = var.enable_state_replication ? 1 : 0

  statement {
    sid       = "DenyNonTLS"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.tfstate_dr_logs[0].arn, "${aws_s3_bucket.tfstate_dr_logs[0].arn}/*"]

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
    resources = ["${aws_s3_bucket.tfstate_dr_logs[0].arn}/tfstate-dr/*"]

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
      values   = [aws_s3_bucket.tfstate_dr[0].arn]
    }
  }
}

resource "aws_s3_bucket_policy" "tfstate_dr_logs" {
  count    = var.enable_state_replication ? 1 : 0
  provider = aws.dr
  bucket   = aws_s3_bucket.tfstate_dr_logs[0].id
  policy   = data.aws_iam_policy_document.tfstate_dr_logs_policy[0].json
}

resource "aws_s3_bucket" "tfstate_dr" {
  #checkov:skip=CKV2_AWS_62:Bucket replica DR del estado Terraform sin event notifications por diseno
  count         = var.enable_state_replication ? 1 : 0
  provider      = aws.dr
  bucket        = local.dr_bucket_name
  force_destroy = !var.enable_deletion_protection

  tags = {
    Name = "${local.name}-tfstate-dr"
  }
}

resource "aws_s3_bucket_ownership_controls" "tfstate_dr" {
  count    = var.enable_state_replication ? 1 : 0
  provider = aws.dr
  bucket   = aws_s3_bucket.tfstate_dr[0].id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate_dr" {
  count                   = var.enable_state_replication ? 1 : 0
  provider                = aws.dr
  bucket                  = aws_s3_bucket.tfstate_dr[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "tfstate_dr" {
  count    = var.enable_state_replication ? 1 : 0
  provider = aws.dr
  bucket   = aws_s3_bucket.tfstate_dr[0].id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate_dr" {
  count    = var.enable_state_replication ? 1 : 0
  provider = aws.dr
  bucket   = aws_s3_bucket.tfstate_dr[0].id

  rule {
    bucket_key_enabled = true

    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.tfstate_dr[0].arn
      sse_algorithm     = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_logging" "tfstate_dr" {
  count         = var.enable_state_replication ? 1 : 0
  provider      = aws.dr
  bucket        = aws_s3_bucket.tfstate_dr[0].id
  target_bucket = aws_s3_bucket.tfstate_dr_logs[0].id
  target_prefix = "tfstate-dr/"
}

resource "aws_s3_bucket_lifecycle_configuration" "tfstate_dr" {
  count      = var.enable_state_replication ? 1 : 0
  provider   = aws.dr
  bucket     = aws_s3_bucket.tfstate_dr[0].id
  depends_on = [aws_s3_bucket_versioning.tfstate_dr]

  rule {
    id     = "retain-dr-state-versions"
    status = "Enabled"
    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

data "aws_iam_policy_document" "tfstate_dr_policy" {
  count = var.enable_state_replication ? 1 : 0

  statement {
    sid       = "DenyNonTLS"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.tfstate_dr[0].arn, "${aws_s3_bucket.tfstate_dr[0].arn}/*"]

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
    sid       = "DenyIncorrectEncryptionHeader"
    effect    = "Deny"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.tfstate_dr[0].arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "StringNotEquals"
      variable = "s3:x-amz-server-side-encryption"
      values   = ["aws:kms"]
    }
  }
}

resource "aws_s3_bucket_policy" "tfstate_dr" {
  count    = var.enable_state_replication ? 1 : 0
  provider = aws.dr
  bucket   = aws_s3_bucket.tfstate_dr[0].id
  policy   = data.aws_iam_policy_document.tfstate_dr_policy[0].json
}

# ─── ROL IAM Y REGLA S3 CRR (PRIMARIA -> DR) ─────────────────────────────────

data "aws_iam_policy_document" "tfstate_replication_assume" {
  count = var.enable_state_replication ? 1 : 0

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["s3.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "tfstate_replication" {
  count              = var.enable_state_replication ? 1 : 0
  name               = "${local.name}-tfstate-crr-role"
  assume_role_policy = data.aws_iam_policy_document.tfstate_replication_assume[0].json
}

data "aws_iam_policy_document" "tfstate_replication_policy" {
  count = var.enable_state_replication ? 1 : 0

  statement {
    sid = "ReadPrimaryState"
    actions = [
      "s3:GetReplicationConfiguration",
      "s3:ListBucket",
    ]
    resources = [aws_s3_bucket.tfstate.arn]
  }

  statement {
    sid = "ReadPrimaryStateVersions"
    actions = [
      "s3:GetObjectVersionForReplication",
      "s3:GetObjectVersionAcl",
      "s3:GetObjectVersionTagging",
    ]
    resources = ["${aws_s3_bucket.tfstate.arn}/*"]
  }

  statement {
    sid = "ReplicateToDRBucket"
    actions = [
      "s3:ReplicateObject",
      "s3:ReplicateTags",
    ]
    resources = ["${aws_s3_bucket.tfstate_dr[0].arn}/*"]
  }

  statement {
    sid       = "DecryptPrimaryStateKMS"
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.tfstate.arn]

    condition {
      test     = "StringLike"
      variable = "kms:ViaService"
      values   = ["s3.${var.aws_region}.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "kms:EncryptionContext:aws:s3:arn"
      values   = ["${aws_s3_bucket.tfstate.arn}/*"]
    }
  }

  statement {
    sid       = "EncryptDRStateKMS"
    actions   = ["kms:Encrypt"]
    resources = [aws_kms_key.tfstate_dr[0].arn]

    condition {
      test     = "StringLike"
      variable = "kms:ViaService"
      values   = ["s3.${var.dr_region}.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "kms:EncryptionContext:aws:s3:arn"
      values   = ["${aws_s3_bucket.tfstate_dr[0].arn}/*"]
    }
  }
}

resource "aws_iam_role_policy" "tfstate_replication" {
  count  = var.enable_state_replication ? 1 : 0
  name   = "${local.name}-tfstate-crr-policy"
  role   = aws_iam_role.tfstate_replication[0].id
  policy = data.aws_iam_policy_document.tfstate_replication_policy[0].json
}

resource "aws_s3_bucket_replication_configuration" "tfstate" {
  count  = var.enable_state_replication ? 1 : 0
  bucket = aws_s3_bucket.tfstate.id
  role   = aws_iam_role.tfstate_replication[0].arn

  depends_on = [
    aws_s3_bucket_versioning.tfstate,
    aws_s3_bucket_versioning.tfstate_dr,
  ]

  rule {
    id     = "replicate-tfstate-to-dr"
    status = "Enabled"

    filter {}

    source_selection_criteria {
      sse_kms_encrypted_objects {
        status = "Enabled"
      }
    }

    # No propagar marcadores de borrado a la replica DR para proteger el estado
    # ante un borrado accidental en la region primaria.
    delete_marker_replication {
      status = "Disabled"
    }

    destination {
      bucket        = aws_s3_bucket.tfstate_dr[0].arn
      storage_class = "STANDARD"

      encryption_configuration {
        replica_kms_key_id = aws_kms_key.tfstate_dr[0].arn
      }
    }
  }
}
