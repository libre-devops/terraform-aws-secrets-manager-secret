locals {
  region = lookup(var.regions, var.loc, "eu-west-2")
}

# Minimal call: one secret whose value the module generates. The value is written through a
# write-only argument, so it is in the secret and nowhere else: not in the plan, not in the state.
# The environment comes from the Terraform workspace (terraform.workspace), not a variable.
module "secrets" {
  source = "../../"

  secrets = {
    "${var.short}/${terraform.workspace}/secrets-min/generated" = {
      generate = true

      # Only so that this example can be applied, destroyed and applied again: a deleted secret
      # keeps its name for the recovery window. Leave it out to keep the 30 days.
      recovery_window_in_days = 0
    }
  }
}
