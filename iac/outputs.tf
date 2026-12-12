# ─────────────────────────────────────────────────────────────────────────────
# iac/outputs.tf  —  BembaFarma V6.2
# ─────────────────────────────────────────────────────────────────────────────

output "vpc_id" {
  description = "ID de la VPC principal"
  value       = aws_vpc.main.id
}

output "cloudfront_domain_name" {
  description = "Dominio de la distribucion unica de CloudFront (/* y /interno/*)"
  value       = aws_cloudfront_distribution.main.domain_name
}

output "cloudfront_distribution_id" {
  description = "ID de la distribucion de CloudFront para invalidaciones de SPA"
  value       = aws_cloudfront_distribution.main.id
}

output "api_url" {
  description = "URL del API Gateway REST regional"
  value       = aws_api_gateway_stage.main.invoke_url
}

output "cognito_clientes_pool_id" {
  description = "ID del User Pool de Cognito para clientes B2C/B2B"
  value       = aws_cognito_user_pool.clientes.id
}

output "cognito_clientes_client_id" {
  description = "ID del App Client de Cognito para clientes"
  value       = aws_cognito_user_pool_client.clientes_web.id
}

output "cognito_trabajadores_pool_id" {
  description = "ID del User Pool de Cognito para trabajadores internos (MFA)"
  value       = aws_cognito_user_pool.trabajadores.id
}

output "cognito_trabajadores_client_id" {
  description = "ID del App Client de Cognito para trabajadores"
  value       = aws_cognito_user_pool_client.trabajadores_web.id
}

output "s3_web_ecommerce_bucket" {
  description = "Bucket S3 de la SPA e-commerce"
  value       = aws_s3_bucket.web_ecommerce.id
}

output "s3_web_interno_bucket" {
  description = "Bucket S3 de la SPA interna (/interno/*)"
  value       = aws_s3_bucket.web_interno.id
}

output "s3_docs_bucket" {
  description = "Bucket S3 de documentos privados (fichas, cotizaciones, guias, reportes, comprobantes)"
  value       = aws_s3_bucket.docs.id
}

output "rds_proxy_endpoint" {
  description = "Endpoint del RDS Proxy (unica entrada SQL para Lambdas)"
  value       = aws_db_proxy.main.endpoint
}

output "redis_primary_endpoint" {
  description = "Endpoint primario de ElastiCache Redis"
  value       = aws_elasticache_replication_group.main.primary_endpoint_address
}

output "sqs_comprobantes_url" {
  description = "URL de la cola SQS q-comprobantes (L03)"
  value       = aws_sqs_queue.comprobantes.url
}

output "sqs_notificaciones_url" {
  description = "URL de la cola SQS q-notificaciones (L04)"
  value       = aws_sqs_queue.notificaciones.url
}

output "dynamodb_l20_table_name" {
  description = "Nombre de la tabla DynamoDB para idempotencia de L04"
  value       = aws_dynamodb_table.l20_idempotencia.name
}

output "kms_key_arn" {
  description = "ARN de la llave KMS CMK"
  value       = aws_kms_key.main.arn
}

output "ecr_app_01_repository_url" {
  description = "URL del repositorio ECR para APP-01 (ECS Fargate)"
  value       = aws_ecr_repository.app_01.repository_url
}

output "alb_internal_dns_name" {
  description = "DNS interno del ALB para APP-01"
  value       = aws_lb.internal.dns_name
}

output "alb_internal_arn" {
  description = "ARN del ALB interno para APP-01"
  value       = aws_lb.internal.arn
}

output "ecs_cluster_name" {
  description = "Nombre del cluster ECS"
  value       = aws_ecs_cluster.main.name
}

output "ecs_service_name" {
  description = "Nombre del servicio ECS APP-01"
  value       = aws_ecs_service.app_01.name
}
