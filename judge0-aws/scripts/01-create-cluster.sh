#!/usr/bin/env bash
# Step 1: Create EKS Cluster
# Run this first. Takes ~15-20 minutes.
set -euo pipefail

export AWS_PROFILE=cipher-schools
REGION="ap-south-1"
CLUSTER_NAME="cipherschools-judge0"

echo "==> Creating EKS cluster: $CLUSTER_NAME in $REGION"
echo "    This will take 15-20 minutes..."

eksctl create cluster -f ../eksctl-cluster.yaml

echo "==> Updating kubeconfig..."
aws eks update-kubeconfig \
  --name "$CLUSTER_NAME" \
  --region "$REGION" \
  --profile cipher-schools

echo "==> Cluster ready. Nodes:"
kubectl get nodes
