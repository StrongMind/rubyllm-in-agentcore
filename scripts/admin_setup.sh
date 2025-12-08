#!/bin/bash
#
# Admin Setup Script for AWS Bedrock AgentCore
#
# This script must be run by someone with IAM admin permissions.
# It performs one-time setup required for AgentCore in your AWS account.
#
# What this script does:
#   1. Creates the AgentRuntimeRole (for agent execution)
#   2. Adds permission for Developers to create service-linked roles
#   3. Deploys the RubyLLM agent to AgentCore
#
# Usage:
#   ./scripts/admin_setup.sh
#
# Prerequisites:
#   - AWS CLI configured with admin credentials
#   - Docker image already pushed to ECR (run ./scripts/deploy.sh first for build)
#

set -e

# Configuration
AWS_REGION="${AWS_REGION:-us-west-2}"
ROLE_NAME="AgentRuntimeRole"
DEVELOPER_ROLE="AWSReservedSSO_Developer_0b4fb255f72e3277"
ECR_REPO_NAME="rubyllm-agent"
AGENT_NAME="rubyllm_agent"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo -e "${GREEN}=== Admin Setup for Bedrock AgentCore ===${NC}"
echo ""
echo "This script requires IAM admin permissions."
echo ""

# Get AWS Account ID
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
ECR_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${ECR_REPO_NAME}"

echo "Account ID: $AWS_ACCOUNT_ID"
echo "Region: $AWS_REGION"
echo ""

# Step 1: Create AgentRuntimeRole
echo -e "${YELLOW}Step 1: Creating AgentRuntimeRole...${NC}"

TRUST_POLICY=$(cat <<'EOF'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Service": "bedrock-agentcore.amazonaws.com"
      },
      "Action": "sts:AssumeRole"
    }
  ]
}
EOF
)

if aws iam get-role --role-name "$ROLE_NAME" 2>/dev/null; then
    echo "  ✅ Role already exists"
else
    aws iam create-role \
        --role-name "$ROLE_NAME" \
        --assume-role-policy-document "$TRUST_POLICY" \
        --description "IAM role for Bedrock AgentCore Runtime agents" > /dev/null
    echo "  ✅ Role created"
fi

# Attach policies
echo "  Attaching policies..."
aws iam attach-role-policy --role-name "$ROLE_NAME" \
    --policy-arn arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly 2>/dev/null || true
aws iam attach-role-policy --role-name "$ROLE_NAME" \
    --policy-arn arn:aws:iam::aws:policy/CloudWatchLogsFullAccess 2>/dev/null || true
aws iam attach-role-policy --role-name "$ROLE_NAME" \
    --policy-arn arn:aws:iam::aws:policy/AmazonBedrockFullAccess 2>/dev/null || true
echo "  ✅ Policies attached"
echo ""

# Step 2: Add service-linked role permission to Developer role
echo -e "${YELLOW}Step 2: Adding service-linked role permission to Developers...${NC}"

SLR_POLICY=$(cat <<'EOF'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "AllowBedrockAgentCoreServiceLinkedRole",
      "Effect": "Allow",
      "Action": "iam:CreateServiceLinkedRole",
      "Resource": "arn:aws:iam::*:role/aws-service-role/*",
      "Condition": {
        "StringLike": {
          "iam:AWSServiceName": [
            "*bedrock*",
            "*agentcore*"
          ]
        }
      }
    }
  ]
}
EOF
)

# Try to add to Developer SSO role
if aws iam get-role --role-name "$DEVELOPER_ROLE" 2>/dev/null; then
    aws iam put-role-policy \
        --role-name "$DEVELOPER_ROLE" \
        --policy-name "AllowBedrockServiceLinkedRole" \
        --policy-document "$SLR_POLICY" 2>/dev/null && \
        echo "  ✅ Added to $DEVELOPER_ROLE" || \
        echo "  ⚠️  Could not add to $DEVELOPER_ROLE (may need SSO admin)"
else
    echo "  ⚠️  Developer role not found: $DEVELOPER_ROLE"
    echo "     You may need to manually add this permission."
fi
echo ""

# Step 3: Deploy the agent
echo -e "${YELLOW}Step 3: Deploying agent to AgentCore...${NC}"

# Check if image exists in ECR
if ! aws ecr describe-images --repository-name "$ECR_REPO_NAME" --region "$AWS_REGION" 2>/dev/null | grep -q "imageDigest"; then
    echo -e "  ${RED}Error: No image found in ECR.${NC}"
    echo "  Please run './scripts/deploy.sh' first to build and push the image."
    exit 1
fi

echo "  ECR Image: ${ECR_URI}:latest"

# Deploy using Python/boto3
python3 << EOF
import boto3
import sys

client = boto3.client('bedrock-agentcore-control', region_name='$AWS_REGION')

try:
    # Check if agent already exists
    existing = client.list_agent_runtimes()
    for agent in existing.get('agentRuntimes', []):
        if agent.get('agentRuntimeName') == '$AGENT_NAME':
            print(f"  Agent already exists: {agent.get('agentRuntimeArn')}")
            print("  ✅ Deployment complete (agent exists)")
            sys.exit(0)
    
    # Create new agent
    response = client.create_agent_runtime(
        agentRuntimeName='$AGENT_NAME',
        agentRuntimeArtifact={
            'containerConfiguration': {
                'containerUri': '${ECR_URI}:latest'
            }
        },
        networkConfiguration={'networkMode': 'PUBLIC'},
        roleArn='arn:aws:iam::${AWS_ACCOUNT_ID}:role/$ROLE_NAME'
    )
    
    print(f"  ✅ Agent created!")
    print(f"  ARN: {response.get('agentRuntimeArn')}")
    print(f"  Status: {response.get('status')}")
    
except Exception as e:
    print(f"  ❌ Error: {e}")
    sys.exit(1)
EOF

echo ""
echo -e "${GREEN}=== Admin Setup Complete ===${NC}"
echo ""
echo "Developers can now:"
echo "  1. Run './scripts/deploy.sh' to update the agent"
echo "  2. Run 'python3 invoke_agent.py' to test the agent"
echo ""
echo "Note: The agent may take 1-2 minutes to become active."

