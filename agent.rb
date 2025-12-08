# frozen_string_literal: true

require "sinatra/base"
require "json"

# Minimal test mode - set USE_LLM=true to enable RubyLLM
USE_LLM = ENV["USE_LLM"] == "true"

if USE_LLM
  require "ruby_llm"
  RubyLLM.configure do |config|
    config.openai_api_key = ENV["OPENAI_API_KEY"] if ENV["OPENAI_API_KEY"]
    config.anthropic_api_key = ENV["ANTHROPIC_API_KEY"] if ENV["ANTHROPIC_API_KEY"]
    config.bedrock_region = ENV["AWS_REGION"] if ENV["AWS_REGION"]
  end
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
      # Read body
      request.body.rewind rescue nil
      raw_body = request.body.read || ""
      puts "INVOCATION: body=#{raw_body.inspect}"
      
      # Handle empty body - use a default prompt for testing
      if raw_body.empty?
        raw_body = '{"input":{"prompt":"Hello from empty body test"}}'
        puts "INVOCATION: using default body"
      end
      
      request_body = JSON.parse(raw_body)
      
      # AgentCore may send prompt directly or nested in input
      input = request_body["input"] || request_body
      prompt = input["prompt"] || request_body["prompt"]

      # Validate that we have a prompt
      unless prompt && !prompt.strip.empty?
        status 400
        return {
          error: "No prompt found in input. Please provide a 'prompt' key in the input."
        }.to_json
      end

      # Get response - either from LLM or static
      if USE_LLM
        chat = RubyLLM.chat(model: DEFAULT_MODEL)
        response_text = chat.ask(prompt).content
      else
        response_text = "Hello! I received your message: '#{prompt}'. This is a test response from the RubyLLM Agent running on AWS Bedrock AgentCore."
      end

      # Return the response in AgentCore format
      {
        output: {
          message: {
            role: "assistant",
            content: [
              { text: response_text }
            ]
          },
          model: USE_LLM ? DEFAULT_MODEL : "static-test",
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
