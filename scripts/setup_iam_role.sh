#!/bin/bash
#
# Setup IAM Role for AWS Bedrock AgentCore
# 
# This script must be run by someone with IAM admin permissions.
# It creates the AgentRuntimeRole required for deploying agents to AgentCore.
#
# Usage:
#   ./scripts/setup_iam_role.sh
#
# Prerequisites:
#   - AWS CLI configured with admin credentials
#   - Permissions: iam:CreateRole, iam:AttachRolePolicy, iam:PutRolePolicy
#

set -e

ROLE_NAME="AgentRuntimeRole"
AWS_REGION="${AWS_REGION:-us-west-2}"

echo "=== Setting up IAM Role for Bedrock AgentCore ==="
echo "Role Name: $ROLE_NAME"
echo "Region: $AWS_REGION"
echo ""

# Check if role already exists
if aws iam get-role --role-name "$ROLE_NAME" 2>/dev/null; then
    echo "✅ Role '$ROLE_NAME' already exists"
else
    echo "Creating IAM role '$ROLE_NAME'..."
    
    # Create trust policy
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
    
    aws iam create-role \
        --role-name "$ROLE_NAME" \
        --assume-role-policy-document "$TRUST_POLICY" \
        --description "IAM role for Bedrock AgentCore Runtime agents"
    
    echo "✅ Role created"
fi

echo ""
echo "Attaching required policies..."

# ECR read access (to pull container images)
echo "  - AmazonEC2ContainerRegistryReadOnly"
aws iam attach-role-policy \
    --role-name "$ROLE_NAME" \
    --policy-arn arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly 2>/dev/null || true

# CloudWatch Logs (for observability)
echo "  - CloudWatchLogsFullAccess"
aws iam attach-role-policy \
    --role-name "$ROLE_NAME" \
    --policy-arn arn:aws:iam::aws:policy/CloudWatchLogsFullAccess 2>/dev/null || true

# Bedrock access (if using Bedrock models)
echo "  - AmazonBedrockFullAccess"
aws iam attach-role-policy \
    --role-name "$ROLE_NAME" \
    --policy-arn arn:aws:iam::aws:policy/AmazonBedrockFullAccess 2>/dev/null || true

echo ""

# Step: Create the AgentCore service-linked role
echo "Creating Bedrock AgentCore service-linked role..."
aws iam create-service-linked-role \
    --aws-service-name bedrock-agentcore.amazonaws.com 2>/dev/null && \
    echo "  ✅ Service-linked role created" || \
    echo "  ✅ Service-linked role already exists (or creation pending)"

echo ""
echo "=== Setup Complete ==="
echo ""

# Get and display the role ARN
ROLE_ARN=$(aws iam get-role --role-name "$ROLE_NAME" --query 'Role.Arn' --output text)
echo "Role ARN: $ROLE_ARN"
echo ""
echo "Next steps:"
echo "  1. Wait ~10 seconds for IAM propagation"
echo "  2. Run: ./scripts/deploy.sh"

