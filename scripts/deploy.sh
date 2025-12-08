#!/bin/bash
#
# RubyLLM Agent - Complete Deployment Script
#
# This script handles the full deployment pipeline:
#   1. IAM Role (AgentRuntimeRole)
#   2. ECR Repository
#   3. Docker Image Build & Push
#   4. Secrets Manager Secret
#   5. AgentCore Runtime
#
# Usage:
#   ./scripts/deploy.sh [OPTIONS]
#
# Options:
#   --skip-iam       Skip IAM role creation (if you don't have permission)
#   --skip-secrets   Skip Secrets Manager setup
#   --api-key KEY    Set OpenAI API key for Secrets Manager
#
# Environment Variables:
#   AWS_REGION          AWS region (default: us-west-2)
#   AWS_ACCOUNT_ID      AWS account ID (auto-detected if not set)
#   OPENAI_API_KEY      OpenAI API key for Secrets Manager
#
# For Pulumi conversion, each section maps to:
#   - IAM Role       -> aws.iam.Role + aws.iam.RolePolicyAttachment
#   - ECR Repository -> aws.ecr.Repository
#   - Docker Image   -> docker.Image (with ECR registry)
#   - Secret         -> aws.secretsmanager.Secret + SecretVersion
#   - AgentCore      -> (custom resource or SDK call)
#

set -e

#=============================================================================
# Configuration
#=============================================================================

AWS_REGION="${AWS_REGION:-us-west-2}"
export AWS_PAGER=""  # Disable AWS CLI pager (prevents vim/less mode)
ECR_REPO_NAME="rubyllm-agent"
AGENT_NAME="rubyllm_agent"
IAM_ROLE_NAME="AgentRuntimeRole"
SECRET_NAME="rubyllm-agent/api-keys"

# Parse arguments
SKIP_IAM=false
SKIP_SECRETS=false
API_KEY="${OPENAI_API_KEY:-}"

while [[ $# -gt 0 ]]; do
    case $1 in
        --skip-iam) SKIP_IAM=true; shift ;;
        --skip-secrets) SKIP_SECRETS=true; shift ;;
        --api-key) API_KEY="$2"; shift 2 ;;
        *) echo "Unknown option: $1"; exit 1 ;;
    esac
done

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Get script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

#=============================================================================
# Helper Functions
#=============================================================================

log_section() {
    echo ""
    echo -e "${BLUE}══════════════════════════════════════════════════════════════${NC}"
    echo -e "${BLUE}  $1${NC}"
    echo -e "${BLUE}══════════════════════════════════════════════════════════════${NC}"
}

log_success() {
    echo -e "  ${GREEN}✅ $1${NC}"
}

log_warning() {
    echo -e "  ${YELLOW}⚠️  $1${NC}"
}

log_error() {
    echo -e "  ${RED}❌ $1${NC}"
}

log_info() {
    echo -e "  $1"
}

#=============================================================================
# Pre-flight Checks
#=============================================================================

log_section "Pre-flight Checks"

# Check AWS CLI
if ! command -v aws &> /dev/null; then
    log_error "AWS CLI not found. Please install it first."
    exit 1
fi
log_success "AWS CLI found"

# Check Docker
if ! command -v docker &> /dev/null; then
    log_error "Docker not found. Please install it first."
    exit 1
fi
log_success "Docker found"

# Get AWS Account ID
AWS_ACCOUNT_ID="${AWS_ACCOUNT_ID:-$(aws sts get-caller-identity --query Account --output text)}"
ECR_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${ECR_REPO_NAME}"

log_info "Account ID: $AWS_ACCOUNT_ID"
log_info "Region: $AWS_REGION"
log_info "ECR URI: $ECR_URI"

#=============================================================================
# 1. IAM Role
# Pulumi: aws.iam.Role + aws.iam.RolePolicyAttachment
#=============================================================================

if [ "$SKIP_IAM" = false ]; then
    log_section "1. IAM Role: $IAM_ROLE_NAME"
    
    # Trust policy for AgentCore
    TRUST_POLICY='{
        "Version": "2012-10-17",
        "Statement": [{
            "Effect": "Allow",
            "Principal": {"Service": "bedrock-agentcore.amazonaws.com"},
            "Action": "sts:AssumeRole"
        }]
    }'
    
    # Check if role exists
    if aws iam get-role --role-name "$IAM_ROLE_NAME" 2>/dev/null; then
        log_success "Role already exists"
    else
        if aws iam create-role \
            --role-name "$IAM_ROLE_NAME" \
            --assume-role-policy-document "$TRUST_POLICY" \
            --description "IAM role for Bedrock AgentCore Runtime" 2>/dev/null; then
            log_success "Role created"
        else
            log_warning "Could not create role (need IAM admin permissions)"
            log_info "Admin command:"
            echo "    aws iam create-role --role-name $IAM_ROLE_NAME \\"
            echo "      --assume-role-policy-document '$TRUST_POLICY'"
        fi
    fi
    
    # Attach managed policies
    POLICIES=(
        "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
        "arn:aws:iam::aws:policy/CloudWatchLogsFullAccess"
        "arn:aws:iam::aws:policy/AmazonBedrockFullAccess"
    )
    
    for policy in "${POLICIES[@]}"; do
        policy_name=$(basename "$policy")
        if aws iam attach-role-policy --role-name "$IAM_ROLE_NAME" --policy-arn "$policy" 2>/dev/null; then
            log_success "Attached: $policy_name"
        else
            log_warning "Could not attach: $policy_name"
        fi
    done
else
    log_section "1. IAM Role: SKIPPED"
fi

#=============================================================================
# 2. ECR Repository
# Pulumi: aws.ecr.Repository
#=============================================================================

log_section "2. ECR Repository: $ECR_REPO_NAME"

if aws ecr describe-repositories --repository-names "$ECR_REPO_NAME" --region "$AWS_REGION" 2>/dev/null; then
    log_success "Repository already exists"
else
    aws ecr create-repository --repository-name "$ECR_REPO_NAME" --region "$AWS_REGION" > /dev/null
    log_success "Repository created"
fi

# Login to ECR
log_info "Logging into ECR..."
aws ecr get-login-password --region "$AWS_REGION" | \
    docker login --username AWS --password-stdin "${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com" > /dev/null 2>&1
log_success "Logged into ECR"

#=============================================================================
# 3. Docker Image Build & Push
# Pulumi: docker.Image
#=============================================================================

log_section "3. Docker Image: ${ECR_URI}:latest"

cd "$PROJECT_DIR"

log_info "Building ARM64 image..."
docker buildx build --platform linux/arm64 -t "${ECR_URI}:latest" --push . > /dev/null 2>&1
log_success "Image built and pushed"

#=============================================================================
# 4. Secrets Manager
# Pulumi: aws.secretsmanager.Secret + aws.secretsmanager.SecretVersion
#=============================================================================

if [ "$SKIP_SECRETS" = false ]; then
    log_section "4. Secrets Manager: $SECRET_NAME"
    
    # Check if secret exists
    if aws secretsmanager describe-secret --secret-id "$SECRET_NAME" --region "$AWS_REGION" 2>/dev/null; then
        log_success "Secret already exists"
        
        if [ -n "$API_KEY" ]; then
            aws secretsmanager update-secret \
                --secret-id "$SECRET_NAME" \
                --secret-string "{\"OPENAI_API_KEY\":\"$API_KEY\"}" \
                --region "$AWS_REGION" > /dev/null
            log_success "Secret updated with API key"
        fi
    else
        if [ -n "$API_KEY" ]; then
            SECRET_VALUE="{\"OPENAI_API_KEY\":\"$API_KEY\"}"
        else
            SECRET_VALUE="{\"OPENAI_API_KEY\":\"placeholder-replace-me\"}"
            log_warning "Using placeholder. Update with: ./scripts/deploy.sh --api-key YOUR_KEY"
        fi
        
        aws secretsmanager create-secret \
            --name "$SECRET_NAME" \
            --description "API keys for RubyLLM Agent" \
            --secret-string "$SECRET_VALUE" \
            --region "$AWS_REGION" > /dev/null
        log_success "Secret created"
    fi
    
    # Grant role permission to read secret
    SECRET_POLICY="{
        \"Version\": \"2012-10-17\",
        \"Statement\": [{
            \"Effect\": \"Allow\",
            \"Action\": \"secretsmanager:GetSecretValue\",
            \"Resource\": \"arn:aws:secretsmanager:${AWS_REGION}:${AWS_ACCOUNT_ID}:secret:${SECRET_NAME}*\"
        }]
    }"
    
    if aws iam put-role-policy \
        --role-name "$IAM_ROLE_NAME" \
        --policy-name "ReadLLMApiKeys" \
        --policy-document "$SECRET_POLICY" 2>/dev/null; then
        log_success "Granted Secrets Manager permission to role"
    else
        log_warning "Could not grant permission (need IAM admin)"
        log_info "Admin command:"
        echo "    aws iam put-role-policy --role-name $IAM_ROLE_NAME \\"
        echo "      --policy-name ReadLLMApiKeys \\"
        echo "      --policy-document '$SECRET_POLICY'"
    fi
else
    log_section "4. Secrets Manager: SKIPPED"
fi

#=============================================================================
# 5. AgentCore Runtime
# Pulumi: Custom resource or awsx component
#=============================================================================

log_section "5. AgentCore Runtime: $AGENT_NAME"

# Use Python/boto3 for AgentCore API (no CLI support yet)
python3 << EOF
import boto3
import sys

client = boto3.client('bedrock-agentcore-control', region_name='$AWS_REGION')
account_id = '$AWS_ACCOUNT_ID'
ecr_uri = '$ECR_URI'
agent_name = '$AGENT_NAME'
role_name = '$IAM_ROLE_NAME'

try:
    # Check if agent exists
    existing = client.list_agent_runtimes()
    agent_exists = False
    agent_arn = None
    
    for agent in existing.get('agentRuntimes', []):
        if agent.get('agentRuntimeName') == agent_name:
            agent_exists = True
            agent_arn = agent.get('agentRuntimeArn')
            agent_id = agent.get('agentRuntimeId')
            break
    
    if agent_exists:
        # Update existing agent
        response = client.update_agent_runtime(
            agentRuntimeId=agent_id,
            agentRuntimeArtifact={
                'containerConfiguration': {
                    'containerUri': f'{ecr_uri}:latest'
                }
            },
            networkConfiguration={'networkMode': 'PUBLIC'},
            roleArn=f'arn:aws:iam::{account_id}:role/{role_name}'
        )
        print(f'  ✅ Agent updated (Status: {response.get("status")})')
        print(f'  ARN: {agent_arn}')
    else:
        # Create new agent
        response = client.create_agent_runtime(
            agentRuntimeName=agent_name,
            agentRuntimeArtifact={
                'containerConfiguration': {
                    'containerUri': f'{ecr_uri}:latest'
                }
            },
            networkConfiguration={'networkMode': 'PUBLIC'},
            roleArn=f'arn:aws:iam::{account_id}:role/{role_name}'
        )
        print(f'  ✅ Agent created (Status: {response.get("status")})')
        print(f'  ARN: {response.get("agentRuntimeArn")}')

except Exception as e:
    print(f'  ❌ Error: {e}')
    sys.exit(1)
EOF

#=============================================================================
# Summary
#=============================================================================

log_section "Deployment Complete!"

echo ""
echo "  Resources created/updated:"
echo "    • IAM Role:    arn:aws:iam::${AWS_ACCOUNT_ID}:role/${IAM_ROLE_NAME}"
echo "    • ECR Repo:    ${ECR_URI}"
echo "    • Secret:      arn:aws:secretsmanager:${AWS_REGION}:${AWS_ACCOUNT_ID}:secret:${SECRET_NAME}"
echo "    • AgentCore:   ${AGENT_NAME}"
echo ""
echo "  Test the agent:"
echo "    python3 invoke_agent.py"
echo ""
echo "  Update API key:"
echo "    ./scripts/deploy.sh --api-key YOUR_NEW_KEY"
echo ""
