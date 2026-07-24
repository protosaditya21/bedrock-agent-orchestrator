# AWS-Native Deployment Guide

## Table of Contents
1. [Quick Start](#quick-start)
2. [Prerequisites](#prerequisites)
3. [Step-by-Step Deployment](#step-by-step-deployment)
4. [Bedrock Knowledge Base Setup](#bedrock-knowledge-base-setup)
5. [Testing](#testing)
6. [Monitoring](#monitoring)
7. [Cost Optimization](#cost-optimization)
8. [Troubleshooting](#troubleshooting)

---

## Quick Start

```bash
# 1. Prerequisites
aws --version          # AWS CLI v2
terraform --version   # >= 1.0

# 2. Clone and configure
git clone <repo>
cd enterprise-workflow-automation-aws
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars with your AWS account

# 3. Deploy
terraform init
terraform plan
terraform apply

# 4. Upload knowledge base documents
aws s3 cp policies/ s3://workflow-automation-bedrock-kb-prod-{account-id}/ --recursive

# 5. Create knowledge base data source
aws bedrock-agent create-knowledge-base-data-source \
  --knowledge-base-id <kb-id> \
  --data-source-configuration "type=S3,s3Configuration={bucketArn=arn:aws:s3:::...}"

# 6. Test API
curl https://{api-id}.execute-api.us-east-1.amazonaws.com/prod/health
```

---

## Prerequisites

### AWS Account Setup

1. **AWS Account** with appropriate permissions
2. **AWS CLI v2** installed and configured
3. **Terraform 1.0+** installed
4. **Bedrock Access** enabled in your region
   - Go to AWS Console → Bedrock → Model Access
   - Request access to Claude 3.5 Sonnet

### Required AWS Permissions

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "lambda:*",
        "apigateway:*",
        "dynamodb:*",
        "s3:*",
        "bedrock:*",
        "states:*",
        "iam:*",
        "logs:*",
        "cloudwatch:*",
        "secretsmanager:*"
      ],
      "Resource": "*"
    }
  ]
}
```

### Local Development Tools

```bash
# Install AWS CLI v2
# https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html

# Install Terraform
# https://www.terraform.io/downloads

# Install AWS SAM CLI (optional, for local testing)
pip install aws-sam-cli

# Install Python dependencies for testing
pip install boto3 pytest pytest-asyncio
```

---

## Step-by-Step Deployment

### Step 1: AWS Account Configuration

```bash
# Configure AWS credentials
aws configure

# Verify credentials
aws sts get-caller-identity
# Should output your AWS account ID and user ARN
```

### Step 2: Enable Bedrock Models

```bash
# List available models (must be in supported region)
aws bedrock list-foundation-models \
  --region us-east-1 \
  --query 'modelSummaries[?contains(modelName, `Claude`)].{Name:modelName,Id:modelId}'

# Check Bedrock model access
aws bedrock get-foundation-model-availability \
  --region us-east-1
```

### Step 3: Prepare Terraform Configuration

```bash
# Copy example configuration
cp terraform.tfvars.example terraform.tfvars

# Edit terraform.tfvars
cat terraform.tfvars
```

**terraform.tfvars:**
```hcl
aws_region  = "us-east-1"
environment = "production"
project_name = "workflow-automation"
```

### Step 4: Deploy Infrastructure

```bash
# Initialize Terraform (first time only)
terraform init

# Validate configuration
terraform validate

# Create and review execution plan
terraform plan -out=tfplan

# Apply the plan
terraform apply tfplan

# Save outputs
terraform output -json > outputs.json
```

**Expected deployment time:** 3-5 minutes

### Step 5: Verify Deployment

```bash
# Get API Gateway endpoint
API_ENDPOINT=$(terraform output -raw api_gateway_endpoint)
echo $API_ENDPOINT

# Test health endpoint
curl ${API_ENDPOINT}/health

# Expected response:
# {"status":"healthy","service":"orchestrator"}
```

---

## Bedrock Knowledge Base Setup

### Step 1: Prepare Knowledge Base Documents

Create documents in `knowledge-base/` directory:

```
knowledge-base/
├── policies/
│   ├── approval_policy.md
│   ├── escalation_policy.md
│   └── sla_policy.md
├── procedures/
│   ├── invoice_processing.md
│   ├── customer_support.md
│   └── data_retrieval.md
└── faq/
    ├── common_questions.md
    └── troubleshooting.md
```

**Example document (approval_policy.md):**
```markdown
# Invoice Approval Policy

## Overview
All invoices must go through a standardized approval process.

## Approval Rules
1. Invoices under $1,000: Auto-approved
2. Invoices $1,000-$5,000: Manager approval required
3. Invoices over $5,000: Director approval required

## Escalation
- If no approval within 24 hours: Escalate to CFO
- Duplicate invoices: Automatic rejection

## References
- Finance Code: FC-2024-001
- Last Updated: 2024-01-15
```

### Step 2: Upload Documents to S3

```bash
# Set variables
KB_BUCKET=$(terraform output -raw bedrock_kb_bucket)
AWS_REGION="us-east-1"

# Upload documents
aws s3 sync knowledge-base/ s3://${KB_BUCKET}/ \
  --region ${AWS_REGION} \
  --sse AES256

# Verify upload
aws s3 ls s3://${KB_BUCKET}/ --recursive
```

### Step 3: Create Knowledge Base Data Source

```bash
# Get Knowledge Base ID
KB_ID=$(terraform output -raw bedrock_knowledge_base_id)

# Get S3 bucket ARN
S3_BUCKET=$(terraform output -raw bedrock_kb_bucket)
S3_ARN="arn:aws:s3:::${S3_BUCKET}"

# Create data source
aws bedrock-agent create-knowledge-base-data-source \
  --knowledge-base-id ${KB_ID} \
  --name "workflow-documentation" \
  --data-source-configuration '{
    "type": "S3",
    "s3Configuration": {
      "bucketArn": "'${S3_ARN}'",
      "inclusionPatterns": ["**/*.md"],
      "exclusionPatterns": [".git/**", ".*"]
    }
  }' \
  --region ${AWS_REGION}

# Start ingestion (indexing)
aws bedrock-agent start-ingestion-job \
  --knowledge-base-id ${KB_ID} \
  --data-source-id <data-source-id> \
  --region ${AWS_REGION}

# Check ingestion status
aws bedrock-agent get-ingestion-job \
  --knowledge-base-id ${KB_ID} \
  --data-source-id <data-source-id> \
  --ingestion-job-id <job-id> \
  --region ${AWS_REGION}
```

### Step 4: Update Lambda Environment Variables

```bash
# Get Knowledge Base ID (if not already set)
KB_ID=$(terraform output -raw bedrock_knowledge_base_id)

# Update Lambda functions with KB_ID
for FUNCTION in intake decision data action supervisor; do
  aws lambda update-function-configuration \
    --function-name workflow-agent-${FUNCTION} \
    --environment "Variables={KNOWLEDGE_BASE_ID=${KB_ID}}" \
    --region us-east-1
done
```

---

## Testing

### Test 1: Health Check

```bash
API_ENDPOINT=$(terraform output -raw api_gateway_endpoint)

curl -X GET ${API_ENDPOINT}/health
# Expected: {"status":"healthy"}
```

### Test 2: List Agents

```bash
curl -X GET ${API_ENDPOINT}/agents
```

### Test 3: Execute Workflow

```bash
curl -X POST ${API_ENDPOINT}/workflows/execute \
  -H "Content-Type: application/json" \
  -d '{
    "workflow_name": "process_invoice",
    "input_data": {
      "invoice_id": "INV-001",
      "amount": 5000,
      "vendor_id": "VENDOR-123"
    },
    "priority": "high"
  }'

# Expected response:
# {
#   "workflow_instance_id": "wf-inst-xyz",
#   "status": "accepted",
#   "execution_arn": "arn:aws:states:..."
# }
```

### Test 4: Check Workflow Status

```bash
WORKFLOW_ID="wf-inst-xyz"  # From previous response

curl -X GET ${API_ENDPOINT}/workflows/${WORKFLOW_ID}

# Expected response:
# {
#   "workflow_instance_id": "wf-inst-xyz",
#   "status": "completed",
#   "input_data": {...},
#   "output_data": {...}
# }
```

### Test 5: Local Lambda Testing

```bash
# Create test event
cat > test-event.json << 'EOF'
{
  "workflow_instance_id": "wf-inst-test-001",
  "agent_type": "intake",
  "input_data": {
    "request": "Please process invoice INV-001 for $5000"
  }
}
EOF

# Invoke Lambda locally (requires SAM)
sam local invoke WorkflowAgentIntakeFunction --event test-event.json

# Or test in AWS
aws lambda invoke \
  --function-name workflow-agent-intake \
  --payload file://test-event.json \
  response.json
  
cat response.json
```

---

## Monitoring

### CloudWatch Logs

```bash
# View Lambda logs (real-time)
aws logs tail /aws/lambda/workflow-orchestrator --follow

# View specific function
aws logs tail /aws/lambda/workflow-agent-intake --follow

# Query logs
aws logs filter-log-events \
  --log-group-name /aws/lambda/workflow-orchestrator \
  --filter-pattern "ERROR"
```

### CloudWatch Metrics

```bash
# Get Lambda duration metrics
aws cloudwatch get-metric-statistics \
  --namespace AWS/Lambda \
  --metric-name Duration \
  --dimensions Name=FunctionName,Value=workflow-orchestrator \
  --start-time $(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%S) \
  --end-time $(date -u +%Y-%m-%dT%H:%M:%S) \
  --period 300 \
  --statistics Average,Maximum

# Get error metrics
aws cloudwatch get-metric-statistics \
  --namespace AWS/Lambda \
  --metric-name Errors \
  --dimensions Name=FunctionName,Value=workflow-orchestrator \
  --start-time $(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%S) \
  --end-time $(date -u +%Y-%m-%dT%H:%M:%S) \
  --period 300 \
  --statistics Sum
```

### DynamoDB Monitoring

```bash
# Check table metrics
aws cloudwatch get-metric-statistics \
  --namespace AWS/DynamoDB \
  --metric-name ConsumedWriteCapacityUnits \
  --dimensions Name=TableName,Value=WorkflowInstances \
  --start-time $(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%S) \
  --end-time $(date -u +%Y-%m-%dT%H:%M:%S) \
  --period 60 \
  --statistics Sum
```

### Dashboard Creation

```bash
# Create CloudWatch dashboard
aws cloudwatch put-dashboard \
  --dashboard-name WorkflowAutomation \
  --dashboard-body file://dashboard.json
```

**dashboard.json:**
```json
{
  "widgets": [
    {
      "type": "metric",
      "properties": {
        "metrics": [
          ["AWS/Lambda", "Duration", {"stat": "Average"}],
          ["AWS/Lambda", "Errors", {"stat": "Sum"}],
          ["AWS/Lambda", "Invocations", {"stat": "Sum"}],
          ["AWS/DynamoDB", "ConsumedWriteCapacityUnits"],
          ["AWS/ApiGateway", "Count"],
          ["AWS/ApiGateway", "4XXError"],
          ["AWS/ApiGateway", "5XXError"]
        ],
        "period": 300,
        "stat": "Average",
        "region": "us-east-1",
        "title": "Workflow Automation Metrics"
      }
    }
  ]
}
```

---

## Cost Optimization

### 1. Estimate Monthly Costs

| Service | Usage | Cost |
|---------|-------|------|
| **Lambda** | 1M invocations, 100K GB-seconds | $2,000 |
| **Bedrock** | 1B input tokens, 500M output tokens | $15,000 |
| **DynamoDB** | On-demand, 10M requests | $4,000 |
| **S3** | 50GB storage, 1M requests | $1,500 |
| **API Gateway** | 1M requests | $350 |
| **CloudWatch** | Logs & metrics | $500 |
| **Total** | | **$23,350/month** |

### 2. Cost Optimization Strategies

```bash
# Reserve DynamoDB capacity
aws dynamodb update-table \
  --table-name WorkflowInstances \
  --billing-mode PROVISIONED \
  --provisioned-throughput ReadCapacityUnits=100,WriteCapacityUnits=100

# Use S3 Intelligent-Tiering
aws s3api put-bucket-intelligent-tiering-configuration \
  --bucket workflow-automation-prod-* \
  --id AutoTierConfig \
  --intelligent-tiering-configuration file://tiering.json

# Enable Lambda insights (for better metrics)
aws lambda update-function-configuration \
  --function-name workflow-orchestrator \
  --layers arn:aws:lambda:us-east-1:580254703988:layer:LambdaInsightsExtension:13
```

---

## Troubleshooting

### Issue: Bedrock API Errors

```bash
# Check model access
aws bedrock list-foundation-models \
  --region us-east-1 \
  --query 'modelSummaries[?modelId==`anthropic.claude-3-5-sonnet-20241022-v2:0`]'

# Check IAM permissions
aws iam simulate-principal-policy \
  --policy-source-arn $(aws sts get-caller-identity --query Arn) \
  --action-names bedrock:InvokeModel \
  --resource-arns '*'

# View Lambda function logs for Bedrock errors
aws logs tail /aws/lambda/workflow-agent-intake --follow
```

### Issue: Lambda Timeout

```bash
# Increase Lambda timeout
aws lambda update-function-configuration \
  --function-name workflow-orchestrator \
  --timeout 300

# Check execution duration
aws cloudwatch get-metric-statistics \
  --namespace AWS/Lambda \
  --metric-name Duration \
  --dimensions Name=FunctionName,Value=workflow-orchestrator \
  --start-time $(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%S) \
  --end-time $(date -u +%Y-%m-%dT%H:%M:%S) \
  --period 300 \
  --statistics Maximum
```

### Issue: DynamoDB Throttling

```bash
# Check capacity
aws dynamodb describe-table --table-name WorkflowInstances

# Increase capacity
aws dynamodb update-table \
  --table-name WorkflowInstances \
  --billing-mode PAY_PER_REQUEST  # Switch to on-demand
```

### Issue: Knowledge Base Retrieval Not Working

```bash
# Check ingestion status
aws bedrock-agent list-ingestion-jobs \
  --knowledge-base-id <kb-id>

# Restart ingestion
aws bedrock-agent start-ingestion-job \
  --knowledge-base-id <kb-id> \
  --data-source-id <ds-id>

# Test retrieval manually
aws bedrock-agent-runtime retrieve \
  --knowledge-base-id <kb-id> \
  --search-query "invoice approval policy"
```

### Issue: API Gateway 500 Errors

```bash
# Check API logs
aws logs tail /aws/apigateway/workflow-automation --follow

# Check Lambda function logs
for fn in intake decision data action supervisor; do
  echo "=== $fn ==="
  aws logs tail /aws/lambda/workflow-agent-${fn} --follow
done
```

---

## Advanced Configuration

### 1. Custom Domain Name

```bash
# Create hosted zone (if not exists)
aws route53 create-hosted-zone \
  --name workflow-api.example.com \
  --caller-reference $(date +%s)

# Create ACM certificate
aws acm request-certificate \
  --domain-name workflow-api.example.com \
  --validation-method DNS

# Create API Gateway domain
aws apigatewayv2 create-domain-name \
  --domain-name workflow-api.example.com \
  --domain-name-configurations CertificateArn=arn:aws:acm:...
```

### 2. API Key & Usage Plans

```bash
# Create API key
aws apigatewayv2 create-api-key \
  --name workflow-api-key \
  --description "Key for workflow API"

# Create usage plan
aws apigatewayv2 create-usage-plan \
  --name workflow-usage-plan \
  --throttle BurstLimit=1000,RateLimit=100
```

### 3. VPC Integration (if needed)

```bash
# Place Lambda in VPC
aws lambda update-function-configuration \
  --function-name workflow-orchestrator \
  --vpc-config SubnetIds=subnet-xxx,SecurityGroupIds=sg-xxx
```

---

## Cleanup

```bash
# Destroy all AWS resources
terraform destroy

# Confirm deletion
echo "y" | terraform destroy

# Verify deletion
aws s3 ls
aws dynamodb list-tables
aws lambda list-functions
```

---

**Last Updated:** 2024  
**Version:** 1.0
