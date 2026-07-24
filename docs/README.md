# Enterprise Workflow Automation - Agentic AI System

A production-grade system for automating complex enterprise workflows using autonomous agents powered by large language models.

## 🎯 Overview

This system implements a sophisticated agentic AI architecture that:
- Autonomously reasons about workflow tasks
- Plans and executes multi-step workflows
- Integrates with external tools and APIs
- Maintains context and memory across executions
- Provides comprehensive audit trails and monitoring

## 🏗️ Architecture Components

```
API Gateway → Workflow Engine → Agent Orchestrator → Specialized Agents
                                        ↓
                            Tool/Plugin Integration
                                        ↓
                        External Services & Databases
```

**Key Components:**
- **Workflow Engine**: Manages workflow state and transitions
- **Agent Orchestrator**: Routes tasks and manages agent lifecycle
- **Specialized Agents**: Intake, Decision, Data Processing, Action, Supervisor
- **Tool Manager**: Handles integrations with external services
- **Memory Store**: Persistent and contextual memory for agents

## 🚀 Quick Start

### Prerequisites
- Python 3.11+
- Docker & Docker Compose
- PostgreSQL 15+
- Redis 7+
- Anthropic Claude API key

### Installation

1. **Clone the repository**
```bash
git clone https://github.com/yourusername/enterprise-workflow-automation.git
cd enterprise-workflow-automation
```

2. **Setup environment**
```bash
python -m venv venv
source venv/bin/activate  # On Windows: venv\Scripts\activate
pip install -r requirements.txt
```

3. **Configure environment variables**
```bash
cp .env.example .env
# Edit .env with your configuration
export ANTHROPIC_API_KEY=your_api_key_here
export DATABASE_URL=postgresql://user:password@localhost:5432/workflow_db
export REDIS_URL=redis://localhost:6379
```

4. **Setup database**
```bash
alembic upgrade head
python scripts/seed_workflows.py
```

5. **Start services locally**
```bash
# Using Docker Compose
docker-compose up -d

# In another terminal, start the application
python -m uvicorn src.api.main:app --reload
```

### API Documentation

Once running, visit:
- **Swagger UI**: http://localhost:8000/docs
- **ReDoc**: http://localhost:8000/redoc

## 📁 Project Structure

```
enterprise-workflow-automation/
├── src/
│   ├── agents/              # Agent implementations
│   │   ├── base.py         # Base agent class
│   │   ├── intake_agent.py # Request intake agent
│   │   ├── decision_agent.py
│   │   ├── data_agent.py
│   │   ├── action_agent.py
│   │   └── supervisor_agent.py
│   ├── engines/             # Core engines
│   │   ├── workflow_engine.py
│   │   ├── orchestrator.py
│   │   └── executor.py
│   ├── models/              # Database models
│   │   ├── workflow.py
│   │   ├── agent.py
│   │   └── execution.py
│   ├── tools/               # Tool implementations
│   │   ├── base.py
│   │   ├── database_tools.py
│   │   ├── api_tools.py
│   │   └── notification_tools.py
│   ├── services/            # Business logic
│   │   ├── workflow_service.py
│   │   ├── agent_service.py
│   │   └── tool_service.py
│   ├── api/                 # REST API routes
│   │   ├── main.py
│   │   ├── workflows.py
│   │   └── agents.py
│   ├── config/              # Configuration
│   │   ├── settings.py
│   │   └── logger.py
│   └── utils/               # Utilities
│       ├── llm_client.py
│       ├── cache.py
│       └── helpers.py
├── tests/                   # Unit & integration tests
├── kubernetes/              # K8s manifests
├── terraform/               # Infrastructure as Code
├── docker/                  # Docker files
├── .github/
│   └── workflows/          # CI/CD pipelines
├── requirements.txt
├── .env.example
├── docker-compose.yaml
└── README.md
```

## 🔧 Configuration

### Environment Variables

```env
# Application
APP_NAME=Enterprise Workflow Automation
APP_ENV=development
DEBUG=true

# API
API_HOST=0.0.0.0
API_PORT=8000
API_WORKERS=4

# Database
DATABASE_URL=postgresql://user:password@localhost:5432/workflow_db
DATABASE_POOL_SIZE=20
DATABASE_MAX_OVERFLOW=10

# Redis
REDIS_URL=redis://localhost:6379
REDIS_TTL=86400

# LLM
ANTHROPIC_API_KEY=sk-ant-...
ANTHROPIC_MODEL=claude-3-5-sonnet-20241022
ANTHROPIC_MAX_TOKENS=4096
REQUEST_TIMEOUT=300

# Message Queue
RABBITMQ_URL=amqp://user:password@localhost:5672/
RABBITMQ_QUEUE_NAMES=agent_tasks,workflow_events

# Logging
LOG_LEVEL=INFO
LOG_FORMAT=json

# Security
JWT_SECRET_KEY=your-secret-key
JWT_ALGORITHM=HS256
JWT_EXPIRATION_HOURS=24

# Monitoring
ENABLE_MONITORING=true
PROMETHEUS_PORT=9090
```

## 📊 API Endpoints

### Workflow Management

```bash
# Execute workflow
POST /api/v1/workflows/execute
Content-Type: application/json
{
  "workflow_name": "process_invoice",
  "input_data": {
    "invoice_id": "INV-001",
    "amount": 5000
  },
  "priority": "high"
}

# Get workflow status
GET /api/v1/workflows/{workflow_instance_id}

# List workflows
GET /api/v1/workflows?status=running&limit=10

# Get workflow history
GET /api/v1/workflows/{workflow_instance_id}/history
```

### Agent Management

```bash
# List agents
GET /api/v1/agents

# Get agent details
GET /api/v1/agents/{agent_id}

# List agent executions
GET /api/v1/agents/{agent_id}/executions
```

## 🧪 Testing

```bash
# Run all tests
pytest

# Run specific test file
pytest tests/test_agents.py

# Run with coverage
pytest --cov=src tests/

# Run integration tests
pytest tests/integration/

# Run with verbose output
pytest -v
```

## 🐳 Docker Deployment

### Build Image
```bash
docker build -f docker/Dockerfile -t enterprise-workflow-automation:latest .
```

### Run Container
```bash
docker run -p 8000:8000 \
  -e DATABASE_URL=postgresql://... \
  -e ANTHROPIC_API_KEY=... \
  enterprise-workflow-automation:latest
```

### Docker Compose
```bash
docker-compose up -d
docker-compose logs -f app
docker-compose down
```

## ☸️ Kubernetes Deployment

### Prerequisites
- kubectl configured
- AWS EKS cluster running
- Helm installed

### Deploy to EKS

```bash
# Create namespace
kubectl create namespace workflow-automation

# Apply manifests
kubectl apply -f kubernetes/ -n workflow-automation

# Check deployment status
kubectl get deployments -n workflow-automation
kubectl logs -f deployment/workflow-app -n workflow-automation

# Scale deployment
kubectl scale deployment workflow-app --replicas=3 -n workflow-automation
```

### Access Application
```bash
# Port forward
kubectl port-forward svc/workflow-api 8000:8000 -n workflow-automation

# Get service endpoint
kubectl get svc -n workflow-automation
```

## 🌐 Infrastructure (Terraform)

### Initialize Terraform
```bash
cd terraform
terraform init
terraform plan
terraform apply
```

### Resources Created
- AWS EKS Cluster
- RDS PostgreSQL Instance
- ElastiCache Redis Cluster
- RabbitMQ managed service
- IAM Roles and Policies
- VPC and Networking

## 📈 Monitoring & Observability

### Prometheus Metrics
```
http://localhost:9090/graph
```

Key Metrics:
- `workflow_execution_duration_seconds`
- `agent_tool_execution_count`
- `llm_api_token_usage`
- `workflow_error_rate`

### Grafana Dashboards
```
http://localhost:3000
```

### Logs (ELK Stack)
```
http://localhost:5601
```

### Distributed Tracing (Jaeger)
```
http://localhost:6831
```

## 🔐 Security Best Practices

1. **Secrets Management**
   - Use AWS Secrets Manager or HashiCorp Vault
   - Never commit secrets to version control
   - Rotate keys regularly

2. **Authentication & Authorization**
   - OAuth 2.0 with JWT tokens
   - Role-based access control (RBAC)
   - API key authentication for service-to-service

3. **Data Protection**
   - TLS/SSL for all communications
   - AES-256 encryption for sensitive data at rest
   - PII data masking in logs

4. **Audit & Compliance**
   - Comprehensive audit logging
   - Immutable logs
   - Regular security audits

## 🛠️ Development Guide

### Adding a New Agent

1. Create agent class inheriting from `BaseAgent`
2. Implement `reason()`, `plan()`, and `execute()` methods
3. Register in agent registry
4. Add unit tests
5. Update documentation

Example:
```python
from src.agents.base import BaseAgent

class CustomAgent(BaseAgent):
    async def reason(self):
        # LLM reasoning logic
        pass
    
    async def plan(self):
        # Action planning
        pass
    
    async def execute(self):
        # Execute plan
        pass
```

### Adding a New Tool

1. Create tool class inheriting from `BaseTool`
2. Implement `execute()` method
3. Define tool schema
4. Add error handling
5. Register in tool manager

## 📚 Documentation

- [Architecture Document](../ARCHITECTURE.md)
- [API Documentation](./docs/API.md)
- [Agent Development Guide](./docs/AGENTS.md)
- [Tool Development Guide](./docs/TOOLS.md)
- [Deployment Guide](./docs/DEPLOYMENT.md)

## 🤝 Contributing

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-feature`)
3. Commit changes (`git commit -m 'Add amazing feature'`)
4. Push to branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

## 📝 License

This project is licensed under the MIT License - see LICENSE file for details.

## 📞 Support

- **Issues**: GitHub Issues
- **Discussions**: GitHub Discussions
- **Email**: support@example.com

## 🙏 Acknowledgments

- Built with FastAPI and Anthropic Claude API
- Inspired by modern agentic AI research
- Community contributions and feedback

---

**Made with ❤️ for Enterprise Automation**
