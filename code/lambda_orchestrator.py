"""
Orchestrator Lambda Function
Main coordinator for workflow execution using EventBridge
"""

import json
import boto3
import uuid
from datetime import datetime
from typing import Dict, Any, Optional

# AWS Clients
dynamodb = boto3.resource('dynamodb')
s3 = boto3.client('s3')
stepfunctions = boto3.client('stepfunctions')
events = boto3.client('events')
lambda_client = boto3.client('lambda')

# Configuration
WORKFLOW_BUCKET = 'workflow-automation-prod'
WORKFLOW_TABLE = 'WorkflowInstances'
STATE_MACHINE_ARN = 'arn:aws:states:region:account:stateMachine:WorkflowOrchestration'

# Workflow Definitions
WORKFLOW_DEFINITIONS = {
    'process_invoice': {
        'name': 'Process Invoice',
        'description': 'Process and approve an invoice',
        'steps': [
            {
                'name': 'intake',
                'agent_type': 'intake',
                'timeout': 60,
                'critical': True
            },
            {
                'name': 'validate_data',
                'agent_type': 'data',
                'timeout': 120,
                'critical': True
            },
            {
                'name': 'make_decision',
                'agent_type': 'decision',
                'timeout': 120,
                'critical': False
            },
            {
                'name': 'execute_action',
                'agent_type': 'action',
                'timeout': 120,
                'critical': True
            }
        ]
    },
    'customer_support': {
        'name': 'Customer Support',
        'description': 'Handle customer support requests',
        'steps': [
            {'name': 'intake', 'agent_type': 'intake', 'timeout': 60, 'critical': True},
            {'name': 'data_analysis', 'agent_type': 'data', 'timeout': 120, 'critical': False},
            {'name': 'decision', 'agent_type': 'decision', 'timeout': 120, 'critical': False},
            {'name': 'action', 'agent_type': 'action', 'timeout': 120, 'critical': True},
        ]
    }
}


class WorkflowOrchestrator:
    """Manages workflow execution and coordination"""

    def __init__(self):
        self.workflow_table = dynamodb.Table(WORKFLOW_TABLE)

    def execute_workflow(self, workflow_name: str, input_data: Dict[str, Any], 
                        workflow_instance_id: str) -> Dict[str, Any]:
        """
        Execute a workflow using Step Functions state machine
        
        Args:
            workflow_name: Name of the workflow to execute
            input_data: Input data for the workflow
            workflow_instance_id: Unique workflow instance ID
            
        Returns:
            Execution result with state machine execution ARN
        """
        
        # Validate workflow exists
        if workflow_name not in WORKFLOW_DEFINITIONS:
            return {
                'statusCode': 404,
                'body': json.dumps({
                    'error': f'Workflow {workflow_name} not found',
                    'available': list(WORKFLOW_DEFINITIONS.keys())
                })
            }

        workflow_def = WORKFLOW_DEFINITIONS[workflow_name]

        # Create workflow instance record
        workflow_instance = {
            'workflow_instance_id': workflow_instance_id,
            'workflow_name': workflow_name,
            'status': 'pending',
            'input_data': input_data,
            'created_at': int(datetime.utcnow().timestamp() * 1000),
            'updated_at': int(datetime.utcnow().timestamp() * 1000),
            'agent_execution_count': 0
        }

        # Store in DynamoDB
        self.workflow_table.put_item(Item=workflow_instance)

        # Store workflow definition in S3
        s3_key = f'state/{workflow_instance_id}/state.json'
        s3.put_object(
            Bucket=WORKFLOW_BUCKET,
            Key=s3_key,
            Body=json.dumps({
                'workflow_definition': workflow_def,
                'instance': workflow_instance
            }),
            ContentType='application/json'
        )

        # Prepare state machine input
        state_machine_input = {
            'workflow_instance_id': workflow_instance_id,
            'workflow_name': workflow_name,
            'input_data': input_data,
            'workflow_definition': workflow_def,
            'status': 'pending'
        }

        # Start Step Functions execution
        execution_response = stepfunctions.start_execution(
            stateMachineArn=STATE_MACHINE_ARN,
            name=workflow_instance_id,
            input=json.dumps(state_machine_input)
        )

        return {
            'statusCode': 202,
            'body': json.dumps({
                'workflow_instance_id': workflow_instance_id,
                'workflow_name': workflow_name,
                'status': 'accepted',
                'execution_arn': execution_response['executionArn'],
                'message': f'Workflow execution started'
            })
        }

    def get_workflow_status(self, workflow_instance_id: str) -> Dict[str, Any]:
        """Get current workflow status"""
        
        try:
            # Get from DynamoDB
            response = self.workflow_table.get_item(
                Key={'workflow_instance_id': workflow_instance_id}
            )

            if 'Item' not in response:
                return {
                    'statusCode': 404,
                    'body': json.dumps({'error': f'Workflow {workflow_instance_id} not found'})
                }

            workflow = response['Item']

            # Get detailed state from S3
            try:
                s3_response = s3.get_object(
                    Bucket=WORKFLOW_BUCKET,
                    Key=f'state/{workflow_instance_id}/state.json'
                )
                state_data = json.loads(s3_response['Body'].read())
                workflow['execution_log'] = state_data.get('execution_log', [])
            except s3.exceptions.NoSuchKey:
                workflow['execution_log'] = []

            return {
                'statusCode': 200,
                'body': json.dumps(workflow, default=str)
            }

        except Exception as e:
            return {
                'statusCode': 500,
                'body': json.dumps({'error': str(e)})
            }

    def cancel_workflow(self, workflow_instance_id: str) -> Dict[str, Any]:
        """Cancel a running workflow"""
        
        try:
            # Update status in DynamoDB
            self.workflow_table.update_item(
                Key={'workflow_instance_id': workflow_instance_id},
                UpdateExpression='SET #status = :status, updated_at = :timestamp',
                ExpressionAttributeNames={'#status': 'status'},
                ExpressionAttributeValues={
                    ':status': 'cancelled',
                    ':timestamp': int(datetime.utcnow().timestamp() * 1000)
                }
            )

            return {
                'statusCode': 200,
                'body': json.dumps({
                    'workflow_instance_id': workflow_instance_id,
                    'status': 'cancelled'
                })
            }
        except Exception as e:
            return {
                'statusCode': 500,
                'body': json.dumps({'error': str(e)})
            }

    def list_workflows(self, limit: int = 20) -> Dict[str, Any]:
        """List recent workflows"""
        
        try:
            response = self.workflow_table.scan(
                Limit=limit,
                ProjectionExpression='workflow_instance_id, workflow_name, #status, created_at',
                ExpressionAttributeNames={'#status': 'status'}
            )

            workflows = response.get('Items', [])
            
            return {
                'statusCode': 200,
                'body': json.dumps({
                    'count': len(workflows),
                    'workflows': workflows
                }, default=str)
            }
        except Exception as e:
            return {
                'statusCode': 500,
                'body': json.dumps({'error': str(e)})
            }


def lambda_handler(event, context):
    """
    Main Lambda handler
    Routes requests to appropriate methods
    """
    
    orchestrator = WorkflowOrchestrator()
    
    try:
        # Parse request
        http_method = event.get('httpMethod', 'POST')
        path = event.get('path', '')
        body = json.loads(event.get('body', '{}'))
        
        # Route to appropriate handler
        if 'workflows' in path:
            if http_method == 'POST':
                workflow_name = body.get('workflow_name')
                input_data = body.get('input_data', {})
                priority = body.get('priority', 'normal')
                
                workflow_instance_id = f'wf-inst-{uuid.uuid4()}'
                
                return orchestrator.execute_workflow(
                    workflow_name,
                    input_data,
                    workflow_instance_id
                )
            
            elif http_method == 'GET':
                # Get workflow status
                workflow_id = path.split('/')[-1]
                return orchestrator.get_workflow_status(workflow_id)
            
            elif http_method == 'DELETE':
                # Cancel workflow
                workflow_id = path.split('/')[-1]
                return orchestrator.cancel_workflow(workflow_id)
        
        elif path == '/workflows' and http_method == 'GET':
            return orchestrator.list_workflows()
        
        elif path == '/health':
            return {
                'statusCode': 200,
                'body': json.dumps({'status': 'healthy', 'service': 'orchestrator'})
            }
        
        else:
            return {
                'statusCode': 404,
                'body': json.dumps({'error': 'Route not found'})
            }
    
    except Exception as e:
        print(f"Error: {str(e)}")
        return {
            'statusCode': 500,
            'body': json.dumps({
                'error': 'Internal server error',
                'detail': str(e)
            })
        }


# CloudWatch Logs
import logging
logger = logging.getLogger()
logger.setLevel(logging.INFO)

def log_workflow_event(workflow_id: str, event_type: str, details: Dict[str, Any]):
    """Log workflow events for monitoring"""
    
    log_entry = {
        'timestamp': datetime.utcnow().isoformat(),
        'workflow_id': workflow_id,
        'event_type': event_type,
        'details': details
    }
    
    logger.info(json.dumps(log_entry))
    
    # Also log to S3 for long-term storage
    s3_key = f'logs/{workflow_id}/{event_type}-{datetime.utcnow().timestamp()}.json'
    s3.put_object(
        Bucket=WORKFLOW_BUCKET,
        Key=s3_key,
        Body=json.dumps(log_entry)
    )
