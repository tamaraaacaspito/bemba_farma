# ─────────────────────────────────────────────────────────────────────────────
# iac/observability.tf  —  BembaFarma V3
# SNS Topic (cifrado con KMS CMK) y Alarmas CloudWatch
# ─────────────────────────────────────────────────────────────────────────────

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

# ─── ALARMAS DLQ (> 0 mensajes, D13 / D14) ────────────────────────────────────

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

# ─── ALARMAS LAMBDA CRÍTICAS (L11 POS, L19 Fiscal, L20 Notif, L22 Outbox) ──────

resource "aws_cloudwatch_metric_alarm" "l11_errors" {
  alarm_name          = "${local.name}-l11-ventas-pos-errors-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "Errors"
  namespace           = "AWS/Lambda"
  period              = 300
  statistic           = "Sum"
  threshold           = 0
  alarm_description   = "Alerta si L11 registrar-venta-pos registra errores"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    FunctionName = aws_lambda_function.l11.function_name
  }
}

resource "aws_cloudwatch_metric_alarm" "l19_errors" {
  alarm_name          = "${local.name}-l19-comprobantes-errors-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "Errors"
  namespace           = "AWS/Lambda"
  period              = 300
  statistic           = "Sum"
  threshold           = 0
  alarm_description   = "Alerta si L19 generar-comprobante registra errores"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    FunctionName = aws_lambda_function.l19.function_name
  }
}

resource "aws_cloudwatch_metric_alarm" "l20_errors" {
  alarm_name          = "${local.name}-l20-notificaciones-errors-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "Errors"
  namespace           = "AWS/Lambda"
  period              = 300
  statistic           = "Sum"
  threshold           = 0
  alarm_description   = "Alerta si L20 enviar-notificacion registra errores"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    FunctionName = aws_lambda_function.l20.function_name
  }
}

resource "aws_cloudwatch_metric_alarm" "l22_errors" {
  alarm_name          = "${local.name}-l22-outbox-errors-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "Errors"
  namespace           = "AWS/Lambda"
  period              = 300
  statistic           = "Sum"
  threshold           = 0
  alarm_description   = "Alerta si L22 publicar-outbox registra errores"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    FunctionName = aws_lambda_function.l22.function_name
  }
}

# ─── ALARMAS API GATEWAY, RDS Y REDIS ────────────────────────────────────────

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
