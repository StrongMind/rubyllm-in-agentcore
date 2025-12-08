# Amazon Bedrock AgentCore requires ARM64 architecture
FROM --platform=linux/arm64 ruby:3.2-slim-bookworm

# Install build dependencies for native extensions
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    libffi-dev \
    && rm -rf /var/lib/apt/lists/*

# Set working directory
WORKDIR /app

# Copy Gemfile first for better layer caching
COPY Gemfile Gemfile.lock* ./

# Install dependencies
RUN bundle config set --local deployment 'true' && \
    bundle config set --local without 'development test' && \
    bundle install --jobs 4 --retry 3

# Copy application code
COPY agent.rb config.ru puma.rb ./

# Create non-root user for security
RUN useradd -m -s /bin/bash appuser && \
    chown -R appuser:appuser /app
USER appuser

# Environment variables for LLM
ENV USE_LLM=true
ENV SECRET_NAME=rubyllm-agent/api-keys
ENV AWS_REGION=us-west-2

# Expose the required port
EXPOSE 8080

# Health check
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD curl -f http://localhost:8080/ping || exit 1

# Run the application with Puma
CMD ["bundle", "exec", "puma", "-C", "puma.rb"]
