# Enterprise Workflow Automation - AWS Native Architecture

## Executive Summary

This document describes a **serverless AWS-native** agentic AI system using:
- **AWS Bedrock** - Foundation models and knowledge base
- **AWS Lambda** - Serverless compute for agents and orchestration
- **API Gateway** - REST API and request management
- **S3** - Workflow definitions, state, and artifact storage
- **DynamoDB** - Fast, scalable state management
- **EventBridge** - Workflow orchestration and event routing
- **SNS/SQS** - Asynchronous messaging

## 1. Architecture Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                        CLIENT LAYER                             │
│              (Web Apps, Mobile, Third-party APIs)               │
└────────────────────────┬────────────────────────────────────────┘
                         │
                         ▼
┌─────────────────────────────────────────────────────────────────┐
│                  AWS API GATEWAY                                │
│  (Authentication, Rate Limiting, Request Validation, Logging)   │
└────────────────────────┬────────────────────────────────────────┘
                         │
         ┌───────────────┼───────────────┐
         │               │               │
         ▼               ▼               ▼
    ┌─────────┐   ┌──────────┐   ┌──────────────┐
    │ Intake  │   │Workflow  │   │ Status       │
    │ Lambda  │   │  Lambda  │   │ Lambda       │
    └────┬────┘   └────┬─────┘   └──────┬───────┘
         │             │                │
         └─────────────┼────────────────┘
                       │
                       ▼
         ┌─────────────────────────────┐
         │  EventBridge Orchestrator    │
         │  (Workflow State Machine)    │
         └──────┬──────────────────────┘
                │
    ┌───────────┼───────────────────────────────┐
    ▼           ▼           ▼           ▼       ▼
┌────────┐ ┌────────┐ ┌─────────┐ ┌────────┐ ┌────────┐
│Intake  │ │Decision│ │  Data   │ │Action  │ │Super   │
│Lambda  │ │Lambda  │ │ Lambda  │ │Lambda  │ │visor   │
│Agent   │ │Agent   │ │ Agent   │ │Agent   │ │Lambda  │
└────┬───┘ └───┬────┘ └────┬────┘ └───┬────┘ └───┬────┘
     │         │           │          │          │
     └─────────┼───────────┼──────────┼──────────┘
               │           │          │
    ┌──────────┼───────────┼──────────┼──────────────┐
    ▼          ▼           ▼          ▼              ▼
┌─────────┐ ┌────────┐ ┌────────┐ ┌────────┐ ┌──────────┐
│Bedrock  │ │DynamoDB│ │  S3    │ │Secrets │ │CloudWatch│
│KnowBase │ │ State  │ │Artifacts│ │Manager │ │ Logging  │
└─────────┘ └────────┘ └────────┘ └────────┘ └──────────┘
```

## 2. AWS Services Integration

### 2.1 AWS Bedrock

**Knowledge Base Configuration:**
- Document storage: S3 (RAG source)
- Chunking strategy: Fixed 512-token chunks with 100-token overlap
- Embedding model: Titan Embeddings
- Search type: Semantic + keyword hybrid

**LLM Models:**
- Primary: Claude 3.5 Sonnet (claude-3-5-sonnet-20241022)
- Fallback: Claude 3 Opus
- Fast inference: Claude 3 Haiku

**Feature:** On-demand pricing, no infrastructure management

### 2.2 AWS Lambda

**Execution Model:**
- Language: Python 3.11
- Memory: 512 MB (agents), 1024 MB (orchestrator)
- Timeout: 300 seconds (5 minutes)
- Concurrency: Auto-scaling (no reserved concurrency needed)

**Lambda Functions:**

```
1. intake-agent-lambda
   - Entry point: process_intake_request()
   - Timeout: 60s
   - Memory: 512 MB
   - Trigger: API Gateway

2. decision-agent-lambda
   - Entry point: make_decision()
   - Timeout: 120s
   - Memory: 512 MB
   - Trigger: EventBridge

3. data-agent-lambda
   - Entry point: process_data()
   - Timeout: 120s
   - Memory: 1024 MB
   - Trigger: EventBridge

4. action-agent-lambda
   - Entry point: execute_action()
   - Timeout: 120s
   - Memory: 512 MB
   - Trigger: EventBridge

5. supervisor-agent-lambda
   - Entry point: monitor_workflow()
   - Timeout: 60s
   - Memory: 512 MB
   - Trigger: EventBridge (periodic)

6. orchestrator-lambda
   - Entry point: orchestrate_workflow()
   - Timeout: 300s
   - Memory: 1024 MB
   - Trigger: EventBridge, API Gateway

7. workflow-status-lambda
   - Entry point: get_workflow_status()
   - Timeout: 30s
   - Memory: 256 MB
   - Trigger: API Gateway
```

### 2.3 API Gateway

**REST API Structure:**
```
/api
  /v1
    /workflows
      POST   / (execute workflow)
      GET    /{workflow_id} (get status)
      DELETE /{workflow_id} (cancel)
    /agents
      GET    / (list agents)
      GET    /{agent_type} (agent details)
    /health
      GET    / (health check)
```

**Features:**
- Request/Response validation
- API Keys for rate limiting
- CloudWatch logging
- Request/response transformation
- CORS configuration

### 2.4 S3 Storage

**Bucket Structure:**
```
s3://workflow-automation-prod/
├── workflows/                    # Workflow definitions
│   ├── process_invoice.json
│   └── customer_support.json
├── state/                        # Workflow instance state
│   ├── wf-inst-001/
│   │   ├── state.json
│   │   └── execution_log.jsonl
│   └── wf-inst-002/
├── artifacts/                    # Output artifacts
│   ├── wf-inst-001/
│   │   └── approval_document.pdf
│   └── wf-inst-002/
├── bedrock-knowledge/            # Knowledge base documents
│   ├── policies/
│   ├── procedures/
│   └── faq/
└── logs/                         # Application logs
    ├── agent_executions.jsonl
    └── orchestrator_events.jsonl
```

**Lifecycle Policies:**
- Transition to Glacier after 90 days
- Delete after 2 years
- MFA delete enabled for critical folders

### 2.5 DynamoDB

**Tables:**

**1. WorkflowInstances**
```
PK: workflow_instance_id (String)
SK: created_timestamp (Number)
Attributes:
  - workflow_name (String)
  - status (String: pending, running, completed, failed)
  - input_data (Map)
  - output_data (Map)
  - error_message (String)
  - created_at (Number)
  - updated_at (Number)
  - completed_at (Number)
  - total_duration_ms (Number)
  - agent_execution_count (Number)
  
TTL: expires_at (30 days)
GSI1: workflow_name-created_at (for querying by workflow type)
GSI2: status-created_at (for querying by status)
```

**2. AgentExecutions**
```
PK: workflow_instance_id (String)
SK: agent_execution_id (String)
Attributes:
  - agent_type (String)
  - agent_name (String)
  - status (String)
  - input_data (Map)
  - output_data (Map)
  - reasoning (Map)
  - plan (Map)
  - tools_used (List<String>)
  - started_at (Number)
  - completed_at (Number)
  - duration_ms (Number)
  - error_message (String)
```

**3. AgentMemory**
```
PK: agent_id (String)
SK: memory_key (String)
Attributes:
  - memory_type (String: short-term, long-term, knowledge)
  - value (String or Map)
  - embedding_vector (List<Number>)
  - importance (Number: 0.0-1.0)
  - created_at (Number)
  - accessed_at (Number)
  - ttl (Number: seconds)
  
TTL: expires_at
```

### 2.6 EventBridge

**State Machine (Step Functions Alternative):**
- Workflow definition as JSON
- Step transitions based on agent execution results
- Automatic retry and error handling
- Audit trail via EventBridge logs

**Events:**
- `workflow.started`
- `workflow.step_completed`
- `workflow.step_failed`
- `workflow.completed`
- `workflow.failed`
- `agent.reasoning.completed`
- `agent.action.executed`

### 2.7 SNS/SQS

**SNS Topics:**
- `workflow-notifications` - Workflow status updates
- `agent-errors` - Agent execution errors
- `escalations` - Manual escalation alerts

**SQS Queues:**
- `workflow-deadletter-queue` - Failed workflow retries
- `async-tasks` - Background task processing

## 3. Workflow Execution Flow

### Step 1: Request Ingestion
```
Client Request
    ↓
API Gateway
    ↓
intake-agent-lambda (Lambda)
    ↓
Parse & Validate Request
    ↓
Store workflow instance in DynamoDB
    ↓
Publish workflow.started event to EventBridge
```

### Step 2: Orchestration
```
EventBridge State Machine
    ↓
Determine next agent based on workflow definition
    ↓
Invoke appropriate agent Lambda
    ↓
Wait for response (async via Lambda)
```

### Step 3: Agent Execution
```
Agent Lambda Receives Event
    ↓
Call Bedrock API (Claude + Knowledge Base)
    ↓
Process Bedrock Response
    ↓
Execute tools/actions
    ↓
Store execution in DynamoDB
    ↓
Publish agent.completed event
```

### Step 4: State Management
```
Each agent execution:
    ↓
Stores state in DynamoDB
    ↓
Logs to S3 (execution_log.jsonl)
    ↓
Updates workflow instance status
    ↓
EventBridge triggers next step
```

### Step 5: Response
```
Workflow Completion
    ↓
Store final state to S3
    ↓
Send notification via SNS
    ↓
Return response to client via API Gateway
```

## 4. Agent Implementation in Lambda

### Base Agent Lambda Pattern

```python
# lambda_function.py
import json
import boto3
from datetime import datetime

bedrock = boto3.client('bedrock-runtime')
dynamodb = boto3.resource('dynamodb')
s3 = boto3.client('s3')

BEDROCK_MODEL = 'anthropic.claude-3-5-sonnet-20241022-v2:0'
KNOWLEDGE_BASE_ID = 'XXXXXX'

async def bedrock_agent_call(messages, system_prompt, tools=None):
    """Call Bedrock with knowledge base integration"""
    
    # Build request with knowledge base retrieval
    request_body = {
        "messages": messages,
        "system": system_prompt,
        "max_tokens": 4096,
        "temperature": 0.7,
        "tools": tools or []
    }
    
    # Invoke Bedrock
    response = bedrock.invoke_model(
        modelId=BEDROCK_MODEL,
        body=json.dumps(request_body)
    )
    
    return json.loads(response['body'].read())

def lambda_handler(event, context):
    """Lambda handler for agent execution"""
    
    workflow_id = event['workflow_instance_id']
    agent_type = event['agent_type']
    input_data = event['input_data']
    
    # Execute agent logic
    result = agent_reasoning_loop(
        workflow_id=workflow_id,
        agent_type=agent_type,
        input_data=input_data
    )
    
    # Store execution in DynamoDB
    table = dynamodb.Table('AgentExecutions')
    table.put_item(Item={
        'workflow_instance_id': workflow_id,
        'agent_execution_id': result['execution_id'],
        'agent_type': agent_type,
        'status': result['status'],
        'output_data': result['output'],
        'duration_ms': result['duration_ms'],
        'started_at': int(datetime.utcnow().timestamp() * 1000)
    })
    
    return {
        'statusCode': 200,
        'body': json.dumps(result)
    }
```

## 5. Bedrock Knowledge Base Integration

### Knowledge Base Setup

```python
def retrieve_from_knowledge_base(query: str, max_results: int = 5):
    """Retrieve documents from Bedrock Knowledge Base"""
    
    bedrock_agent = boto3.client('bedrock-agent-runtime')
    
    response = bedrock_agent.retrieve(
        knowledgeBaseId=KNOWLEDGE_BASE_ID,
        retrievalConfiguration={
            'vectorSearchConfiguration': {
                'numberOfResults': max_results,
                'overrideSearchType': 'HYBRID'  # Semantic + Keyword
            }
        },
        searchQuery=query
    )
    
    # Extract and format retrieved documents
    documents = []
    for result in response['retrievalResults']:
        documents.append({
            'content': result['content']['text'],
            'source': result['location']['s3Location']['uri'],
            'score': result['score']
        })
    
    return documents

def agent_with_knowledge_base(agent_query: str, system_prompt: str):
    """Invoke agent with knowledge base context"""
    
    # Retrieve relevant documents
    knowledge_docs = retrieve_from_knowledge_base(agent_query)
    
    # Build enhanced system prompt with knowledge
    enhanced_prompt = f"""{system_prompt}

You have access to the following knowledge base documents:

{json.dumps(knowledge_docs, indent=2)}

Use this information to inform your decision making."""
    
    # Call Bedrock
    response = bedrock_runtime.invoke_model(
        modelId=BEDROCK_MODEL,
        body=json.dumps({
            "messages": [{"role": "user", "content": agent_query}],
            "system": enhanced_prompt,
            "max_tokens": 4096
        })
    )
    
    return json.loads(response['body'].read())
```

## 6. EventBridge State Machine

```json
{
  "Comment": "Workflow Orchestration State Machine",
  "StartAt": "InitiateWorkflow",
  "States": {
    "InitiateWorkflow": {
      "Type": "Task",
      "Resource": "arn:aws:lambda:region:account:function:intake-agent-lambda",
      "Next": "CheckIntakeResult",
      "Retry": [
        {
          "ErrorEquals": ["States.TaskFailed"],
          "IntervalSeconds": 2,
          "MaxAttempts": 3,
          "BackoffRate": 2
        }
      ]
    },
    "CheckIntakeResult": {
      "Type": "Choice",
      "Choices": [
        {
          "Variable": "$.status",
          "StringEquals": "success",
          "Next": "DataProcessing"
        },
        {
          "Variable": "$.status",
          "StringEquals": "error",
          "Next": "HandleError"
        }
      ],
      "Default": "HandleError"
    },
    "DataProcessing": {
      "Type": "Task",
      "Resource": "arn:aws:lambda:region:account:function:data-agent-lambda",
      "Next": "DecisionMaking",
      "TimeoutSeconds": 120
    },
    "DecisionMaking": {
      "Type": "Task",
      "Resource": "arn:aws:lambda:region:account:function:decision-agent-lambda",
      "Next": "CheckDecision"
    },
    "CheckDecision": {
      "Type": "Choice",
      "Choices": [
        {
          "Variable": "$.decision",
          "StringEquals": "approved",
          "Next": "ExecuteAction"
        },
        {
          "Variable": "$.decision",
          "StringEquals": "rejected",
          "Next": "NotifyRejection"
        }
      ],
      "Default": "EscalateDecision"
    },
    "ExecuteAction": {
      "Type": "Task",
      "Resource": "arn:aws:lambda:region:account:function:action-agent-lambda",
      "Next": "CompleteWorkflow"
    },
    "CompleteWorkflow": {
      "Type": "Task",
      "Resource": "arn:aws:states:::dynamodb:updateItem",
      "Parameters": {
        "TableName": "WorkflowInstances",
        "Key": {
          "workflow_instance_id": {
            "S.$": "$.workflow_instance_id"
          }
        },
        "UpdateExpression": "SET #status = :status, completed_at = :timestamp",
        "ExpressionAttributeNames": {
          "#status": "status"
        },
        "ExpressionAttributeValues": {
          ":status": {"S": "completed"},
          ":timestamp": {"N.$": "$.timestamp"}
        }
      },
      "Next": "Success"
    },
    "HandleError": {
      "Type": "Task",
      "Resource": "arn:aws:lambda:region:account:function:supervisor-agent-lambda",
      "Next": "Failed"
    },
    "Failed": {
      "Type": "Fail",
      "Error": "WorkflowFailed",
      "Cause": "Workflow execution failed"
    },
    "Success": {
      "Type": "Succeed"
    }
  }
}
```

## 7. API Gateway Configuration

### REST API Resource Structure

```
/api (Base Resource)
  /v1 (Version)
    /workflows (Resource)
      / (Any Method)
        POST:
          Integration: Lambda (orchestrator-lambda)
          Request: {workflow_name, input_data, priority}
          Response: {workflow_instance_id, status}
          
      /{workflow_id} (Resource)
        GET:
          Integration: Lambda (workflow-status-lambda)
          Response: {workflow_instance_id, status, output_data, ...}
          
        DELETE:
          Integration: Lambda (orchestrator-lambda)
          Parameters: cancel=true
          
    /agents (Resource)
      / (Any Method)
        GET:
          Integration: Lambda (agents-list-lambda)
          Response: [{agent_type, agent_name, tools}]
          
    /health (Resource)
      / (Any Method)
        GET:
          Integration: Mock
          Response: {status: "healthy"}
```

### Authorization

```
Authorization Type: AWS_IAM
  OR
API Key + Stage
  OR
OAuth 2.0 (via API Gateway authorizer Lambda)
```

## 8. Security Architecture

### IAM Roles and Policies

```
LambdaExecutionRole:
  ├── bedrock:InvokeModel
  ├── bedrock:Retrieve
  ├── dynamodb:GetItem, PutItem, UpdateItem, Query
  ├── s3:GetObject, PutObject
  ├── secretsmanager:GetSecretValue
  └── logs:CreateLogGroup, CreateLogStream, PutLogEvents

APIGatewayRole:
  ├── lambda:InvokeFunction
  └── logs:CreateLogGroup, CreateLogStream

StatesExecutionRole:
  ├── lambda:InvokeFunction
  ├── dynamodb:UpdateItem
  └── sns:Publish
```

### Encryption

- **Data in Transit**: TLS 1.2+ (API Gateway)
- **Data at Rest**: S3 encryption (SSE-S3), DynamoDB encryption (AWS-managed)
- **Secrets**: AWS Secrets Manager (API keys, Bedrock credentials)

## 9. Monitoring & Observability

### CloudWatch

**Log Groups:**
- `/aws/lambda/intake-agent-lambda`
- `/aws/lambda/decision-agent-lambda`
- `/aws/lambda/data-agent-lambda`
- `/aws/lambda/action-agent-lambda`
- `/aws/lambda/supervisor-agent-lambda`
- `/aws/lambda/orchestrator-lambda`
- `/aws/apigateway/workflow-automation-api`

**Metrics:**
- Lambda duration, errors, throttles
- API Gateway latency, errors, requests
- DynamoDB read/write capacity, throttles
- Bedrock API calls, tokens used, errors

**Alarms:**
- Lambda error rate > 1%
- Lambda duration > 30s (average)
- API Gateway 4xx errors > 5%
- DynamoDB throttling
- Bedrock API errors

### X-Ray Tracing

```
Service Map:
  API Gateway → intake-agent-lambda
             → orchestrator-lambda
             → decision-agent-lambda → Bedrock
             → data-agent-lambda → DynamoDB
             → action-agent-lambda
             → supervisor-agent-lambda
```

## 10. Deployment & Infrastructure (Terraform)

### AWS Resources

```hcl
# API Gateway
resource "aws_apigatewayv2_api" "workflow_api"
resource "aws_apigatewayv2_stage" "prod"
resource "aws_apigatewayv2_integration" "lambda_integration"

# Lambda Functions
resource "aws_lambda_function" "intake_agent"
resource "aws_lambda_function" "decision_agent"
resource "aws_lambda_function" "data_agent"
resource "aws_lambda_function" "action_agent"
resource "aws_lambda_function" "supervisor_agent"
resource "aws_lambda_function" "orchestrator"

# DynamoDB
resource "aws_dynamodb_table" "workflow_instances"
resource "aws_dynamodb_table" "agent_executions"
resource "aws_dynamodb_table" "agent_memory"

# S3
resource "aws_s3_bucket" "workflow_storage"
resource "aws_s3_bucket_versioning" "workflow_storage_versioning"
resource "aws_s3_bucket_encryption" "workflow_storage_encryption"

# EventBridge
resource "aws_cloudwatch_event_rule" "workflow_orchestration"
resource "aws_cloudwatch_event_target" "lambda_targets"

# IAM
resource "aws_iam_role" "lambda_execution_role"
resource "aws_iam_role_policy" "lambda_policy"

# Bedrock Knowledge Base
resource "aws_bedrockagent_knowledge_base" "workflow_kb"
resource "aws_s3_bucket" "bedrock_knowledge_source"

# CloudWatch
resource "aws_cloudwatch_log_group" "lambda_logs"
resource "aws_cloudwatch_metric_alarm" "lambda_errors"
```

## 11. Cost Optimization

### Estimated Monthly Costs (100,000 workflows)

| Service | Usage | Cost |
|---------|-------|------|
| **Lambda** | 100M invocations, 1B GB-seconds | $20,000 |
| **Bedrock** | 500M input tokens, 200M output tokens | $15,000 |
| **DynamoDB** | On-demand, ~50M requests | $8,000 |
| **S3** | 50GB storage, 1M requests | $1,500 |
| **API Gateway** | 100M requests | $3,500 |
| **EventBridge** | 100M events | $500 |
| **CloudWatch** | Logs, metrics, alarms | $2,000 |
| **Total** | | **~$50,500/month** |

### Optimization Strategies

1. **DynamoDB On-Demand** - Auto-scales with traffic
2. **Lambda Provisioned Concurrency** - For consistent throughput
3. **S3 Intelligent-Tiering** - Automatic cost optimization
4. **Bedrock Batch API** - For non-real-time processing
5. **Reserved Capacity** - For predictable workloads

## 12. Comparison: FastAPI vs Lambda Architecture

| Aspect | FastAPI | Lambda |
|--------|---------|--------|
| Deployment | Container (K8s) | Serverless (automatic) |
| Scaling | Manual or HPA | Automatic |
| Cost Model | Per instance-hour | Per invocation |
| Latency | 100-500ms | 100-1000ms (cold start) |
| Max Duration | Unlimited | 15 minutes |
| State Management | In-memory/Redis | DynamoDB/S3 |
| Monitoring | Prometheus/Grafana | CloudWatch/X-Ray |
| Operations | Cluster management | AWS managed |

---

**Document Version**: 2.0 (AWS-Native)  
**Last Updated**: 2024  
**Status**: Production Ready for AWS
