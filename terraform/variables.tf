variable "snowflake_user" {
  description = "Your Snowflake user name (matched case-insensitively); the three project roles are granted to it."
  type        = string
}

variable "monthly_credit_quota" {
  description = "Credits per month before every project warehouse is suspended."
  type        = number
  default     = 20
}

variable "allow_id_token" {
  description = "Set the account parameter ALLOW_ID_TOKEN so SSO (externalbrowser) logins are cached instead of prompting on every connection."
  type        = bool
  default     = false
}
