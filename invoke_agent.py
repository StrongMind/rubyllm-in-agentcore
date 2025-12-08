#!/usr/bin/env python3
"""
Invoke the deployed RubyLLM agent on AWS Bedrock AgentCore.

Supports both regular and streaming invocations.

Before running this script:
1. Deploy the agent using deploy_agent.py
2. Update the agent_runtime_arn variable below

Usage:
    python invoke_agent.py                    # Regular invocation
    python invoke_agent.py --stream           # Streaming invocation
    python invoke_agent.py --prompt "Hello"   # Custom prompt
"""

import argparse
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
    """Invoke the agent with a prompt (non-streaming)."""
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


def invoke_agent_streaming(prompt: str):
    """
    Invoke the agent with streaming enabled.
    See: https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/response-streaming.html
    """
    client = boto3.client('bedrock-agentcore', region_name=region)
    
    # Create payload - request the streaming endpoint
    payload = json.dumps({
        'input': {'prompt': prompt}
    })
    
    # Generate a session ID (must be 33+ characters)
    session_id = str(uuid.uuid4()) + str(uuid.uuid4())[:1]  # Ensures 37 chars
    
    try:
        print(f'Invoking agent with streaming...')
        print(f'Prompt: {prompt}')
        print('-' * 50)
        print('Streaming response:')
        
        response = client.invoke_agent_runtime_streaming(
            agentRuntimeArn=agent_runtime_arn,
            runtimeSessionId=session_id,
            payload=payload,
            qualifier='DEFAULT'
        )
        
        # Process streaming response
        event_stream = response.get('responseStream')
        if event_stream:
            for event in event_stream:
                if 'chunk' in event:
                    chunk_data = event['chunk'].get('bytes', b'')
                    if chunk_data:
                        chunk_str = chunk_data.decode('utf-8')
                        # Parse SSE format if present
                        for line in chunk_str.split('\n'):
                            if line.startswith('data: '):
                                data = json.loads(line[6:])
                                if 'delta' in data and 'text' in data['delta']:
                                    print(data['delta']['text'], end='', flush=True)
                                elif 'error' in data:
                                    print(f"\nError: {data['error']}")
                            elif line.strip():
                                # Raw text chunk
                                print(line, end='', flush=True)
                elif 'exception' in event:
                    print(f"\nException: {event['exception']}")
        
        print('\n' + '-' * 50)
        print('Streaming complete.')
        
    except client.exceptions.ResourceNotFoundException:
        print(f'Agent runtime not found. Make sure the agent is deployed.')
        print(f'ARN: {agent_runtime_arn}')
        raise
    except Exception as e:
        print(f'Error invoking agent: {e}')
        raise


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Invoke RubyLLM agent on AgentCore')
    parser.add_argument('--stream', action='store_true', help='Use streaming invocation')
    parser.add_argument('--prompt', type=str, 
                        default='Hello! Can you introduce yourself and explain what you can help me with?',
                        help='The prompt to send to the agent')
    args = parser.parse_args()
    
    if args.stream:
        invoke_agent_streaming(args.prompt)
    else:
        invoke_agent(args.prompt)

