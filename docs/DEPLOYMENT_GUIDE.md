# Enterprise Workflow Automation - Deployment Guide

## Table of Contents
1. [Local Development](#local-development)
2. [Docker Deployment](#docker-deployment)
3. [Kubernetes (EKS) Deployment](#kubernetes-eks-deployment)
4. [Infrastructure as Code (Terraform)](#infrastructure-as-code-terraform)
5. [CI/CD Pipeline](#cicd-pipeline)
6. [Monitoring & Observability](#monitoring--observability)
7. [Production Checklist](#production-checklist)

---

## Local Development

### Prerequisites
- Python 3.11+
- Docker & Docker Compose
- Git
- Anthropic API Key

### Setup Steps

1. **Clone Repository**
```bash
git clone https://github.com/yourusername/enterprise-workflow-automation.git
cd enterprise-workflow-automation
```

2. **Create Virtual Environment**
```bash
python -m venv venv
source venv/bin/activate  # On Windows: venv\Scripts\activate
```

3. **Install Dependencies**
```bash
pip install -r requirements.txt
```

4. **Setup Environment Variables**
```bash
cp .env.example .env
# Edit .env with your configuration
```

5. **Start Services with Docker Compose**
```bash
docker-compose up -d
```

6. **Initialize Database**
```bash
# Create tables (when using SQLAlchemy migrations)
alembic upgrade head
```

7. **Run Application**
```bash
python -m uvicorn src.api.main:app --reload
```

8. **Access Application**
- API: http://localhost:8000
- Swagger UI: http://localhost:8000/docs
- Prometheus: http://localhost:9090
- Grafana: http://localhost:3000 (admin/admin)

---

## Docker Deployment

### Build Docker Image

```bash
# Build image
docker build -f docker/Dockerfile -t enterprise-workflow-automation:latest .

# Tag for registry
docker tag enterprise-workflow-automation:latest \
  ghcr.io/yourusername/enterprise-workflow-automation:latest
```

### Push to Registry

```bash
# Login to GitHub Container Registry
docker login ghcr.io

# Push image
docker push ghcr.io/yourusername/enterprise-workflow-automation:latest
```

### Run Container

```bash
# Run with environment file
docker run -p 8000:8000 \
  --env-file .env \
  -e DATABASE_URL=postgresql://user:pass@host:5432/db \
  ghcr.io/yourusername/enterprise-workflow-automation:latest

# With volume mount
docker run -p 8000:8000 \
  --env-file .env \
  -v /path/to/logs:/app/logs \
  ghcr.io/yourusername/enterprise-workflow-automation:latest
```

### Docker Compose

```bash
# Start all services
docker-compose up -d

# View logs
docker-compose logs -f app

# Stop services
docker-compose down

# Remove volumes
docker-compose down -v
```

---

## Kubernetes (EKS) Deployment

### Prerequisites
- AWS Account with EKS cluster
- kubectl installed and configured
- Helm 3.x

### Step 1: Create EKS Cluster

```bash
# Using AWS CLI
aws eks create-cluster \
  --name workflow-automation \
  --version 1.28 \
  --role-arn arn:aws:iam::ACCOUNT_ID:role/eks-service-role \
  --resources-vpc-config subnetIds=subnet-xxx,subnet-yyy

# Update kubeconfig
aws eks update-kubeconfig \
  --name workflow-automation \
  --region us-east-1
```

### Step 2: Prepare Kubernetes Manifests

```bash
# Create namespace
kubectl create namespace workflow-automation

# Create secrets
kubectl create secret generic workflow-secrets \
  --from-literal=database-url=postgresql://user:pass@rds:5432/workflow_db \
  --from-literal=anthropic-api-key=sk-ant-xxx \
  --from-literal=jwt-secret-key=your-secret-key \
  -n workflow-automation
```

### Step 3: Deploy Application

```bash
# Apply manifests
kubectl apply -f kubernetes/ -n workflow-automation

# Verify deployment
kubectl get deployments -n workflow-automation
kubectl get pods -n workflow-automation
kubectl get svc -n workflow-automation
```

### Step 4: Configure Ingress

```bash
# Install Nginx Ingress Controller
helm install ingress-nginx ingress-nginx/ingress-nginx \
  --namespace ingress-nginx \
  --create-namespace

# Create Ingress resource
kubectl apply -f kubernetes/ingress.yaml -n workflow-automation
```

### Step 5: Access Application

```bash
# Get load balancer DNS
kubectl get svc -n ingress-nginx

# Port forward for local testing
kubectl port-forward svc/workflow-api 8000:80 -n workflow-automation

# Access application
curl http://localhost:8000/health
```

### Scaling

```bash
# Scale deployment
kubectl scale deployment workflow-app --replicas=5 -n workflow-automation

# Check HPA status
kubectl get hpa -n workflow-automation
kubectl describe hpa workflow-app-hpa -n workflow-automation
```

### Rolling Updates

```bash
# Update image
kubectl set image deployment/workflow-app \
  app=ghcr.io/yourusername/enterprise-workflow-automation:v1.1.0 \
  -n workflow-automation

# Monitor rollout
kubectl rollout status deployment/workflow-app -n workflow-automation

# Rollback if needed
kubectl rollout undo deployment/workflow-app -n workflow-automation
```

---

## Infrastructure as Code (Terraform)

### Prerequisites
- Terraform 1.0+
- AWS Credentials configured
- S3 bucket for Terraform state

### Step 1: Initialize Terraform

```bash
cd terraform

# Initialize Terraform
terraform init

# Select workspace (optional)
terraform workspace new production
terraform workspace select production
```

### Step 2: Plan Infrastructure

```bash
# Create execution plan
terraform plan -out=tfplan

# Review the plan
cat tfplan
```

### Step 3: Apply Infrastructure

```bash
# Apply the plan
terraform apply tfplan

# Or direct apply
terraform apply -auto-approve
```

### Step 4: Retrieve Outputs

```bash
# Get EKS cluster info
terraform output eks_cluster_name
terraform output eks_cluster_endpoint

# Get RDS endpoint
terraform output rds_endpoint

# Get Redis endpoint
terraform output redis_endpoint

# Save outputs to file
terraform output -json > outputs.json
```

### Updating Infrastructure

```bash
# Modify variables
terraform apply -var="environment=staging"

# Update specific resource
terraform apply -target=module.eks

# Destroy infrastructure (careful!)
terraform destroy -auto-approve
```

---

## CI/CD Pipeline

### GitHub Actions Workflow

The project includes GitHub Actions workflow for automated:
- Testing and code quality checks
- Docker image building
- Automated deployments to staging and production

### Trigger Events

- **On Push to `main`**: Deploy to production
- **On Push to `develop`**: Deploy to staging
- **On PR**: Run tests and code quality checks

### Secrets Configuration

Add these secrets in GitHub:
```
AWS_ACCESS_KEY_ID
AWS_SECRET_ACCESS_KEY
ANTHROPIC_API_KEY
```

### Manual Deployment

```bash
# Deploy specific version
gh workflow run ci-cd.yaml -f deploy-version=1.1.0
```

---

## Monitoring & Observability

### Prometheus

```bash
# Access Prometheus
http://localhost:9090

# Query metrics
{workflow_execution_duration_seconds}
{agent_tool_execution_count}
{llm_api_token_usage}
```

### Grafana

```bash
# Access Grafana
http://localhost:3000
# Default credentials: admin/admin

# Import dashboards
1. Settings → Datasources → Add Prometheus
2. Create → Dashboard → Add panels
```

### Log Aggregation (ELK)

```bash
# View logs
http://localhost:5601

# Create index pattern
1. Stack Management → Kibana → Index Patterns
2. Pattern: logstash-*
```

### Distributed Tracing (Jaeger)

```bash
# Access Jaeger
http://localhost:6831

# View traces
1. Search for service: workflow-app
2. Click on trace to view details
```

### Key Metrics to Monitor

| Metric | Threshold | Action |
|--------|-----------|--------|
| Response Time P95 | > 2s | Investigate performance |
| Error Rate | > 5% | Check logs for errors |
| CPU Usage | > 80% | Scale up |
| Memory Usage | > 85% | Scale up |
| Active Workflows | > threshold | Adjust capacity |

---

## Production Checklist

### Pre-Deployment

- [ ] All tests passing
- [ ] Code review completed
- [ ] Security scan completed
- [ ] Performance tested under load
- [ ] Backup strategy in place
- [ ] Disaster recovery plan ready

### Deployment

- [ ] Database migrations tested
- [ ] Secrets configured
- [ ] Health checks passing
- [ ] Monitoring alerts configured
- [ ] Logging configured
- [ ] Alerting contacts updated

### Post-Deployment

- [ ] Smoke tests passed
- [ ] Performance metrics normal
- [ ] Error rate within acceptable range
- [ ] All integrations working
- [ ] Runbook updated
- [ ] Team notified

### Security

- [ ] TLS/SSL enabled
- [ ] Secrets encrypted
- [ ] Network policies configured
- [ ] IAM roles restricted
- [ ] API authentication enabled
- [ ] Rate limiting configured
- [ ] Input validation enabled
- [ ] CORS properly configured

---

## Troubleshooting

### Application Won't Start

```bash
# Check logs
kubectl logs -f deployment/workflow-app -n workflow-automation

# Check resources
kubectl describe pod <pod-name> -n workflow-automation

# Check events
kubectl get events -n workflow-automation
```

### Database Connection Issues

```bash
# Test connection
psql -h rds-host -U workflow_user -d workflow_db

# Check security group
aws ec2 describe-security-groups --group-ids sg-xxx
```

### High Memory Usage

```bash
# Check resource usage
kubectl top pod <pod-name> -n workflow-automation

# Adjust limits
kubectl set resources deployment workflow-app \
  -n workflow-automation \
  --limits=memory=2Gi
```

### Slow Requests

```bash
# Check LLM response times
kubectl logs deployment/workflow-app -n workflow-automation | grep "llm_client"

# Review database queries
psql -c "SELECT * FROM pg_stat_statements;"
```

---

## Backup & Recovery

### Database Backup

```bash
# Manual backup
aws rds create-db-snapshot \
  --db-instance-identifier workflow-db \
  --db-snapshot-identifier manual-backup-$(date +%Y%m%d)

# Restore from snapshot
aws rds restore-db-instance-from-db-snapshot \
  --db-instance-identifier workflow-db-restore \
  --db-snapshot-identifier manual-backup-20240101
```

### Restore to Point in Time

```bash
aws rds restore-db-instance-to-point-in-time \
  --source-db-instance-identifier workflow-db \
  --target-db-instance-identifier workflow-db-restore \
  --restore-time 2024-01-15T12:00:00Z
```

---

## Support & Resources

- **Documentation**: See `ARCHITECTURE.md` and `README.md`
- **Issues**: GitHub Issues
- **Discussions**: GitHub Discussions
- **API Docs**: http://localhost:8000/docs

---

**Last Updated**: 2024  
**Version**: 1.0.0
