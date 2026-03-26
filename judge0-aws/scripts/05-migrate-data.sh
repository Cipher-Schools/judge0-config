#!/usr/bin/env bash
# Step 5 (Optional): Migrate existing PostgreSQL data from DigitalOcean
# Only needed if you have data in the old instance to preserve.
# Run AFTER step 4 and BEFORE cutover.
set -euo pipefail

DO_IP="167.71.226.144"
SECRETS_FILE="$(dirname $0)/../secrets.env"
source "$SECRETS_FILE"

echo "==> Dumping PostgreSQL from DigitalOcean droplet..."
echo "    (You'll be prompted for the SSH key or password)"
ssh root@$DO_IP \
  "docker exec judge0-db pg_dump -U judge0 --no-owner --no-acl judge0" \
  > /tmp/judge0_backup.sql

echo "==> Backup saved to /tmp/judge0_backup.sql ($(wc -l < /tmp/judge0_backup.sql) lines)"

echo "==> Restoring to RDS..."
PGPASSWORD="$DB_PASSWORD" psql \
  -h "$DB_HOST" \
  -U "$DB_USERNAME" \
  -d "$DB_NAME" \
  -f /tmp/judge0_backup.sql

echo "✅ Data migration complete."
