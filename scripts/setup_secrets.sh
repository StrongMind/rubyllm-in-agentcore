#!/bin/bash
#
# Setup AWS Secrets Manager for LLM API Keys
#
# Usage:
#   ./scripts/setup_secrets.sh [OPENAI_API_KEY]
#
# Or set via environment:
#   OPENAI_API_KEY=sk-... ./scripts/setup_secrets.sh
#
# This script:
#   1. Creates a secret for LLM API keys
#   2. Grants the AgentRuntimeRole permission to read it
#

set -e

AWS_REGION="${AWS_REGION:-us-west-2}"
SECRET_NAME="rubyllm-agent/api-keys"
ROLE_NAME="AgentRuntimeRole"

# Get API key from argument, env var, or use placeholder
OPENAI_KEY="${1:-$OPENAI_API_KEY}"

echo "=== Setting up Secrets Manager for RubyLLM Agent ==="
echo ""

# Get AWS account ID
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
echo "Account: $AWS_ACCOUNT_ID"
echo "Region: $AWS_REGION"
echo ""

# Check if secret already exists
if aws secretsmanager describe-secret --secret-id "$SECRET_NAME" --region "$AWS_REGION" 2>/dev/null; then
    echo "Secret '$SECRET_NAME' already exists."
    
    if [ -n "$OPENAI_KEY" ]; then
        echo "Updating with provided API key..."
        aws secretsmanager update-secret \
            --secret-id "$SECRET_NAME" \
            --secret-string "{\"OPENAI_API_KEY\":\"$OPENAI_KEY\"}" \
            --region "$AWS_REGION" > /dev/null
        echo "✅ Secret updated"
    else
        echo ""
        echo "To update the secret values, run:"
        echo "  ./scripts/setup_secrets.sh YOUR_API_KEY"
    fi
    echo ""
else
    echo "Creating secret '$SECRET_NAME'..."
    
    if [ -n "$OPENAI_KEY" ]; then
        SECRET_VALUE="{\"OPENAI_API_KEY\":\"$OPENAI_KEY\"}"
    else
        SECRET_VALUE="{\"OPENAI_API_KEY\":\"placeholder-replace-me\"}"
        echo "Note: Using placeholder. Run again with your key to update:"
        echo "  ./scripts/setup_secrets.sh YOUR_API_KEY"
    fi
    
    aws secretsmanager create-secret \
        --name "$SECRET_NAME" \
        --description "API keys for RubyLLM Agent on AgentCore" \
        --secret-string "$SECRET_VALUE" \
        --region "$AWS_REGION" > /dev/null
    
    echo "✅ Secret created"
fi

echo ""
echo "Adding permission for AgentRuntimeRole to read the secret..."

# Create policy to read the secret
POLICY_DOC=$(cat <<EOF
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": [
                "secretsmanager:GetSecretValue"
            ],
            "Resource": "arn:aws:secretsmanager:${AWS_REGION}:${AWS_ACCOUNT_ID}:secret:${SECRET_NAME}*"
        }
    ]
}
EOF
)

aws iam put-role-policy \
    --role-name "$ROLE_NAME" \
    --policy-name "ReadLLMApiKeys" \
    --policy-document "$POLICY_DOC" 2>/dev/null && \
    echo "✅ Permission added to $ROLE_NAME" || \
    echo "⚠️  Could not add permission (may need admin access)"

echo ""
echo "=== Setup Complete ==="
echo ""
echo "Secret ARN: arn:aws:secretsmanager:${AWS_REGION}:${AWS_ACCOUNT_ID}:secret:${SECRET_NAME}"
echo ""
echo "Next steps:"
echo "  1. If you used a placeholder, update the secret:"
echo "     aws secretsmanager update-secret --secret-id '$SECRET_NAME' \\"
echo "       --secret-string '{\"OPENAI_API_KEY\":\"sk-...\"}' --region $AWS_REGION"
echo ""
echo "  2. Rebuild and redeploy the agent with USE_LLM=true"

