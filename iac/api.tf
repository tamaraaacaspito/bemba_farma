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
  description                  = "BembaFarma V6.2 REST API regional"
  disable_execute_api_endpoint = var.domain_name != ""

  endpoint_configuration {
    types = ["REGIONAL"]
  }

  lifecycle {
    create_before_destroy = true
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

# VPC LINK HACIA APP-01 (NLB interno puente → ALB interno aws_lb.internal)
# AWS REST API v1 vpc_link requiere un NLB como target; el NLB reenvía TCP:80 al ALB interno.

resource "aws_lb" "apigw_nlb" {
  #checkov:skip=CKV_AWS_91:NLB TCP puerto 80 no soporta access logs en AWS; el trafico HTTP se registra en aws_lb.internal y API Gateway
  #checkov:skip=CKV2_AWS_20:Excepcion de diseno V6 HTTP privado VPC Link -> NLB -> ALB interno sin IP publica
  name                             = "${local.name}-apigw-nlb"
  internal                         = true
  load_balancer_type               = "network"
  security_groups                  = [aws_security_group.vpc_link.id]
  subnets                          = [aws_subnet.private_a.id, aws_subnet.private_b.id]
  enable_cross_zone_load_balancing = true
  enable_deletion_protection       = var.enable_deletion_protection

  tags = { Name = "${local.name}-apigw-nlb" }
}

resource "aws_lb_target_group" "apigw_nlb_to_alb" {
  name        = "${local.name}-nlb-to-alb"
  port        = 80
  protocol    = "TCP"
  target_type = "alb"
  vpc_id      = aws_vpc.main.id

  health_check {
    enabled             = true
    protocol            = "HTTP"
    path                = var.app_health_check_path
    matcher             = "200"
    interval            = 30
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = { Name = "${local.name}-nlb-to-alb" }
}

resource "aws_lb_target_group_attachment" "apigw_nlb_to_alb" {
  target_group_arn = aws_lb_target_group.apigw_nlb_to_alb.arn
  target_id        = aws_lb.internal.arn
  port             = 80

  depends_on = [aws_lb_listener.internal]
}

resource "aws_lb_listener" "apigw_nlb" {
  load_balancer_arn = aws_lb.apigw_nlb.arn
  port              = 80
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.apigw_nlb_to_alb.arn
  }
}

resource "aws_api_gateway_vpc_link" "app_01" {
  name        = "${local.name}-vpc-link"
  description = "VPC Link REST v1 hacia APP-01 (NLB -> ALB interno)"
  target_arns = [aws_lb.apigw_nlb.arn]

  tags = { Name = "${local.name}-vpc-link" }
}

# ÁRBOL DE RECURSOS REST

# Nivel 1: /publico, /clientes, /webhooks, /gestion
resource "aws_api_gateway_resource" "lvl1" {
  for_each    = toset(["publico", "clientes", "webhooks", "gestion"])
  rest_api_id = aws_api_gateway_rest_api.main.id
  parent_id   = aws_api_gateway_rest_api.main.root_resource_id
  path_part   = each.value
}

# Nivel 2: webhook externo L01
resource "aws_api_gateway_resource" "webhooks_pagos" {
  rest_api_id = aws_api_gateway_rest_api.main.id
  parent_id   = aws_api_gateway_resource.lvl1["webhooks"].id
  path_part   = "pagos"
}

# Rutas proxy hacia APP-01 (cubren los 40 casos de uso F01-F40 y las 5 rutas nuevas V6.2)
resource "aws_api_gateway_resource" "app01_proxy" {
  for_each    = toset(["publico", "clientes", "gestion"])
  rest_api_id = aws_api_gateway_rest_api.main.id
  parent_id   = aws_api_gateway_resource.lvl1[each.key].id
  path_part   = "{proxy+}"
}

locals {
  app01_proxy_routes = {
    publico = {
      auth_type     = "NONE"
      authorizer_id = null
      scopes        = null
    }
    clientes = {
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.clientes.id
      scopes        = ["aws.cognito.signin.user.admin"]
    }
    gestion = {
      auth_type     = "COGNITO_USER_POOLS"
      authorizer_id = aws_api_gateway_authorizer.trabajadores.id
      scopes        = ["aws.cognito.signin.user.admin"]
    }
  }

  app01_options_routes = toset(["clientes", "gestion"])

  api_routes = {
    l01_post_webhook_pagos = {
      resource_id   = aws_api_gateway_resource.webhooks_pagos.id
      http_method   = "POST"
      auth_type     = "NONE" # Firma x-signature validada dentro de L01
      authorizer_id = null
      invoke_arn    = aws_lambda_alias.live["l01"].invoke_arn
    }
  }

  api_lambda_names = {
    l01 = aws_lambda_function.l01.function_name
  }
}

# MÉTODOS E INTEGRACIONES HTTP_PROXY → APP-01 (ECS Fargate vía VPC Link)

resource "aws_api_gateway_method" "app01_proxy" {
  #checkov:skip=CKV_AWS_59:La ruta /publico/* es catalogo publico de solo lectura protegido con WAF; /clientes/* y /gestion/* exigen Cognito Authorizer y scope
  for_each             = local.app01_proxy_routes
  rest_api_id          = aws_api_gateway_rest_api.main.id
  resource_id          = aws_api_gateway_resource.app01_proxy[each.key].id
  http_method          = "ANY"
  authorization        = each.value.auth_type
  authorizer_id        = each.value.authorizer_id
  authorization_scopes = each.value.scopes
  request_validator_id = aws_api_gateway_request_validator.main.id

  request_parameters = {
    "method.request.path.proxy" = true
  }
}

resource "aws_api_gateway_integration" "app01_proxy" {
  for_each                = local.app01_proxy_routes
  rest_api_id             = aws_api_gateway_rest_api.main.id
  resource_id             = aws_api_gateway_resource.app01_proxy[each.key].id
  http_method             = aws_api_gateway_method.app01_proxy[each.key].http_method
  integration_http_method = "ANY"
  type                    = "HTTP_PROXY"
  connection_type         = "VPC_LINK"
  connection_id           = aws_api_gateway_vpc_link.app_01.id
  uri                     = "http://${aws_lb.apigw_nlb.dns_name}/${each.key}/{proxy}"

  request_parameters = {
    "integration.request.path.proxy" = "method.request.path.proxy"
  }
}

# PREFLIGHT CORS → APP-01 (OPTIONS sin autorizador; el navegador no envía JWT)
# Se reenvía al mismo HTTP_PROXY de APP-01, que responde las cabeceras CORS.

resource "aws_api_gateway_method" "app01_options" {
  #checkov:skip=CKV2_AWS_53:Preflight CORS OPTIONS sin payload reenviado a APP-01
  for_each      = local.app01_options_routes
  rest_api_id   = aws_api_gateway_rest_api.main.id
  resource_id   = aws_api_gateway_resource.app01_proxy[each.key].id
  http_method   = "OPTIONS"
  authorization = "NONE"

  request_parameters = {
    "method.request.path.proxy" = true
  }
}

resource "aws_api_gateway_integration" "app01_options" {
  for_each                = local.app01_options_routes
  rest_api_id             = aws_api_gateway_rest_api.main.id
  resource_id             = aws_api_gateway_resource.app01_proxy[each.key].id
  http_method             = aws_api_gateway_method.app01_options[each.key].http_method
  integration_http_method = "OPTIONS"
  type                    = "HTTP_PROXY"
  connection_type         = "VPC_LINK"
  connection_id           = aws_api_gateway_vpc_link.app_01.id
  uri                     = "http://${aws_lb.apigw_nlb.dns_name}/${each.key}/{proxy}"

  request_parameters = {
    "integration.request.path.proxy" = "method.request.path.proxy"
  }
}

# MÉTODOS E INTEGRACIONES AWS_PROXY → LAMBDA L01 (webhook pagos)

resource "aws_api_gateway_method" "routes" {
  #checkov:skip=CKV_AWS_59:Webhook /webhooks/pagos autenticado por firma HMAC x-signature dentro de L01 y protegido por WAF, sin JWT de usuario
  for_each             = local.api_routes
  rest_api_id          = aws_api_gateway_rest_api.main.id
  resource_id          = each.value.resource_id
  http_method          = each.value.http_method
  authorization        = each.value.auth_type
  authorizer_id        = each.value.authorizer_id
  request_validator_id = aws_api_gateway_request_validator.main.id
}

resource "aws_api_gateway_integration" "routes" {
  for_each                = local.api_routes
  rest_api_id             = aws_api_gateway_rest_api.main.id
  resource_id             = each.value.resource_id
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
      aws_api_gateway_resource.webhooks_pagos,
      aws_api_gateway_resource.app01_proxy,
      aws_api_gateway_method.app01_proxy,
      aws_api_gateway_integration.app01_proxy,
      aws_api_gateway_method.app01_options,
      aws_api_gateway_integration.app01_options,
      aws_api_gateway_method.routes,
      aws_api_gateway_integration.routes,
      aws_api_gateway_authorizer.clientes,
      aws_api_gateway_authorizer.trabajadores,
      aws_api_gateway_vpc_link.app_01
    ]))
  }

  lifecycle {
    create_before_destroy = true
  }

  depends_on = [
    aws_api_gateway_method.app01_proxy,
    aws_api_gateway_integration.app01_proxy,
    aws_api_gateway_method.app01_options,
    aws_api_gateway_integration.app01_options,
    aws_api_gateway_method.routes,
    aws_api_gateway_integration.routes
  ]
}

resource "aws_api_gateway_stage" "main" {
  #checkov:skip=CKV_AWS_120:Cache de lectura en ElastiCache Redis por FinOps y consistencia transaccional
  #checkov:skip=CKV2_AWS_51:Clientes web/movil autenticados por Cognito JWT y WAF, no mTLS
  #checkov:skip=CKV2_AWS_77:Falso positivo Checkov; aws_wafv2_web_acl.regional ya aplica AWSManagedRulesKnownBadInputsRuleSet sin exclusiones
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
  #checkov:skip=CKV_AWS_225:Cache de API Gateway desactivado por diseno; el cache operativo vive en ElastiCache Redis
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
  qualifier     = aws_lambda_alias.live[each.key].name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.main.execution_arn}/*/POST/webhooks/pagos"
}
