#!/usr/bin/env python3
"""
Deploy the RubyLLM agent to AWS Bedrock AgentCore.

Before running this script:
1. Build and push the Docker image to ECR
2. Ensure you have the necessary IAM permissions
3. Update the account_id and region variables below
"""

import boto3
import os

# Configuration - UPDATE THESE VALUES
account_id = os.environ.get('AWS_ACCOUNT_ID', 'YOUR_ACCOUNT_ID')
region = os.environ.get('AWS_REGION', 'us-west-2')
agent_name = 'rubyllm-agent'
ecr_repo_name = 'rubyllm-agent'

# Construct the ECR image URI
ecr_image_uri = f'{account_id}.dkr.ecr.{region}.amazonaws.com/{ecr_repo_name}:latest'

# IAM Role ARN for the agent runtime
# This role needs permissions to:
# - Pull images from ECR
# - Access Bedrock models (if using Bedrock as LLM provider)
# - Write logs to CloudWatch
role_arn = f'arn:aws:iam::{account_id}:role/AgentRuntimeRole'

def create_agent_runtime():
    """Create the AgentCore runtime."""
    client = boto3.client('bedrock-agentcore-control', region_name=region)
    
    try:
        response = client.create_agent_runtime(
            agentRuntimeName=agent_name,
            agentRuntimeArtifact={
                'containerConfiguration': {
                    'containerUri': ecr_image_uri
                }
            },
            networkConfiguration={'networkMode': 'PUBLIC'},
            roleArn=role_arn
        )
        
        print('Agent Runtime created successfully!')
        print(f"Agent Runtime ARN: {response['agentRuntimeArn']}")
        print(f"Status: {response['status']}")
        return response
        
    except Exception as e:
        print(f'Error creating agent runtime: {e}')
        raise

if __name__ == '__main__':
    create_agent_runtime()

