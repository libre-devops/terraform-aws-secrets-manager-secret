# Secrets Manager secrets keyed by name, with secure defaults: a value is written through a
# write-only argument and never reaches Terraform state, the recovery window is the longest AWS
# allows (30 days), and AWS refuses a policy on the secret that would give broad access.
#
# A secret takes its value from one place: generate (an ephemeral random_password), secret_values
# (ephemeral), secret_values_in_state or secret_binaries_in_state (kept in state), or nowhere here
# (write_value = false), for a secret that rotation or another writer fills.
#
# The module also writes the IAM policy that lets a reader read these secrets and nothing else.

# The partition and the Region are in the provider already. The account id is asked of AWS.
data "aws_partition" "current" {}

data "aws_region" "current" {
  region = var.region
}

data "aws_caller_identity" "current" {}

locals {
  # Only the values are secret, so the names are unmarked: left sensitive, they would mark every
  # output that reads them.
  in_state        = toset(nonsensitive(keys(var.secret_values_in_state)))
  binary_in_state = toset(nonsensitive(keys(var.secret_binaries_in_state)))

  # The secrets whose value goes through the write-only argument: generated, or from secret_values.
  write_only = {
    for name, s in var.secrets : name => s.write_value && !contains(local.in_state, name) && !contains(local.binary_in_state, name)
  }

  # Secrets whose policy the module writes from policy_statements.
  built_policies = {
    for name, s in var.secrets : name => jsonencode({
      Version = "2012-10-17"
      Statement = [
        for statement in s.policy_statements : merge(
          statement.sid == null ? {} : { Sid = statement.sid },
          { Effect = statement.effect },
          # IAM writes "everyone" as the string "*", not as a kind of principal.
          anytrue([for p in statement.principals : p.type == "*"]) ? { Principal = "*" } : {},
          anytrue([for p in statement.principals : p.type == "*"]) ? {} : {
            Principal = {
              for type in distinct(statement.principals[*].type) : type => flatten([for p in statement.principals : p.identifiers if p.type == type])
            }
          },
          {
            Action   = statement.actions
            Resource = statement.resources
          },
          length(statement.conditions) == 0 ? {} : {
            Condition = {
              for test in distinct(statement.conditions[*].test) : test => {
                for variable, values in { for c in statement.conditions : c.variable => c.values... if c.test == test } : variable => flatten(values)
              }
            }
          }
        )
      ]
    }) if length(s.policy_statements) > 0
  }

  # The customer key of each secret as an ARN, in a list that is empty without one. The AWS managed
  # key lets every identity in the account decrypt through Secrets Manager.
  kms_arn_prefix = "arn:${data.aws_partition.current.partition}:kms:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:"
  customer_keys = {
    for name, s in var.secrets : name => [
      for key in s.kms_key_id == null ? [] : [s.kms_key_id] :
      startswith(key, "arn:") ? key : "${local.kms_arn_prefix}${startswith(key, "alias/") ? key : "key/${key}"}"
      if !endswith(key, "alias/aws/secretsmanager")
    ]
  }

  # The secrets in each read policy: one policy for each secret, and * for all of them, which no
  # secret can be called.
  read_secrets = merge(
    { "*" = keys(var.secrets) },
    { for name in keys(var.secrets) : name => [name] }
  )
  read_keys           = { for policy, names in local.read_secrets : policy => distinct(flatten([for name in names : local.customer_keys[name]])) }
  via_secrets_manager = { "kms:ViaService" = "secretsmanager.${data.aws_region.current.region}.amazonaws.com" }

  # The ARNs are the provider's: AWS ends each with six characters of its own. jsonencode is never
  # null, even when an ARN is not known until apply, so another module can tell at plan that it was
  # given a policy.
  read_policies = {
    for policy, names in local.read_secrets : policy => jsonencode({
      Version = "2012-10-17"
      Statement = concat(
        [{
          Sid      = "ReadSecrets"
          Effect   = "Allow"
          Action   = ["secretsmanager:DescribeSecret", "secretsmanager:GetSecretValue"]
          Resource = [for name in names : aws_secretsmanager_secret.this[name].arn]
        }],
        [
          for keys in [[for key in local.read_keys[policy] : key if strcontains(key, ":key/")]] : {
            Sid       = "DecryptSecrets"
            Effect    = "Allow"
            Action    = ["kms:Decrypt"]
            Resource  = keys
            Condition = { StringEquals = local.via_secrets_manager }
          } if length(keys) > 0
        ],
        # A policy cannot name a key by its alias, so this one asks for a key that has the alias.
        [
          for aliases in [[for key in local.read_keys[policy] : key if strcontains(key, ":alias/")]] : {
            Sid      = "DecryptSecretsByAlias"
            Effect   = "Allow"
            Action   = ["kms:Decrypt"]
            Resource = distinct([for alias in aliases : replace(alias, "/:alias/.*$/", ":key/*")])
            Condition = {
              StringEquals               = local.via_secrets_manager
              "ForAnyValue:StringEquals" = { "kms:ResourceAliases" = distinct([for alias in aliases : regex("alias/.*$", alias)]) }
            }
          } if length(aliases) > 0
        ]
      )
    })
  }
}

# Opened during the run and never written to state, so a generated value exists only in the secret.
ephemeral "random_password" "this" {
  for_each = { for name, s in var.secrets : name => s if s.generate }

  length           = each.value.length
  special          = each.value.special
  override_special = each.value.override_special
  min_lower        = each.value.min_lower
  min_upper        = each.value.min_upper
  min_numeric      = each.value.min_numeric
  min_special      = each.value.min_special
}

# name_prefix is left out: the map key is the secret's name, always given in full. policy is left
# out too: aws_secretsmanager_secret_policy sets it, and can refuse a public one.
resource "aws_secretsmanager_secret" "this" {
  for_each = var.secrets

  region = var.region
  tags   = merge(var.tags, each.value.tags)

  name        = each.key
  description = each.value.description
  type        = each.value.type
  kms_key_id  = each.value.kms_key_id

  recovery_window_in_days        = each.value.recovery_window_in_days
  force_overwrite_replica_secret = each.value.force_overwrite_replica_secret

  dynamic "replica" {
    for_each = each.value.replicas

    content {
      region     = replica.key
      kms_key_id = replica.value.kms_key_id
    }
  }
}

# The provider takes one of secret_string_wo, secret_string and secret_binary, and
# secret_string_wo_version only with the first. A conditional evaluates only the branch it takes,
# so a name missing from the other maps is never read.
resource "aws_secretsmanager_secret_version" "this" {
  for_each = { for name, s in var.secrets : name => s if s.write_value }

  region    = var.region
  secret_id = aws_secretsmanager_secret.this[each.key].id

  secret_string_wo         = local.write_only[each.key] ? (each.value.generate ? ephemeral.random_password.this[each.key].result : lookup(var.secret_values, each.key, null)) : null
  secret_string_wo_version = local.write_only[each.key] ? coalesce(each.value.secret_string_wo_version, 1) : null
  secret_string            = contains(local.in_state, each.key) ? var.secret_values_in_state[each.key] : null
  secret_binary            = contains(local.binary_in_state, each.key) ? var.secret_binaries_in_state[each.key] : null

  version_stages = each.value.version_stages
}

resource "aws_secretsmanager_secret_policy" "this" {
  for_each = { for name, s in var.secrets : name => s if s.policy != null || length(s.policy_statements) > 0 }

  region     = var.region
  secret_arn = aws_secretsmanager_secret.this[each.key].arn

  policy              = length(each.value.policy_statements) > 0 ? local.built_policies[each.key] : each.value.policy
  block_public_policy = each.value.block_public_policy
}

resource "aws_secretsmanager_secret_rotation" "this" {
  for_each = { for name, s in var.secrets : name => s if s.rotation != null }

  region    = var.region
  secret_id = aws_secretsmanager_secret.this[each.key].id

  rotation_enabled    = each.value.rotation.rotation_enabled
  rotation_lambda_arn = each.value.rotation.rotation_lambda_arn
  rotate_immediately  = each.value.rotation.rotate_immediately

  external_secret_rotation_role_arn = each.value.rotation.external_secret_rotation_role_arn

  dynamic "external_secret_rotation_metadata" {
    for_each = each.value.rotation.external_secret_rotation_metadata

    content {
      key   = external_secret_rotation_metadata.key
      value = external_secret_rotation_metadata.value
    }
  }

  # The provider takes no rules when rotation is switched off.
  dynamic "rotation_rules" {
    for_each = each.value.rotation.rotation_enabled == false ? [] : [each.value.rotation]

    content {
      automatically_after_days = rotation_rules.value.automatically_after_days
      schedule_expression      = rotation_rules.value.schedule_expression
      duration                 = rotation_rules.value.duration
    }
  }

  # A rotation that starts at once reads the value the secret holds, so the value goes in first.
  depends_on = [aws_secretsmanager_secret_version.this]
}
