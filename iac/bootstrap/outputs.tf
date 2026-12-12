output "state_bucket_name" {
  description = "Nombre del bucket S3 primario para el estado remoto de Terraform."
  value       = aws_s3_bucket.tfstate.bucket
}

output "state_bucket_arn" {
  description = "ARN del bucket S3 primario de estado."
  value       = aws_s3_bucket.tfstate.arn
}

output "state_kms_key_arn" {
  description = "ARN de la clave KMS que cifra el estado remoto en la region primaria."
  value       = aws_kms_key.tfstate.arn
}

output "dr_state_bucket_name" {
  description = "Nombre del bucket S3 replica del estado en la region secundaria (solo cuando enable_state_replication=true)."
  value       = var.enable_state_replication ? aws_s3_bucket.tfstate_dr[0].bucket : null
}

output "dr_state_kms_key_arn" {
  description = "ARN de la clave KMS DR del estado (solo cuando enable_state_replication=true)."
  value       = var.enable_state_replication ? aws_kms_key.tfstate_dr[0].arn : null
}

output "backend_hcl_template" {
  description = "Plantilla lista para configurar iac/backend.hcl con bloqueo nativo S3."
  value       = <<-EOT
    bucket       = "${aws_s3_bucket.tfstate.bucket}"
    key          = "${var.prefix}/${var.environment}/terraform.tfstate"
    region       = "${var.aws_region}"
    encrypt      = true
    kms_key_id   = "${aws_kms_key.tfstate.arn}"
    use_lockfile = true
  EOT
}
