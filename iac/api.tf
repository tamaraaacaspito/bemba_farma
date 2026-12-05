# API Gateway REST API regional (D03) - 2 Cognito Authorizers (clientes y trabajadores)
# WAF REGIONAL 

# LOG GROUP API GATEWAY

resource "aws_cloudwatch_log_group" "api_logs" {
  name              = "/aws/apigateway/${local.name}-rest-api"
  retention_in_days = 365
  kms_key_id        = aws_kms_key.main.arn
}

# ROL DE CUENTA PARA LOGS DE API GATEWAY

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

# REST API REGIONAL (D03)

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

# AUTHORIZERS COGNITO (clientes + trabajadores)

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

# ÁRBOL DE RECURSOS REST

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
    "publico/catalogo"       = { parent = "publico", part = "catalogo" }
    "clientes/carrito"       = { parent = "clientes", part = "carrito" }
    "clientes/reservas"      = { parent = "clientes", part = "reservas" }
    "clientes/pedidos"       = { parent = "clientes", part = "pedidos" }
    "clientes/cotizaciones"  = { parent = "clientes", part = "cotizaciones" }
    "clientes/pagos"         = { parent = "clientes", part = "pagos" }
    "clientes/delivery"      = { parent = "clientes", part = "delivery" }
    "webhooks/pagos"         = { parent = "webhooks", part = "pagos" }
    "gestion/ventas"         = { parent = "gestion", part = "ventas" }
    "gestion/kardex"         = { parent = "gestion", part = "kardex" }
    "gestion/compras"        = { parent = "gestion", part = "compras" }
    "gestion/delivery"       = { parent = "gestion", part = "delivery" }
    "gestion/guias-remision" = { parent = "gestion", part = "guias-remision" }
    "gestion/reportes"       = { parent = "gestion", part = "reportes" }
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
    "publico/catalogo/{id}"     = { parent = "publico/catalogo", part = "{id}" }
    "clientes/carrito/{itemId}" = { parent = "clientes/carrito", part = "{itemId}" }
    "clientes/delivery/{id}"    = { parent = "clientes/delivery", part = "{id}" }
    "gestion/compras/{id}"      = { parent = "gestion/compras", part = "{id}" }
    "gestion/delivery/{id}"     = { parent = "gestion/delivery", part = "{id}" }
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

# Mapa unificado de IDs de recursos y rutas con integración Lambda
locals {
  all_api_resources = merge(
    { for k, v in aws_api_gateway_resource.lvl2 : k => v.id },
    { for k, v in aws_api_gateway_resource.lvl3 : k => v.id },
    { for k, v in aws_api_gateway_resource.lvl4 : k => v.id }
  )

  # las rutas de negocio (/publico, /clientes, /gestion) se atienden en
  # APP-01 (ECS Fargate) mediante VPC Link V2 + ALB interno (se integran en el
  # PR de API). Aquí solo queda el webhook, que va directo a la Lambda L01.
  api_routes = {
    l01_post_webhook_pagos = {
      resource_path = "webhooks/pagos"
      http_method   = "POST"
      auth_type     = "NONE" # Firma x-signature validada dentro de L01
      authorizer_id = null
      invoke_arn    = aws_lambda_function.l01.invoke_arn
    }
  }

  api_lambda_names = {
    l01 = aws_lambda_function.l01.function_name
  }
}

# MÉTODOS E INTEGRACIONES AWS_PROXY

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

# DEPLOYMENT & STAGE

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

# WAF REGIONAL → REST API STAGE

resource "aws_wafv2_web_acl_association" "api_gateway" {
  resource_arn = aws_api_gateway_stage.main.arn
  web_acl_arn  = aws_wafv2_web_acl.regional.arn
}

# PERMISOS API GATEWAY → LAMBDA L01 (webhook)

resource "aws_lambda_permission" "apigw" {
  for_each      = local.api_lambda_names
  statement_id  = "AllowAPIGatewayInvoke-${each.key}"
  action        = "lambda:InvokeFunction"
  function_name = each.value
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.main.execution_arn}/*/POST/webhooks/pagos"
}
