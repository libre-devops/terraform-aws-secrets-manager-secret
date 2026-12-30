<!--
  Keep the title and badges OUTSIDE the centered <div>: the Terraform Registry's markdown renderer
  does not parse markdown inside an HTML block, so a # heading or [![badge]] in the div renders as
  literal text on the registry. Only the logo (HTML) goes in the div.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="300">
    </picture>
  </a>
</div>

# Terraform AWS Secrets Manager Secret

Secrets Manager secrets keyed by name, with values kept out of Terraform state, the longest recovery window and no public policy.

[![CI](https://github.com/libre-devops/terraform-aws-secrets-manager-secret/actions/workflows/ci.yml/badge.svg)](https://github.com/libre-devops/terraform-aws-secrets-manager-secret/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/libre-devops/terraform-aws-secrets-manager-secret?sort=semver&label=release)](https://github.com/libre-devops/terraform-aws-secrets-manager-secret/releases/latest)
[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
[![License](https://img.shields.io/github/license/libre-devops/terraform-aws-secrets-manager-secret)](./LICENSE)

---

## Overview

Secrets Manager has no vault: a secret stands on its own in an account and Region. The key of the
`secrets` map is the secret's name, and a path in it (`ldo/dev/app/db-password`) is what groups
secrets and what IAM policies match on. Each secret is built with these defaults:

| Setting | Default | Why |
|---------|---------|-----|
| the value | written through `secret_string_wo` | A write-only argument is sent to AWS and never stored in the plan or the state, so reading the state does not give the secret away. |
| `recovery_window_in_days` | 30 | The longest AWS waits before a deleted secret is gone for good. |
| `block_public_policy` | true | AWS leaves it off. With it on, AWS refuses a policy on the secret that gives broad access. |
| `kms_key_id` | unset: the AWS managed key `aws/secretsmanager` | It costs nothing. Give a key of your own to decide who can decrypt, or to share the secret with another account. |

The `secrets` map holds no values. Each secret takes its value from one place:

| The value comes from | Input | Stored in state |
|----------------------|-------|-----------------|
| the module, which generates it | `generate = true` | no |
| you | `secret_values`, an ephemeral variable | no |
| you, and it is in state already | `secret_values_in_state` | yes |
| you, and it is binary | `secret_binaries_in_state`, base64 encoded | yes: the provider has no write-only argument for a binary value |
| rotation, or another writer | `write_value = false` | nothing is written |

Terraform cannot see a write-only value change, so raise `secret_string_wo_version` to write it
again; a generated secret then gets a new value. When rotation or anyone else puts a newer value in
the secret, the module leaves it alone: it writes again only when that number goes up.

The outputs are maps by secret name. `arns` is what other modules and IAM policies take as the
secret; `version_ids`, `kms_key_ids`, `replica_regions`, `rotation_enabled`, `regions` and `tags`
describe the secrets, and `secrets` holds all of it. No output carries a value.

### Policy, replicas and rotation

IAM decides who reads a secret. `policy_statements` puts a policy on the secret itself, for what IAM
cannot grant on its own, such as a role in another account (which also needs `kms_key_id`: the AWS
managed key cannot be used from another account). `policy` takes the whole policy as JSON instead.

`replicas` copies a secret to other Regions, and `rotation` turns on automatic rotation by a Lambda
function that exists already. The module does not create the function.

### Cost

A secret costs $0.40 a month, charged by the hour, and $0.05 for every 10,000 API calls. A secret
that is scheduled for deletion costs nothing, and neither does the AWS managed key; a key of your
own is charged as any KMS key. See
[AWS Secrets Manager pricing](https://aws.amazon.com/secrets-manager/pricing/), which also covers
replicas.

### Deleting a secret

`terraform destroy` schedules a secret for deletion. For `recovery_window_in_days` it stays in the
account: its value cannot be read, it is not charged, and its name cannot be given to a new secret.
To bring it back in that time:

```bash
aws secretsmanager restore-secret --secret-id <name>
```

`recovery_window_in_days = 0` deletes at once with no way back, which frees the name. The examples
use it so that they can be applied again.

## Azure equivalent

| Azure | AWS | Notes |
|-------|-----|-------|
| Azure Key Vault (secrets) | AWS Secrets Manager | A Key Vault secret lives in a vault, which holds the access model, the network rules and the soft delete settings. A Secrets Manager secret stands on its own, with IAM, an optional policy of its own, and its own wait before deletion: 7 to 30 days, or none, where Key Vault keeps a deleted secret for 7 to 90. Secrets Manager can also rotate a secret and copy it to other Regions. |
| Azure Key Vault (the vault) | None | There is nothing to create before the first secret. A path in the secret's name does the grouping. |
| Azure Key Vault (keys) | AWS KMS | Not in this module. `kms_key_id` takes a key that exists: see [terraform-aws-kms-key](https://github.com/libre-devops/terraform-aws-kms-key). |
| Azure Key Vault (certificates) | AWS Certificate Manager | Not in this module. |
| Azure App Configuration | AWS Systems Manager Parameter Store | Not in this module. |

Libre DevOps Azure module: [terraform-azurerm-keyvault-secret](https://github.com/libre-devops/terraform-azurerm-keyvault-secret).

## Usage

```hcl
module "secrets" {
  source  = "libre-devops/secrets-manager-secret/aws"
  version = "~> 6.0"

  tags = module.rg.tags[local.rg_name]

  # Ephemeral: used during the run, never stored.
  secret_values = {
    (local.database_secret_name) = ephemeral.random_password.database.result
  }

  secrets = {
    (local.database_secret_name) = {}
    (local.api_key_secret_name)  = { generate = true }
  }
}

# The secret's ARN is what the next module takes.
module "next" {
  source = "libre-devops/<module>/aws"

  secret_arn = module.secrets.arns[local.database_secret_name]
  tags       = module.rg.tags[local.rg_name]
}
```

A secret that a role in another account reads needs a key of your own and a statement for that
role:

```hcl
  secrets = {
    (local.shared_secret_name) = {
      generate   = true
      kms_key_id = module.kms.arns[local.key_name]

      policy_statements = [{
        sid        = "ReadFromTheOtherAccount"
        actions    = ["secretsmanager:GetSecretValue"]
        principals = [{ type = "AWS", identifiers = [var.reader_role_arn] }]
      }]
    }
  }
```

## Examples

- [`examples/minimal`](./examples/minimal) - one generated secret, required inputs only.
- [`examples/complete`](./examples/complete) - every way to give a value, a key of your own, a
  policy on a secret and a replica, in a resource group.

## Terraform policy

[`policies`](./policies) holds [Terraform policies](https://developer.hashicorp.com/terraform/policy) for
the resources this module manages. In an HCP Terraform or Terraform Enterprise policy set they check
every plan, whichever module or resource block a resource comes from.

| Policy | Resource | What it asks for |
|--------|----------|------------------|
| `value_kept_out_of_state` | `aws_secretsmanager_secret_version` | Use `secret_string_wo` and `secret_string_wo_version` instead of `secret_string` or `secret_binary`, so that the value is not stored in Terraform state. |
| `recovery_window_30_days` | `aws_secretsmanager_secret` | Set `recovery_window_in_days` to 30, so that there is as long as AWS allows to notice a deleted secret and restore it. |
| `public_policy_blocked` | `aws_secretsmanager_secret_policy` | Set `block_public_policy` to true, so that AWS refuses a policy that gives broad access to the secret. |

They warn and never stop a run, and the module works the same without them. To use them, copy the
folder at a release tag into the repository behind your policy set, and raise `enforcement_level` on
the ones that should stop a run. They need Terraform 1.17 or later. `just policy` checks them with
[`tfpolicy`](https://developer.hashicorp.com/terraform/policy/install), and the
[Terraform policy standards](https://libredevops.org/docs/documents/terraform-policy-standards) say how
they are written.

## Developing

Local work needs **PowerShell 7+** and **[`just`](https://github.com/casey/just)**, because the recipes
wrap the [LibreDevOpsHelpers](https://www.powershellgallery.com/packages/LibreDevOpsHelpers)
PowerShell module (the same engine the `libre-devops/terraform-aws` action runs in CI). Install
just with `brew install just`, or `uv tool add rust-just` then `uv run just <recipe>`.

Run `just` to list recipes: `just update-ldo-pwsh` (install or force-update LibreDevOpsHelpers from
PSGallery), `just validate`, `just scan` (Trivy only), `just pwsh-analyze` (PSScriptAnalyzer only),
`just schema-coverage` (every provider argument and block exposed; needs uv), `just plan`,
`just apply`, `just destroy`, `just e2e`, `just test`, `just policy` (the Terraform policies and
their tests; needs tfpolicy), and `just docs` (the plan/apply/destroy
recipes mirror the action; `just e2e` applies an example then always destroys it, defaulting to
`minimal`, so nothing is left running). Releasing is also `just`:
`just increment-release [patch|minor|major]` bumps, tags, and publishes a GitHub release, and the
Terraform Registry picks up the tag.

## Security scan exceptions

This module is scanned with [Trivy](https://github.com/aquasecurity/trivy); HIGH and CRITICAL
findings fail the build. Any waiver is a deliberate, reviewed decision, never a way to quiet a
finding that should be fixed. Waivers live in [`.trivyignore.yaml`](./.trivyignore.yaml) (the
machine-applied source of truth, passed to Trivy with `--ignorefile`) and are mirrored in the table
below so the reason is auditable.

| Trivy ID | Resource | Finding | Justification |
|----------|----------|---------|---------------|
| _None_   |          |         |               |

To add an exception: add an entry to `.trivyignore.yaml` (`id`, optional `paths` to scope it, and a
`statement` recording why), then add a matching row here. Both the file and this table are reviewed
in the pull request.

## Reference

The Requirements, Providers, Inputs, Outputs, and Resources below are generated by `terraform-docs`.
