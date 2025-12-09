# frozen_string_literal: true

require "sinatra/base"
require "sinatra/streaming"
require "json"

# AWS Credential Provider for Bedrock
# Uses AWS SDK's default credential chain (IAM role, env vars, etc.)
class AwsCredentialProvider
  require "aws-sdk-core"
  
  def initialize
    @credentials = nil
    @expiration = nil
  end
  
  def refresh_if_expired!
    return if @credentials && @expiration && Time.now < @expiration - 60
    
    # Use AWS SDK's default credential provider chain
    provider = Aws::CredentialProviderChain.new.resolve
    @credentials = provider.credentials
    # Assume 1 hour expiration if not specified (for IAM roles)
    @expiration = @credentials.respond_to?(:expiration) ? @credentials.expiration : Time.now + 3600
  end
  
  def access_key_id
    refresh_if_expired!
    @credentials.access_key_id
  end
  
  def secret_access_key
    refresh_if_expired!
    @credentials.secret_access_key
  end
  
  def session_token
    refresh_if_expired!
    @credentials.session_token
  end
  
  def self.instance
    @instance ||= new
  end
end

LLM_READY = false

require "ruby_llm"

# Configure RubyLLM for Bedrock
def configure_llm_credentials
  provider = AwsCredentialProvider.instance
  provider.refresh_if_expired!
  
  RubyLLM.configure do |config|
    config.bedrock_region = ENV.fetch("AWS_REGION", "us-west-2")
    config.bedrock_api_key = provider.access_key_id
    config.bedrock_secret_key = provider.secret_access_key
    config.bedrock_session_token = provider.session_token
  end
end

begin
  configure_llm_credentials
  LLM_READY = true
  puts "RubyLLM configured with Bedrock using AWS credentials"
rescue => e
  puts "Warning: Could not configure Bedrock credentials: #{e.message}"
  puts "Running in static response mode"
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

  DEFAULT_MODEL = ENV.fetch("MODEL", "claude-3-5-haiku")

  # Health check endpoint (REQUIRED by AgentCore)
  get "/ping" do
    content_type :json
    { status: "healthy", timestamp: Time.now.utc.iso8601 }.to_json
  end

  # Agent invocation endpoint (REQUIRED by AgentCore)
  # Supports streaming responses similar to the Python Strands agent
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

    # Use text/event-stream for Server-Sent Events style streaming
    content_type "text/event-stream"
    headers "Cache-Control" => "no-cache"

    stream do |out|
      begin
        if LLM_READY
          full_content = String.new
          
          # Emit start event
          out << "data: #{JSON.generate({ event: { messageStart: { role: "assistant" } } })}\n\n"
          puts "STREAM: messageStart"
          
          # Refresh credentials before each request (in case they expired)
          configure_llm_credentials
          chat = RubyLLM.chat(model: DEFAULT_MODEL, provider: :bedrock)
          
          # Stream with block - RubyLLM yields chunks as they arrive
          chat.ask(prompt) do |chunk|
            if chunk.content && !chunk.content.empty?
              full_content << chunk.content
              
              # Emit content delta event (similar to Python agent's contentBlockDelta)
              event_data = {
                event: {
                  contentBlockDelta: {
                    delta: { text: chunk.content },
                    contentBlockIndex: 0
                  }
                }
              }
              out << "data: #{JSON.generate(event_data)}\n\n"
              puts "STREAM: delta=#{chunk.content.inspect}"
            end
          end
          
          # Emit stop events
          out << "data: #{JSON.generate({ event: { contentBlockStop: { contentBlockIndex: 0 } } })}\n\n"
          out << "data: #{JSON.generate({ event: { messageStop: { stopReason: "end_turn" } } })}\n\n"
          
          # Emit final message with full content
          out << "data: #{JSON.generate({ message: { role: "assistant", content: [{ text: full_content }] } })}\n\n"
          puts "STREAM: complete, full_content=#{full_content.inspect}"
          
        else
          # Static response mode - simulate streaming for testing
          response_text = "Hello! I received your message: '#{prompt}'. This is a test response from the RubyLLM Agent running on AWS Bedrock AgentCore."
          
          out << "data: #{JSON.generate({ event: { messageStart: { role: "assistant" } } })}\n\n"
          
          # Simulate streaming by sending chunks
          response_text.chars.each_slice(10) do |chunk|
            chunk_text = chunk.join
            event_data = {
              event: {
                contentBlockDelta: {
                  delta: { text: chunk_text },
                  contentBlockIndex: 0
                }
              }
            }
            out << "data: #{JSON.generate(event_data)}\n\n"
            puts "STREAM: delta=#{chunk_text.inspect}"
            sleep 0.05  # Small delay to simulate streaming
          end
          
          out << "data: #{JSON.generate({ event: { contentBlockStop: { contentBlockIndex: 0 } } })}\n\n"
          out << "data: #{JSON.generate({ event: { messageStop: { stopReason: "end_turn" } } })}\n\n"
          out << "data: #{JSON.generate({ message: { role: "assistant", content: [{ text: response_text }] } })}\n\n"
        end
        
      rescue StandardError => e
        logger.error "Agent processing failed: #{e.message}"
        logger.error e.backtrace.join("\n")
        out << "data: #{JSON.generate({ error: e.message })}\n\n"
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
