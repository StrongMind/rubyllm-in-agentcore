# frozen_string_literal: true

require "sinatra/base"
require "sinatra/streaming"
require "json"

# Minimal test mode - set USE_LLM=true to enable RubyLLM
USE_LLM = ENV["USE_LLM"] == "true"

# Fetch secrets from AWS Secrets Manager
def fetch_secrets
  secret_name = ENV["SECRET_NAME"] || "rubyllm-agent/api-keys"
  region = ENV["AWS_REGION"] || "us-west-2"
  
  begin
    require "aws-sdk-secretsmanager"
    client = Aws::SecretsManager::Client.new(region: region)
    response = client.get_secret_value(secret_id: secret_name)
    JSON.parse(response.secret_string)
  rescue => e
    puts "Warning: Could not fetch secrets from Secrets Manager: #{e.message}"
    {}
  end
end

LLM_READY = false

if USE_LLM
  require "ruby_llm"
  
  # Try to get API keys from Secrets Manager first, fall back to env vars
  secrets = fetch_secrets
  api_key = secrets["OPENAI_API_KEY"] || ENV["OPENAI_API_KEY"]
  
  if api_key && !api_key.empty? && !api_key.include?("placeholder")
    RubyLLM.configure do |config|
      config.openai_api_key = api_key
      config.anthropic_api_key = secrets["ANTHROPIC_API_KEY"] || ENV["ANTHROPIC_API_KEY"]
      config.bedrock_region = ENV["AWS_REGION"] if ENV["AWS_REGION"]
    end
    LLM_READY = true
    puts "RubyLLM configured with API key from #{secrets['OPENAI_API_KEY'] ? 'Secrets Manager' : 'environment'}"
  else
    puts "No valid API key found - running in static response mode"
  end
end

class AgentApp < Sinatra::Base
  helpers Sinatra::Streaming

  configure do
    set :bind, "0.0.0.0"
    set :port, 8080
    set :logging, true
    set :dump_errors, true
    set :raise_errors, false
    set :show_exceptions, false
  end

  DEFAULT_MODEL = ENV.fetch("MODEL", "gpt-4o-mini")

  # Health check endpoint (REQUIRED by AgentCore)
  get "/ping" do
    content_type :json
    { status: "healthy", timestamp: Time.now.utc.iso8601 }.to_json
  end

  # Agent invocation endpoint with streaming support (REQUIRED by AgentCore)
  # See: https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/response-streaming.html
  post "/invocations" do
    # Read body before setting up stream
    request.body.rewind rescue nil
    raw_body = request.body.read || ""
    puts "INVOCATION: body=#{raw_body.inspect}"

    # Handle empty body - use a default prompt for testing
    if raw_body.empty?
      raw_body = '{"input":{"prompt":"Hello from empty body test"}}'
      puts "INVOCATION: using default body"
    end

    begin
      request_body = JSON.parse(raw_body)
    rescue JSON::ParserError => e
      content_type :json
      status 400
      return { error: "Invalid JSON in request body: #{e.message}" }.to_json
    end

    # AgentCore may send prompt directly or nested in input
    input = request_body["input"] || request_body
    prompt = input["prompt"] || request_body["prompt"]

    # Validate that we have a prompt
    unless prompt && !prompt.strip.empty?
      content_type :json
      status 400
      return { error: "No prompt found in input. Please provide a 'prompt' key in the input." }.to_json
    end

    # Stream response back to AgentCore
    content_type "text/event-stream"
    headers "Cache-Control" => "no-cache"

    stream do |out|
      begin
        if LLM_READY
          # Stream response from LLM
          chat = RubyLLM.chat(model: DEFAULT_MODEL)

          # Use RubyLLM's streaming with block callback
          chat.ask(prompt) do |chunk|
            event_data = {
              type: "content_block_delta",
              delta: { text: chunk.content },
              model: DEFAULT_MODEL,
              timestamp: Time.now.utc.iso8601
            }
            out << JSON.generate(event_data)
          end

          # Send completion event
          completion_event = {
            type: "message_stop",
            model: DEFAULT_MODEL,
            timestamp: Time.now.utc.iso8601
          }
          out << JSON.generate(completion_event)
        else
          # Static streaming response for test mode
          test_response = "Hello! I received your message: '#{prompt}'. This is a streaming test response from the RubyLLM Agent running on AWS Bedrock AgentCore."

          # Stream words one at a time (simulating LLM streaming)
          test_response.split(" ").each do |word|
            event_data = {
              type: "content_block_delta",
              delta: { text: word + " " },
              model: "static-test",
              timestamp: Time.now.utc.iso8601
            }
            out << JSON.generate(event_data)
            sleep(0.05)  # Small delay for visual streaming effect
          end

          # Send completion event
          completion_event = {
            type: "message_stop",
            model: "static-test",
            timestamp: Time.now.utc.iso8601
          }
          out << JSON.generate(completion_event)
        end
      rescue StandardError => e
        logger.error "Agent streaming failed: #{e.message}"
        logger.error e.backtrace.join("\n")
        out << JSON.generate(error: "Agent processing failed: #{e.message}")
      end
    end
  end

  # Root endpoint for basic info
  get "/" do
    content_type :json
    {
      name: "RubyLLM Agent",
      version: "1.0.0",
      model: DEFAULT_MODEL,
      streaming: true,
      endpoints: {
        health: "GET /ping",
        invoke: "POST /invocations (streaming)"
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
