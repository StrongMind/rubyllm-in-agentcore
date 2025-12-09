#!/bin/bash
# Setup script for Python Strands Agent

set -e

echo "🐍 Setting up Python Strands Agent..."

# Create virtual environment if it doesn't exist
if [ ! -d ".venv" ]; then
    echo "Creating virtual environment..."
    python3 -m venv .venv
fi

# Activate virtual environment
echo "Activating virtual environment..."
source .venv/bin/activate

# Upgrade pip
echo "Upgrading pip..."
pip install --upgrade pip

# Install dependencies
echo "Installing dependencies..."
pip install -r requirements.txt

# Verify installation
echo ""
echo "✅ Setup complete!"
echo ""
echo "To run the agent locally:"
echo "  source .venv/bin/activate"
echo "  python my_agent.py"
echo ""
echo "To test the agent:"
echo "  curl -X POST http://localhost:8080/invocations \\"
echo "    -H 'Content-Type: application/json' \\"
echo "    -d '{\"prompt\": \"Hello!\"}'"
echo ""
echo "To deploy to AgentCore:"
echo "  agentcore configure -e my_agent.py"
echo "  agentcore launch"

