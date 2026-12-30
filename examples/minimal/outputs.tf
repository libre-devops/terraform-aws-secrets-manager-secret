output "arns" {
  description = "Map of secret name to ARN."
  value       = module.secrets.arns
}

output "version_ids" {
  description = "Map of secret name to the id of the version Terraform wrote."
  value       = module.secrets.version_ids
}
