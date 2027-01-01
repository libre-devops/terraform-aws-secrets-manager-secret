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
