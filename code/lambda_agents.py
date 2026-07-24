"""
Lambda Agent Functions
Implements specialized agents using Bedrock with Knowledge Base integration
"""

import json
import boto3
import uuid
from datetime import datetime
from typing import Dict, Any, List

# AWS Clients
bedrock_runtime = boto3.client('bedrock-runtime')
bedrock_agent = boto3.client('bedrock-agent-runtime')
dynamodb = boto3.resource('dynamodb')
s3 = boto3.client('s3')

# Configuration
BEDROCK_MODEL = 'anthropic.claude-3-5-sonnet-20241022-v2:0'
KNOWLEDGE_BASE_ID = 'YOUR_KNOWLEDGE_BASE_ID'  # Set via environment variable
AGENT_EXECUTION_TABLE = 'AgentExecutions'
AGENT_MEMORY_TABLE = 'AgentMemory'
WORKFLOW_BUCKET = 'workflow-automation-prod'

# System Prompts for Each Agent Type
SYSTEM_PROMPTS = {
    'intake': """You are an Intake Agent in an enterprise workflow automation system.
Your role is to:
1. Receive and validate incoming requests
2. Extract the core intent and business entities
3. Determine the appropriate workflow to route to
4. Identify any missing information
5. Provide clear classification of the request

Be thorough but efficient. Ask clarifying questions if needed.
Consult the knowledge base for any ambiguous business terms.
Return your analysis in JSON format.""",

    'decision': """You are a Decision Agent in an enterprise workflow automation system.
Your role is to:
1. Analyze complex business data
2. Apply business rules and policies from the knowledge base
3. Make informed decisions based on available information
4. Identify edge cases requiring escalation
5. Provide clear decision rationale

Always explain your reasoning and confidence level (0.0-1.0).
Reference specific policies from the knowledge base when applicable.
Return your decision in JSON format with:
  - decision: approved/rejected/escalate
  - confidence: 0.0-1.0
  - reasoning: explanation
  - policy_references: list of policies applied""",

    'data': """You are a Data Processing Agent in an enterprise workflow automation system.
Your role is to:
1. Query and retrieve relevant data
2. Transform and normalize data
3. Aggregate information from multiple sources
4. Validate data integrity
5. Prepare data for downstream processing

Be careful with data accuracy. Use the knowledge base for schema information.
Return processed data in JSON format.""",

    'action': """You are an Action Agent in an enterprise workflow automation system.
Your role is to:
1. Execute business actions (create, update, delete)
2. Update external systems
3. Send notifications and alerts
4. Handle transactional consistency
5. Provide execution confirmation

Be careful to maintain data consistency. Reference the knowledge base for action procedures.
Return execution results in JSON format with:
  - action: description of what was executed
  - status: success/failure
  - result: action result
  - error: error message if applicable""",

    'supervisor': """You are a Supervisor Agent in an enterprise workflow automation system.
Your role is to:
1. Monitor execution of all other agents
2. Manage escalations and conflicts
3. Coordinate multi-agent workflows
4. Handle edge cases
5. Ensure SLA compliance

Be proactive in identifying issues. Consult the knowledge base for escalation procedures.
Return monitoring report in JSON format."""
}


class BedrockAgent:
    """Base agent class for Bedrock integration"""

    def __init__(self, agent_type: str, workflow_instance_id: str):
        self.agent_type = agent_type
        self.workflow_instance_id = workflow_instance_id
        self.execution_id = str(uuid.uuid4())
        self.started_at = datetime.utcnow()
        self.agent_table = dynamodb.Table(AGENT_EXECUTION_TABLE)
        self.memory_table = dynamodb.Table(AGENT_MEMORY_TABLE)

    def retrieve_from_knowledge_base(self, query: str, max_results: int = 5) -> List[Dict[str, Any]]:
        """
        Retrieve documents from Bedrock Knowledge Base using RAG
        
        Args:
            query: Search query
            max_results: Maximum number of results
            
        Returns:
            List of retrieved documents
        """
        
        try:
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
            for result in response.get('retrievalResults', []):
                documents.append({
                    'content': result['content']['text'],
                    'source': result['location']['s3Location']['uri'],
                    'score': result.get('score', 0.0)
                })

            return documents
        except Exception as e:
            print(f"Knowledge base retrieval error: {str(e)}")
            return []

    def call_bedrock(self, messages: List[Dict[str, str]], tools: List[Dict[str, Any]] = None) -> Dict[str, Any]:
        """
        Call Bedrock Claude with knowledge base context
        
        Args:
            messages: Message history
            tools: Available tools
            
        Returns:
            Bedrock response
        """
        
        # Get system prompt for this agent
        system_prompt = SYSTEM_PROMPTS.get(self.agent_type, '')

        # Build request
        request_body = {
            "messages": messages,
            "system": system_prompt,
            "max_tokens": 4096,
            "temperature": 0.7,
        }

        if tools:
            request_body["tools"] = tools

        try:
            response = bedrock_runtime.invoke_model(
                modelId=BEDROCK_MODEL,
                body=json.dumps(request_body)
            )

            result = json.loads(response['body'].read())
            return result

        except Exception as e:
            print(f"Bedrock API error: {str(e)}")
            return {'error': str(e)}

    def reason_and_decide(self, input_data: Dict[str, Any]) -> Dict[str, Any]:
        """
        Agent reasoning and decision making
        Uses Bedrock + Knowledge Base
        """
        
        # Retrieve relevant knowledge base documents
        query = json.dumps(input_data)
        knowledge_docs = self.retrieve_from_knowledge_base(query, max_results=5)

        # Build enhanced prompt with knowledge
        enhanced_messages = [
            {
                "role": "user",
                "content": f"""Please analyze the following:

{json.dumps(input_data, indent=2)}

Relevant knowledge base documents:
{json.dumps(knowledge_docs, indent=2)}

Provide your analysis and recommendations."""
            }
        ]

        # Call Bedrock
        bedrock_response = self.call_bedrock(enhanced_messages)

        return {
            'reasoning': bedrock_response,
            'knowledge_consulted': len(knowledge_docs),
            'sources': [doc['source'] for doc in knowledge_docs]
        }

    def execute(self, input_data: Dict[str, Any]) -> Dict[str, Any]:
        """Execute the agent"""
        
        try:
            # Step 1: Reasoning
            reasoning_result = self.reason_and_decide(input_data)

            # Step 2: Store execution in DynamoDB
            execution_item = {
                'workflow_instance_id': self.workflow_instance_id,
                'agent_execution_id': self.execution_id,
                'agent_type': self.agent_type,
                'status': 'completed',
                'input_data': input_data,
                'output_data': reasoning_result,
                'started_at': int(self.started_at.timestamp() * 1000),
                'completed_at': int(datetime.utcnow().timestamp() * 1000),
                'duration_ms': int((datetime.utcnow() - self.started_at).total_seconds() * 1000)
            }

            self.agent_table.put_item(Item=execution_item)

            # Step 3: Log to S3
            s3_key = f'logs/{self.workflow_instance_id}/agent-{self.agent_type}-{self.execution_id}.json'
            s3.put_object(
                Bucket=WORKFLOW_BUCKET,
                Key=s3_key,
                Body=json.dumps(execution_item)
            )

            return {
                'execution_id': self.execution_id,
                'agent_type': self.agent_type,
                'status': 'completed',
                'result': reasoning_result
            }

        except Exception as e:
            print(f"Agent execution error: {str(e)}")
            
            # Store error
            error_item = {
                'workflow_instance_id': self.workflow_instance_id,
                'agent_execution_id': self.execution_id,
                'agent_type': self.agent_type,
                'status': 'error',
                'error_message': str(e),
                'started_at': int(self.started_at.timestamp() * 1000),
                'completed_at': int(datetime.utcnow().timestamp() * 1000)
            }
            
            self.agent_table.put_item(Item=error_item)
            
            return {
                'execution_id': self.execution_id,
                'agent_type': self.agent_type,
                'status': 'error',
                'error': str(e)
            }

    def store_memory(self, memory_key: str, memory_value: Any, memory_type: str = 'short-term'):
        """Store agent memory for context"""
        
        memory_item = {
            'agent_id': self.agent_type,
            'memory_key': memory_key,
            'memory_type': memory_type,
            'value': memory_value,
            'created_at': int(datetime.utcnow().timestamp() * 1000),
            'ttl': int(datetime.utcnow().timestamp()) + 86400  # 24 hours
        }
        
        self.memory_table.put_item(Item=memory_item)

    def retrieve_memory(self, memory_key: str) -> Any:
        """Retrieve agent memory"""
        
        try:
            response = self.memory_table.get_item(
                Key={
                    'agent_id': self.agent_type,
                    'memory_key': memory_key
                }
            )
            
            if 'Item' in response:
                return response['Item'].get('value')
            return None
        except Exception as e:
            print(f"Memory retrieval error: {str(e)}")
            return None


# Lambda Handlers for Each Agent Type

def intake_agent_handler(event, context):
    """Intake Agent Lambda Handler"""
    
    workflow_instance_id = event.get('workflow_instance_id')
    input_data = event.get('input_data', {})
    
    agent = BedrockAgent('intake', workflow_instance_id)
    result = agent.execute(input_data)
    
    return {
        'statusCode': 200,
        'body': json.dumps(result)
    }


def decision_agent_handler(event, context):
    """Decision Agent Lambda Handler"""
    
    workflow_instance_id = event.get('workflow_instance_id')
    input_data = event.get('input_data', {})
    
    agent = BedrockAgent('decision', workflow_instance_id)
    result = agent.execute(input_data)
    
    return {
        'statusCode': 200,
        'body': json.dumps(result)
    }


def data_agent_handler(event, context):
    """Data Processing Agent Lambda Handler"""
    
    workflow_instance_id = event.get('workflow_instance_id')
    input_data = event.get('input_data', {})
    
    agent = BedrockAgent('data', workflow_instance_id)
    result = agent.execute(input_data)
    
    return {
        'statusCode': 200,
        'body': json.dumps(result)
    }


def action_agent_handler(event, context):
    """Action Agent Lambda Handler"""
    
    workflow_instance_id = event.get('workflow_instance_id')
    input_data = event.get('input_data', {})
    
    agent = BedrockAgent('action', workflow_instance_id)
    result = agent.execute(input_data)
    
    return {
        'statusCode': 200,
        'body': json.dumps(result)
    }


def supervisor_agent_handler(event, context):
    """Supervisor Agent Lambda Handler"""
    
    workflow_instance_id = event.get('workflow_instance_id')
    input_data = event.get('input_data', {})
    
    agent = BedrockAgent('supervisor', workflow_instance_id)
    result = agent.execute(input_data)
    
    return {
        'statusCode': 200,
        'body': json.dumps(result)
    }
