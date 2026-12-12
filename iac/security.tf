# ─────────────────────────────────────────────────────────────────────────────
# iac/security.tf  —  BembaFarma V3
# KMS CMK · WAF REGIONAL (API Gateway) · WAF GLOBAL (CloudFront)
# ─────────────────────────────────────────────────────────────────────────────

# ─── KMS CMK ─────────────────────────────────────────────────────────────────

data "aws_iam_policy_document" "kms_key_policy" {
  # La cuenta administra la llave (incluye PutKeyPolicy, exigido por AWS al crearla)
  # y delega su uso a IAM: los roles de Lambda, ECS, Scheduler y del despliegue
  # solo obtienen Encrypt/Decrypt/GenerateDataKey si sus políticas IAM lo conceden.
  statement {
    sid       = "EnableIAMUserPermissions"
    effect    = "Allow"
    actions   = ["kms:*"]
    resources = ["arn:aws:kms:${var.aws_region}:${local.account_id}:key/*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
    condition {
      test     = "StringEquals"
      variable = "kms:CallerAccount"
      values   = [local.account_id]
    }
  }

  # CloudWatch Logs
  statement {
    sid    = "AllowCloudWatchLogs"
    effect = "Allow"
    actions = [
      "kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*",
      "kms:GenerateDataKey*", "kms:Describe*"
    ]
    resources = ["arn:aws:kms:${var.aws_region}:${local.account_id}:key/*"]
    principals {
      type        = "Service"
      identifiers = ["logs.${var.aws_region}.amazonaws.com"]
    }
    condition {
      test     = "ArnLike"
      variable = "kms:EncryptionContext:aws:logs:arn"
      values   = ["arn:aws:logs:${var.aws_region}:${local.account_id}:*"]
    }
  }

  # CloudFront OAC para objetos S3 cifrados con KMS
  statement {
    sid    = "AllowCloudFrontOAC"
    effect = "Allow"
    actions = [
      "kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*"
    ]
    resources = ["arn:aws:kms:${var.aws_region}:${local.account_id}:key/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }

  # S3, SQS, SNS, RDS, ElastiCache, Secrets Manager
  statement {
    sid    = "AllowAWSServices"
    effect = "Allow"
    actions = [
      "kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*",
      "kms:GenerateDataKey*", "kms:DescribeKey"
    ]
    resources = ["arn:aws:kms:${var.aws_region}:${local.account_id}:key/*"]
    principals {
      type = "Service"
      identifiers = [
        "s3.amazonaws.com",
        "sqs.amazonaws.com",
        "sns.amazonaws.com",
        "rds.amazonaws.com",
        "elasticache.amazonaws.com",
        "secretsmanager.amazonaws.com"
      ]
    }
  }

  # Alarmas de CloudWatch que publican en el topic SNS cifrado (observability.tf)
  statement {
    sid       = "AllowCloudWatchAlarmsToSNS"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["arn:aws:kms:${var.aws_region}:${local.account_id}:key/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }

  # CloudTrail cifra sus registros y publica notificaciones en SNS cifrado (aws_cloudtrail.main)
  statement {
    sid       = "AllowCloudTrailEncrypt"
    effect    = "Allow"
    actions   = ["kms:GenerateDataKey*", "kms:Decrypt"]
    resources = ["arn:aws:kms:${var.aws_region}:${local.account_id}:key/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "StringLike"
      variable = "kms:EncryptionContext:aws:cloudtrail:arn"
      values   = ["arn:aws:cloudtrail:*:${local.account_id}:trail/*"]
    }
  }

  # CloudTrail publica notificaciones en el topic SNS cifrado (sin EncryptionContext de S3)
  statement {
    sid       = "AllowCloudTrailToSNS"
    effect    = "Allow"
    actions   = ["kms:GenerateDataKey*", "kms:Decrypt"]
    resources = ["arn:aws:kms:${var.aws_region}:${local.account_id}:key/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }

  statement {
    sid       = "AllowEventBridgeSchedulerKMS"
    effect    = "Allow"
    actions   = ["kms:Encrypt", "kms:Decrypt", "kms:GenerateDataKey*", "kms:DescribeKey"]
    resources = ["arn:aws:kms:${var.aws_region}:${local.account_id}:key/*"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }

  statement {
    sid       = "AllowCloudTrailDescribeKey"
    effect    = "Allow"
    actions   = ["kms:DescribeKey"]
    resources = ["arn:aws:kms:${var.aws_region}:${local.account_id}:key/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
  }
}

resource "aws_kms_key" "main" {
  description             = "${local.name} KMS Customer Managed Key"
  deletion_window_in_days = 30
  enable_key_rotation     = true # Checkov CKV_AWS_7
  policy                  = data.aws_iam_policy_document.kms_key_policy.json
  tags                    = { Name = "${local.name}-kms-key" }
}

resource "aws_kms_alias" "main" {
  name          = "alias/${local.name}-key"
  target_key_id = aws_kms_key.main.key_id
}


# Clave dedicada a Cognito MRR. La clave anterior sigue protegiendo sus datos.
data "aws_iam_policy_document" "cognito_mrk" {
  #checkov:skip=CKV_AWS_109:KMS key policy multi-region requiere acciones administrativas sobre resource "*" por diseno de AWS KMS
  #checkov:skip=CKV_AWS_111:KMS key policy requiere resource "*" para referirse a la propia llave KMS
  #checkov:skip=CKV_AWS_356:AWS KMS key policy exige "*" en Resource (aplica unicamente a esta llave)
  statement {
    sid    = "AccountAdministration"
    effect = "Allow"
    actions = [
      "kms:CreateAlias", "kms:DeleteAlias", "kms:UpdateAlias",
      "kms:DescribeKey", "kms:EnableKey", "kms:DisableKey",
      "kms:EnableKeyRotation", "kms:DisableKeyRotation", "kms:GetKeyRotationStatus",
      "kms:GetKeyPolicy", "kms:PutKeyPolicy", "kms:ListKeyPolicies",
      "kms:UpdateKeyDescription", "kms:TagResource", "kms:UntagResource",
      "kms:ListResourceTags", "kms:ScheduleKeyDeletion", "kms:CancelKeyDeletion",
      "kms:ReplicateKey", "kms:UpdatePrimaryRegion",
      "kms:CreateGrant", "kms:ListGrants", "kms:RevokeGrant"
    ]
    # En una key policy, * representa únicamente la clave asociada a la política.
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
  }
  statement {
    sid       = "CognitoUserPoolCryptography"
    effect    = "Allow"
    actions   = ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKeyWithoutPlaintext"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cognito-idp.amazonaws.com", "identitystore.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:cognito-idp:${var.aws_region}:${local.account_id}:userpool/*", "arn:aws:cognito-idp:us-west-2:${local.account_id}:userpool/*"]
    }
    condition {
      test     = "ArnLike"
      variable = "kms:EncryptionContext:aws:cognito-idp:userpool-arn"
      values   = ["arn:aws:cognito-idp:${var.aws_region}:${local.account_id}:userpool/*", "arn:aws:cognito-idp:us-west-2:${local.account_id}:userpool/*"]
    }
  }
  statement {
    sid       = "CognitoDescribeKey"
    effect    = "Allow"
    actions   = ["kms:DescribeKey"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cognito-idp.amazonaws.com", "identitystore.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:cognito-idp:${var.aws_region}:${local.account_id}:userpool/*", "arn:aws:cognito-idp:us-west-2:${local.account_id}:userpool/*"]
    }
  }
  # Operaciones efectuadas a traves del servicio Cognito por identidades de la cuenta.
  statement {
    sid       = "CognitoViaServiceDescribe"
    effect    = "Allow"
    actions   = ["kms:DescribeKey"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["cognito-idp.${var.aws_region}.amazonaws.com", "cognito-idp.us-west-2.amazonaws.com"]
    }
  }
  statement {
    sid       = "CognitoViaServiceCrypto"
    effect    = "Allow"
    actions   = ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKeyWithoutPlaintext"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["cognito-idp.${var.aws_region}.amazonaws.com", "cognito-idp.us-west-2.amazonaws.com"]
    }
    condition {
      test     = "StringLike"
      variable = "kms:EncryptionContext:aws:cognito-idp:userpool-arn"
      values   = ["arn:aws:cognito-idp:${var.aws_region}:${local.account_id}:userpool/*", "arn:aws:cognito-idp:us-west-2:${local.account_id}:userpool/*"]
    }
  }

}
resource "aws_kms_key" "cognito" {
  lifecycle {
    precondition {
      condition     = var.aws_region != "us-west-2"
      error_message = "La region primaria debe ser distinta a la region DR (us-west-2)."
    }
  }
  description             = "${local.name} Cognito multi-region primary"
  multi_region            = true
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.cognito_mrk.json
  tags                    = { Name = "${local.name}-cognito-mrk" }
}
resource "aws_kms_replica_key" "cognito" {
  provider                = aws.dr
  description             = "${local.name} Cognito multi-region replica"
  primary_key_arn         = aws_kms_key.cognito.arn
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.cognito_mrk.json
  tags                    = { Name = "${local.name}-cognito-mrk-dr" }
}
resource "aws_kms_alias" "cognito" {
  name          = "alias/${local.name}-cognito-mrk"
  target_key_id = aws_kms_key.cognito.key_id
}
resource "aws_kms_alias" "cognito_dr" {
  provider      = aws.dr
  name          = "alias/${local.name}-cognito-mrk"
  target_key_id = aws_kms_replica_key.cognito.key_id
}

# ─── WAF REGIONAL (API Gateway) ──────────────────────────────────────────────

resource "aws_cloudwatch_log_group" "waf_regional" {
  name              = "aws-waf-logs-${local.name}-regional"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
  tags              = { Name = "aws-waf-logs-${local.name}-regional" }
}

resource "aws_wafv2_web_acl" "regional" {
  name        = "${local.name}-waf-regional"
  description = "WAF REGIONAL - protege API Gateway"
  scope       = "REGIONAL"

  default_action {
    allow {}
  }

  rule {
    name     = "AWSManagedRulesCommonRuleSet"
    priority = 1
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-waf-reg-common"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "AWSManagedRulesKnownBadInputsRuleSet"
    priority = 2
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-waf-reg-badinputs"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "AWSManagedRulesSQLiRuleSet"
    priority = 3
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesSQLiRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-waf-reg-sqli"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "RateGestion"
    priority = 4
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit              = var.waf_rate_limit
        aggregate_key_type = "IP"
        scope_down_statement {
          regex_match_statement {
            regex_string = "(^|/)gestion(/|$)"
            field_to_match {
              uri_path {}
            }
            text_transformation {
              priority = 0
              type     = "NONE"
            }
          }
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-waf-reg-rate"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "RatePublic"
    priority = 5
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit              = var.waf_public_rate_limit
        aggregate_key_type = "IP"
        scope_down_statement {
          not_statement {
            statement {
              regex_match_statement {
                regex_string = "(^|/)webhooks(/|$)"
                field_to_match {
                  uri_path {}
                }
                text_transformation {
                  priority = 0
                  type     = "NONE"
                }
              }
            }
          }
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-waf-reg-rate-public"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.name}-waf-regional"
    sampled_requests_enabled   = true
  }
}

resource "aws_wafv2_web_acl_logging_configuration" "regional" {
  log_destination_configs = [aws_cloudwatch_log_group.waf_regional.arn]
  resource_arn            = aws_wafv2_web_acl.regional.arn
}

# ─── WAF GLOBAL (CloudFront) — scope CLOUDFRONT, siempre en us-east-1 ───────
# AWS exige que los recursos WAFv2 con scope CLOUDFRONT y su log group vivan
# en us-east-1, independientemente de la region primaria (var.aws_region).

data "aws_iam_policy_document" "waf_global_kms" {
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
    sid    = "AllowCloudWatchLogsUsEast1"
    effect = "Allow"
    actions = [
      "kms:Encrypt*",
      "kms:Decrypt*",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:Describe*"
    ]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["logs.us-east-1.amazonaws.com"]
    }
    condition {
      test     = "ArnLike"
      variable = "kms:EncryptionContext:aws:logs:arn"
      values   = ["arn:aws:logs:us-east-1:${local.account_id}:*"]
    }
  }
}

resource "aws_kms_key" "waf_global" {
  provider                = aws.us_east_1
  description             = "${local.name} KMS key para logs de WAF Global en us-east-1"
  deletion_window_in_days = 30
  enable_key_rotation     = true
  policy                  = data.aws_iam_policy_document.waf_global_kms.json
  tags                    = { Name = "${local.name}-kms-waf-global" }
}

resource "aws_kms_alias" "waf_global" {
  provider      = aws.us_east_1
  name          = "alias/${local.name}-waf-global"
  target_key_id = aws_kms_key.waf_global.key_id
}

resource "aws_cloudwatch_log_group" "waf_global" {
  provider          = aws.us_east_1
  name              = "aws-waf-logs-${local.name}-global"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.waf_global.arn
  tags              = { Name = "aws-waf-logs-${local.name}-global" }
}

resource "aws_wafv2_web_acl" "global" {
  provider    = aws.us_east_1
  name        = "${local.name}-waf-global"
  description = "WAF GLOBAL - protege CloudFront en rutas internas"
  scope       = "CLOUDFRONT"

  default_action {
    allow {}
  }

  rule {
    name     = "AWSManagedRulesCommonRuleSet"
    priority = 1
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-waf-cf-common"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "AWSManagedRulesKnownBadInputsRuleSet"
    priority = 2
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-waf-cf-badinputs"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "RateInternal"
    priority = 3
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit              = var.waf_rate_limit
        aggregate_key_type = "IP"
        scope_down_statement {
          regex_match_statement {
            regex_string = "^/(interno|docs/gestion)(/|$)"
            field_to_match {
              uri_path {}
            }
            text_transformation {
              priority = 0
              type     = "NONE"
            }
          }
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-waf-cf-rate"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "RatePublic"
    priority = 4
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit              = var.waf_public_rate_limit
        aggregate_key_type = "IP"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-waf-cf-rate-public"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.name}-waf-global"
    sampled_requests_enabled   = true
  }
}

resource "aws_wafv2_web_acl_logging_configuration" "global" {
  provider                = aws.us_east_1
  log_destination_configs = [aws_cloudwatch_log_group.waf_global.arn]
  resource_arn            = aws_wafv2_web_acl.global.arn
}

# ─── CLOUDTRAIL ──────────────────────────────────────────────────────────────
# Auditoría de actividad AWS (D14)

resource "aws_cloudwatch_log_group" "cloudtrail" {
  name              = "/aws/cloudtrail/${local.name}"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
  tags              = { Name = "${local.name}-cloudtrail" }
}

data "aws_iam_policy_document" "cloudtrail_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "cloudtrail" {
  name               = "${local.name}-cloudtrail-role"
  assume_role_policy = data.aws_iam_policy_document.cloudtrail_assume.json
}

data "aws_iam_policy_document" "cloudtrail_policy" {
  statement {
    sid    = "WriteCloudTrail"
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents"
    ]
    resources = ["${aws_cloudwatch_log_group.cloudtrail.arn}:*"]
  }
}

resource "aws_iam_role_policy" "cloudtrail" {
  name   = "${local.name}-cloudtrail-policy"
  role   = aws_iam_role.cloudtrail.id
  policy = data.aws_iam_policy_document.cloudtrail_policy.json
}

data "aws_iam_policy_document" "cloudtrail_s3" {
  statement {
    sid       = "AWSCloudTrailAclCheck"
    effect    = "Allow"
    actions   = ["s3:GetBucketAcl"]
    resources = [aws_s3_bucket.logs.arn]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = ["arn:aws:cloudtrail:${var.aws_region}:${local.account_id}:trail/${local.name}-trail"]
    }
  }

  statement {
    sid       = "AWSCloudTrailWrite"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.logs.arn}/cloudtrail/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = ["arn:aws:cloudtrail:${var.aws_region}:${local.account_id}:trail/${local.name}-trail"]
    }
  }

  statement {
    sid     = "AllowS3ServerAccessLogs"
    effect  = "Allow"
    actions = ["s3:PutObject"]
    resources = [
      "${aws_s3_bucket.logs.arn}/alb-logs-access/*",
      "${aws_s3_bucket.logs.arn}/web-ecommerce/*",
      "${aws_s3_bucket.logs.arn}/web-interno/*",
      "${aws_s3_bucket.logs.arn}/docs/*"
    ]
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
      values = [
        aws_s3_bucket.alb_logs.arn,
        aws_s3_bucket.web_ecommerce.arn,
        aws_s3_bucket.web_interno.arn,
        aws_s3_bucket.docs.arn
      ]
    }
  }
}

resource "aws_s3_bucket_policy" "logs_cloudtrail" {
  bucket = aws_s3_bucket.logs.id
  policy = data.aws_iam_policy_document.cloudtrail_s3.json
}

resource "aws_cloudtrail" "main" {
  name                          = "${local.name}-trail"
  s3_bucket_name                = aws_s3_bucket.logs.id
  s3_key_prefix                 = "cloudtrail"
  sns_topic_name                = aws_sns_topic.alerts.name # Checkov CKV_AWS_252
  include_global_service_events = true                      # Checkov CKV_AWS_67
  is_multi_region_trail         = true                      # Checkov CKV_AWS_67
  enable_log_file_validation    = true                      # Checkov CKV_AWS_36
  kms_key_id                    = aws_kms_key.main.arn      # Checkov CKV_AWS_35

  cloud_watch_logs_group_arn = "${aws_cloudwatch_log_group.cloudtrail.arn}:*"
  cloud_watch_logs_role_arn  = aws_iam_role.cloudtrail.arn

  tags       = { Name = "${local.name}-trail" }
  depends_on = [aws_s3_bucket_policy.logs_cloudtrail, aws_sns_topic_policy.alerts]
}

# ACL independientes para cada pool y asociaciones en la region primaria.
resource "aws_wafv2_web_acl" "cognito" {
  #checkov:skip=CKV2_AWS_31:Falso positivo Checkov sobre for_each; aws_wafv2_web_acl_logging_configuration.cognito registra ambos pools con redaccion de headers
  for_each = { clientes = aws_cognito_user_pool.clientes.arn, trabajadores = aws_cognito_user_pool.trabajadores.arn }
  name     = "${local.name}-waf-cognito-${each.key}"
  scope    = "REGIONAL"
  default_action {
    allow {}
  }
  rule {
    name     = "AWSManagedRulesCommonRuleSet"
    priority = 1
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-cognito-${each.key}-common"
      sampled_requests_enabled   = true
    }
  }
  rule {
    name     = "AWSManagedRulesKnownBadInputsRuleSet"
    priority = 2
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
        vendor_name = "AWS"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-cognito-${each.key}-badinputs"
      sampled_requests_enabled   = true
    }
  }
  rule {
    name     = "RateByIP"
    priority = 3
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit              = var.waf_cognito_rate_limit
        aggregate_key_type = "IP"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-cognito-${each.key}-rate"
      sampled_requests_enabled   = true
    }
  }
  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.name}-cognito-${each.key}"
    sampled_requests_enabled   = true
  }
}
resource "aws_wafv2_web_acl_association" "cognito" {
  for_each     = aws_wafv2_web_acl.cognito
  resource_arn = each.key == "clientes" ? aws_cognito_user_pool.clientes.arn : aws_cognito_user_pool.trabajadores.arn
  web_acl_arn  = each.value.arn
}

resource "aws_cloudwatch_log_group" "waf_cognito" {
  for_each          = aws_wafv2_web_acl.cognito
  name              = "aws-waf-logs-${local.name}-cognito-${each.key}"
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.main.arn

  tags = { Name = "aws-waf-logs-${local.name}-cognito-${each.key}" }
}

resource "aws_wafv2_web_acl_logging_configuration" "cognito" {
  for_each                = aws_wafv2_web_acl.cognito
  resource_arn            = each.value.arn
  log_destination_configs = [aws_cloudwatch_log_group.waf_cognito[each.key].arn]

  redacted_fields {
    single_header {
      name = "authorization"
    }
  }

  redacted_fields {
    single_header {
      name = "cookie"
    }
  }
}

variable "waf_rate_limit" {
  description = "Solicitudes por IP en ventana de cinco minutos para rutas internas."
  type        = number
  default     = 2000
  validation {
    condition     = var.waf_rate_limit >= 100 && floor(var.waf_rate_limit) == var.waf_rate_limit
    error_message = "El limite WAF debe ser un entero de al menos 100."
  }
}
variable "waf_public_rate_limit" {
  description = "Solicitudes por IP en ventana de cinco minutos para todo el trafico publico; el webhook de pagos queda excluido."
  type        = number
  default     = 5000
  validation {
    condition     = var.waf_public_rate_limit >= 100 && floor(var.waf_public_rate_limit) == var.waf_public_rate_limit
    error_message = "El limite WAF publico debe ser un entero de al menos 100."
  }
}
variable "waf_cognito_rate_limit" {
  description = "Solicitudes por IP en ventana de cinco minutos para cada pool Cognito."
  type        = number
  default     = 1000
  validation {
    condition     = var.waf_cognito_rate_limit >= 100 && floor(var.waf_cognito_rate_limit) == var.waf_cognito_rate_limit
    error_message = "El limite WAF de Cognito debe ser un entero de al menos 100."
  }
}
