#!/usr/bin/env bash
# TEARDOWN — deletes everything. Use only when you want to fully remove the setup.
set -euo pipefail

export AWS_PROFILE=cipher-schools
REGION="ap-south-1"
CLUSTER_NAME="cipherschools-judge0"

echo "⚠  This will DELETE the EKS cluster, RDS, and ElastiCache."
read -p "Type 'delete' to confirm: " CONFIRM
[ "$CONFIRM" != "delete" ] && echo "Aborted." && exit 1

echo "==> Deleting EKS cluster (this takes ~10 minutes)..."
eksctl delete cluster --name $CLUSTER_NAME --region $REGION

echo "==> Deleting RDS..."
aws rds delete-db-instance \
  --db-instance-identifier judge0-db \
  --skip-final-snapshot \
  --region $REGION

echo "==> Deleting ElastiCache..."
aws elasticache delete-replication-group \
  --replication-group-id judge0-redis \
  --region $REGION

echo "✅ Teardown initiated. Resources may take a few minutes to fully delete."
