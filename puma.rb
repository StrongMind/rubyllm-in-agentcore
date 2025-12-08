# frozen_string_literal: true

# Puma configuration for AgentCore deployment

# Bind to all interfaces on port 8080 (required by AgentCore)
bind "tcp://0.0.0.0:8080"

# Single-mode for simpler deployment (AgentCore handles scaling)
workers 0
threads_count = ENV.fetch("PUMA_THREADS", 5).to_i
threads threads_count, threads_count

# Environment
environment ENV.fetch("RACK_ENV", "production")
