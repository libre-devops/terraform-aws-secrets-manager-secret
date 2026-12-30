terraform {
  required_version = ">= 1.17.0, < 2.0.0"

  required_providers {
    # 6.62.0 is the first aws provider with every argument this module sets: type and the external
    # rotation arguments came in 6.57.1, and rotation_enabled could be set from 6.62.0.
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.62.0, < 7.0.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.7.0, < 4.0.0"
    }
  }
}
