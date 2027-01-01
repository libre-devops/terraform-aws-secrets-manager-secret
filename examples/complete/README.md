<!--
  Header for the complete example README. Edit this file, then run `just docs`
  (or ./Sort-LdoTerraform.ps1 -IncludeExamples) to regenerate the section between the markers.
  The example's main.tf is embedded into the README automatically (see .terraform-docs.yml).
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Complete example

Six secrets in a resource group: a value from the caller that never touches state, a value and a
binary value kept in state, and three generated values: a plain one, one encrypted with a key of
your own that carries a policy, and one copied to a second Region. A role holds the module's read
policy for the encrypted secret and nothing else, and whoever applies the example may assume it. The
environment comes from the Terraform workspace (`terraform.workspace`), not a variable. Run it with
`just e2e complete`, which applies the stack then always destroys it.

The secrets have `recovery_window_in_days = 0`, so that the example can be applied again: destroy
deletes them at once, with no way back. The KMS key stays pending deletion for 30 days, which costs
nothing.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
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
```

## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.62.0, < 7.0.0 |
| <a name="requirement_random"></a> [random](#requirement\_random) | >= 3.7.0, < 4.0.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.62.0, < 7.0.0 |
| <a name="provider_random"></a> [random](#provider\_random) | >= 3.7.0, < 4.0.0 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_iam_role"></a> [iam\_role](#module\_iam\_role) | libre-devops/iam-role/aws | ~> 6.0 |
| <a name="module_kms"></a> [kms](#module\_kms) | libre-devops/kms-key/aws | ~> 6.0 |
| <a name="module_rg"></a> [rg](#module\_rg) | libre-devops/resource-group/aws | ~> 6.0 |
| <a name="module_secrets"></a> [secrets](#module\_secrets) | ../../ | n/a |
| <a name="module_tags"></a> [tags](#module\_tags) | libre-devops/tags/aws | ~> 6.0 |

## Resources

| Name | Type |
| ---- | ---- |
| [random_password.shared](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/password) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_iam_session_context.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_session_context) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_deployed_branch"></a> [deployed\_branch](#input\_deployed\_branch) | Git branch the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_branch. | `string` | `""` | no |
| <a name="input_deployed_repo"></a> [deployed\_repo](#input\_deployed\_repo) | Repository URL the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_repo. | `string` | `""` | no |
| <a name="input_loc"></a> [loc](#input\_loc) | Outfix: short AWS region code used in resource names (for example euw2). | `string` | `"euw2"` | no |
| <a name="input_regions"></a> [regions](#input\_regions) | Map of short region codes to AWS region names. | `map(string)` | <pre>{<br/>  "eun1": "eu-north-1",<br/>  "euw1": "eu-west-1",<br/>  "euw2": "eu-west-2",<br/>  "use1": "us-east-1"<br/>}</pre> | no |
| <a name="input_replica_loc"></a> [replica\_loc](#input\_replica\_loc) | Short AWS region code of the Region the replicated secret is copied to. | `string` | `"euw1"` | no |
| <a name="input_short"></a> [short](#input\_short) | Infix: short product code used in resource names. | `string` | `"ldo"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_arns"></a> [arns](#output\_arns) | Map of secret name to ARN. |
| <a name="output_database_secret"></a> [database\_secret](#output\_database\_secret) | Name of a secret that the reader role cannot read. |
| <a name="output_encrypted_secret"></a> [encrypted\_secret](#output\_encrypted\_secret) | Name of the secret that the reader role reads. |
| <a name="output_read_policy_json_by_secret"></a> [read\_policy\_json\_by\_secret](#output\_read\_policy\_json\_by\_secret) | Map of secret name to the IAM policy of whoever reads that secret. |
| <a name="output_reader_role_name"></a> [reader\_role\_name](#output\_reader\_role\_name) | Name of the role that holds the read policy of the encrypted secret and nothing else. |
| <a name="output_replica_regions"></a> [replica\_regions](#output\_replica\_regions) | Map of secret name to the Regions it is copied to. |
| <a name="output_secrets"></a> [secrets](#output\_secrets) | Map of secret name to what was built, with no value. |
| <a name="output_version_ids"></a> [version\_ids](#output\_version\_ids) | Map of secret name to the id of the version Terraform wrote. |
<!-- END_TF_DOCS -->
