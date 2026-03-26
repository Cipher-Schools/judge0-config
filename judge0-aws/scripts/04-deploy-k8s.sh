#!/usr/bin/env bash
# Step 4: Deploy everything to Kubernetes (in-cluster Postgres + Redis)
set -euo pipefail

export AWS_PROFILE=cipher-schools
REGION="ap-south-1"
CLUSTER_NAME="cipherschools-judge0"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
K8S_DIR="$(cd "$(dirname $0)/../k8s/base" && pwd)"

# Update kubeconfig
echo "==> Updating kubeconfig..."
aws eks update-kubeconfig --name $CLUSTER_NAME --region $REGION --profile cipher-schools

echo "==> Current nodes:"
kubectl get nodes

# ─── Generate passwords ───────────────────────────────────────────────────────
DB_PASSWORD=$(openssl rand -base64 18 | tr -d '/+=')
REDIS_PASSWORD=$(openssl rand -base64 18 | tr -d '/+=')
SECRET_KEY_BASE=$(openssl rand -hex 64)

cat > "$(dirname $0)/../secrets.env" << EOF
# Auto-generated — DO NOT COMMIT
DB_HOST=judge0-postgresql.judge0.svc.cluster.local
DB_PORT=5432
DB_USERNAME=judge0
DB_PASSWORD=$DB_PASSWORD
DB_NAME=judge0
REDIS_HOST=judge0-redis-master.judge0.svc.cluster.local
REDIS_PORT=6379
REDIS_PASSWORD=$REDIS_PASSWORD
SECRET_KEY_BASE=$SECRET_KEY_BASE
EOF
echo "==> Passwords saved to secrets.env"

# ─── Install Metrics Server (required for HPA) ────────────────────────────────
echo "==> Installing Metrics Server..."
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml

# ─── Install AWS Load Balancer Controller ─────────────────────────────────────
echo "==> Installing AWS Load Balancer Controller..."

curl -sO https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v2.7.2/docs/install/iam_policy.json
aws iam create-policy \
  --policy-name AWSLoadBalancerControllerIAMPolicy \
  --policy-document file://iam_policy.json \
  --region $REGION 2>/dev/null || echo "    (policy already exists)"
rm -f iam_policy.json

eksctl create iamserviceaccount \
  --cluster=$CLUSTER_NAME \
  --namespace=kube-system \
  --name=aws-load-balancer-controller \
  --role-name AmazonEKSLoadBalancerControllerRole \
  --attach-policy-arn=arn:aws:iam::${ACCOUNT_ID}:policy/AWSLoadBalancerControllerIAMPolicy \
  --approve --region $REGION 2>/dev/null || echo "    (service account already exists)"

VPC_ID=$(aws ec2 describe-vpcs \
  --filters "Name=tag:alpha.eksctl.io/cluster-name,Values=$CLUSTER_NAME" \
  --query 'Vpcs[0].VpcId' --output text --region $REGION)

helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --set clusterName=$CLUSTER_NAME \
  --set serviceAccount.create=false \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set region=$REGION \
  --set vpcId=$VPC_ID

# ─── Deploy PostgreSQL (in-cluster) ──────────────────────────────────────────
echo "==> Deploying PostgreSQL..."
helm upgrade --install judge0-postgresql bitnami/postgresql \
  --namespace judge0 \
  --set auth.username=judge0 \
  --set auth.password="$DB_PASSWORD" \
  --set auth.database=judge0 \
  --set primary.nodeSelector.role=api \
  --set primary.resources.requests.cpu=250m \
  --set primary.resources.requests.memory=512Mi \
  --set primary.resources.limits.cpu=1000m \
  --set primary.resources.limits.memory=2Gi \
  --set primary.persistence.size=20Gi \
  --set readReplicas.replicaCount=0 \
  --wait --timeout=5m

# ─── Deploy Redis (in-cluster) ────────────────────────────────────────────────
echo "==> Deploying Redis..."
helm upgrade --install judge0-redis bitnami/redis \
  --namespace judge0 \
  --set auth.password="$REDIS_PASSWORD" \
  --set architecture=standalone \
  --set master.nodeSelector.role=api \
  --set master.resources.requests.cpu=100m \
  --set master.resources.requests.memory=256Mi \
  --set master.persistence.size=5Gi \
  --wait --timeout=5m

# ─── Create Judge0 Secret ─────────────────────────────────────────────────────
echo "==> Creating judge0 Secret..."
kubectl create secret generic judge0-config \
  --namespace judge0 \
  --from-literal=POSTGRES_HOST="judge0-postgresql.judge0.svc.cluster.local" \
  --from-literal=POSTGRES_PORT="5432" \
  --from-literal=POSTGRES_DB="judge0" \
  --from-literal=POSTGRES_USER="judge0" \
  --from-literal=POSTGRES_PASSWORD="$DB_PASSWORD" \
  --from-literal=REDIS_HOST="judge0-redis-master.judge0.svc.cluster.local" \
  --from-literal=REDIS_PORT="6379" \
  --from-literal=REDIS_PASSWORD="$REDIS_PASSWORD" \
  --from-literal=RAILS_ENV="production" \
  --from-literal=SECRET_KEY_BASE="$SECRET_KEY_BASE" \
  --from-literal=JUDGE0_TELEMETRY_ENABLE="false" \
  --from-literal=ALLOW_ORIGIN="*" \
  --from-literal=MAINTENANCE_MODE="false" \
  --from-literal=CPU_TIME_LIMIT="5" \
  --from-literal=MEMORY_LIMIT="262144" \
  --from-literal=WORKERS_PER_NODE="2" \
  --dry-run=client -o yaml | kubectl apply -f -

# ─── Run DB migration ─────────────────────────────────────────────────────────
echo "==> Running Judge0 DB migration..."
kubectl run judge0-migrate \
  --namespace judge0 \
  --image=judge0/judge0:latest \
  --restart=Never \
  --rm \
  --attach \
  --overrides='{"spec":{"nodeSelector":{"role":"api"}}}' \
  -- bash -c "bundle exec rails db:migrate" || true

# ─── Deploy Judge0 ────────────────────────────────────────────────────────────
echo "==> Deploying Judge0 server and workers..."
kubectl apply -f $K8S_DIR/02-server-deployment.yaml
kubectl apply -f $K8S_DIR/03-workers-deployment.yaml
kubectl apply -f $K8S_DIR/04-hpa.yaml
kubectl apply -f $K8S_DIR/05-ingress.yaml
kubectl apply -f $K8S_DIR/06-cluster-autoscaler.yaml

echo ""
echo "==> Waiting for rollout..."
kubectl rollout status deployment/judge0-server -n judge0 --timeout=300s
kubectl rollout status deployment/judge0-workers -n judge0 --timeout=300s

echo ""
kubectl get pods -n judge0
echo ""
echo "==> Waiting for ALB (up to 5 minutes after ingress)..."
for i in $(seq 1 10); do
  ALB=$(kubectl get ingress judge0-ingress -n judge0 -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null)
  [ -n "$ALB" ] && break
  echo "    ($i/10) waiting..."
  sleep 30
done

echo ""
echo "✅ Judge0 deployed!"
echo "   URL:  http://$ALB"
echo "   Test: curl http://$ALB/languages | jq length"
