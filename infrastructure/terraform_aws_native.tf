terraform {
  required_version = ">= 1.0"
  
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket         = "workflow-automation-terraform-state"
    key            = "aws-native/terraform.tfstate"
    region         = "us-east-1"
    encrypt        = true
    dynamodb_table = "terraform-locks"
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Environment = var.environment
      Project     = "workflow-automation"
      Architecture = "AWS-Native"
      ManagedBy   = "Terraform"
    }
  }
}

# ============================================================================
# S3 Buckets
# ============================================================================

resource "aws_s3_bucket" "workflow_storage" {
  bucket = "workflow-automation-${var.environment}-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_versioning" "workflow_storage" {
  bucket = aws_s3_bucket.workflow_storage.id
  
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_encryption" "workflow_storage" {
  bucket = aws_s3_bucket.workflow_storage.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "workflow_storage" {
  bucket = aws_s3_bucket.workflow_storage.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# S3 bucket for Bedrock Knowledge Base documents
resource "aws_s3_bucket" "bedrock_knowledge_base" {
  bucket = "workflow-automation-bedrock-kb-${var.environment}-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_encryption" "bedrock_knowledge_base" {
  bucket = aws_s3_bucket.bedrock_knowledge_base.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# ============================================================================
# DynamoDB Tables
# ============================================================================

resource "aws_dynamodb_table" "workflow_instances" {
  name             = "WorkflowInstances"
  billing_mode     = "PAY_PER_REQUEST"
  hash_key         = "workflow_instance_id"
  
  attribute {
    name = "workflow_instance_id"
    type = "S"
  }

  attribute {
    name = "workflow_name"
    type = "S"
  }

  attribute {
    name = "status"
    type = "S"
  }

  attribute {
    name = "created_at"
    type = "N"
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  # Global Secondary Indexes
  global_secondary_index {
    name            = "workflow_name-created_at-index"
    hash_key        = "workflow_name"
    range_key       = "created_at"
    projection_type = "ALL"
  }

  global_secondary_index {
    name            = "status-created_at-index"
    hash_key        = "status"
    range_key       = "created_at"
    projection_type = "ALL"
  }

  tags = {
    Description = "Stores workflow instance state and metadata"
  }
}

resource "aws_dynamodb_table" "agent_executions" {
  name             = "AgentExecutions"
  billing_mode     = "PAY_PER_REQUEST"
  hash_key         = "workflow_instance_id"
  range_key        = "agent_execution_id"

  attribute {
    name = "workflow_instance_id"
    type = "S"
  }

  attribute {
    name = "agent_execution_id"
    type = "S"
  }

  attribute {
    name = "agent_type"
    type = "S"
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  # Global Secondary Index for agent lookups
  global_secondary_index {
    name            = "agent_type-created_at-index"
    hash_key        = "agent_type"
    range_key       = "workflow_instance_id"
    projection_type = "ALL"
  }

  tags = {
    Description = "Stores agent execution traces and results"
  }
}

resource "aws_dynamodb_table" "agent_memory" {
  name             = "AgentMemory"
  billing_mode     = "PAY_PER_REQUEST"
  hash_key         = "agent_id"
  range_key        = "memory_key"

  attribute {
    name = "agent_id"
    type = "S"
  }

  attribute {
    name = "memory_key"
    type = "S"
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }

  tags = {
    Description = "Stores agent context and memory"
  }
}

# ============================================================================
# IAM Roles and Policies
# ============================================================================

resource "aws_iam_role" "lambda_execution_role" {
  name = "workflow-automation-lambda-execution-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "lambda_policy" {
  name   = "workflow-automation-lambda-policy"
  role   = aws_iam_role.lambda_execution_role.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "CloudWatchLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "arn:aws:logs:*:*:*"
      },
      {
        Sid    = "DynamoDB"
        Effect = "Allow"
        Action = [
          "dynamodb:GetItem",
          "dynamodb:PutItem",
          "dynamodb:UpdateItem",
          "dynamodb:Query",
          "dynamodb:Scan",
          "dynamodb:DeleteItem"
        ]
        Resource = [
          aws_dynamodb_table.workflow_instances.arn,
          aws_dynamodb_table.agent_executions.arn,
          aws_dynamodb_table.agent_memory.arn,
          "${aws_dynamodb_table.workflow_instances.arn}/index/*",
          "${aws_dynamodb_table.agent_executions.arn}/index/*"
        ]
      },
      {
        Sid    = "S3"
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:ListBucket"
        ]
        Resource = [
          aws_s3_bucket.workflow_storage.arn,
          "${aws_s3_bucket.workflow_storage.arn}/*",
          aws_s3_bucket.bedrock_knowledge_base.arn,
          "${aws_s3_bucket.bedrock_knowledge_base.arn}/*"
        ]
      },
      {
        Sid    = "Bedrock"
        Effect = "Allow"
        Action = [
          "bedrock:InvokeModel",
          "bedrock:InvokeModelWithResponseStream",
          "bedrock-agent-runtime:Retrieve"
        ]
        Resource = "*"
      },
      {
        Sid    = "StepFunctions"
        Effect = "Allow"
        Action = [
          "states:StartExecution",
          "states:DescribeExecution",
          "states:StopExecution",
          "states:GetExecutionHistory"
        ]
        Resource = "arn:aws:states:*:*:*"
      },
      {
        Sid    = "SecretsManager"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue"
        ]
        Resource = "arn:aws:secretsmanager:*:*:secret:workflow-automation/*"
      },
      {
        Sid    = "XRay"
        Effect = "Allow"
        Action = [
          "xray:PutTraceSegments",
          "xray:PutTelemetryRecords"
        ]
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_role" "api_gateway_role" {
  name = "workflow-automation-api-gateway-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "apigateway.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "api_gateway_policy" {
  name   = "workflow-automation-api-gateway-policy"
  role   = aws_iam_role.api_gateway_role.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "lambda:InvokeFunction"
        ]
        Resource = "arn:aws:lambda:*:*:function:workflow-*"
      },
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogDelivery",
          "logs:GetLogDelivery",
          "logs:UpdateLogDelivery",
          "logs:DeleteLogDelivery",
          "logs:ListLogDeliveries",
          "logs:PutResourcePolicy",
          "logs:DescribeResourcePolicies",
          "logs:DescribeLogGroups"
        ]
        Resource = "*"
      }
    ]
  })
}

# ============================================================================
# Lambda Functions
# ============================================================================

# Package Lambda code
data "archive_file" "lambda_orchestrator" {
  type        = "zip"
  source_file = "${path.module}/lambda_orchestrator.py"
  output_path = "${path.module}/lambda_orchestrator.zip"
}

data "archive_file" "lambda_agents" {
  type        = "zip"
  source_file = "${path.module}/lambda_agents.py"
  output_path = "${path.module}/lambda_agents.zip"
}

# Orchestrator Lambda
resource "aws_lambda_function" "orchestrator" {
  filename         = data.archive_file.lambda_orchestrator.output_path
  function_name    = "workflow-orchestrator"
  role             = aws_iam_role.lambda_execution_role.arn
  handler          = "lambda_orchestrator.lambda_handler"
  runtime          = "python3.11"
  timeout          = 300
  memory_size      = 1024

  environment {
    variables = {
      WORKFLOW_BUCKET        = aws_s3_bucket.workflow_storage.id
      WORKFLOW_TABLE         = aws_dynamodb_table.workflow_instances.id
      STATE_MACHINE_ARN      = aws_sfn_state_machine.workflow_orchestration.arn
    }
  }

  source_code_hash = data.archive_file.lambda_orchestrator.output_base64sha256
}

# Agent Lambdas
resource "aws_lambda_function" "agent_intake" {
  filename         = data.archive_file.lambda_agents.output_path
  function_name    = "workflow-agent-intake"
  role             = aws_iam_role.lambda_execution_role.arn
  handler          = "lambda_agents.intake_agent_handler"
  runtime          = "python3.11"
  timeout          = 60
  memory_size      = 512

  environment {
    variables = {
      BEDROCK_MODEL           = "anthropic.claude-3-5-sonnet-20241022-v2:0"
      KNOWLEDGE_BASE_ID       = aws_bedrockagent_knowledge_base.workflow_kb.id
      AGENT_EXECUTION_TABLE   = aws_dynamodb_table.agent_executions.id
      WORKFLOW_BUCKET         = aws_s3_bucket.workflow_storage.id
    }
  }

  source_code_hash = data.archive_file.lambda_agents.output_base64sha256
}

resource "aws_lambda_function" "agent_decision" {
  filename         = data.archive_file.lambda_agents.output_path
  function_name    = "workflow-agent-decision"
  role             = aws_iam_role.lambda_execution_role.arn
  handler          = "lambda_agents.decision_agent_handler"
  runtime          = "python3.11"
  timeout          = 120
  memory_size      = 512

  environment {
    variables = {
      BEDROCK_MODEL           = "anthropic.claude-3-5-sonnet-20241022-v2:0"
      KNOWLEDGE_BASE_ID       = aws_bedrockagent_knowledge_base.workflow_kb.id
      AGENT_EXECUTION_TABLE   = aws_dynamodb_table.agent_executions.id
      WORKFLOW_BUCKET         = aws_s3_bucket.workflow_storage.id
    }
  }

  source_code_hash = data.archive_file.lambda_agents.output_base64sha256
}

resource "aws_lambda_function" "agent_data" {
  filename         = data.archive_file.lambda_agents.output_path
  function_name    = "workflow-agent-data"
  role             = aws_iam_role.lambda_execution_role.arn
  handler          = "lambda_agents.data_agent_handler"
  runtime          = "python3.11"
  timeout          = 120
  memory_size      = 1024

  environment {
    variables = {
      BEDROCK_MODEL           = "anthropic.claude-3-5-sonnet-20241022-v2:0"
      KNOWLEDGE_BASE_ID       = aws_bedrockagent_knowledge_base.workflow_kb.id
      AGENT_EXECUTION_TABLE   = aws_dynamodb_table.agent_executions.id
      WORKFLOW_BUCKET         = aws_s3_bucket.workflow_storage.id
    }
  }

  source_code_hash = data.archive_file.lambda_agents.output_base64sha256
}

resource "aws_lambda_function" "agent_action" {
  filename         = data.archive_file.lambda_agents.output_path
  function_name    = "workflow-agent-action"
  role             = aws_iam_role.lambda_execution_role.arn
  handler          = "lambda_agents.action_agent_handler"
  runtime          = "python3.11"
  timeout          = 120
  memory_size      = 512

  environment {
    variables = {
      BEDROCK_MODEL           = "anthropic.claude-3-5-sonnet-20241022-v2:0"
      KNOWLEDGE_BASE_ID       = aws_bedrockagent_knowledge_base.workflow_kb.id
      AGENT_EXECUTION_TABLE   = aws_dynamodb_table.agent_executions.id
      WORKFLOW_BUCKET         = aws_s3_bucket.workflow_storage.id
    }
  }

  source_code_hash = data.archive_file.lambda_agents.output_base64sha256
}

resource "aws_lambda_function" "agent_supervisor" {
  filename         = data.archive_file.lambda_agents.output_path
  function_name    = "workflow-agent-supervisor"
  role             = aws_iam_role.lambda_execution_role.arn
  handler          = "lambda_agents.supervisor_agent_handler"
  runtime          = "python3.11"
  timeout          = 60
  memory_size      = 512

  environment {
    variables = {
      BEDROCK_MODEL           = "anthropic.claude-3-5-sonnet-20241022-v2:0"
      KNOWLEDGE_BASE_ID       = aws_bedrockagent_knowledge_base.workflow_kb.id
      AGENT_EXECUTION_TABLE   = aws_dynamodb_table.agent_executions.id
      WORKFLOW_BUCKET         = aws_s3_bucket.workflow_storage.id
    }
  }

  source_code_hash = data.archive_file.lambda_agents.output_base64sha256
}

# ============================================================================
# API Gateway
# ============================================================================

resource "aws_apigatewayv2_api" "workflow_api" {
  name          = "workflow-automation-api"
  protocol_type = "HTTP"
  
  cors_configuration {
    allow_origins = ["*"]
    allow_methods = ["*"]
    allow_headers = ["*"]
  }
}

resource "aws_apigatewayv2_stage" "prod" {
  api_id      = aws_apigatewayv2_api.workflow_api.id
  name        = var.environment
  auto_deploy = true

  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.api_gateway.arn
    format         = "$context.requestId $context.error.message"
  }
}

resource "aws_cloudwatch_log_group" "api_gateway" {
  name              = "/aws/apigateway/workflow-automation"
  retention_in_days = 7
}

# ============================================================================
# Bedrock Knowledge Base
# ============================================================================

resource "aws_bedrockagent_knowledge_base" "workflow_kb" {
  name             = "workflow-automation-kb"
  description      = "Knowledge base for workflow automation policies and procedures"
  role_arn         = aws_iam_role.bedrock_kb_role.arn
  knowledge_base_configuration {
    type = "VECTOR"
    vector_knowledge_base_configuration {
      embedding_model_arn = "arn:aws:bedrock:${var.aws_region}::foundation-model/amazon.titan-embed-text-v1"
    }
  }
  storage_configuration {
    type = "S3"
    s3_storage_configuration {
      bucket_arn = aws_s3_bucket.bedrock_knowledge_base.arn
    }
  }
}

resource "aws_iam_role" "bedrock_kb_role" {
  name = "workflow-automation-bedrock-kb-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "bedrock.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "bedrock_kb_policy" {
  name   = "workflow-automation-bedrock-kb-policy"
  role   = aws_iam_role.bedrock_kb_role.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:ListBucket"
        ]
        Resource = [
          aws_s3_bucket.bedrock_knowledge_base.arn,
          "${aws_s3_bucket.bedrock_knowledge_base.arn}/*"
        ]
      }
    ]
  })
}

# ============================================================================
# Step Functions State Machine
# ============================================================================

resource "aws_sfn_state_machine" "workflow_orchestration" {
  name       = "WorkflowOrchestration"
  role_arn   = aws_iam_role.stepfunctions_role.arn
  definition = jsonencode({
    Comment = "Workflow Orchestration State Machine"
    StartAt = "InitiateWorkflow"
    States = {
      InitiateWorkflow = {
        Type     = "Task"
        Resource = aws_lambda_function.agent_intake.arn
        Next     = "ProcessData"
        Retry = [
          {
            ErrorEquals   = ["States.TaskFailed"]
            IntervalSeconds = 2
            MaxAttempts   = 3
            BackoffRate   = 2
          }
        ]
      }
      ProcessData = {
        Type     = "Task"
        Resource = aws_lambda_function.agent_data.arn
        Next     = "MakeDecision"
        TimeoutSeconds = 120
      }
      MakeDecision = {
        Type     = "Task"
        Resource = aws_lambda_function.agent_decision.arn
        Next     = "CheckDecision"
      }
      CheckDecision = {
        Type = "Choice"
        Choices = [
          {
            Variable     = "$.status"
            StringEquals = "approved"
            Next         = "ExecuteAction"
          }
        ]
        Default = "HandleRejection"
      }
      ExecuteAction = {
        Type     = "Task"
        Resource = aws_lambda_function.agent_action.arn
        Next     = "Success"
      }
      HandleRejection = {
        Type = "Pass"
        Result = {
          status  = "rejected"
          message = "Workflow was rejected"
        }
        Next = "Success"
      }
      Success = {
        Type = "Succeed"
      }
    }
  })
}

resource "aws_iam_role" "stepfunctions_role" {
  name = "workflow-automation-stepfunctions-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "states.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "stepfunctions_policy" {
  name   = "workflow-automation-stepfunctions-policy"
  role   = aws_iam_role.stepfunctions_role.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "lambda:InvokeFunction"
        ]
        Resource = [
          aws_lambda_function.agent_intake.arn,
          aws_lambda_function.agent_data.arn,
          aws_lambda_function.agent_decision.arn,
          aws_lambda_function.agent_action.arn,
          aws_lambda_function.agent_supervisor.arn
        ]
      }
    ]
  })
}

# ============================================================================
# CloudWatch Monitoring
# ============================================================================

resource "aws_cloudwatch_log_group" "lambda_logs" {
  name              = "/aws/lambda/workflow-automation"
  retention_in_days = 7
}

resource "aws_cloudwatch_metric_alarm" "lambda_errors" {
  alarm_name          = "workflow-automation-lambda-errors"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "Errors"
  namespace           = "AWS/Lambda"
  period              = 60
  statistic           = "Sum"
  threshold           = 10
  alarm_description   = "Alert when Lambda error rate is high"
}

# ============================================================================
# Outputs
# ============================================================================

output "api_gateway_endpoint" {
  value       = aws_apigatewayv2_api.workflow_api.api_endpoint
  description = "API Gateway endpoint"
}

output "workflow_bucket" {
  value       = aws_s3_bucket.workflow_storage.id
  description = "S3 bucket for workflow storage"
}

output "bedrock_knowledge_base_id" {
  value       = aws_bedrockagent_knowledge_base.workflow_kb.id
  description = "Bedrock Knowledge Base ID"
}

output "state_machine_arn" {
  value       = aws_sfn_state_machine.workflow_orchestration.arn
  description = "Step Functions State Machine ARN"
}

# ============================================================================
# Data Sources
# ============================================================================

data "aws_caller_identity" "current" {}
