# Sensitive, as are those below, because an ARN carries the account id.
output "arns" {
  description = "Map of secret name to ARN."
  value       = module.secrets.arns
  sensitive   = true
}

output "database_secret" {
  description = "Name of a secret that the reader role cannot read."
  value       = "${local.path}/database"
}

output "encrypted_secret" {
  description = "Name of the secret that the reader role reads."
  value       = "${local.path}/encrypted"
}

output "read_policy_json_by_secret" {
  description = "Map of secret name to the IAM policy of whoever reads that secret."
  value       = module.secrets.read_policy_json_by_secret
  sensitive   = true
}

output "reader_role_name" {
  description = "Name of the role that holds the read policy of the encrypted secret and nothing else."
  value       = local.reader_role
}

output "replica_regions" {
  description = "Map of secret name to the Regions it is copied to."
  value       = module.secrets.replica_regions
}

output "secrets" {
  description = "Map of secret name to what was built, with no value."
  value       = module.secrets.secrets
  sensitive   = true
}

output "version_ids" {
  description = "Map of secret name to the id of the version Terraform wrote."
  value       = module.secrets.version_ids
}
