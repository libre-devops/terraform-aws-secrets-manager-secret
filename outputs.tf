output "arns" {
  description = "Map of secret name to ARN. This is what other modules and IAM policies take as the secret."
  value       = { for name, s in aws_secretsmanager_secret.this : name => s.arn }
}

output "kms_key_ids" {
  description = "Map of secret name to the KMS key that encrypts it. Null means the AWS managed key aws/secretsmanager."
  value       = { for name, s in aws_secretsmanager_secret.this : name => s.kms_key_id }
}

output "read_policy_json" {
  description = "IAM policy, as JSON, that lets its holder read every secret of this module, its value and its details, and decrypt with their customer keys through Secrets Manager. It does not list, write or rotate secrets, and does not cover replicas. Known after the first apply, because AWS ends a secret's ARN with six characters of its own. Null without secrets."
  value       = length(var.secrets) == 0 ? null : local.read_policies["*"]
}

output "read_policy_json_by_secret" {
  description = "Map of secret name to an IAM policy, as JSON, that lets its holder read that secret only. Known after the first apply."
  value       = { for name in keys(var.secrets) : name => local.read_policies[name] }
}

output "regions" {
  description = "Map of secret name to the Region the secret is in."
  value       = { for name, s in aws_secretsmanager_secret.this : name => s.region }
}

output "replica_regions" {
  description = "Map of secret name to the Regions it is copied to."
  value       = { for name, s in aws_secretsmanager_secret.this : name => sort([for r in s.replica : r.region]) }
}

output "rotation_enabled" {
  description = "Map of secret name to whether automatic rotation is on, for the secrets given a rotation."
  value       = { for name, r in aws_secretsmanager_secret_rotation.this : name => r.rotation_enabled }
}

output "secrets" {
  description = "Map of secret name to what was built, with no value: arn, name, description, kms_key_id, region, recovery_window_in_days, replica_regions, type, whether it has a policy and a rotation, version_id, secret_string_wo_version (null for a value kept in state) and value_in_state."
  value = {
    for name, s in aws_secretsmanager_secret.this : name => {
      arn                      = s.arn
      name                     = s.name
      description              = s.description
      kms_key_id               = s.kms_key_id
      region                   = s.region
      recovery_window_in_days  = s.recovery_window_in_days
      replica_regions          = sort([for r in s.replica : r.region])
      type                     = s.type
      has_policy               = contains(keys(aws_secretsmanager_secret_policy.this), name)
      has_rotation             = contains(keys(aws_secretsmanager_secret_rotation.this), name)
      version_id               = try(aws_secretsmanager_secret_version.this[name].version_id, null)
      secret_string_wo_version = try(aws_secretsmanager_secret_version.this[name].secret_string_wo_version, null)
      value_in_state           = contains(local.in_state, name) || contains(local.binary_in_state, name)
    }
  }
}

output "tags" {
  description = "Map of secret name to the tags on the secret."
  value       = { for name, s in aws_secretsmanager_secret.this : name => s.tags }
}

output "version_ids" {
  description = "Map of secret name to the id of the version Terraform wrote, for the secrets Terraform gives a value."
  value       = { for name, v in aws_secretsmanager_secret_version.this : name => v.version_id }
}
