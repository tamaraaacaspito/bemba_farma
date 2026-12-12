# ─────────────────────────────────────────────────────────────────────────────
# iac/backup.tf  —  BembaFarma V6.2
# AWS Backup de RDS, DynamoDB y S3 docs: vault primario (us-east-1) y copia al
# vault secundario (us-west-2) solo cuando var.enable_dr_replicas = true.
# Los objetos en DEEP_ARCHIVE no los respalda AWS Backup.
# ─────────────────────────────────────────────────────────────────────────────

locals {
  backup_schedule          = "cron(0 5 * * ? *)" # Diario 00:00 Lima; la copia horaria [P] excede la cuota de 100 instantaneas RDS
  backup_primary_retention = 30                  # días
  backup_dr_retention      = 90                  # días
}

# ─── LLAVES KMS DE LOS VAULTS ────────────────────────────────────────────────
# Los vaults usan llave propia, separada de aws_kms_key.main, para aislar los
# respaldos de los datos operativos.

data "aws_iam_policy_document" "backup_kms" {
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
}

resource "aws_kms_key" "backup" {
  description             = "${local.name} AWS Backup vault primario"
  deletion_window_in_days = 7
  enable_key_rotation     = true
  policy                  = data.aws_iam_policy_document.backup_kms.json
  tags                    = { Name = "${local.name}-kms-backup" }
}

resource "aws_kms_key" "backup_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  description             = "${local.name} AWS Backup vault secundario"
  deletion_window_in_days = 7
  enable_key_rotation     = true
  policy                  = data.aws_iam_policy_document.backup_kms.json
  tags                    = { Name = "${local.name}-kms-backup-dr" }
}

# ─── VAULTS ──────────────────────────────────────────────────────────────────
# force_destroy borra los puntos de recuperación para que destroy no falle.

resource "aws_backup_vault" "primary" {
  name          = "${local.name}-backup-vault"
  kms_key_arn   = aws_kms_key.backup.arn
  force_destroy = !var.enable_deletion_protection
  tags          = { Name = "${local.name}-backup-vault" }
}

resource "aws_backup_vault" "dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  name          = "${local.name}-backup-vault-dr"
  kms_key_arn   = aws_kms_key.backup_dr[0].arn
  force_destroy = !var.enable_deletion_protection
  tags          = { Name = "${local.name}-backup-vault-dr" }
}

# ─── ROL DE AWS BACKUP ───────────────────────────────────────────────────────

data "aws_iam_policy_document" "backup_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["backup.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "backup" {
  name               = "${local.name}-backup-role"
  assume_role_policy = data.aws_iam_policy_document.backup_assume.json
  tags               = { Name = "${local.name}-backup-role" }
}

resource "aws_iam_role_policy_attachment" "backup" {
  for_each = toset([
    "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup",
    "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForRestores",
    "arn:aws:iam::aws:policy/AWSBackupServiceRolePolicyForS3Backup",
    "arn:aws:iam::aws:policy/AWSBackupServiceRolePolicyForS3Restore",
  ])

  role       = aws_iam_role.backup.name
  policy_arn = each.value
}

# Acceso del rol a los datos cifrados con la llave principal (S3, DynamoDB, RDS).
resource "aws_kms_grant" "backup_main_key" {
  name              = "${local.name}-backup-main-key"
  key_id            = aws_kms_key.main.arn
  grantee_principal = aws_iam_role.backup.arn
  operations        = ["Decrypt", "Encrypt", "GenerateDataKey", "ReEncryptFrom", "ReEncryptTo", "DescribeKey"]
}

# ─── PLAN Y SELECCIÓN ────────────────────────────────────────────────────────

resource "aws_backup_plan" "main" {
  name = "${local.name}-backup-plan"

  rule {
    rule_name         = "respaldo-diario"
    target_vault_name = aws_backup_vault.primary.name
    schedule          = local.backup_schedule

    lifecycle {
      delete_after = local.backup_primary_retention
    }

    dynamic "copy_action" {
      for_each = aws_backup_vault.dr
      content {
        destination_vault_arn = copy_action.value.arn
        lifecycle {
          delete_after = local.backup_dr_retention
        }
      }
    }
  }

  tags = { Name = "${local.name}-backup-plan" }
}

resource "aws_backup_selection" "main" {
  name         = "${local.name}-backup-datos"
  plan_id      = aws_backup_plan.main.id
  iam_role_arn = aws_iam_role.backup.arn

  resources = [
    aws_db_instance.main.arn,
    aws_dynamodb_table.l20_idempotencia.arn,
    aws_s3_bucket.docs.arn,
  ]

  # S3 exige versionado activo antes de respaldar.
  depends_on = [
    aws_iam_role_policy_attachment.backup,
    aws_kms_grant.backup_main_key,
    aws_s3_bucket_versioning.docs,
  ]
}
