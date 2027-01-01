data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

# The role or user Terraform is running as, without the session's name: who may assume the reader
# below.
data "aws_iam_session_context" "current" {
  arn = data.aws_caller_identity.current.arn
}

locals {
  region         = lookup(var.regions, var.loc, "eu-west-2")
  replica_region = lookup(var.regions, var.replica_loc, "eu-west-1")

  rg_name     = "rg-${var.short}-${var.loc}-${terraform.workspace}-secrets-001"
  key_name    = "kms-${var.short}-${var.loc}-${terraform.workspace}-secrets-001"
  reader_role = "role-${var.short}-${terraform.workspace}-secrets-read"

  # Secrets Manager has no vault, so a path in the name groups the secrets.
  path = "${var.short}/${terraform.workspace}/secrets-complete"
}

# Tags first, then the resource group whose tags put the secrets in it.
module "tags" {
  source  = "libre-devops/tags/aws"
  version = "~> 6.0"

  environment = "prd"
  cost_centre = "1888/67"
  owner       = "platform@example.com"

  deployed_branch = var.deployed_branch
  deployed_repo   = var.deployed_repo

  additional_tags = {
    Application = "terraform-aws-secrets-manager-secret"
    ManagedBy   = "Terraform"
  }
}

module "rg" {
  source  = "libre-devops/resource-group/aws"
  version = "~> 6.0"

  region = local.region
  tags   = module.tags.tags

  resource_groups = {
    (local.rg_name) = {
      description = "The secrets of the terraform-aws-secrets-manager-secret complete example."
    }
  }
}

# A key of your own, for the one secret that asks for it. The others are encrypted with the AWS
# managed key aws/secretsmanager, which costs nothing.
module "kms" {
  source  = "libre-devops/kms-key/aws"
  version = "~> 6.0"

  region = local.region
  tags   = module.rg.tags[local.rg_name]

  kms_keys = {
    (local.key_name) = {
      description = "Secrets of ${var.short} in ${terraform.workspace}."
    }
  }
}

# A value from the caller that never touches state. Any ephemeral source does: an ephemeral
# variable, or another ephemeral resource.
ephemeral "random_password" "database" {
  length  = 40
  special = false
}

# A value that is in this stack's state already: a managed random_password keeps its result there.
resource "random_password" "shared" {
  length  = 40
  special = true
}

# Complete call: every way to give a value, a key of your own, a policy on a secret and a replica.
# Every secret here has recovery_window_in_days = 0, only so that the example can be applied,
# destroyed and applied again: a deleted secret keeps its name for the recovery window. Leave it
# out to keep the 30 days.
module "secrets" {
  source = "../../"

  region = local.region
  tags   = module.rg.tags[local.rg_name]

  # Ephemeral, never stored. Keyed by the same name as the entry in secrets.
  secret_values = {
    "${local.path}/database" = jsonencode({
      username = "app"
      password = ephemeral.random_password.database.result
    })
  }

  # Kept in state (sensitive) and followed by Terraform, for a value that is in state already.
  secret_values_in_state = {
    "${local.path}/shared-key" = random_password.shared.result
  }

  # Binary values, base64 encoded, are kept in state too: the provider has no write-only argument
  # for them.
  secret_binaries_in_state = {
    "${local.path}/keystore" = base64encode("Stands in for a keystore file.")
  }

  secrets = {
    # A value from the caller (secret_values): a JSON document, as a database secret usually is.
    "${local.path}/database" = {
      description             = "Database sign-in for ${var.short} in ${terraform.workspace}."
      recovery_window_in_days = 0
      tags                    = { Component = "database" }
    }

    # A value kept in state (secret_values_in_state). It takes no secret_string_wo_version:
    # Terraform sees a change to this value itself.
    "${local.path}/shared-key" = {
      recovery_window_in_days = 0
    }

    # A binary value (secret_binaries_in_state).
    "${local.path}/keystore" = {
      recovery_window_in_days = 0
    }

    # A generated value, letters and digits only, written a second time: raise
    # secret_string_wo_version again for a new one.
    "${local.path}/api-key" = {
      generate                 = true
      length                   = 48
      special                  = false
      secret_string_wo_version = 2
      recovery_window_in_days  = 0
    }

    # A generated value with every control, encrypted with a key of your own, and a policy on the
    # secret itself. The account's root stands in for what such a policy is for: a role in another
    # account, which IAM in this account cannot grant. AWS refuses the policy if it is public.
    "${local.path}/encrypted" = {
      description             = "Encrypted with ${local.key_name}."
      kms_key_id              = module.kms.arns[local.key_name]
      recovery_window_in_days = 0

      generate         = true
      length           = 24
      min_lower        = 4
      min_upper        = 4
      min_numeric      = 4
      min_special      = 4
      override_special = "!#$%&*-_=+"

      policy_statements = [{
        sid     = "ReadFromTheAccount"
        actions = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]

        principals = [{
          type        = "AWS"
          identifiers = ["arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root"]
        }]
      }]
    }

    # A generated value copied to a second Region, where the AWS managed key encrypts it.
    "${local.path}/replicated" = {
      generate                = true
      recovery_window_in_days = 0

      replicas = {
        (local.replica_region) = {}
      }
    }
  }
}

# A role that holds the read policy of the encrypted secret and nothing else, which is all that a
# workload needs to read it. Whoever runs this apply may assume it. The self-test does, to show that
# the policy is enough and lets through nothing else.
module "iam_role" {
  source  = "libre-devops/iam-role/aws"
  version = "~> 6.0"

  tags = module.rg.tags[local.rg_name]

  roles = {
    (local.reader_role) = {
      description     = "Reads ${local.path}/encrypted, and nothing else."
      trust           = { aws_principals = [data.aws_iam_session_context.current.issuer_arn] }
      inline_policies = { read-secret = { json = module.secrets.read_policy_json_by_secret["${local.path}/encrypted"] } }
    }
  }
}
