terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # Este modulo bootstrap utiliza deliberadamente estado local (sin backend "s3").
  # Su estado (terraform.tfstate) no pertenece al stack de la aplicacion (iac/)
  # y debe resguardarse cifrado fuera del repositorio (ver iac/bootstrap/README.md).
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "bembafarma"
      Environment = var.environment
      Layer       = "terraform-bootstrap"
      ManagedBy   = "Terraform"
    }
  }
}

provider "aws" {
  alias  = "dr"
  region = var.dr_region

  default_tags {
    tags = {
      Project     = "bembafarma"
      Environment = var.environment
      Layer       = "terraform-bootstrap-dr"
      ManagedBy   = "Terraform"
    }
  }
}
