variable "aws_region" {
  description = "Region for all resources. MediaConvert runs in the same region as the buckets."
  type        = string

  validation {
    condition     = can(regex("^[a-z]{2}(-gov)?-[a-z]+-[0-9]$", var.aws_region))
    error_message = "aws_region must be a region identifier such as eu-north-1."
  }
}

variable "project_name" {
  type    = string
  default = "video-platform"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,22}[a-z0-9]$", var.project_name))
    error_message = "project_name must be 3-24 characters of lowercase letters, digits and hyphens."
  }
}

variable "environment" {
  type    = string
  default = "dev"

  validation {
    condition     = contains(["dev", "test", "prod"], var.environment)
    error_message = "environment must be one of: dev, test, prod."
  }
}

variable "bucket_name_suffix" {
  description = "Appended to bucket names for global uniqueness, typically the account id. Empty names will collide with other AWS accounts."
  type        = string
  default     = ""

  validation {
    condition     = var.bucket_name_suffix == "" || can(regex("^[a-z0-9][a-z0-9-]{0,30}[a-z0-9]$", var.bucket_name_suffix))
    error_message = "bucket_name_suffix must be empty, or lowercase letters, digits and hyphens."
  }
}

variable "upload_prefix" {
  description = "Ingest bucket prefix that triggers transcoding."
  type        = string
  default     = "uploads/"

  validation {
    condition     = endswith(var.upload_prefix, "/") && !startswith(var.upload_prefix, "/")
    error_message = "upload_prefix must end with a slash and must not start with one."
  }
}

variable "output_prefix" {
  description = "Delivery bucket prefix holding one folder per video."
  type        = string
  default     = "video/"

  validation {
    condition     = endswith(var.output_prefix, "/") && !startswith(var.output_prefix, "/")
    error_message = "output_prefix must end with a slash and must not start with one."
  }
}

variable "upload_retention_days" {
  description = "Days a source file is kept before expiring from the upload prefix."
  type        = number
  default     = 30

  validation {
    condition     = var.upload_retention_days >= 1 && var.upload_retention_days <= 365
    error_message = "upload_retention_days must be between 1 and 365."
  }
}

variable "lambda_log_retention_days" {
  type    = number
  default = 14

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.lambda_log_retention_days)
    error_message = "lambda_log_retention_days must be a retention period CloudWatch Logs accepts."
  }
}

variable "lambda_timeout_seconds" {
  type    = number
  default = 30

  validation {
    condition     = var.lambda_timeout_seconds >= 3 && var.lambda_timeout_seconds <= 900
    error_message = "lambda_timeout_seconds must be between 3 and 900."
  }
}

variable "mediaconvert_queue_arn" {
  description = "Queue to submit jobs to. Null uses the account's Default queue."
  type        = string
  default     = null

  validation {
    condition     = var.mediaconvert_queue_arn == null || can(regex("^arn:aws[a-z-]*:mediaconvert:", var.mediaconvert_queue_arn))
    error_message = "mediaconvert_queue_arn must be null or a MediaConvert queue ARN."
  }
}

variable "segment_duration_seconds" {
  type    = number
  default = 6

  validation {
    condition     = var.segment_duration_seconds >= 1 && var.segment_duration_seconds <= 30
    error_message = "segment_duration_seconds must be between 1 and 30."
  }
}

variable "tags" {
  type    = map(string)
  default = {}
}
