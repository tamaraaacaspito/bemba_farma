# SNS Topic (cifrado con KMS CMK) y Alarmas CloudWatch

# SNS Topic para Alertas de la Infraestructura cifrado con KMS CMK (Checkov CKV_AWS_26)
resource "aws_sns_topic" "alerts" {
  name              = "${local.name}-alerts-topic"
  kms_master_key_id = aws_kms_key.main.arn
}

resource "aws_sns_topic_subscription" "alerts_email" {
  count     = var.alert_email != "" ? 1 : 0
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# ALARMAS DLQ (> 0 mensajes, D13 / D14)

resource "aws_cloudwatch_metric_alarm" "dlq_comprobantes" {
  alarm_name          = "${local.name}-dlq-comprobantes-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "ApproximateNumberOfMessagesVisible"
  namespace           = "AWS/SQS"
  period              = 300
  statistic           = "Sum"
  threshold           = 0
  alarm_description   = "Alerta si hay mensajes fallidos en DLQ de q-comprobantes"
  actions_enabled     = true # Checkov CKV_AWS_319
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    QueueName = aws_sqs_queue.comprobantes_dlq.name
  }
}

resource "aws_cloudwatch_metric_alarm" "dlq_notificaciones" {
  alarm_name          = "${local.name}-dlq-notificaciones-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "ApproximateNumberOfMessagesVisible"
  namespace           = "AWS/SQS"
  period              = 300
  statistic           = "Sum"
  threshold           = 0
  alarm_description   = "Alerta si hay mensajes fallidos en DLQ de q-notificaciones"
  actions_enabled     = true # Checkov CKV_AWS_319
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    QueueName = aws_sqs_queue.notificaciones_dlq.name
  }
}

# ALARMAS LAMBDA CRÍTICAS (pagos, fiscal, notificaciones, Outbox)

locals {
  lambda_alarms = {
    l01 = { fn = aws_lambda_function.l01.function_name, desc = "L01 procesar-webhook-pago" }
    l03 = { fn = aws_lambda_function.l03.function_name, desc = "L03 emitir-documento-fiscal" }
    l04 = { fn = aws_lambda_function.l04.function_name, desc = "L04 enviar-notificaciones" }
    l06 = { fn = aws_lambda_function.l06.function_name, desc = "L06 publicar-outbox" }
    l07 = { fn = aws_lambda_function.l07.function_name, desc = "L07 conciliar-pagos" }
    l08 = { fn = aws_lambda_function.l08.function_name, desc = "L08 conciliar-fiscal" }
  }
}

resource "aws_cloudwatch_metric_alarm" "lambda_errors" {
  for_each            = local.lambda_alarms
  alarm_name          = "${local.name}-${each.key}-errors-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "Errors"
  namespace           = "AWS/Lambda"
  period              = 300
  statistic           = "Sum"
  threshold           = 0
  alarm_description   = "Alerta si ${each.value.desc} registra errores"
  actions_enabled     = true # Checkov CKV_AWS_319
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    FunctionName = each.value.fn
  }
}

# ALARMAS API GATEWAY, RDS Y REDIS

resource "aws_cloudwatch_metric_alarm" "api_5xx_errors" {
  alarm_name          = "${local.name}-api-5xx-errors-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "5XXError"
  namespace           = "AWS/ApiGateway"
  period              = 300
  statistic           = "Sum"
  threshold           = 5
  alarm_description   = "Alerta si el API Gateway REST genera errores 5xx sostenidos"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    ApiName = aws_api_gateway_rest_api.main.name
    Stage   = aws_api_gateway_stage.main.stage_name
  }
}

resource "aws_cloudwatch_metric_alarm" "rds_cpu_high" {
  alarm_name          = "${local.name}-rds-cpu-high-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "CPUUtilization"
  namespace           = "AWS/RDS"
  period              = 300
  statistic           = "Average"
  threshold           = 80
  alarm_description   = "Alerta si la CPU de PostgreSQL RDS supera 80%"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    DBInstanceIdentifier = aws_db_instance.main.identifier
  }
}

resource "aws_cloudwatch_metric_alarm" "redis_evictions" {
  alarm_name          = "${local.name}-redis-evictions-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "Evictions"
  namespace           = "AWS/ElastiCache"
  period              = 300
  statistic           = "Sum"
  threshold           = 100
  alarm_description   = "Alerta si Redis registra evicciones elevadas"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    ReplicationGroupId = aws_elasticache_replication_group.main.id
  }
}
