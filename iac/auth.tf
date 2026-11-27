# ─────────────────────────────────────────────────────────────────────────────
# iac/auth.tf  —  BembaFarma V3
# 2 Cognito User Pools: clientes B2C/B2B (MFA opcional) + trabajadores (MFA obligatorio)
# ─────────────────────────────────────────────────────────────────────────────

# ─── POOL 1: CLIENTES B2C / B2B ──────────────────────────────────────────────

resource "aws_cognito_user_pool" "clientes" {
  name = "${local.name}-pool-clientes"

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

  # MFA opcional para clientes (D07)
  mfa_configuration = "OPTIONAL"
  software_token_mfa_configuration {
    enabled = true
  }

  # Verificación por email
  verification_message_template {
    default_email_option = "CONFIRM_WITH_CODE"
  }

  # Expiración de tokens
  user_pool_add_ons {
    advanced_security_mode = "ENFORCED"  # Checkov CKV_AWS_136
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
  allowed_oauth_scopes = ["openid", "email", "profile"]

  callback_urls = ["https://${aws_cloudfront_distribution.main.domain_name}/callback"]
  logout_urls   = ["https://${aws_cloudfront_distribution.main.domain_name}/logout"]

  supported_identity_providers = ["COGNITO"]

  # Tiempos de expiración
  access_token_validity  = 1    # hora
  id_token_validity      = 1    # hora
  refresh_token_validity = 30   # días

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

# ─── POOL 2: TRABAJADORES INTERNOS (MFA OBLIGATORIO) ─────────────────────────

resource "aws_cognito_user_pool" "trabajadores" {
  name = "${local.name}-pool-trabajadores"

  # Alta administrativa — no auto-registro
  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]

  password_policy {
    minimum_length                   = 14
    require_lowercase                = true
    require_uppercase                = true
    require_numbers                  = true
    require_symbols                  = true
    temporary_password_validity_days = 3
  }

  # MFA OBLIGATORIO para trabajadores (D07)
  mfa_configuration = "ON"
  software_token_mfa_configuration {
    enabled = true
  }

  verification_message_template {
    default_email_option = "CONFIRM_WITH_CODE"
  }

  user_pool_add_ons {
    advanced_security_mode = "ENFORCED"  # Checkov CKV_AWS_136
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
      name     = "verified_email"
      priority = 1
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
  allowed_oauth_scopes = ["openid", "email", "profile"]

  callback_urls = ["https://${aws_cloudfront_distribution.main.domain_name}/interno/callback"]
  logout_urls   = ["https://${aws_cloudfront_distribution.main.domain_name}/interno/logout"]

  supported_identity_providers = ["COGNITO"]

  # Tiempos más cortos para trabajadores internos
  access_token_validity  = 8    # jornada laboral
  id_token_validity      = 8
  refresh_token_validity = 1    # día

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
