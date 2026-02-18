#!/bin/bash
########################################################
# COMPLETE SETUP SCRIPT - AWS Mumbai (ap-south-1)
# Run each section one by one
########################################################

set -e
AWS_REGION="ap-south-1"
CLUSTER_NAME="devops-mumbai-cluster"

# =====================================================
# SECTION 0: INSTALL PREREQUISITES
# =====================================================

install_prerequisites() {
  echo "=== Installing AWS CLI ==="
  curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
  unzip -q awscliv2.zip && sudo ./aws/install
  aws --version

  echo "=== Installing Terraform ==="
  wget -q https://releases.hashicorp.com/terraform/1.7.0/terraform_1.7.0_linux_amd64.zip
  unzip -q terraform_1.7.0_linux_amd64.zip
  sudo mv terraform /usr/local/bin/
  terraform --version

  echo "=== Installing kubectl ==="
  curl -sLO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
  sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl
  kubectl version --client

  echo "=== Installing eksctl ==="
  curl --silent --location \
    "https://github.com/weaveworks/eksctl/releases/latest/download/eksctl_$(uname -s)_amd64.tar.gz" \
    | tar xz -C /tmp
  sudo mv /tmp/eksctl /usr/local/bin
  eksctl version

  echo "=== Installing Helm ==="
  curl -s https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
  helm version

  echo "=== Installing Docker ==="
  sudo apt-get update -q
  sudo apt-get install -y docker.io
  sudo systemctl start docker
  sudo usermod -aG docker $USER
  docker --version

  echo "=== All tools installed! ==="
}

# =====================================================
# SECTION 1: CONFIGURE AWS FOR MUMBAI
# =====================================================

configure_aws() {
  echo "=== Configuring AWS CLI for Mumbai ==="
  aws configure set region ap-south-1
  aws configure set output json

  # If you have access keys, run:
  # aws configure
  # Enter: Access Key ID, Secret Access Key, ap-south-1, json

  echo "=== Verifying AWS connection ==="
  aws sts get-caller-identity
  aws configure get region
}

# =====================================================
# SECTION 2: TERRAFORM - PROVISION INFRASTRUCTURE
# =====================================================

provision_infra() {
  echo "=== Initializing Terraform ==="
  cd terraform/
  terraform init

  echo "=== Planning infrastructure ==="
  terraform plan -out=tfplan

  echo "=== Applying infrastructure (takes ~15 min for EKS) ==="
  terraform apply tfplan

  echo "=== Saving outputs ==="
  export ECR_URL=$(terraform output -raw ecr_repo_url)
  export CLUSTER_NAME=$(terraform output -raw cluster_name)
  export CODECOMMIT_URL=$(terraform output -raw codecommit_clone_url)

  echo "ECR URL: $ECR_URL"
  echo "Cluster: $CLUSTER_NAME"
  echo "CodeCommit: $CODECOMMIT_URL"
  cd ..
}

# =====================================================
# SECTION 3: BUILD & PUSH DOCKER IMAGE TO ECR
# =====================================================

build_and_push() {
  AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
  ECR_URL="$AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/devops-mumbai-app"

  echo "=== Logging in to ECR Mumbai ==="
  aws ecr get-login-password --region $AWS_REGION | \
    docker login --username AWS --password-stdin $AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com

  echo "=== Building Docker image ==="
  cd app/
  docker build -t devops-mumbai-app:latest .

  echo "=== Tagging image ==="
  docker tag devops-mumbai-app:latest $ECR_URL:latest
  docker tag devops-mumbai-app:latest $ECR_URL:v1.0

  echo "=== Pushing to ECR ==="
  docker push $ECR_URL:latest
  docker push $ECR_URL:v1.0

  echo "=== Image pushed to ECR! ==="
  aws ecr list-images --repository-name devops-mumbai-app --region $AWS_REGION
  cd ..
}

# =====================================================
# SECTION 4: CONNECT TO EKS CLUSTER
# =====================================================

connect_eks() {
  echo "=== Updating kubeconfig for Mumbai EKS ==="
  aws eks update-kubeconfig \
    --region $AWS_REGION \
    --name $CLUSTER_NAME

  echo "=== Verifying cluster connection ==="
  kubectl cluster-info
  kubectl get nodes
  kubectl get namespaces
}

# =====================================================
# SECTION 5: DEPLOY APP TO EKS
# =====================================================

deploy_app() {
  AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
  ECR_URL="$AWS_ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/devops-mumbai-app"

  echo "=== Updating deployment with ECR URL ==="
  sed -i "s|REPLACE_WITH_ECR_URL|$ECR_URL|g" k8s/deployment.yaml

  echo "=== Deploying application ==="
  kubectl apply -f k8s/deployment.yaml
  kubectl apply -f k8s/service.yaml

  echo "=== Waiting for deployment to complete ==="
  kubectl rollout status deployment/devops-app --timeout=180s

  echo "=== Checking pod status ==="
  kubectl get pods -o wide

  echo "=== Getting service URL (wait ~2 min for LB) ==="
  kubectl get svc devops-app-service

  echo "=== Waiting for LoadBalancer IP... ==="
  for i in {1..20}; do
    LB_URL=$(kubectl get svc devops-app-service -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null)
    if [ -n "$LB_URL" ]; then
      echo "App URL: http://$LB_URL"
      break
    fi
    echo "Waiting... ($i/20)"
    sleep 15
  done
}

# =====================================================
# SECTION 6: PUSH CODE TO CODECOMMIT & TRIGGER PIPELINE
# =====================================================

setup_cicd() {
  CODECOMMIT_URL=$(cd terraform && terraform output -raw codecommit_clone_url)

  echo "=== Setting up git credentials for CodeCommit ==="
  # Install git-remote-codecommit helper
  pip3 install git-remote-codecommit --quiet

  echo "=== Initializing git repo ==="
  git init
  git add .
  git commit -m "Initial DevOps project setup"

  echo "=== Adding CodeCommit remote ==="
  git remote add origin codecommit::$AWS_REGION://$CODECOMMIT_URL

  echo "=== Pushing to CodeCommit (triggers pipeline) ==="
  git push -u origin main

  echo "=== Pipeline triggered! Check status at: ==="
  echo "https://ap-south-1.console.aws.amazon.com/codesuite/codepipeline/pipelines/devops-mumbai-pipeline/view"
}

# =====================================================
# SECTION 7: MONITORING - PROMETHEUS + GRAFANA
# =====================================================

setup_monitoring() {
  echo "=== Adding Helm repos ==="
  helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
  helm repo add grafana https://grafana.github.io/helm-charts
  helm repo update

  echo "=== Creating monitoring namespace ==="
  kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -

  echo "=== Installing Prometheus ==="
  helm upgrade --install prometheus prometheus-community/prometheus \
    --namespace monitoring \
    --values monitoring/prometheus-values.yaml \
    --wait --timeout 5m

  echo "=== Installing Grafana ==="
  helm upgrade --install grafana grafana/grafana \
    --namespace monitoring \
    --values monitoring/grafana-values.yaml \
    --wait --timeout 5m

  echo "=== Grafana admin password ==="
  kubectl get secret --namespace monitoring grafana \
    -o jsonpath="{.data.admin-password}" | base64 --decode
  echo ""

  echo "=== Grafana URL (wait ~2 min) ==="
  kubectl get svc --namespace monitoring grafana

  echo "=== Prometheus ClusterIP (use port-forward for local access) ==="
  kubectl get svc --namespace monitoring prometheus-server
}

# =====================================================
# SECTION 8: CLOUDWATCH CONTAINER INSIGHTS
# COST: Free tier includes basic metrics
# =====================================================

setup_cloudwatch() {
  echo "=== Enabling CloudWatch Container Insights ==="
  aws eks create-addon \
    --cluster-name $CLUSTER_NAME \
    --addon-name amazon-cloudwatch-observability \
    --region $AWS_REGION \
    --resolve-conflicts OVERWRITE || echo "Addon may already exist"

  echo "=== Waiting for addon to be active ==="
  aws eks wait addon-active \
    --cluster-name $CLUSTER_NAME \
    --addon-name amazon-cloudwatch-observability \
    --region $AWS_REGION

  echo "=== View metrics at: ==="
  echo "https://ap-south-1.console.aws.amazon.com/cloudwatch/home?region=ap-south-1#container-insights:"
}

# =====================================================
# SECTION 9: PORT FORWARDING FOR LOCAL ACCESS
# (No LB charges when testing locally)
# =====================================================

port_forward() {
  echo "=== Port forward app to localhost:8080 ==="
  echo "Open in browser: http://localhost:8080"
  kubectl port-forward svc/devops-app-service 8080:80 &

  echo "=== Port forward Grafana to localhost:3000 ==="
  echo "Open in browser: http://localhost:3000 (admin / DevOps@Mumbai2024)"
  kubectl port-forward svc/grafana 3000:80 --namespace monitoring &

  echo "=== Port forward Prometheus to localhost:9090 ==="
  echo "Open in browser: http://localhost:9090"
  kubectl port-forward svc/prometheus-server 9090:80 --namespace monitoring &

  echo "=== All ports forwarded! Press Ctrl+C to stop ==="
  wait
}

# =====================================================
# SECTION 10: USEFUL KUBECTL COMMANDS
# =====================================================

show_useful_commands() {
  echo "
=== USEFUL KUBECTL COMMANDS FOR PRACTICE ===

# View all resources
kubectl get all

# View pods with details
kubectl get pods -o wide

# View logs
kubectl logs -l app=devops-app --tail=50

# View pod details
kubectl describe pod <pod-name>

# Scale deployment
kubectl scale deployment devops-app --replicas=3

# Watch pods in real-time
kubectl get pods -w

# View resource usage
kubectl top pods
kubectl top nodes

# Exec into pod
kubectl exec -it <pod-name> -- sh

# View HPA status
kubectl get hpa

# View events
kubectl get events --sort-by='.lastTimestamp'

# Delete and recreate pod (test restart)
kubectl delete pod <pod-name>

=== MONITORING QUERIES (Prometheus) ===

# CPU usage:
  rate(container_cpu_usage_seconds_total{namespace='default'}[5m])

# Memory usage:
  container_memory_usage_bytes{namespace='default'}

# HTTP requests (if using nginx/istio):
  rate(http_requests_total[5m])

=== AWS CLI USEFUL COMMANDS ===

# View EKS cluster
aws eks describe-cluster --name devops-mumbai-cluster --region ap-south-1

# View ECR images
aws ecr list-images --repository-name devops-mumbai-app --region ap-south-1

# View CodePipeline status
aws codepipeline get-pipeline-state --name devops-mumbai-pipeline

# View CloudWatch logs
aws logs describe-log-groups --region ap-south-1
"
}

# =====================================================
# SECTION 11: CLEANUP (RUN WHEN DONE PRACTICING)
# =====================================================

cleanup() {
  echo "=== WARNING: This will delete ALL resources! ==="
  read -p "Are you sure? (yes/no): " confirm
  if [ "$confirm" != "yes" ]; then
    echo "Cleanup cancelled."
    exit 0
  fi

  echo "=== Deleting K8s resources ==="
  kubectl delete -f k8s/ --ignore-not-found=true

  echo "=== Uninstalling Helm charts ==="
  helm uninstall prometheus --namespace monitoring || true
  helm uninstall grafana --namespace monitoring || true
  kubectl delete namespace monitoring || true

  echo "=== Disabling CloudWatch addon ==="
  aws eks delete-addon \
    --cluster-name $CLUSTER_NAME \
    --addon-name amazon-cloudwatch-observability \
    --region $AWS_REGION || true

  echo "=== Destroying Terraform infrastructure (takes ~10 min) ==="
  cd terraform/
  terraform destroy -auto-approve
  cd ..

  echo "=== Cleanup complete! All resources deleted. ==="
}

# =====================================================
# MAIN MENU
# =====================================================

echo "
=== DevOps Project Setup - AWS Mumbai (ap-south-1) ===

Choose what to run:
  0) install_prerequisites
  1) configure_aws
  2) provision_infra       (Terraform - ~15 min)
  3) build_and_push        (Docker + ECR)
  4) connect_eks
  5) deploy_app            (Kubernetes)
  6) setup_cicd            (CodePipeline)
  7) setup_monitoring      (Prometheus + Grafana)
  8) setup_cloudwatch
  9) port_forward          (Local access - no LB charges)
  10) show_useful_commands
  11) cleanup              (Delete everything)

Run any function directly:
  source scripts/setup.sh && provision_infra
"