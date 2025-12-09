# Python Strands Agent

A simple Python agent using the [Strands Agents SDK](https://strandsagents.com/) for deployment to AWS Bedrock AgentCore Runtime.

This agent is designed to be comparable to the Ruby agent in the parent directory, allowing you to compare behavior between the two implementations.

## Prerequisites

- Python 3.10+
- AWS credentials configured
- Anthropic Claude Sonnet model access enabled in Amazon Bedrock console

## Local Development

### Setup

```bash
# Create and activate virtual environment
python3 -m venv .venv
source .venv/bin/activate  # On Windows: .venv\Scripts\activate

# Install dependencies
pip install -r requirements.txt
```

### Run Locally

```bash
python my_agent.py
```

### Test Locally

```bash
# Test the agent
curl -X POST http://localhost:8080/invocations \
  -H "Content-Type: application/json" \
  -d '{"prompt": "Hello! Tell me a joke."}'

# Health check
curl http://localhost:8080/ping
```

## Deploy to AWS Bedrock AgentCore

### Using the Starter Toolkit

```bash
# Install the toolkit (if not already installed)
pip install bedrock-agentcore-starter-toolkit

# Configure the agent
agentcore configure -e my_agent.py

# Deploy to AgentCore Runtime
agentcore launch

# Test the deployed agent
agentcore invoke '{"prompt": "Tell me a joke"}'
```

### Clean Up

```bash
agentcore destroy
```

## API Reference

### POST /invocations

Invoke the agent with a prompt. **Supports streaming responses.**

**Request Body:**
```json
{
  "prompt": "Your message to the agent"
}
```

Or nested format (for compatibility with Ruby agent):
```json
{
  "input": {
    "prompt": "Your message to the agent"
  }
}
```

**Response:**
The agent streams response chunks as they are generated. Each chunk is yielded as it becomes available, providing a real-time streaming experience.

See [AWS documentation on response streaming](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/response-streaming.html) for more details.

### GET /ping

Health check endpoint.

**Response:**
```json
{
  "status": "healthy"
}
```

## Comparison with Ruby Agent

| Feature | Ruby Agent | Python Agent |
|---------|-----------|--------------|
| Framework | Sinatra + RubyLLM | Strands Agents SDK |
| LLM Provider | OpenAI (configurable) | Claude via Bedrock |
| Port | 8080 | 8080 |
| Health Endpoint | GET /ping | GET /ping |
| Invoke Endpoint | POST /invocations | POST /invocations |
| Response Format | Plain text | JSON `{"result": "..."}` |

## Notes

- The Python agent uses Claude via Amazon Bedrock by default, which doesn't require API keys when running on AWS
- The Ruby agent uses OpenAI by default and requires an API key
- Both agents accept the same input format for easy comparison

