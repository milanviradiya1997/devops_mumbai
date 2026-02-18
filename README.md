# 🚀 DevOps Project — AWS Mumbai (ap-south-1)

## Architecture
```
CodeCommit → CodePipeline → CodeBuild → ECR → EKS (Spot) → CloudWatch + Prometheus/Grafana
                                          ↑
                                    Terraform (VPC, EKS, ECR, CI/CD)
```

---

## 💰 Cost Breakdown (Mumbai — ap-south-1)

| Resource | Config | Estimated Cost |
|----------|--------|----------------|
| EKS Control Plane | 1 cluster | ~$0.10/hr = **$2.4/day** |
| EC2 Spot Nodes | 2x t3.small SPOT | ~$0.007/hr each = **~$0.35/day** |
| NAT Gateway | 1 (single) | ~$0.045/hr = **$1.08/day** |
| ECR Storage | <1GB | **~$0.10/month** |
| CodeBuild | <100 min/month | **Free tier** |
| CodePipeline | 1 pipeline | **$1/month** |
| S3 (artifacts) | <1GB, 7-day lifecycle | **~$0.02/month** |
| CloudWatch | Basic metrics | **Free tier** |
| **TOTAL** | **Practice session** | **~$3.8/day** |

### 💡 Cost Saving Tips Applied:
- ✅ **Spot instances** — 60-70% cheaper than on-demand
- ✅ **Single NAT Gateway** — saves ~$33/month vs one per AZ
- ✅ **t3.small nodes** — minimum viable size for practice
- ✅ **ECR lifecycle policy** — keeps only last 5 images
- ✅ **S3 lifecycle rule** — auto-deletes artifacts after 7 days
- ✅ **No EBS persistent volumes** — for Prometheus/Grafana
- ✅ **Short retention** — 6hr Prometheus retention
- ✅ **Disabled CodeBuild logs** — no CloudWatch ingestion cost
- ✅ **Use port-forward** — test locally, avoid LB charges during dev
- ✅ **`terraform destroy` when done** — don't leave EKS running overnight!

---

## 📁 Project Structure
```
devops-mumbai/
├── app/
│   ├── app.js              # Node.js Express app
│   ├── package.json
│   ├── Dockerfile
│   └── .dockerignore
├── terraform/
│   └── main.tf             # VPC + EKS + ECR + CI/CD infra
├── k8s/
│   ├── deployment.yaml     # Kubernetes Deployment + HPA
│   └── service.yaml        # LoadBalancer Service
├── monitoring/
│   ├── prometheus-values.yaml
│   └── grafana-values.yaml
├── buildspec.yml           # CodeBuild CI/CD spec
├── scripts/
│   └── setup.sh            # All commands in one place
└── README.md
```

---

## 🚦 Quick Start Order

```bash
# 1. Install tools
source scripts/setup.sh && install_prerequisites

# 2. Configure AWS (Mumbai)
aws configure
# Region: ap-south-1

# 3. Provision infrastructure with Terraform (~15 min)
cd terraform && terraform init && terraform apply

# 4. Build & push Docker image
source ../scripts/setup.sh && build_and_push

# 5. Deploy to EKS
source scripts/setup.sh && deploy_app

# 6. Set up monitoring
source scripts/setup.sh && setup_monitoring

# 7. Access everything locally (no extra charges)
source scripts/setup.sh && port_forward

# 8. CLEANUP when done!
source scripts/setup.sh && cleanup
```

---

## 🔗 AWS Console Links (Mumbai)

- **EKS**: https://ap-south-1.console.aws.amazon.com/eks/home?region=ap-south-1
- **ECR**: https://ap-south-1.console.aws.amazon.com/ecr/home?region=ap-south-1
- **CodePipeline**: https://ap-south-1.console.aws.amazon.com/codesuite/codepipeline/home?region=ap-south-1
- **CloudWatch**: https://ap-south-1.console.aws.amazon.com/cloudwatch/home?region=ap-south-1

---

## ⚠️ IMPORTANT: Always run cleanup when done!

```bash
cd terraform && terraform destroy -auto-approve
```

**Leaving EKS running = ~$3.80/day in charges!**
