#!/bin/bash
#
# Deploy RubyLLM Agent to AWS Bedrock AgentCore
#
# This script handles the complete deployment:
#   1. Creates ECR repository (if needed)
#   2. Builds ARM64 Docker image
#   3. Pushes to ECR
#   4. Deploys to AgentCore
#
# Usage:
#   ./scripts/deploy.sh
#
# Prerequisites:
#   - Docker with buildx support
#   - AWS CLI configured
#   - AgentRuntimeRole IAM role (run setup_iam_role.sh first)
#
# Environment Variables:
#   AWS_REGION        - AWS region (default: us-west-2)
#   OPENAI_API_KEY    - OpenAI API key (for the agent)
#   MODEL             - LLM model to use (default: gpt-4o-mini)
#

set -e

# Configuration
AWS_REGION="${AWS_REGION:-us-west-2}"
ECR_REPO_NAME="rubyllm-agent"
AGENT_NAME="rubyllm_agent"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${GREEN}=== RubyLLM Agent Deployment ===${NC}"
echo ""

# Get AWS Account ID
echo "Fetching AWS account info..."
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
ECR_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${ECR_REPO_NAME}"

echo "  Account ID: $AWS_ACCOUNT_ID"
echo "  Region: $AWS_REGION"
echo "  ECR URI: $ECR_URI"
echo ""

# Step 1: Create ECR repository
echo -e "${YELLOW}Step 1: Creating ECR repository...${NC}"
if aws ecr describe-repositories --repository-names "$ECR_REPO_NAME" --region "$AWS_REGION" 2>/dev/null; then
    echo "  ✅ Repository already exists"
else
    aws ecr create-repository --repository-name "$ECR_REPO_NAME" --region "$AWS_REGION" > /dev/null
    echo "  ✅ Repository created"
fi
echo ""

# Step 2: Login to ECR
echo -e "${YELLOW}Step 2: Logging into ECR...${NC}"
aws ecr get-login-password --region "$AWS_REGION" | \
    docker login --username AWS --password-stdin "${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com" > /dev/null 2>&1
echo "  ✅ Logged in"
echo ""

# Step 3: Build and push Docker image
echo -e "${YELLOW}Step 3: Building and pushing Docker image (ARM64)...${NC}"
echo "  This may take a few minutes..."
cd "$PROJECT_DIR"
docker buildx build --platform linux/arm64 -t "${ECR_URI}:latest" --push . > /dev/null 2>&1
echo "  ✅ Image pushed to ECR"
echo ""

# Step 4: Deploy to AgentCore
echo -e "${YELLOW}Step 4: Deploying to Bedrock AgentCore...${NC}"

# Check if agent runtime already exists
EXISTING_RUNTIME=$(aws bedrock-agentcore-control list-agent-runtimes \
    --region "$AWS_REGION" \
    --query "agentRuntimes[?agentRuntimeName=='${AGENT_NAME}'].agentRuntimeArn" \
    --output text 2>/dev/null || echo "")

if [ -n "$EXISTING_RUNTIME" ] && [ "$EXISTING_RUNTIME" != "None" ]; then
    echo "  Agent runtime already exists: $EXISTING_RUNTIME"
    echo "  Updating agent runtime..."
    
    aws bedrock-agentcore-control update-agent-runtime \
        --agent-runtime-id "${AGENT_NAME}" \
        --agent-runtime-artifact "{\"containerConfiguration\": {\"containerUri\": \"${ECR_URI}:latest\"}}" \
        --region "$AWS_REGION" > /dev/null 2>&1 || true
    
    AGENT_ARN="$EXISTING_RUNTIME"
else
    echo "  Creating new agent runtime..."
    
    RESPONSE=$(aws bedrock-agentcore-control create-agent-runtime \
        --agent-runtime-name "$AGENT_NAME" \
        --agent-runtime-artifact "{\"containerConfiguration\": {\"containerUri\": \"${ECR_URI}:latest\"}}" \
        --network-configuration '{"networkMode": "PUBLIC"}' \
        --role-arn "arn:aws:iam::${AWS_ACCOUNT_ID}:role/AgentRuntimeRole" \
        --region "$AWS_REGION" 2>&1)
    
    AGENT_ARN=$(echo "$RESPONSE" | grep -o '"agentRuntimeArn": "[^"]*"' | cut -d'"' -f4)
fi

echo "  ✅ Agent deployed"
echo ""

# Done
echo -e "${GREEN}=== Deployment Complete ===${NC}"
echo ""
echo "Agent Runtime ARN: $AGENT_ARN"
echo ""
echo "To invoke the agent, run:"
echo "  python3 invoke_agent.py"
echo ""
echo "Or use the AWS CLI:"
echo "  aws bedrock-agentcore invoke-agent-runtime \\"
echo "    --agent-runtime-arn '$AGENT_ARN' \\"
echo "    --runtime-session-id 'your-unique-session-id-33-chars-min' \\"
echo "    --payload '{\"input\": {\"prompt\": \"Hello!\"}}' \\"
echo "    --qualifier DEFAULT \\"
echo "    --region $AWS_REGION"

