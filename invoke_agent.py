#!/usr/bin/env python3
"""
Invoke the deployed RubyLLM agent on AWS Bedrock AgentCore.

Before running this script:
1. Deploy the agent using deploy_agent.py
2. Update the agent_runtime_arn variable below
"""

import boto3
import json
import os
import uuid

# Configuration - UPDATE THESE VALUES
account_id = os.environ.get('AWS_ACCOUNT_ID', 'YOUR_ACCOUNT_ID')
region = os.environ.get('AWS_REGION', 'us-west-2')
agent_name = 'rubyllm_agent'

# The agent runtime ARN (you'll get this after deploying)
# Format: arn:aws:bedrock-agentcore:{region}:{account_id}:runtime/{agent_name}-{suffix}
agent_runtime_arn = os.environ.get(
    'AGENT_RUNTIME_ARN',
    f'arn:aws:bedrock-agentcore:{region}:{account_id}:runtime/rubyllm_agent-LiRbgF2iFH'
)

def invoke_agent(prompt: str):
    """Invoke the agent with a prompt."""
    client = boto3.client('bedrock-agentcore', region_name=region)
    
    # Create payload
    payload = json.dumps({
        'input': {'prompt': prompt}
    })
    
    # Generate a session ID (must be 33+ characters)
    session_id = str(uuid.uuid4()) + str(uuid.uuid4())[:1]  # Ensures 37 chars
    
    try:
        response = client.invoke_agent_runtime(
            agentRuntimeArn=agent_runtime_arn,
            runtimeSessionId=session_id,
            payload=payload,
            qualifier='DEFAULT'
        )
        
        # Read and parse the response
        response_body = response['response'].read()
        response_data = json.loads(response_body)
        
        print('Agent Response:')
        print(json.dumps(response_data, indent=2))
        return response_data
        
    except Exception as e:
        print(f'Error invoking agent: {e}')
        raise

if __name__ == '__main__':
    # Example invocation
    prompt = 'Hello! Can you introduce yourself and explain what you can help me with?'
    invoke_agent(prompt)

