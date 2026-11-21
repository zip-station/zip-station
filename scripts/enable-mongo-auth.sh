#!/usr/bin/env bash
# One-time upgrade for installs created before MongoDB authentication was added.
# The new docker-compose.yml starts MongoDB with --auth, but MongoDB only creates the user on a
# brand-new (empty) database. For an existing database this script creates it, then restarts the stack.
# Safe to re-run: it does nothing if the user already works.
set -euo pipefail
cd "$(dirname "$0")/.."

env_value() { grep -E "^$1=" .env | tail -1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//"; }
[ -f .env ] || { echo "No .env found. Run from your zip-station folder after copying .env.example to .env."; exit 1; }
USER_NAME="$(env_value MONGO_USERNAME)"; USER_NAME="${USER_NAME:-zipstation}"
PASSWORD="$(env_value MONGO_PASSWORD)"
[ -n "$PASSWORD" ] || { echo "Set MONGO_PASSWORD in .env first (generate with: openssl rand -hex 32)."; exit 1; }
[[ "$USER_NAME$PASSWORD" =~ ^[A-Za-z0-9._~-]+$ ]] || { echo "MONGO_USERNAME/MONGO_PASSWORD may only contain letters, numbers, '.', '_', '~' or '-'."; exit 1; }

echo "Starting MongoDB with authentication enabled..."
docker compose up -d mongo
for i in $(seq 1 30); do docker compose exec -T mongo mongosh --quiet --eval "db.runCommand({ping:1}).ok" >/dev/null 2>&1 && break; sleep 2; done

if docker compose exec -T mongo mongosh --quiet -u "$USER_NAME" -p "$PASSWORD" --authenticationDatabase admin --eval "db.runCommand({ping:1}).ok" >/dev/null 2>&1; then
  echo "MongoDB user '$USER_NAME' already works."
else
  echo "Creating MongoDB user '$USER_NAME'..."
  # MongoDB allows creating the first user from inside the container while no users exist (localhost exception)
  if ! docker compose exec -T mongo mongosh --quiet admin --eval "db.createUser({user: '$USER_NAME', pwd: '$PASSWORD', roles: [{role: 'root', db: 'admin'}]})" >/dev/null; then
    echo "Could not create the user. If MongoDB already has users, MONGO_USERNAME/MONGO_PASSWORD in .env must match an existing one."
    exit 1
  fi
  docker compose exec -T mongo mongosh --quiet -u "$USER_NAME" -p "$PASSWORD" --authenticationDatabase admin --eval "db.runCommand({ping:1}).ok" >/dev/null
  echo "User created and verified."
fi

echo "Restarting Zip Station with the new connection settings..."
docker compose up -d
echo "Done. Check the logs with: docker compose logs -f --tail=50 api worker"
