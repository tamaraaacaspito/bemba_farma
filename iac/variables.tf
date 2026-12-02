# ─────────────────────────────────────────────────────────────────────────────
# iac/variables.tf  —  BembaFarma V3
# ─────────────────────────────────────────────────────────────────────────────

variable "aws_region" {
  description = "Region de AWS para desplegar la infraestructura"
  type        = string
  default     = "us-east-1"
}

variable "prefix" {
  description = "Prefijo para los nombres de los recursos"
  type        = string
  default     = "bembafarma"
}

variable "environment" {
  description = "Ambiente de despliegue (dev, qa, prod)"
  type        = string
  default     = "dev"
}

variable "vpc_cidr" {
  description = "Rango CIDR para la VPC (10.20.0.0/16 candidato V3)"
  type        = string
  default     = "10.20.0.0/16"
}

variable "public_subnet_cidrs" {
  description = "CIDRs para subredes publicas (NAT Gateway)"
  type        = list(string)
  default     = ["10.20.0.0/24", "10.20.1.0/24"]
}

variable "private_subnet_cidrs" {
  description = "CIDRs para subredes privadas de computo (Lambdas, RDS Proxy)"
  type        = list(string)
  default     = ["10.20.16.0/20", "10.20.32.0/20"]
}

variable "data_subnet_cidrs" {
  description = "CIDRs para subredes privadas de datos (RDS, Redis) — sin ruta publica"
  type        = list(string)
  default     = ["10.20.64.0/24", "10.20.65.0/24"]
}

variable "log_retention_days" {
  description = "Dias de retencion para los logs de CloudWatch"
  type        = number
  default     = 365
}

variable "db_instance_class" {
  description = "Clase de instancia para PostgreSQL RDS"
  type        = string
  default     = "db.t3.medium"
}

variable "db_name" {
  description = "Nombre de la base de datos PostgreSQL"
  type        = string
  default     = "bembafarma"
}

variable "db_username" {
  description = "Usuario maestro de RDS (solo para bootstrap; proxy usa IAM)"
  type        = string
  default     = "bembaadmin"
  sensitive   = true
}

variable "db_password" {
  description = "Contrasena maestra de RDS (inyectar por TF_VAR_db_password en deploy)"
  type        = string
  sensitive   = true
}

variable "redis_node_type" {
  description = "Tipo de nodo para ElastiCache Redis"
  type        = string
  default     = "cache.t3.micro"
}

variable "lambda_reserved_concurrency" {
  description = "Concurrencia reservada por funcion Lambda (baja en dev para no exceder cuota de cuenta)"
  type        = number
  default     = 1
}

variable "enable_deletion_protection" {
  description = "Proteccion contra borrado en RDS, DynamoDB y Cognito (desactivar para destroy rapido en pruebas)"
  type        = bool
  default     = true
}

variable "alert_email" {
  description = "Correo electronico para alarmas SNS del equipo"
  type        = string
  default     = ""
}

variable "domain_name" {
  description = "Dominio principal (ej: bembafarma.com.pe). Dejar vacio si no hay Route 53"
  type        = string
  default     = ""
}
