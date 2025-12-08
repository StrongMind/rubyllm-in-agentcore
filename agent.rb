# frozen_string_literal: true

require "sinatra/base"
require "json"
require "ruby_llm"

# Configure RubyLLM - uses environment variables for API keys
# Supports: OPENAI_API_KEY, ANTHROPIC_API_KEY, GEMINI_API_KEY, etc.
RubyLLM.configure do |config|
  # OpenAI (default)
  config.openai_api_key = ENV["OPENAI_API_KEY"] if ENV["OPENAI_API_KEY"]

  # Anthropic Claude
  config.anthropic_api_key = ENV["ANTHROPIC_API_KEY"] if ENV["ANTHROPIC_API_KEY"]

  # AWS Bedrock - uses AWS SDK credentials from environment
  # AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY, AWS_SESSION_TOKEN, AWS_REGION
  # are automatically picked up by the AWS SDK
  config.bedrock_region = ENV["AWS_REGION"] if ENV["AWS_REGION"]
end

class AgentApp < Sinatra::Base
  configure do
    set :bind, "0.0.0.0"
    set :port, 8080
    set :logging, true
    set :dump_errors, true
    set :raise_errors, false
    set :show_exceptions, false
  end

  # Default model - can be overridden via MODEL env var
  # Examples: "gpt-4o-mini", "claude-sonnet-4", "gemini-2.0-flash"
  DEFAULT_MODEL = ENV.fetch("MODEL", "gpt-4o-mini")

  # Health check endpoint (REQUIRED by AgentCore)
  get "/ping" do
    content_type :json
    { status: "healthy", timestamp: Time.now.utc.iso8601 }.to_json
  end

  # Agent invocation endpoint (REQUIRED by AgentCore)
  post "/invocations" do
    content_type :json

    begin
      # Parse the request body
      request_body = JSON.parse(request.body.read)
      input = request_body["input"] || {}
      prompt = input["prompt"]

      # Validate that we have a prompt
      unless prompt && !prompt.strip.empty?
        status 400
        return {
          error: "No prompt found in input. Please provide a 'prompt' key in the input."
        }.to_json
      end

      # Create a chat session and get response
      chat = RubyLLM.chat(model: DEFAULT_MODEL)
      response = chat.ask(prompt)

      # Return the response in AgentCore format
      {
        output: {
          message: {
            role: "assistant",
            content: [
              { text: response.content }
            ]
          },
          model: DEFAULT_MODEL,
          timestamp: Time.now.utc.iso8601
        }
      }.to_json

    rescue JSON::ParserError => e
      status 400
      { error: "Invalid JSON in request body: #{e.message}" }.to_json
    rescue StandardError => e
      logger.error "Agent processing failed: #{e.message}"
      logger.error e.backtrace.join("\n")
      status 500
      { error: "Agent processing failed: #{e.message}" }.to_json
    end
  end

  # Root endpoint for basic info
  get "/" do
    content_type :json
    {
      name: "RubyLLM Agent",
      version: "1.0.0",
      model: DEFAULT_MODEL,
      endpoints: {
        health: "GET /ping",
        invoke: "POST /invocations"
      }
    }.to_json
  end

  # Handle errors gracefully
  error do
    content_type :json
    status 500
    { error: "Internal server error" }.to_json
  end
end

# Run the application if executed directly
if __FILE__ == $PROGRAM_NAME
  AgentApp.run!
end
