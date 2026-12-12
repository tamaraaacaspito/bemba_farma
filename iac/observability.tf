# SNS Topic (cifrado con KMS CMK) y Alarmas CloudWatch

# SNS Topic para Alertas de la Infraestructura cifrado con KMS CMK (Checkov CKV_AWS_26)
resource "aws_sns_topic" "alerts" {
  name              = "${local.name}-alerts-topic"
  kms_master_key_id = aws_kms_key.main.arn
}

data "aws_iam_policy_document" "alerts_sns_policy" {
  statement {
    sid    = "AllowAccountManagement"
    effect = "Allow"
    actions = [
      "sns:GetTopicAttributes",
      "sns:SetTopicAttributes",
      "sns:AddPermission",
      "sns:RemovePermission",
      "sns:DeleteTopic",
      "sns:Subscribe",
      "sns:ListSubscriptionsByTopic",
      "sns:Publish"
    ]
    resources = [aws_sns_topic.alerts.arn]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
  }

  statement {
    sid       = "AllowCloudWatchAlarmsPublish"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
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

  statement {
    sid       = "AllowCloudTrailPublish"
    effect    = "Allow"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.alerts.arn]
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
}

resource "aws_sns_topic_policy" "alerts" {
  arn    = aws_sns_topic.alerts.arn
  policy = data.aws_iam_policy_document.alerts_sns_policy.json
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

resource "aws_cloudwatch_metric_alarm" "dlq_scheduler_delivery" {
  alarm_name          = "${local.name}-dlq-scheduler-delivery-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "ApproximateNumberOfMessagesVisible"
  namespace           = "AWS/SQS"
  period              = 300
  statistic           = "Sum"
  threshold           = 0
  alarm_description   = "Alerta si Scheduler no pudo entregar un evento a Lambda"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    QueueName = aws_sqs_queue.scheduler_delivery_dlq.name
  }
}

resource "aws_cloudwatch_metric_alarm" "lambda_async_failures" {
  alarm_name          = "${local.name}-lambda-async-failures-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "ApproximateNumberOfMessagesVisible"
  namespace           = "AWS/SQS"
  period              = 300
  statistic           = "Sum"
  threshold           = 0
  alarm_description   = "Alerta si un job programado agoto sus reintentos asincronos"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    QueueName = aws_sqs_queue.lambda_async_failures.name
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

resource "aws_cloudwatch_metric_alarm" "sqs_message_age" {
  for_each = {
    comprobantes   = aws_sqs_queue.comprobantes.name
    notificaciones = aws_sqs_queue.notificaciones.name
  }

  alarm_name          = "${local.name}-q-${each.key}-edad-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "ApproximateAgeOfOldestMessage"
  namespace           = "AWS/SQS"
  period              = 300
  statistic           = "Maximum"
  threshold           = 300
  alarm_description   = "Alerta si q-${each.key} tiene mensajes de mas de 5 minutos"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    QueueName = each.value
  }
}

# ALARMAS LAMBDA

resource "aws_cloudwatch_metric_alarm" "lambda_errors" {
  for_each            = local.lambda_fn
  alarm_name          = "${local.name}-${each.key}-errors-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 1
  alarm_description   = "Alerta si los errores de ${each.key} superan 1% en 5 minutos"
  treat_missing_data  = "notBreaching"
  actions_enabled     = true # Checkov CKV_AWS_319
  alarm_actions       = [aws_sns_topic.alerts.arn]

  metric_query {
    id          = "rate"
    label       = "Porcentaje de errores"
    expression  = "100 * FILL(errors, 0) / invocations"
    return_data = true
  }

  dynamic "metric_query" {
    for_each = {
      errors      = "Errors"
      invocations = "Invocations"
    }
    content {
      id = metric_query.key
      metric {
        metric_name = metric_query.value
        namespace   = "AWS/Lambda"
        period      = 300
        stat        = "Sum"
        dimensions = {
          FunctionName = each.value
        }
      }
    }
  }
}

locals {
  scheduled_job_periods = {
    l02 = 86400
    l05 = 300
    l06 = 300
    l07 = 300
    l08 = 900
  }
}

resource "aws_cloudwatch_metric_alarm" "scheduled_job_missing" {
  for_each            = local.scheduled_job_periods
  alarm_name          = "${local.name}-${each.key}-job-ausente-alarm"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 1
  metric_name         = "Invocations"
  namespace           = "AWS/Lambda"
  period              = each.value
  statistic           = "Sum"
  threshold           = 1
  alarm_description   = "Alerta si ${each.key} no se ejecuta en ${each.value} segundos"
  treat_missing_data  = "breaching"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    FunctionName = local.lambda_fn[each.key]
  }
}

# Los throttles se vigilan para las ocho funciones, no solo las criticas.
resource "aws_cloudwatch_metric_alarm" "lambda_throttles" {
  for_each            = local.lambda_fn
  alarm_name          = "${local.name}-${each.key}-throttles-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "Throttles"
  namespace           = "AWS/Lambda"
  period              = 300
  statistic           = "Sum"
  threshold           = 0
  alarm_description   = "Alerta si ${each.key} registra throttles"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]
  treat_missing_data  = "notBreaching"

  dimensions = {
    FunctionName = each.value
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
  statistic           = "Average"
  threshold           = 0.01
  alarm_description   = "Alerta si los errores 5xx del API Gateway superan 1% en 5 minutos"
  treat_missing_data  = "notBreaching"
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

# ALARMAS ECS APP-01 Y ALB INTERNO

resource "aws_cloudwatch_metric_alarm" "ecs_app01" {
  for_each = {
    cpu    = { metric = "CPUUtilization", threshold = 65 }
    memory = { metric = "MemoryUtilization", threshold = 80 }
  }

  alarm_name          = "${local.name}-ecs-${each.key}-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = each.value.metric
  namespace           = "AWS/ECS"
  period              = 300
  statistic           = "Average"
  threshold           = each.value.threshold
  alarm_description   = "Alerta si ${each.value.metric} de APP-01 supera ${each.value.threshold}%"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    ClusterName = aws_ecs_cluster.main.name
    ServiceName = aws_ecs_service.app_01.name
  }
}

resource "aws_cloudwatch_metric_alarm" "alb_5xx_rate" {
  alarm_name          = "${local.name}-alb-5xx-rate-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 0.5
  alarm_description   = "Alerta si los errores 5xx del ALB interno superan 0.5% en 5 minutos"
  treat_missing_data  = "notBreaching"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  metric_query {
    id          = "rate"
    label       = "Porcentaje 5xx"
    expression  = "100 * (FILL(target5xx, 0) + FILL(elb5xx, 0)) / requests"
    return_data = true
  }

  dynamic "metric_query" {
    for_each = {
      requests  = "RequestCount"
      target5xx = "HTTPCode_Target_5XX_Count"
      elb5xx    = "HTTPCode_ELB_5XX_Count"
    }
    content {
      id = metric_query.key
      metric {
        metric_name = metric_query.value
        namespace   = "AWS/ApplicationELB"
        period      = 300
        stat        = "Sum"
        dimensions = {
          LoadBalancer = aws_lb.internal.arn_suffix
        }
      }
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "alb_latency_p95" {
  alarm_name          = "${local.name}-alb-latency-p95-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "TargetResponseTime"
  namespace           = "AWS/ApplicationELB"
  period              = 300
  extended_statistic  = "p95"
  threshold           = 1
  alarm_description   = "Alerta si la latencia p95 de APP-01 supera 1 segundo"
  treat_missing_data  = "notBreaching"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    LoadBalancer = aws_lb.internal.arn_suffix
    TargetGroup  = aws_lb_target_group.app_01.arn_suffix
  }
}

resource "aws_cloudwatch_metric_alarm" "alb_unhealthy_hosts" {
  alarm_name          = "${local.name}-alb-unhealthy-hosts-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 3
  metric_name         = "UnHealthyHostCount"
  namespace           = "AWS/ApplicationELB"
  period              = 60
  statistic           = "Maximum"
  threshold           = 0
  alarm_description   = "Alerta si alguna tarea de APP-01 falla el health check"
  treat_missing_data  = "notBreaching"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    LoadBalancer = aws_lb.internal.arn_suffix
    TargetGroup  = aws_lb_target_group.app_01.arn_suffix
  }
}

# ALARMAS DR: RETRASO DE LA RÉPLICA (viven en us-west-2, igual que su métrica)

resource "aws_sns_topic" "alerts_dr" {
  count    = var.enable_dr_replicas ? 1 : 0
  provider = aws.dr

  name              = "${local.name}-alerts-topic-dr"
  kms_master_key_id = aws_kms_key.dr[0].arn
}

resource "aws_sns_topic_subscription" "alerts_email_dr" {
  count    = var.enable_dr_replicas && var.alert_email != "" ? 1 : 0
  provider = aws.dr

  topic_arn = aws_sns_topic.alerts_dr[0].arn
  protocol  = "email"
  endpoint  = var.alert_email
}

resource "aws_cloudwatch_metric_alarm" "rds_replica_lag" {
  for_each = var.enable_dr_replicas ? { alerta = 300, critico = 900 } : {}
  provider = aws.dr

  alarm_name          = "${local.name}-rds-replica-lag-${each.key}-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "ReplicaLag"
  namespace           = "AWS/RDS"
  period              = 300
  statistic           = "Maximum"
  threshold           = each.value
  alarm_description   = "Retraso de la replica DR mayor a ${each.value} segundos"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts_dr[0].arn]

  dimensions = {
    DBInstanceIdentifier = aws_db_instance.dr_replica[0].identifier
  }
}

variable "rds_max_connections" {
  description = "max_connections de PostgreSQL. 400 es aproximado para db.t3.medium; verificar con SHOW max_connections."
  type        = number
  default     = 400
}

resource "aws_cloudwatch_metric_alarm" "rds_connections_high" {
  alarm_name          = "${local.name}-rds-connections-high-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "DatabaseConnections"
  namespace           = "AWS/RDS"
  period              = 300
  statistic           = "Average"
  threshold           = var.rds_max_connections * 0.8
  alarm_description   = "Alerta si las conexiones de PostgreSQL RDS superan 80% del maximo"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    DBInstanceIdentifier = aws_db_instance.main.identifier
  }
}

# Una alarma por nodo de Redis (ids <grupo>-001, <grupo>-002).
resource "aws_cloudwatch_metric_alarm" "redis_memory_high" {
  count               = aws_elasticache_replication_group.main.num_cache_clusters
  alarm_name          = "${local.name}-redis-memory-${count.index + 1}-alarm"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "DatabaseMemoryUsagePercentage"
  namespace           = "AWS/ElastiCache"
  period              = 300
  statistic           = "Average"
  threshold           = 80
  alarm_description   = "Alerta si la memoria de un nodo Redis supera 80%"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    CacheClusterId = format("%s-%03d", aws_elasticache_replication_group.main.replication_group_id, count.index + 1)
  }
}
