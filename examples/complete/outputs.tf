output "arns" {
  description = "Map of secret name to ARN."
  value       = module.secrets.arns
}

output "replica_regions" {
  description = "Map of secret name to the Regions it is copied to."
  value       = module.secrets.replica_regions
}

output "secrets" {
  description = "Map of secret name to what was built, with no value."
  value       = module.secrets.secrets
}

output "version_ids" {
  description = "Map of secret name to the id of the version Terraform wrote."
  value       = module.secrets.version_ids
}
