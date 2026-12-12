include {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "${get_parent_terragrunt_dir()}//modules/aws-dynamodb"
}

# Provisioned like prod so dev can test onScaleUp (UpdateTable fails on
# on-demand). Minimum 1 stays in the free tier; maximum 10 lets it scale back.
inputs = {
  tables = {
    chatIds = {
      attributes          = [{ name = "chatId", type = "N" }, ]
      autoscaling_enabled = true
      autoscaling_read    = { max_capacity = 10 }
      autoscaling_write   = { max_capacity = 10 }
      billing_mode        = "PROVISIONED"
      hash_key            = "chatId"
      name                = "jung2bot-dev-chatIds"
    }
    messages = {
      attributes          = [{ name = "chatId", type = "N" }, { name = "dateCreated", type = "S" }]
      autoscaling_enabled = true
      autoscaling_read    = { max_capacity = 10 }
      autoscaling_write   = { max_capacity = 10 }
      billing_mode        = "PROVISIONED"
      hash_key            = "chatId"
      name                = "jung2bot-dev-messages"
      range_key           = "dateCreated"
    }
  }
}
