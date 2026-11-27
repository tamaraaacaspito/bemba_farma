# ─────────────────────────────────────────────────────────────────────────────
# iac/api.tf  —  BembaFarma V3
# API Gateway REST API regional (D03) · 2 Cognito Authorizers (clientes y
# trabajadores) · 18 rutas (/publico, /clientes, /gestion, /webhooks)
# WAF REGIONAL · Access Logging · X-Ray · Request Validator · Throttling
# ─────────────────────────────────────────────────────────────────────────────

# ─── LOG GROUP API GATEWAY ───────────────────────────────────────────────────

resource "aws_cloudwatch_log_group" "api_logs" {
  name              = "/aws/apigateway/${local.name}-rest-api"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

# ─── ROL DE CUENTA PARA LOGS DE API GATEWAY ──────────────────────────────────

data "aws_iam_policy_document" "apigw_logs_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["apigateway.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "apigw_cloudwatch" {
  name               = "${local.name}-apigw-cw-role"
  assume_role_policy = data.aws_iam_policy_document.apigw_logs_assume.json
}

resource "aws_iam_role_policy_attachment" "apigw_cloudwatch" {
  role       = aws_iam_role.apigw_cloudwatch.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonAPIGatewayPushToCloudWatchLogs"
}

resource "aws_api_gateway_account" "main" {
  cloudwatch_role_arn = aws_iam_role.apigw_cloudwatch.arn
  depends_on          = [aws_iam_role_policy_attachment.apigw_cloudwatch]
}

# ─── REST API REGIONAL (D03) ─────────────────────────────────────────────────

resource "aws_api_gateway_rest_api" "main" {
  name                         = "${local.name}-rest-api"
  description                  = "BembaFarma V3 REST API regional"
  disable_execute_api_endpoint = var.domain_name != ""

  endpoint_configuration {
    types = ["REGIONAL"]
  }

  tags = { Name = "${local.name}-rest-api" }
}

resource "aws_api_gateway_request_validator" "main" {
  name                        = "${local.name}-request-validator"
  rest_api_id                 = aws_api_gateway_rest_api.main.id
  validate_request_body       = true
  validate_request_parameters = true
}

# ─── AUTHORIZERS COGNITO (clientes + trabajadores) ───────────────────────────

resource "aws_api_gateway_authorizer" "clientes" {
  name            = "cognito-clientes"
  rest_api_id     = aws_api_gateway_rest_api.main.id
  type            = "COGNITO_USER_POOLS"
  identity_source = "method.request.header.Authorization"
  provider_arns   = [aws_cognito_user_pool.clientes.arn]
}

resource "aws_api_gateway_authorizer" "trabajadores" {
  name            = "cognito-trabajadores"
  rest_api_id     = aws_api_gateway_rest_api.main.id
  type            = "COGNITO_USER_POOLS"
  identity_source = "method.request.header.Authorization"
  provider_arns   = [aws_cognito_user_pool.trabajadores.arn]
}

# ─── ÁRBOL DE RECURSOS REST ──────────────────────────────────────────────────

# Nivel 1: /publico, /clientes, /webhooks, /gestion
resource "aws_api_gateway_resource" "lvl1" {
  for_each    = toset(["publico", "clientes", "webhooks", "gestion"])
  rest_api_id = aws_api_gateway_rest_api.main.id
  parent_id   = aws_api_gateway_rest_api.main.root_resource_id
  path_part   = each.value
}

# Nivel 2
locals {
  lvl2_resources = {
    "publico/catalogo"        = { parent = "publico", part = "catalogo" }
    "clientes/carrito"        = { parent = "clientes", part = "carrito" }
    "clientes/reservas"       = { parent = "clientes", part = "reservas" }
    "clientes/pedidos"        = { parent = "clientes", part = "pedidos" }
    "clientes/cotizaciones"   = { parent = "clientes", part = "cotizaciones" }
    "clientes/pagos"          = { parent = "clientes", part = "pagos" }
    "clientes/delivery"       = { parent = "clientes", part = "delivery" }
    "webhooks/pagos"          = { parent = "webhooks", part = "pagos" }
    "gestion/ventas"          = { parent = "gestion", part = "ventas" }
    "gestion/kardex"          = { parent = "gestion", part = "kardex" }
    "gestion/compras"         = { parent = "gestion", part = "compras" }
    "gestion/delivery"        = { parent = "gestion", part = "delivery" }
    "gestion/guias-remision"  = { parent = "gestion", part = "guias-remision" }
    "gestion/reportes"        = { parent = "gestion", part = "reportes" }
  }
}

resource "aws_api_gateway_resource" "lvl2" {
  for_each    = local.lvl2_resources
  rest_api_id = aws_api_gateway_rest_api.main.id
  parent_id   = aws_api_gateway_resource.lvl1[each.value.parent].id
  path_part   = each.value.part
}

# Nivel 3
locals {
  lvl3_resources = {
    "publico/catalogo/{id}"      = { parent = "publico/catalogo", part = "{id}" }
    "clientes/carrito/{itemId}"  = { parent = "clientes/carrito", part = "{itemId}" }
    "clientes/delivery/{id}"     = { parent = "clientes/delivery", part = "{id}" }
    "gestion/compras/{id}"       = { parent = "gestion/compras", part = "{id}" }
    "gestion/delivery/{id}"      = { parent = "gestion/delivery", part = "{id}" }
  }
}

resource "aws_api_gateway_resource" "lvl3" {
  for_each    = local.lvl3_resources
  rest_api_id = aws_api_gateway_rest_api.main.id
  parent_id   = aws_api_gateway_resource.lvl2[each.value.parent].id
  path_part   = each.value.part
}

# Nivel 4
locals {
  lvl4_resources = {
    "publico/catalogo/{id}/ficha"    = { parent = "publico/catalogo/{id}", part = "ficha" }
    "gestion/compras/{id}/recepcion" = { parent = "gestion/compras/{id}", part = "recepcion" }
  }
}

resource "aws_api_gateway_resource" "lvl4" {
  for_each    = local.lvl4_resources
  rest_api_id = aws_api_gateway_rest_api.main.id
  parent_id   = aws_api_gateway_resource.lvl3[each.value.parent].id
  path_part   = each.value.part
}

# Mapa unificado de IDs de recursos y definición de las 18 rutas V3
locals {
  all_api_resources = merge(
    { for k, v in aws_api_gateway_resource.lvl2 : k => v.id },
    { for k, v in aws_api_gateway_resource.lvl3 : k => v.id },
    { for k, v in aws_api_gateway_resource.lvl4 : k => v.id }
  )

  api_routes = {
    l01_get_catalogo = {
      resource_path = "publico/catalogo"
      http_method   = "GET"
      auth_type     = "NONE"
      authorizer_id = null
      invoke_arn    = aws_lambda_function.l01.invoke_arn
    }
    l02_get_ficha = {
      resource_path = "publico/catalogo/{id}/ficha"
      http_method   = "GET"
      auth_type     = "NONE"
      authorizer_id = null
      invoke_arn    = aws_lambda_function.l02.invoke_arn
    }
    l03_get_carrito = {
      resource_path = "clientes/carrito"
      http_method   = "GET"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.clientes.id
      invoke_arn    = aws_lambda_function.l03.invoke_arn
    }
    l04_post_carrito = {
      resource_path = "clientes/carrito"
      http_method   = "POST"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.clientes.id
      invoke_arn    = aws_lambda_function.l04.invoke_arn
    }
    l05_delete_carrito_item = {
      resource_path = "clientes/carrito/{itemId}"
      http_method   = "DELETE"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.clientes.id
      invoke_arn    = aws_lambda_function.l05.invoke_arn
    }
    l06_post_reservas = {
      resource_path = "clientes/reservas"
      http_method   = "POST"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.clientes.id
      invoke_arn    = aws_lambda_function.l06.invoke_arn
    }
    l07_post_pedidos = {
      resource_path = "clientes/pedidos"
      http_method   = "POST"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.clientes.id
      invoke_arn    = aws_lambda_function.l07.invoke_arn
    }
    l08_post_cotizaciones = {
      resource_path = "clientes/cotizaciones"
      http_method   = "POST"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.clientes.id
      invoke_arn    = aws_lambda_function.l08.invoke_arn
    }
    l09_post_pagos = {
      resource_path = "clientes/pagos"
      http_method   = "POST"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.clientes.id
      invoke_arn    = aws_lambda_function.l09.invoke_arn
    }
    l10_post_webhook_pagos = {
      resource_path = "webhooks/pagos"
      http_method   = "POST"
      auth_type     = "NONE" # Firma HMAC validada dentro de L10
      authorizer_id = null
      invoke_arn    = aws_lambda_function.l10.invoke_arn
    }
    l11_post_ventas = {
      resource_path = "gestion/ventas"
      http_method   = "POST"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.trabajadores.id
      invoke_arn    = aws_lambda_function.l11.invoke_arn
    }
    l12_get_kardex = {
      resource_path = "gestion/kardex"
      http_method   = "GET"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.trabajadores.id
      invoke_arn    = aws_lambda_function.l12.invoke_arn
    }
    l13_post_compras = {
      resource_path = "gestion/compras"
      http_method   = "POST"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.trabajadores.id
      invoke_arn    = aws_lambda_function.l13.invoke_arn
    }
    l14_post_recepcion = {
      resource_path = "gestion/compras/{id}/recepcion"
      http_method   = "POST"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.trabajadores.id
      invoke_arn    = aws_lambda_function.l14.invoke_arn
    }
    l15_get_delivery_cliente = {
      resource_path = "clientes/delivery/{id}"
      http_method   = "GET"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.clientes.id
      invoke_arn    = aws_lambda_function.l15.invoke_arn
    }
    l15_get_delivery_gestion = {
      resource_path = "gestion/delivery/{id}"
      http_method   = "GET"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.trabajadores.id
      invoke_arn    = aws_lambda_function.l15.invoke_arn
    }
    l16_post_guias = {
      resource_path = "gestion/guias-remision"
      http_method   = "POST"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.trabajadores.id
      invoke_arn    = aws_lambda_function.l16.invoke_arn
    }
    l17_get_reportes = {
      resource_path = "gestion/reportes"
      http_method   = "GET"
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.trabajadores.id
      invoke_arn    = aws_lambda_function.l17.invoke_arn
    }
  }

  api_lambda_names = {
    l01 = aws_lambda_function.l01.function_name
    l02 = aws_lambda_function.l02.function_name
    l03 = aws_lambda_function.l03.function_name
    l04 = aws_lambda_function.l04.function_name
    l05 = aws_lambda_function.l05.function_name
    l06 = aws_lambda_function.l06.function_name
    l07 = aws_lambda_function.l07.function_name
    l08 = aws_lambda_function.l08.function_name
    l09 = aws_lambda_function.l09.function_name
    l10 = aws_lambda_function.l10.function_name
    l11 = aws_lambda_function.l11.function_name
    l12 = aws_lambda_function.l12.function_name
    l13 = aws_lambda_function.l13.function_name
    l14 = aws_lambda_function.l14.function_name
    l15 = aws_lambda_function.l15.function_name
    l16 = aws_lambda_function.l16.function_name
    l17 = aws_lambda_function.l17.function_name
  }
}

# ─── MÉTODOS E INTEGRACIONES AWS_PROXY ───────────────────────────────────────

resource "aws_api_gateway_method" "routes" {
  for_each             = local.api_routes
  rest_api_id          = aws_api_gateway_rest_api.main.id
  resource_id          = local.all_api_resources[each.value.resource_path]
  http_method          = each.value.http_method
  authorization        = each.value.auth_type
  authorizer_id        = each.value.authorizer_id
  request_validator_id = aws_api_gateway_request_validator.main.id
}

resource "aws_api_gateway_integration" "routes" {
  for_each                = local.api_routes
  rest_api_id             = aws_api_gateway_rest_api.main.id
  resource_id             = local.all_api_resources[each.value.resource_path]
  http_method             = aws_api_gateway_method.routes[each.key].http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = each.value.invoke_arn
}

# ─── DEPLOYMENT & STAGE ──────────────────────────────────────────────────────

resource "aws_api_gateway_deployment" "main" {
  rest_api_id = aws_api_gateway_rest_api.main.id

  triggers = {
    redeployment = sha1(jsonencode([
      aws_api_gateway_resource.lvl1,
      aws_api_gateway_resource.lvl2,
      aws_api_gateway_resource.lvl3,
      aws_api_gateway_resource.lvl4,
      aws_api_gateway_method.routes,
      aws_api_gateway_integration.routes,
      aws_api_gateway_authorizer.clientes,
      aws_api_gateway_authorizer.trabajadores
    ]))
  }

  lifecycle {
    create_before_destroy = true
  }

  depends_on = [
    aws_api_gateway_method.routes,
    aws_api_gateway_integration.routes
  ]
}

resource "aws_api_gateway_stage" "main" {
  deployment_id        = aws_api_gateway_deployment.main.id
  rest_api_id          = aws_api_gateway_rest_api.main.id
  stage_name           = var.environment
  xray_tracing_enabled = true # Checkov CKV_AWS_73

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.api_logs.arn
    format = jsonencode({
      requestId               = "$context.requestId"
      sourceIp                = "$context.identity.sourceIp"
      requestTime             = "$context.requestTime"
      httpMethod              = "$context.httpMethod"
      resourcePath            = "$context.resourcePath"
      status                  = "$context.status"
      responseLength          = "$context.responseLength"
      integrationErrorMessage = "$context.integrationErrorMessage"
      authorizerSub           = "$context.authorizer.claims.sub"
    })
  }

  depends_on = [
    aws_api_gateway_account.main,
    aws_cloudwatch_log_group.api_logs
  ]

  tags = { Name = "${local.name}-rest-stage-${var.environment}" }
}

resource "aws_api_gateway_method_settings" "all" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  stage_name  = aws_api_gateway_stage.main.stage_name
  method_path = "*/*"

  settings {
    metrics_enabled        = true
    logging_level          = "INFO"
    data_trace_enabled     = false
    throttling_burst_limit = 5000
    throttling_rate_limit  = 10000
    caching_enabled        = false
    cache_data_encrypted   = true # Checkov CKV_AWS_225
  }
}

# ─── WAF REGIONAL → REST API STAGE ───────────────────────────────────────────

resource "aws_wafv2_web_acl_association" "api_gateway" {
  resource_arn = aws_api_gateway_stage.main.arn
  web_acl_arn  = aws_wafv2_web_acl.regional.arn
}

# ─── PERMISOS API GATEWAY → LAMBDAS (L01–L17) ─────────────────────────────────

resource "aws_lambda_permission" "apigw" {
  for_each      = local.api_lambda_names
  statement_id  = "AllowAPIGatewayInvoke-${each.key}"
  action        = "lambda:InvokeFunction"
  function_name = each.value
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.main.execution_arn}/*/*"
}
