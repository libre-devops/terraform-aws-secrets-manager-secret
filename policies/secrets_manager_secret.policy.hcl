# The secure defaults of this module's Secrets Manager secrets. In an HCP Terraform or Terraform Enterprise policy
# set they check every secret, secret version and secret policy in a plan, whichever module or resource block it
# comes from.
policy {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.62.0, < 7.0.0"
    }
  }
}

resource_policy "aws_secretsmanager_secret_version" "value_kept_out_of_state" {
  enforcement_level = "advisory"

  enforce {
    # A plan never shows secret_string_wo. The provider takes secret_string_wo_version only with it, and never with
    # secret_string or secret_binary, so a version number says that the value is write-only.
    condition     = attrs.secret_string_wo_version != null
    error_message = "Use secret_string_wo and secret_string_wo_version instead of secret_string or secret_binary (secret_values or generate in the Libre DevOps module), so that the value is not stored in Terraform state. Ignore this if the value is in state anyway, or is binary."
  }
}

resource_policy "aws_secretsmanager_secret" "recovery_window_30_days" {
  enforcement_level = "advisory"

  enforce {
    # AWS waits 30 days when the argument is left out.
    condition     = attrs.recovery_window_in_days == null || attrs.recovery_window_in_days == 30
    error_message = "Set recovery_window_in_days to 30, so that there is as long as AWS allows to notice a deleted secret and restore it. Ignore this for a test secret you mean to throw away."
  }
}

resource_policy "aws_secretsmanager_secret_policy" "public_policy_blocked" {
  enforcement_level = "advisory"

  enforce {
    # AWS does not block a public policy when the argument is left out.
    condition     = attrs.block_public_policy == true
    error_message = "Set block_public_policy to true, so that AWS refuses a policy that gives broad access to the secret."
  }
}
