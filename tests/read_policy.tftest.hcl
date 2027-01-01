# Tests of the IAM policy for whoever reads a secret. aws is mocked (no credentials, no cloud), and
# each secret has an ARN of its own that is known at plan, so that a test can follow it to the policy.

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "eu-west-2"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111122223333"
    }
  }
}

override_resource {
  override_during = plan
  target          = aws_secretsmanager_secret.this["ldo/tst/a"]

  values = {
    arn = "arn:aws:secretsmanager:eu-west-2:111122223333:secret:ldo/tst/a-AbCdEf"
  }
}

override_resource {
  override_during = plan
  target          = aws_secretsmanager_secret.this["ldo/tst/b"]

  values = {
    arn = "arn:aws:secretsmanager:eu-west-2:111122223333:secret:ldo/tst/b-GhIjKl"
  }
}

override_resource {
  override_during = plan
  target          = aws_secretsmanager_secret.this["ldo/tst/c"]

  values = {
    arn = "arn:aws:secretsmanager:eu-west-2:111122223333:secret:ldo/tst/c-MnOpQr"
  }
}

run "without_a_customer_key" {
  command = plan

  variables {
    secrets = {
      "ldo/tst/a" = { write_value = false }
      "ldo/tst/b" = { write_value = false, kms_key_id = "alias/aws/secretsmanager" }
    }
  }

  assert {
    condition = output.read_policy_json == jsonencode({
      Version = "2012-10-17"
      Statement = [{
        Sid      = "ReadSecrets"
        Effect   = "Allow"
        Action   = ["secretsmanager:DescribeSecret", "secretsmanager:GetSecretValue"]
        Resource = ["arn:aws:secretsmanager:eu-west-2:111122223333:secret:ldo/tst/a-AbCdEf", "arn:aws:secretsmanager:eu-west-2:111122223333:secret:ldo/tst/b-GhIjKl"]
      }]
    })
    error_message = "The read policy should name each secret by its full ARN, and leave out the AWS managed key."
  }

  assert {
    condition = output.read_policy_json_by_secret["ldo/tst/b"] == jsonencode({
      Version = "2012-10-17"
      Statement = [{
        Sid      = "ReadSecrets"
        Effect   = "Allow"
        Action   = ["secretsmanager:DescribeSecret", "secretsmanager:GetSecretValue"]
        Resource = ["arn:aws:secretsmanager:eu-west-2:111122223333:secret:ldo/tst/b-GhIjKl"]
      }]
    })
    error_message = "The policy of one secret should name that secret only."
  }
}

run "with_customer_keys" {
  command = plan

  variables {
    secrets = {
      "ldo/tst/a" = { write_value = false, kms_key_id = "arn:aws:kms:eu-west-2:444455556666:key/1234abcd-12ab-34cd-56ef-1234567890ab" }
      "ldo/tst/b" = { write_value = false, kms_key_id = "mrk-1234abcd12ab34cd56ef1234567890ab" }
      "ldo/tst/c" = { write_value = false, kms_key_id = "arn:aws:kms:eu-west-2:444455556666:key/1234abcd-12ab-34cd-56ef-1234567890ab" }
    }
  }

  assert {
    condition = jsondecode(output.read_policy_json).Statement[1] == {
      Sid    = "DecryptSecrets"
      Effect = "Allow"
      Action = ["kms:Decrypt"]
      Resource = [
        "arn:aws:kms:eu-west-2:444455556666:key/1234abcd-12ab-34cd-56ef-1234567890ab",
        "arn:aws:kms:eu-west-2:111122223333:key/mrk-1234abcd12ab34cd56ef1234567890ab",
      ]
      Condition = { StringEquals = { "kms:ViaService" = "secretsmanager.eu-west-2.amazonaws.com" } }
    }
    error_message = "A reader should be able to decrypt with each customer key once, by its ARN, and through Secrets Manager only."
  }

  assert {
    condition = output.read_policy_json_by_secret["ldo/tst/b"] == jsonencode({
      Version = "2012-10-17"
      Statement = [
        {
          Sid      = "ReadSecrets"
          Effect   = "Allow"
          Action   = ["secretsmanager:DescribeSecret", "secretsmanager:GetSecretValue"]
          Resource = ["arn:aws:secretsmanager:eu-west-2:111122223333:secret:ldo/tst/b-GhIjKl"]
        },
        {
          Sid       = "DecryptSecrets"
          Effect    = "Allow"
          Action    = ["kms:Decrypt"]
          Resource  = ["arn:aws:kms:eu-west-2:111122223333:key/mrk-1234abcd12ab34cd56ef1234567890ab"]
          Condition = { StringEquals = { "kms:ViaService" = "secretsmanager.eu-west-2.amazonaws.com" } }
        },
      ]
    })
    error_message = "The policy of one secret should name the key of that secret only, and a key given by its id by its ARN."
  }
}

# Secrets Manager takes the alias of a key too, and the resource of an IAM policy cannot be one.
run "with_a_key_given_by_its_alias" {
  command = plan

  variables {
    region = "eu-west-1"
    secrets = {
      "ldo/tst/a" = { write_value = false, kms_key_id = "alias/orders" }
    }
  }

  assert {
    condition = jsondecode(output.read_policy_json_by_secret["ldo/tst/a"]).Statement[1] == {
      Sid      = "DecryptSecretsByAlias"
      Effect   = "Allow"
      Action   = ["kms:Decrypt"]
      Resource = ["arn:aws:kms:eu-west-1:111122223333:key/*"]
      Condition = {
        StringEquals               = { "kms:ViaService" = "secretsmanager.eu-west-1.amazonaws.com" }
        "ForAnyValue:StringEquals" = { "kms:ResourceAliases" = ["alias/orders"] }
      }
    }
    error_message = "A key given by its alias should be allowed by the alias, in the module's Region, and through Secrets Manager only."
  }
}
