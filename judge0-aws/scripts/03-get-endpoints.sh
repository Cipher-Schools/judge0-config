#!/usr/bin/env bash
# Step 3: Fetch RDS and Redis endpoints once they're available
set -euo pipefail

export AWS_PROFILE=cipher-schools
REGION="ap-south-1"

echo "==> Checking RDS status..."
RDS_STATUS=$(aws rds describe-db-instances \
  --db-instance-identifier judge0-db \
  --query 'DBInstances[0].DBInstanceStatus' \
  --output text --region $REGION)
echo "    RDS status: $RDS_STATUS"

DB_HOST=$(aws rds describe-db-instances \
  --db-instance-identifier judge0-db \
  --query 'DBInstances[0].Endpoint.Address' \
  --output text --region $REGION)
echo "    RDS endpoint: $DB_HOST"

echo ""
echo "==> Checking ElastiCache status..."
REDIS_STATUS=$(aws elasticache describe-replication-groups \
  --replication-group-id judge0-redis \
  --query 'ReplicationGroups[0].Status' \
  --output text --region $REGION)
echo "    Redis status: $REDIS_STATUS"

REDIS_HOST=$(aws elasticache describe-replication-groups \
  --replication-group-id judge0-redis \
  --query 'ReplicationGroups[0].NodeGroups[0].PrimaryEndpoint.Address' \
  --output text --region $REGION)
echo "    Redis endpoint: $REDIS_HOST"

if [ "$RDS_STATUS" != "available" ] || [ "$REDIS_STATUS" != "available" ]; then
  echo ""
  echo "⚠  Not all services are ready yet. Wait a few more minutes and re-run."
  exit 1
fi

# Update secrets.env with real endpoints
sed -i '' "s|^DB_HOST=.*|DB_HOST=$DB_HOST|" ../secrets.env
sed -i '' "s|^REDIS_HOST=.*|REDIS_HOST=$REDIS_HOST|" ../secrets.env

echo ""
echo "✅ secrets.env updated with real endpoints."
echo "   DB_HOST:    $DB_HOST"
echo "   REDIS_HOST: $REDIS_HOST"
echo ""
echo "==> Next: run 04-deploy-k8s.sh"
