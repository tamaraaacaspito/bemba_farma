locals {
  app_name      = "${local.name}-app-01"
  app_port      = var.app_port
  app_db_user   = var.app_db_user
  app_subnets   = [aws_subnet.private_a.id, aws_subnet.private_b.id]
  app_proxy_id  = element(split(":", aws_db_proxy.main.arn), 6)
  app_cf_key_id = var.cloudfront_signing_public_key_pem == null ? "" : aws_cloudfront_public_key.documents[0].id
}

resource "aws_ecr_repository" "app_01" {
  name                 = local.app_name
  image_tag_mutability = "IMMUTABLE"
  force_delete         = !var.enable_deletion_protection

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "KMS"
    kms_key         = aws_kms_key.main.arn
  }

  tags = { Name = local.app_name }
}

resource "aws_ecr_replication_configuration" "dr" {
  count = var.enable_dr_replicas ? 1 : 0

  replication_configuration {
    rule {
      destination {
        region      = "us-west-2"
        registry_id = local.account_id
      }

      repository_filter {
        filter      = local.app_name
        filter_type = "PREFIX_MATCH"
      }
    }
  }
}

resource "aws_ecr_lifecycle_policy" "app_01" {
  repository = aws_ecr_repository.app_01.name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Conservar las últimas 10 imágenes sin tag"
      selection = {
        tagStatus   = "untagged"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }
      action = { type = "expire" }
    }]
  })
}

resource "aws_cloudwatch_log_group" "ecs_app01" {
  name              = "/ecs/${local.app_name}"
  retention_in_days = var.log_retention_days
  kms_key_id        = aws_kms_key.main.arn

  tags = { Name = "${local.app_name}-logs" }
}

data "aws_iam_policy_document" "ecs_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ecs_execution" {
  name               = "${local.name}-ecs-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json

  tags = { Name = "${local.name}-ecs-execution" }
}

resource "aws_iam_role_policy_attachment" "ecs_execution_managed" {
  role       = aws_iam_role.ecs_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "ecs_execution_kms" {
  statement {
    sid       = "KmsForEcrAndLogs"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*", "kms:DescribeKey"]
    resources = [aws_kms_key.main.arn]
  }
}

resource "aws_iam_role_policy" "ecs_execution_kms" {
  name   = "${local.name}-ecs-execution-kms"
  role   = aws_iam_role.ecs_execution.id
  policy = data.aws_iam_policy_document.ecs_execution_kms.json
}

data "aws_iam_policy_document" "app01_task" {
  statement {
    sid     = "RdsProxyConnect"
    effect  = "Allow"
    actions = ["rds-db:connect"]
    resources = [
      "arn:aws:rds-db:${var.aws_region}:${local.account_id}:dbuser:${local.app_proxy_id}/${local.app_db_user}"
    ]
  }

  statement {
    sid    = "ReadAppSecrets"
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret"
    ]
    resources = [
      aws_secretsmanager_secret.payment_gateway.arn,
      aws_secretsmanager_secret.cloudfront_signing.arn
    ]
  }

  statement {
    sid       = "WriteDeliveryEvidence"
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:AbortMultipartUpload", "s3:GetObject"]
    resources = ["${aws_s3_bucket.docs.arn}/evidencias/*"]
  }

  statement {
    sid       = "DeliveryEvidenceLegalHold"
    effect    = "Allow"
    actions   = ["s3:PutObjectLegalHold", "s3:GetObjectLegalHold"]
    resources = ["${aws_s3_bucket.docs.arn}/evidencias/*"]
  }

  statement {
    sid    = "ReadWriteBusinessDocuments"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject"
    ]
    resources = [
      "${aws_s3_bucket.docs.arn}/cotizaciones/*",
      "${aws_s3_bucket.docs.arn}/fichas/*",
      "${aws_s3_bucket.docs.arn}/reportes/*"
    ]
  }

  statement {
    sid     = "ReadFiscalDocuments"
    effect  = "Allow"
    actions = ["s3:GetObject"]
    resources = [
      "${aws_s3_bucket.docs.arn}/comprobantes/*",
      "${aws_s3_bucket.docs.arn}/guias/*"
    ]
  }

  statement {
    sid       = "ListDocuments"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.docs.arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values = [
        "evidencias/*",
        "fichas/*",
        "cotizaciones/*",
        "reportes/*",
        "comprobantes/*",
        "guias/*"
      ]
    }
  }

  statement {
    sid    = "CognitoAdminAllowedPools"
    effect = "Allow"
    actions = [
      "cognito-idp:AdminGetUser",
      "cognito-idp:AdminCreateUser",
      "cognito-idp:AdminUpdateUserAttributes",
      "cognito-idp:AdminDisableUser",
      "cognito-idp:AdminUserGlobalSignOut",
      "cognito-idp:AdminEnableUser",
      "cognito-idp:AdminDeleteUser",
      "cognito-idp:AdminAddUserToGroup",
      "cognito-idp:AdminRemoveUserFromGroup",
      "cognito-idp:ListUsers",
      "cognito-idp:ListGroups",
      "cognito-idp:AdminListGroupsForUser"
    ]
    resources = [
      aws_cognito_user_pool.clientes.arn,
      aws_cognito_user_pool.trabajadores.arn
    ]
  }

  statement {
    sid       = "DecryptSecretsAndDocuments"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*", "kms:DescribeKey"]
    resources = [aws_kms_key.main.arn]
  }
}

resource "aws_iam_role" "app_01_task" {
  name               = "${local.name}-app-01-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume.json

  tags = { Name = "${local.name}-app-01-task" }
}

resource "aws_iam_role_policy" "app_01_task" {
  name   = "${local.name}-app-01-task"
  role   = aws_iam_role.app_01_task.id
  policy = data.aws_iam_policy_document.app01_task.json
}

resource "aws_lb" "internal" {
  #checkov:skip=CKV2_AWS_20:Excepcion de diseno V6 HTTP privado VPC Link -> NLB -> ALB interno sin IP publica
  name                       = "${local.name}-alb-int"
  internal                   = true
  load_balancer_type         = "application"
  security_groups            = [aws_security_group.alb.id]
  subnets                    = local.app_subnets
  enable_deletion_protection = var.enable_deletion_protection
  drop_invalid_header_fields = true
  desync_mitigation_mode     = "defensive"
  idle_timeout               = 60

  access_logs {
    bucket  = aws_s3_bucket.alb_logs.id
    prefix  = "alb-int"
    enabled = true
  }

  depends_on = [aws_s3_bucket_policy.alb_logs]

  tags = { Name = "${local.name}-alb-int" }
}

resource "aws_lb_target_group" "app_01" {
  #checkov:skip=CKV_AWS_378:Excepcion de diseno V6 HTTP privado ALB interno -> APP-01 puerto 8080 en subredes privadas
  name                 = "${local.name}-app-01-tg"
  port                 = local.app_port
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = aws_vpc.main.id
  deregistration_delay = 30

  health_check {
    enabled             = true
    path                = var.app_health_check_path
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
    protocol            = "HTTP"
  }

  tags = { Name = "${local.name}-app-01-tg" }
}

resource "aws_lb_listener" "internal" {
  #checkov:skip=CKV_AWS_2:Excepcion de diseno V6 HTTP privado VPC Link -> NLB -> ALB interno puerto 80 sin exposicion publica
  #checkov:skip=CKV_AWS_103:Listener HTTP privado interno; TLS 1.2+ se exige en CloudFront y API Gateway
  load_balancer_arn = aws_lb.internal.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app_01.arn
  }

  tags = { Name = "${local.name}-alb-int-http" }
}

resource "aws_ecs_cluster" "main" {
  name = "${local.name}-ecs"

  setting {
    name  = "containerInsights"
    value = "enabled"
  }

  tags = { Name = "${local.name}-ecs" }
}

resource "aws_ecs_task_definition" "app_01" {
  family                   = local.app_name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.ecs_cpu
  memory                   = var.ecs_memory
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.app_01_task.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode([
    merge(
      {
        name      = "app-01"
        image     = var.app_image_uri
        essential = true

        portMappings = [{
          containerPort = local.app_port
          hostPort      = local.app_port
          protocol      = "tcp"
        }]

        environment = [
          { name = "NODE_ENV", value = "production" },
          { name = "PORT", value = tostring(local.app_port) },
          { name = "DB_HOST", value = aws_db_proxy.main.endpoint },
          { name = "DB_PORT", value = "5432" },
          { name = "DB_NAME", value = var.db_name },
          { name = "DB_USER", value = local.app_db_user },
          { name = "DB_REGION", value = var.aws_region },
          { name = "DB_IAM_AUTH", value = "true" },
          { name = "DB_SSL", value = "true" },
          { name = "REDIS_HOST", value = aws_elasticache_replication_group.main.primary_endpoint_address },
          { name = "REDIS_PORT", value = "6379" },
          { name = "REDIS_TLS", value = "true" },
          { name = "REDIS_USER", value = aws_elasticache_user.app.user_name },
          { name = "REDIS_IAM_AUTH", value = "true" },
          { name = "REDIS_CACHE_NAME", value = aws_elasticache_replication_group.main.replication_group_id },
          { name = "S3_DOCS_BUCKET", value = aws_s3_bucket.docs.id },
          { name = "CLOUDFRONT_DOMAIN", value = aws_cloudfront_distribution.main.domain_name },
          { name = "CLOUDFRONT_KEY_PAIR_ID", value = local.app_cf_key_id },
          { name = "CLOUDFRONT_SIGNING_SECRET_ARN", value = aws_secretsmanager_secret.cloudfront_signing.arn },
          { name = "PAYMENT_SECRET_ARN", value = aws_secretsmanager_secret.payment_gateway.arn },
          { name = "COGNITO_REGION", value = var.aws_region },
          { name = "COGNITO_CLIENTES_POOL_ID", value = aws_cognito_user_pool.clientes.id },
          { name = "COGNITO_CLIENTES_CLIENT_ID", value = aws_cognito_user_pool_client.clientes_web.id },
          { name = "COGNITO_TRABAJADORES_POOL_ID", value = aws_cognito_user_pool.trabajadores.id },
          { name = "COGNITO_TRABAJADORES_CLIENT_ID", value = aws_cognito_user_pool_client.trabajadores_web.id }
        ]

        logConfiguration = {
          logDriver = "awslogs"
          options = {
            awslogs-group         = aws_cloudwatch_log_group.ecs_app01.name
            awslogs-region        = var.aws_region
            awslogs-stream-prefix = "ecs"
          }
        }
      },
      length(var.app_container_command) > 0 ? { command = var.app_container_command } : {}
    )
  ])

  tags = { Name = local.app_name }
}

resource "aws_ecs_service" "app_01" {
  name             = local.app_name
  cluster          = aws_ecs_cluster.main.id
  task_definition  = aws_ecs_task_definition.app_01.arn
  desired_count    = var.ecs_desired_count
  launch_type      = "FARGATE"
  platform_version = "LATEST"

  network_configuration {
    subnets          = local.app_subnets
    security_groups  = [aws_security_group.ecs.id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.app_01.arn
    container_name   = "app-01"
    container_port   = local.app_port
  }

  health_check_grace_period_seconds  = 60
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = var.ecs_deployment_maximum_percent
  wait_for_steady_state              = false

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  lifecycle {
    ignore_changes = [desired_count]
  }

  depends_on = [aws_lb_listener.internal]

  tags = { Name = local.app_name }
}

resource "aws_appautoscaling_target" "app_01" {
  service_namespace  = "ecs"
  resource_id        = "service/${aws_ecs_cluster.main.name}/${aws_ecs_service.app_01.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  min_capacity       = var.ecs_min_count
  max_capacity       = var.ecs_max_count

  lifecycle {
    precondition {
      condition     = var.ecs_min_count <= var.ecs_desired_count && var.ecs_desired_count <= var.ecs_max_count
      error_message = "Se requiere ecs_min_count <= ecs_desired_count <= ecs_max_count."
    }
  }
}

resource "aws_appautoscaling_policy" "app_01_cpu" {
  name               = "${local.app_name}-cpu"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.app_01.service_namespace
  resource_id        = aws_appautoscaling_target.app_01.resource_id
  scalable_dimension = aws_appautoscaling_target.app_01.scalable_dimension

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
    target_value       = 60
    scale_out_cooldown = 60
    scale_in_cooldown  = 300
  }
}
