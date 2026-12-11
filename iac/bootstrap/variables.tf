variable "aws_region" {
  description = "Region primaria de AWS donde vive el bucket de estado de Terraform."
  type        = string
  default     = "us-east-1"
}

variable "dr_region" {
  description = "Region secundaria de AWS para la copia recuperable del estado en produccion."
  type        = string
  default     = "us-west-2"
}

variable "prefix" {
  description = "Prefijo para los recursos del backend de Terraform."
  type        = string
  default     = "bembafarma"
}

variable "environment" {
  description = "Entorno de despliegue (dev, qa, prod)."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "qa", "prod"], var.environment)
    error_message = "environment debe ser dev, qa o prod."
  }
}

variable "state_bucket_name" {
  description = "Nombre explicito del bucket de estado. Si se deja vacio, se genera como <prefix>-<env>-tfstate-<account_id>."
  type        = string
  default     = ""
}

variable "enable_state_replication" {
  description = "Habilita replicacion S3 CRR del estado hacia us-west-2. Desactivado en demo/dev; activar en produccion."
  type        = bool
  default     = false
}

variable "enable_deletion_protection" {
  description = "Impide force_destroy sobre los buckets de estado y logs. Mantener true en produccion."
  type        = bool
  default     = true
}

variable "allowed_principal_arns" {
  description = "ARNs IAM/OIDC autorizados a leer/escribir el estado. Si esta vacio, el acceso queda restringido a politicas IAM de la propia cuenta y TLS obligatorio."
  type        = list(string)
  default     = []
}

variable "noncurrent_version_retention_days" {
  description = "Dias de retencion para versiones historicas del estado en S3 antes de expirar."
  type        = number
  default     = 90

  validation {
    condition     = var.noncurrent_version_retention_days >= 30 && var.noncurrent_version_retention_days == floor(var.noncurrent_version_retention_days)
    error_message = "noncurrent_version_retention_days debe ser un entero mayor o igual a 30."
  }
}
