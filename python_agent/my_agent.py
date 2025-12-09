"""
Python Agent using Strands Agents SDK for AWS Bedrock AgentCore.

This is a comparable implementation to the Ruby agent using RubyLLM.
Uses Claude via Bedrock by default (no API keys needed when running on AWS).
Supports streaming responses for better user experience.
"""

from bedrock_agentcore import BedrockAgentCoreApp
from strands import Agent

app = BedrockAgentCoreApp()

# Create a Strands agent - uses Claude via Bedrock by default
agent = Agent(
    system_prompt="You are a helpful AI assistant. Be concise and friendly in your responses."
)


@app.entrypoint
async def invoke(payload):
    """
    Agent invocation handler with streaming support.
    
    Accepts JSON payload with 'prompt' key (matching Ruby agent's interface).
    Also supports nested 'input.prompt' format for compatibility.
    
    Streams response chunks back to the client as they are generated.
    """
    # Support both direct prompt and nested input.prompt (like the Ruby agent)
    if isinstance(payload, dict):
        if "input" in payload and isinstance(payload["input"], dict):
            user_message = payload["input"].get("prompt", "")
        else:
            user_message = payload.get("prompt", "")
    else:
        user_message = str(payload)
    
    # Default message if none provided
    if not user_message or not user_message.strip():
        user_message = "Hello! How can I help you today?"
    
    # Stream the agent response
    stream = agent.stream_async(user_message)
    async for event in stream:
        print(event)  # Log events for debugging
        yield event


if __name__ == "__main__":
    app.run()
