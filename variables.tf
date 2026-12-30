variable "region" {
  description = "Region to create the secrets in. Unset means the provider's region."
  type        = string
  default     = null
}

variable "secret_binaries_in_state" {
  description = <<-EOT
    Binary values, base64 encoded, keyed by the same secret name used in secrets. They are written
    through the provider's secret_binary argument and kept in Terraform state (marked sensitive):
    the provider has no write-only argument for a binary value. Anyone who can read the state can
    read them.
  EOT
  type        = map(string)
  default     = {}
  nullable    = false
  sensitive   = true
}

variable "secret_values" {
  description = <<-EOT
    The values that stay out of state, keyed by the same secret name used in secrets. This is the
    default way to give a value. The variable is ephemeral: its values are used only during the
    run, written through the provider's write-only secret_string_wo, and never stored in the plan
    or the state. Give it from an ephemeral source (an ephemeral variable or resource). A name goes
    in this map, in secret_values_in_state or in secret_binaries_in_state, never in two of them.
  EOT
  type        = map(string)
  default     = {}
  ephemeral   = true
}

variable "secret_values_in_state" {
  description = <<-EOT
    Values written through the provider's secret_string argument instead, so they are kept in
    Terraform state (marked sensitive), keyed by the same secret name used in secrets. Anyone who
    can read the state can read them. In return Terraform follows the value: a change here is
    planned and written as a new version with no secret_string_wo_version bump. Use it for a value
    that is in state already (a key or connection string taken from another resource), where
    keeping it out of this state gains nothing; use secret_values otherwise.
  EOT
  type        = map(string)
  default     = {}
  nullable    = false
  sensitive   = true
}

variable "secrets" {
  description = <<-EOT
    Secrets to create, keyed by secret name. Secrets Manager has no vault: a secret stands on its
    own in an account and Region, so a path in the name (ldo/dev/app/db-password) is what groups
    secrets, and IAM policies can match on it. A name takes 1 to 512 letters, digits and /_+=.@-
    characters. AWS adds a hyphen and six characters to the name in the ARN, so a name that itself
    ends with a hyphen and six characters (db-secret) can confuse a look up by partial ARN. The
    arns output is always the full ARN.

    Secure defaults: a value is written through a write-only argument and never stored in state,
    the recovery window is the longest AWS allows (recovery_window_in_days = 30; 0 deletes at once
    with no way back, 7 to 30 waits), and block_public_policy = true, so AWS refuses a policy on
    the secret that would give broad access.

    VALUE: this map holds no values. Each secret takes its value from one place:
    - generate = true: the module makes it with an ephemeral random_password (never stored).
      length, special, override_special and the min_ counts shape it.
    - secret_values: your value, write-only, never stored. This is the default.
    - secret_values_in_state or secret_binaries_in_state: your value, kept in state.
    - write_value = false: no value from Terraform, for a secret that rotation or another writer
      fills.
    A write-only value is not tracked, so Terraform cannot see it change: raise
    secret_string_wo_version to write it again (a generated secret gets a new value). It starts at
    1 and must be left unset for a value kept in state. version_stages sets the staging labels of
    the version; unset, AWS moves AWSCURRENT to it.

    kms_key_id is the key that encrypts the secret; unset, AWS uses its own key aws/secretsmanager.
    replicas copies the secret to other Regions, keyed by Region, each with its own kms_key_id;
    force_overwrite_replica_secret replaces a secret of the same name found there. type names the
    partner that holds a managed external secret, and cannot change after the secret is made.

    POLICY: IAM decides who reads a secret. policy_statements puts a policy on the secret itself,
    for what IAM cannot grant on its own, such as another account. Each statement takes actions
and principals, with optional sid, effect (Allow), resources (["*"], which in a policy on a
    secret means this secret) and conditions. A principal has a type (AWS, Service, Federated or
    CanonicalUser) and identifiers; type * with identifiers ["*"] is everyone, for a Deny. policy takes the whole policy as a JSON string
    instead; whether it is set must be known at plan, so use policy_statements for a policy that
    names something made in the same apply.

    ROTATION: rotation turns on automatic rotation. Give rotation_lambda_arn (a function that
    exists; the module does not create it) and a schedule, automatically_after_days or
    schedule_expression (cron() or rate()), with an optional duration for the window (such as 3h).
    rotate_immediately = false waits for the first window. rotation_enabled = false switches off
    rotation on a secret that AWS manages and takes no schedule. external_secret_rotation_role_arn
    and external_secret_rotation_metadata are for a managed external secret.

    tags are added to the module's tags.
  EOT
  type = map(object({
    description = optional(string)
    kms_key_id  = optional(string)
    type        = optional(string)

    recovery_window_in_days        = optional(number, 30)
    force_overwrite_replica_secret = optional(bool, false)

    replicas = optional(map(object({
      kms_key_id = optional(string)
    })), {})

    # Where the value comes from. The value itself is never given here.
    write_value              = optional(bool, true)
    secret_string_wo_version = optional(number)
    version_stages           = optional(set(string))

    # Used only when generate = true.
    generate         = optional(bool, false)
    length           = optional(number, 32)
    special          = optional(bool, true)
    override_special = optional(string)
    min_lower        = optional(number, 0)
    min_upper        = optional(number, 0)
    min_numeric      = optional(number, 0)
    min_special      = optional(number, 0)

    policy = optional(string)
    policy_statements = optional(list(object({
      sid       = optional(string)
      effect    = optional(string, "Allow")
      actions   = list(string)
      resources = optional(list(string), ["*"])
      principals = list(object({
        type        = string
        identifiers = list(string)
      }))
      conditions = optional(list(object({
        test     = string
        variable = string
        values   = list(string)
      })), [])
    })), [])
    block_public_policy = optional(bool, true)

    rotation = optional(object({
      rotation_enabled         = optional(bool)
      rotation_lambda_arn      = optional(string)
      rotate_immediately       = optional(bool, true)
      automatically_after_days = optional(number)
      schedule_expression      = optional(string)
      duration                 = optional(string)

      external_secret_rotation_role_arn = optional(string)
      external_secret_rotation_metadata = optional(map(string), {})
    }))

    tags = optional(map(string), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for name in keys(var.secrets) : length(name) <= 512 && can(regex("^[a-zA-Z0-9/_+=.@-]+$", name))])
    error_message = "Each secret name must be 1 to 512 letters, digits and /_+=.@- characters."
  }

  validation {
    condition     = alltrue([for s in values(var.secrets) : s.description == null ? true : length(s.description) <= 2048])
    error_message = "A secret's description takes up to 2048 characters."
  }

  validation {
    condition     = alltrue([for s in values(var.secrets) : s.recovery_window_in_days == 0 || (s.recovery_window_in_days >= 7 && s.recovery_window_in_days <= 30)])
    error_message = "recovery_window_in_days must be 0, which deletes at once with no way back, or between 7 and 30."
  }

  validation {
    condition     = alltrue([for s in values(var.secrets) : s.secret_string_wo_version == null ? true : (s.secret_string_wo_version >= 1 && floor(s.secret_string_wo_version) == s.secret_string_wo_version)])
    error_message = "secret_string_wo_version must be a whole number of at least 1: start at 1 and raise it to write the value again."
  }

  # The checks across secrets and the three value variables live here only: Terraform orders
  # validations after the variables they read, so checks on both sides would form a cycle.
  validation {
    condition = alltrue([
      for name in concat(keys(var.secret_values), nonsensitive(keys(var.secret_values_in_state)), nonsensitive(keys(var.secret_binaries_in_state))) : contains(keys(var.secrets), name)
    ])
    error_message = "Every name in secret_values, secret_values_in_state and secret_binaries_in_state must be a secret in secrets."
  }

  validation {
    condition = alltrue([
      for name, s in var.secrets : !s.write_value ? true : length([
        for given in [s.generate, contains(keys(var.secret_values), name), contains(nonsensitive(keys(var.secret_values_in_state)), name), contains(nonsensitive(keys(var.secret_binaries_in_state)), name)] : given if given
      ]) == 1
    ])
    error_message = "Each secret takes its value from one place: generate = true, secret_values, secret_values_in_state or secret_binaries_in_state. Set write_value = false on a secret that Terraform gives no value."
  }

  validation {
    condition = alltrue([
      for name, s in var.secrets : s.write_value ? true : !anytrue([
        s.generate, contains(keys(var.secret_values), name), contains(nonsensitive(keys(var.secret_values_in_state)), name), contains(nonsensitive(keys(var.secret_binaries_in_state)), name), s.secret_string_wo_version != null, s.version_stages != null
      ])
    ])
    error_message = "A secret with write_value = false gets no value from Terraform: leave out generate, secret_string_wo_version and version_stages, and give its name no value."
  }

  validation {
    condition = alltrue([
      for name, s in var.secrets : s.secret_string_wo_version == null ? true : !contains(nonsensitive(keys(var.secret_values_in_state)), name) && !contains(nonsensitive(keys(var.secret_binaries_in_state)), name)
    ])
    error_message = "secret_string_wo_version is for write-only values: leave it unset for a secret whose value is kept in state, where Terraform sees a change itself."
  }

  validation {
    condition     = alltrue([for s in values(var.secrets) : !s.generate || s.length >= 1])
    error_message = "A generated secret needs a length of at least 1."
  }

  validation {
    condition     = alltrue([for s in values(var.secrets) : !s.generate || (s.min_lower + s.min_upper + s.min_numeric + s.min_special) <= s.length])
    error_message = "For a generated secret, min_lower + min_upper + min_numeric + min_special must not be more than length."
  }

  validation {
    condition     = alltrue([for s in values(var.secrets) : !(s.policy != null && length(s.policy_statements) > 0)])
    error_message = "Set policy or policy_statements on a secret, not both: policy is the whole policy."
  }

  validation {
    condition     = alltrue([for s in values(var.secrets) : s.policy == null ? true : can(jsondecode(s.policy))])
    error_message = "policy must be a JSON string (use jsonencode, or the json of an aws_iam_policy_document)."
  }

  validation {
    condition = alltrue(flatten([
      for s in values(var.secrets) : [for statement in s.policy_statements : contains(["Allow", "Deny"], statement.effect) && length(statement.actions) > 0 && length(statement.principals) > 0]
    ]))
    error_message = "Each policy_statements entry needs effect Allow or Deny, at least one action and at least one principal."
  }

  validation {
    condition = alltrue(flatten([
      for s in values(var.secrets) : [
        for statement in s.policy_statements : [
          for p in statement.principals : contains(["AWS", "Service", "Federated", "CanonicalUser"], p.type) || (p.type == "*" && p.identifiers == tolist(["*"]) && length(statement.principals) == 1)
        ]
      ]
    ]))
    error_message = "A principal's type must be AWS, Service, Federated or CanonicalUser. For everyone, give one principal of type * with identifiers [\"*\"], and narrow it with conditions."
  }

  validation {
    condition = alltrue([
      for s in values(var.secrets) : s.rotation == null ? true : (
        s.rotation.rotation_enabled == false
        ? s.rotation.automatically_after_days == null && s.rotation.schedule_expression == null && s.rotation.duration == null
        : (s.rotation.automatically_after_days == null) != (s.rotation.schedule_expression == null)
      )
    ])
    error_message = "rotation needs one schedule: automatically_after_days or schedule_expression, not both. With rotation_enabled = false it takes no schedule and no duration."
  }

  validation {
    condition     = alltrue([for s in values(var.secrets) : try(s.rotation.duration, null) == null ? true : can(regex("^[0-9]{1,2}h$", s.rotation.duration))])
    error_message = "rotation.duration is a number of hours followed by h, such as 3h."
  }

  validation {
    condition     = alltrue([for s in values(var.secrets) : try(s.rotation.automatically_after_days, null) == null ? true : s.rotation.automatically_after_days >= 1 && s.rotation.automatically_after_days <= 1000])
    error_message = "rotation.automatically_after_days must be between 1 and 1000."
  }
}

variable "tags" {
  description = "Tags to apply to the secrets."
  type        = map(string)
  default     = {}
  nullable    = false
}
