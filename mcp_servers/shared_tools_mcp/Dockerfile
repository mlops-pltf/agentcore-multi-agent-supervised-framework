# Build context is this folder:
#   docker buildx build --platform linux/arm64 mcp_servers/shared_tools_mcp
# AgentCore Runtime requires linux/arm64 images.
FROM --platform=linux/arm64 python:3.13-slim

ENV PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

RUN useradd -m -u 1000 mcp
WORKDIR /app

COPY requirements.txt ./
RUN pip install -r requirements.txt

COPY --chown=mcp:mcp server.py ./
USER mcp

# MCP protocol: AgentCore routes to 0.0.0.0:8000/mcp
EXPOSE 8000

CMD ["opentelemetry-instrument", "python", "server.py"]
