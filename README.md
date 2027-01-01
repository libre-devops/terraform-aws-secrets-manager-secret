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
describe the secrets, and `secrets` holds all of it. `read_policy_json` and
`read_policy_json_by_secret` are the IAM policies of [who can read a secret](#who-can-read-a-secret).
No output carries a value.

### Who can read a secret

`read_policy_json` is an IAM policy that lets its holder read every secret of the module call and
nothing else, and `read_policy_json_by_secret` has a policy for each secret. Give one to a role in the
secret's account as an inline policy, as in [Usage](#usage), and it can read the secret.

- It allows `secretsmanager:GetSecretValue`, which also reads
  [the earlier versions](https://docs.aws.amazon.com/secretsmanager/latest/apireference/API_GetSecretValue.html)
  that the secret still has, and `secretsmanager:DescribeSecret`, which gives the secret's details and no
  value. The caching clients [need both](https://docs.aws.amazon.com/secretsmanager/latest/userguide/retrieving-secrets_cache-python.html).
- For a key of your own it allows [`kms:Decrypt`](https://docs.aws.amazon.com/secretsmanager/latest/userguide/auth-and-access_iam-policies.html),
  [through Secrets Manager only](https://docs.aws.amazon.com/secretsmanager/latest/userguide/security-encryption.html#security-encryption-authz).
  The key's policy has to leave access to IAM, as that of
  [terraform-aws-kms-key](https://github.com/libre-devops/terraform-aws-kms-key) does. The AWS managed
  key needs no statement: it [lets every user of the account](https://docs.aws.amazon.com/secretsmanager/latest/userguide/security-encryption.html#security-encryption-policies)
  decrypt through Secrets Manager.
- It leaves out `secretsmanager:ListSecrets` and `secretsmanager:BatchGetSecretValue`, which
  [cannot be held to one secret](https://docs.aws.amazon.com/service-authorization/latest/reference/list_awssecretsmanager.html).
- It names each secret by its full ARN. AWS
  [ends that with six characters of its own](https://docs.aws.amazon.com/secretsmanager/latest/userguide/auth-and-access_iam-policies.html#auth-and-access_examples_wildcard),
  so the policy is known after the first apply, and a secret made again under the same name is a
  different one to it.
- It does not cover the copies of a secret in other Regions, which
  [have ARNs of their own](https://docs.aws.amazon.com/secretsmanager/latest/userguide/replicate-secrets.html).
- Give `kms_key_id` as the key's ARN. An IAM policy
  [cannot name a key by its alias](https://docs.aws.amazon.com/kms/latest/developerguide/alias-authorization.html),
  so for an alias the policy allows whichever key has that alias at the time.
- A role takes [10,240 characters](https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_iam-quotas.html)
  of inline policy. Give a role that reads a few of many secrets the policies `_by_secret`.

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
| Key Vault Secrets User role assignment | An IAM policy on the reader's role | `read_policy_json` and `read_policy_json_by_secret`. |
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

A role that reads the secret, here with
[terraform-aws-iam-role](https://github.com/libre-devops/terraform-aws-iam-role):

```hcl
      inline_policies = {
        read-secret = { json = module.secrets.read_policy_json_by_secret[local.database_secret_name] }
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
  policy on a secret, a role that reads that secret, and a replica, in a resource group.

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

<!-- BEGIN_TF_DOCS -->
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

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [aws_secretsmanager_secret.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/secretsmanager_secret) | resource |
| [aws_secretsmanager_secret_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/secretsmanager_secret_policy) | resource |
| [aws_secretsmanager_secret_rotation.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/secretsmanager_secret_rotation) | resource |
| [aws_secretsmanager_secret_version.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/secretsmanager_secret_version) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_region"></a> [region](#input\_region) | Region to create the secrets in. Unset means the provider's region. | `string` | `null` | no |
| <a name="input_secret_binaries_in_state"></a> [secret\_binaries\_in\_state](#input\_secret\_binaries\_in\_state) | Binary values, base64 encoded, keyed by the same secret name used in secrets. They are written<br/>through the provider's secret\_binary argument and kept in Terraform state (marked sensitive):<br/>the provider has no write-only argument for a binary value. Anyone who can read the state can<br/>read them. | `map(string)` | `{}` | no |
| <a name="input_secret_values"></a> [secret\_values](#input\_secret\_values) | The values that stay out of state, keyed by the same secret name used in secrets. This is the<br/>default way to give a value. The variable is ephemeral: its values are used only during the<br/>run, written through the provider's write-only secret\_string\_wo, and never stored in the plan<br/>or the state. Give it from an ephemeral source (an ephemeral variable or resource). A name goes<br/>in this map, in secret\_values\_in\_state or in secret\_binaries\_in\_state, never in two of them. | `map(string)` | `{}` | no |
| <a name="input_secret_values_in_state"></a> [secret\_values\_in\_state](#input\_secret\_values\_in\_state) | Values written through the provider's secret\_string argument instead, so they are kept in<br/>Terraform state (marked sensitive), keyed by the same secret name used in secrets. Anyone who<br/>can read the state can read them. In return Terraform follows the value: a change here is<br/>planned and written as a new version with no secret\_string\_wo\_version bump. Use it for a value<br/>that is in state already (a key or connection string taken from another resource), where<br/>keeping it out of this state gains nothing; use secret\_values otherwise. | `map(string)` | `{}` | no |
| <a name="input_secrets"></a> [secrets](#input\_secrets) | Secrets to create, keyed by secret name. Secrets Manager has no vault: a secret stands on its<br/>    own in an account and Region, so a path in the name (ldo/dev/app/db-password) is what groups<br/>    secrets, and IAM policies can match on it. A name takes 1 to 512 letters, digits and /\_+=.@-<br/>    characters. AWS adds a hyphen and six characters to the name in the ARN, so a name that itself<br/>    ends with a hyphen and six characters (db-secret) can confuse a look up by partial ARN. The<br/>    arns output is always the full ARN.<br/><br/>    Secure defaults: a value is written through a write-only argument and never stored in state,<br/>    the recovery window is the longest AWS allows (recovery\_window\_in\_days = 30; 0 deletes at once<br/>    with no way back, 7 to 30 waits), and block\_public\_policy = true, so AWS refuses a policy on<br/>    the secret that would give broad access.<br/><br/>    VALUE: this map holds no values. Each secret takes its value from one place:<br/>    - generate = true: the module makes it with an ephemeral random\_password (never stored).<br/>      length, special, override\_special and the min\_ counts shape it.<br/>    - secret\_values: your value, write-only, never stored. This is the default.<br/>    - secret\_values\_in\_state or secret\_binaries\_in\_state: your value, kept in state.<br/>    - write\_value = false: no value from Terraform, for a secret that rotation or another writer<br/>      fills.<br/>    A write-only value is not tracked, so Terraform cannot see it change: raise<br/>    secret\_string\_wo\_version to write it again (a generated secret gets a new value). It starts at<br/>    1 and must be left unset for a value kept in state. version\_stages sets the staging labels of<br/>    the version; unset, AWS moves AWSCURRENT to it.<br/><br/>    kms\_key\_id is the key that encrypts the secret; unset, AWS uses its own key aws/secretsmanager.<br/>    replicas copies the secret to other Regions, keyed by Region, each with its own kms\_key\_id;<br/>    force\_overwrite\_replica\_secret replaces a secret of the same name found there. type names the<br/>    partner that holds a managed external secret, and cannot change after the secret is made.<br/><br/>    POLICY: IAM decides who reads a secret. policy\_statements puts a policy on the secret itself,<br/>    for what IAM cannot grant on its own, such as another account. Each statement takes actions<br/>and principals, with optional sid, effect (Allow), resources (["*"], which in a policy on a<br/>    secret means this secret) and conditions. A principal has a type (AWS, Service, Federated or<br/>    CanonicalUser) and identifiers; type * with identifiers ["*"] is everyone, for a Deny. policy takes the whole policy as a JSON string<br/>    instead; whether it is set must be known at plan, so use policy\_statements for a policy that<br/>    names something made in the same apply.<br/><br/>    ROTATION: rotation turns on automatic rotation. Give rotation\_lambda\_arn (a function that<br/>    exists; the module does not create it) and a schedule, automatically\_after\_days or<br/>    schedule\_expression (cron() or rate()), with an optional duration for the window (such as 3h).<br/>    rotate\_immediately = false waits for the first window. rotation\_enabled = false switches off<br/>    rotation on a secret that AWS manages and takes no schedule. external\_secret\_rotation\_role\_arn<br/>    and external\_secret\_rotation\_metadata are for a managed external secret.<br/><br/>    tags are added to the module's tags. | <pre>map(object({<br/>    description = optional(string)<br/>    kms_key_id  = optional(string)<br/>    type        = optional(string)<br/><br/>    recovery_window_in_days        = optional(number, 30)<br/>    force_overwrite_replica_secret = optional(bool, false)<br/><br/>    replicas = optional(map(object({<br/>      kms_key_id = optional(string)<br/>    })), {})<br/><br/>    # Where the value comes from. The value itself is never given here.<br/>    write_value              = optional(bool, true)<br/>    secret_string_wo_version = optional(number)<br/>    version_stages           = optional(set(string))<br/><br/>    # Used only when generate = true.<br/>    generate         = optional(bool, false)<br/>    length           = optional(number, 32)<br/>    special          = optional(bool, true)<br/>    override_special = optional(string)<br/>    min_lower        = optional(number, 0)<br/>    min_upper        = optional(number, 0)<br/>    min_numeric      = optional(number, 0)<br/>    min_special      = optional(number, 0)<br/><br/>    policy = optional(string)<br/>    policy_statements = optional(list(object({<br/>      sid       = optional(string)<br/>      effect    = optional(string, "Allow")<br/>      actions   = list(string)<br/>      resources = optional(list(string), ["*"])<br/>      principals = list(object({<br/>        type        = string<br/>        identifiers = list(string)<br/>      }))<br/>      conditions = optional(list(object({<br/>        test     = string<br/>        variable = string<br/>        values   = list(string)<br/>      })), [])<br/>    })), [])<br/>    block_public_policy = optional(bool, true)<br/><br/>    rotation = optional(object({<br/>      rotation_enabled         = optional(bool)<br/>      rotation_lambda_arn      = optional(string)<br/>      rotate_immediately       = optional(bool, true)<br/>      automatically_after_days = optional(number)<br/>      schedule_expression      = optional(string)<br/>      duration                 = optional(string)<br/><br/>      external_secret_rotation_role_arn = optional(string)<br/>      external_secret_rotation_metadata = optional(map(string), {})<br/>    }))<br/><br/>    tags = optional(map(string), {})<br/>  }))</pre> | `{}` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags to apply to the secrets. | `map(string)` | `{}` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_arns"></a> [arns](#output\_arns) | Map of secret name to ARN. This is what other modules and IAM policies take as the secret. |
| <a name="output_kms_key_ids"></a> [kms\_key\_ids](#output\_kms\_key\_ids) | Map of secret name to the KMS key that encrypts it. Null means the AWS managed key aws/secretsmanager. |
| <a name="output_read_policy_json"></a> [read\_policy\_json](#output\_read\_policy\_json) | IAM policy, as JSON, that lets its holder read every secret of this module, its value and its details, and decrypt with their customer keys through Secrets Manager. It does not list, write or rotate secrets, and does not cover replicas. Known after the first apply, because AWS ends a secret's ARN with six characters of its own. Null without secrets. |
| <a name="output_read_policy_json_by_secret"></a> [read\_policy\_json\_by\_secret](#output\_read\_policy\_json\_by\_secret) | Map of secret name to an IAM policy, as JSON, that lets its holder read that secret only. Known after the first apply. |
| <a name="output_regions"></a> [regions](#output\_regions) | Map of secret name to the Region the secret is in. |
| <a name="output_replica_regions"></a> [replica\_regions](#output\_replica\_regions) | Map of secret name to the Regions it is copied to. |
| <a name="output_rotation_enabled"></a> [rotation\_enabled](#output\_rotation\_enabled) | Map of secret name to whether automatic rotation is on, for the secrets given a rotation. |
| <a name="output_secrets"></a> [secrets](#output\_secrets) | Map of secret name to what was built, with no value: arn, name, description, kms\_key\_id, region, recovery\_window\_in\_days, replica\_regions, type, whether it has a policy and a rotation, version\_id, secret\_string\_wo\_version (null for a value kept in state) and value\_in\_state. |
| <a name="output_tags"></a> [tags](#output\_tags) | Map of secret name to the tags on the secret. |
| <a name="output_version_ids"></a> [version\_ids](#output\_version\_ids) | Map of secret name to the id of the version Terraform wrote, for the secrets Terraform gives a value. |
<!-- END_TF_DOCS -->
