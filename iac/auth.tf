# ─────────────────────────────────────────────────────────────────────────────
# iac/auth.tf  —  BembaFarma V6.2 (FinOps)
# 2 Cognito User Pools:
#   - clientes: tier LITE, auto-registro, MFA opcional (TOTP), tokens 1h/30d
#   - trabajadores: tier ESSENTIALS, alta solo admin, MFA obligatorio, tokens 60m/1d
# (WAF Cognito ya asociado en iac/security.tf)
# ─────────────────────────────────────────────────────────────────────────────

# ─── POOL 1: CLIENTES B2C / B2B (FinOps: LITE) ──────────────────────────────

resource "aws_cognito_user_pool" "clientes" {
  #checkov:skip=CKV_AWS_136:FinOps LITE/ESSENTIALS + control compensatorio con WAF Cognito
  name           = "${local.name}-pool-clientes"
  user_pool_tier = "LITE"

  # Atributos
  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]

  # Contraseña
  password_policy {
    minimum_length                   = 12
    require_lowercase                = true
    require_uppercase                = true
    require_numbers                  = true
    require_symbols                  = true
    temporary_password_validity_days = 7
  }

  # MFA opcional para clientes (TOTP gratis, compatible con LITE)
  mfa_configuration = "OPTIONAL"
  software_token_mfa_configuration {
    enabled = true
  }

  # Verificación por email (en PR 5 se migra a SES al crear la identidad)
  verification_message_template {
    default_email_option = "CONFIRM_WITH_CODE"
  }

  email_configuration {
    email_sending_account = "COGNITO_DEFAULT"
  }

  # Account recovery solo por email
  account_recovery_setting {
    recovery_mechanism {
      name     = "verified_email"
      priority = 1
    }
  }

  # Eliminación protegida
  deletion_protection = var.enable_deletion_protection ? "ACTIVE" : "INACTIVE" # Checkov CKV_AWS_172

  tags = { Name = "${local.name}-pool-clientes" }
}

resource "aws_cognito_user_pool_client" "clientes_web" {
  name         = "${local.name}-cliente-web-client"
  user_pool_id = aws_cognito_user_pool.clientes.id

  generate_secret                      = false
  prevent_user_existence_errors        = "ENABLED"
  enable_token_revocation              = true
  allowed_oauth_flows_user_pool_client = true

  allowed_oauth_flows  = ["code"]
  allowed_oauth_scopes = ["openid", "email", "profile", "aws.cognito.signin.user.admin"]

  callback_urls = ["https://${aws_cloudfront_distribution.main.domain_name}/callback"]
  logout_urls   = ["https://${aws_cloudfront_distribution.main.domain_name}/logout"]

  supported_identity_providers = ["COGNITO"]

  # Tiempos de expiración
  access_token_validity  = 1  # hora
  id_token_validity      = 1  # hora
  refresh_token_validity = 30 # días

  token_validity_units {
    access_token  = "hours"
    id_token      = "hours"
    refresh_token = "days"
  }

  explicit_auth_flows = [
    "ALLOW_REFRESH_TOKEN_AUTH",
    "ALLOW_USER_SRP_AUTH"
  ]
}

# ─── POOL 2: TRABAJADORES INTERNOS (ESSENTIALS + MFA OBLIGATORIO) ────────────

resource "aws_cognito_user_pool" "trabajadores" {
  #checkov:skip=CKV_AWS_136:FinOps LITE/ESSENTIALS + control compensatorio con WAF Cognito
  name           = "${local.name}-pool-trabajadores"
  user_pool_tier = "ESSENTIALS"

  # Alta administrativa — auto-registro deshabilitado
  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]

  admin_create_user_config {
    allow_admin_create_user_only = true
  }

  password_policy {
    minimum_length                   = 14
    require_lowercase                = true
    require_uppercase                = true
    require_numbers                  = true
    require_symbols                  = true
    temporary_password_validity_days = 3
  }

  # MFA permanece obligatorio en ambos modos. La migracion de un pool existente
  # requiere preparar SES/recuperacion antes de cambiar el factor y probar TOTP.
  mfa_configuration = "ON"
  software_token_mfa_configuration {
    enabled = var.worker_mfa_mode == "totp"
  }

  dynamic "email_mfa_configuration" {
    for_each = var.worker_mfa_mode == "email" ? [1] : []
    content {
      subject = "Codigo de verificacion"
      message = "Su codigo de verificacion es {####}"
    }
  }

  verification_message_template {
    default_email_option = "CONFIRM_WITH_CODE"
  }

  email_configuration {
    email_sending_account = var.worker_mfa_mode == "email" ? "DEVELOPER" : "COGNITO_DEFAULT"
    source_arn            = var.worker_mfa_mode == "email" ? try(aws_ses_email_identity.sender[0].arn, null) : null
  }

  # Grupos de roles: VENDEDOR, ALMACENERO, SUPERVISOR, REPARTIDOR, ADMIN
  schema {
    attribute_data_type = "String"
    name                = "sucursal_id"
    mutable             = true
    string_attribute_constraints {
      min_length = 1
      max_length = 20
    }
  }

  schema {
    attribute_data_type = "String"
    name                = "rol"
    mutable             = true
    string_attribute_constraints {
      min_length = 1
      max_length = 20
    }
  }

  account_recovery_setting {
    recovery_mechanism {
      name     = var.worker_mfa_mode == "email" ? var.worker_account_recovery : "verified_email"
      priority = 1
    }
  }

  lifecycle {
    precondition {
      condition     = var.worker_mfa_mode != "email" || trimspace(var.ses_sender_email) != ""
      error_message = "MFA por correo requiere configurar y verificar ses_sender_email en SES."
    }
    precondition {
      condition     = var.worker_mfa_mode != "email" || contains(["admin_only", "verified_phone_number"], var.worker_account_recovery)
      error_message = "MFA por correo requiere elegir recuperacion admin_only o verified_phone_number."
    }
  }

  deletion_protection = var.enable_deletion_protection ? "ACTIVE" : "INACTIVE" # Checkov CKV_AWS_172

  tags = { Name = "${local.name}-pool-trabajadores" }
}

resource "aws_cognito_user_pool_client" "trabajadores_web" {
  name         = "${local.name}-trabajador-web-client"
  user_pool_id = aws_cognito_user_pool.trabajadores.id

  generate_secret                      = false
  prevent_user_existence_errors        = "ENABLED"
  enable_token_revocation              = true
  allowed_oauth_flows_user_pool_client = true

  allowed_oauth_flows  = ["code"]
  allowed_oauth_scopes = ["openid", "email", "profile", "aws.cognito.signin.user.admin"]

  callback_urls = ["https://${aws_cloudfront_distribution.main.domain_name}/interno/callback"]
  logout_urls   = ["https://${aws_cloudfront_distribution.main.domain_name}/interno/logout"]

  supported_identity_providers = ["COGNITO"]

  # Tiempos cortos para trabajadores internos (30-60 min acorta ventana tras baja F39)
  access_token_validity  = 60 # minutos
  id_token_validity      = 60 # minutos
  refresh_token_validity = 1  # día

  token_validity_units {
    access_token  = "minutes"
    id_token      = "minutes"
    refresh_token = "days"
  }

  explicit_auth_flows = [
    "ALLOW_REFRESH_TOKEN_AUTH",
    "ALLOW_USER_SRP_AUTH"
  ]

  # Rol, sucursal y correo solo los cambia un administrador (F38).
  write_attributes = ["name"]
}

# ─── GRUPOS DE ROL en pool trabajadores ──────────────────────────────────────

resource "aws_cognito_user_group" "vendedor" {
  name         = "VENDEDOR"
  user_pool_id = aws_cognito_user_pool.trabajadores.id
  description  = "Vendedores POS — acceso a /gestion/ventas y /gestion/kardex"
  precedence   = 10
}

resource "aws_cognito_user_group" "almacenero" {
  name         = "ALMACENERO"
  user_pool_id = aws_cognito_user_pool.trabajadores.id
  description  = "Almaceneros — acceso a /gestion/compras y /gestion/kardex"
  precedence   = 20
}

resource "aws_cognito_user_group" "supervisor" {
  name         = "SUPERVISOR"
  user_pool_id = aws_cognito_user_pool.trabajadores.id
  description  = "Supervisores — acceso a /gestion/reportes y kardex"
  precedence   = 30
}

resource "aws_cognito_user_group" "repartidor" {
  name         = "REPARTIDOR"
  user_pool_id = aws_cognito_user_pool.trabajadores.id
  description  = "Repartidores — acceso a /gestion/delivery"
  precedence   = 40
}

resource "aws_cognito_user_group" "admin" {
  name         = "ADMIN"
  user_pool_id = aws_cognito_user_pool.trabajadores.id
  description  = "Administradores departamentales"
  precedence   = 50
}
